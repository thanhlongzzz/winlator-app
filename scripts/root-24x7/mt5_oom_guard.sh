#!/system/bin/sh
# Magisk boot script: protect Winlator/MT5 and Termux from OOM killer,
# tune kernel VM for ZRAM, and log RAM usage every 60s to spot leaks.

LOG="/sdcard/Download/mt5_ram_watch.log"
MAX_BYTES=2097152

protect_pid() {
    p="$1"
    if [ -w "/proc/$p/oom_score_adj" ]; then
        cur=$(cat "/proc/$p/oom_score_adj" 2>/dev/null)
        if [ "$cur" != "-800" ]; then
            echo -800 > "/proc/$p/oom_score_adj" 2>/dev/null
        fi
    fi
}

get_rss_mb() {
    p="$1"
    if [ -r "/proc/$p/status" ]; then
        kb=$(awk '/^VmRSS:/{print $2}' "/proc/$p/status" 2>/dev/null)
        if [ -n "$kb" ]; then
            echo $((kb / 1024))
            return
        fi
    fi
    echo 0
}

sum_pids_and_protect() {
    total=0
    for p in $1; do
        protect_pid "$p"
        r=$(get_rss_mb "$p")
        total=$((total + r))
    done
    echo "$total"
}

# All descendants of the given root pids (Wine/Box64 spawn many children
# beyond the named ones: explorer, services, winhandler, box64 helpers...).
# Protecting only named processes leaves the rest killable, and killing any
# critical child (e.g. wineserver's helpers) tears the container down.
find_descendants() {
    roots=" $1 "
    frontier="$1"
    all=""
    while [ -n "$frontier" ]; do
        next=""
        for d in /proc/[0-9]*; do
            pid="${d#/proc/}"
            case " $all $roots " in *" $pid "*) continue;; esac
            ppid=$(awk '{print $4}' "$d/stat" 2>/dev/null)
            case " $frontier " in
                *" $ppid "*)
                    all="$all $pid"
                    next="$next $pid"
                    ;;
            esac
        done
        frontier="$next"
    done
    echo "$all"
}

# Phantom process killer ignores oom_score_adj: it kills child processes by
# count/CPU. The device_config cap must be re-applied (it can reset on
# reboot/OTA), along with Doze whitelist and background appops.
apply_android_guards() {
    device_config put activity_manager max_phantom_processes 2147483647 2>/dev/null
    dumpsys deviceidle whitelist +com.winlator >/dev/null 2>&1
    dumpsys deviceidle whitelist +com.termux >/dev/null 2>&1
    cmd appops set com.winlator RUN_ANY_IN_BACKGROUND allow 2>/dev/null
    cmd appops set com.termux RUN_ANY_IN_BACKGROUND allow 2>/dev/null
}

find_mt5_pids() {
    for d in /proc/[0-9]*; do
        cmd=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null)
        case "$cmd" in
            *terminal64.exe*)
                echo "${d#/proc/}"
                ;;
        esac
    done
}

(
    until [ "$(getprop sys.boot_completed)" = "1" ]; do
        sleep 2
    done

    # Tune VM so kswapd reclaims cache/ZRAM earlier instead of hitting oom_reaper
    echo 120 > /proc/sys/vm/watermark_scale_factor 2>/dev/null
    echo 65536 > /proc/sys/vm/min_free_kbytes 2>/dev/null
    echo 100 > /proc/sys/vm/swappiness 2>/dev/null

    # Ensure /sdcard is mounted before logging
    while [ ! -d /sdcard/Download ]; do
        sleep 5
    done

    apply_android_guards
    guard_tick=0

    while true; do
        guard_tick=$((guard_tick + 1))
        if [ $((guard_tick % 10)) -eq 0 ]; then
            apply_android_guards
        fi

        win_pids=$(pidof com.winlator 2>/dev/null)
        tmx_pids=$(pidof com.termux 2>/dev/null)
        node_pids=$(pidof node 2>/dev/null)
        ws_pids=$(pidof wineserver 2>/dev/null)
        wd_pids=$(pidof winedevice.exe 2>/dev/null)
        mt5_pids=$(find_mt5_pids)

        win_mb=$(sum_pids_and_protect "$win_pids")
        tmx_mb=$(sum_pids_and_protect "$tmx_pids")
        node_mb=$(sum_pids_and_protect "$node_pids")
        ws_mb=$(sum_pids_and_protect "$ws_pids")
        sum_pids_and_protect "$wd_pids" >/dev/null
        mt5_mb=$(sum_pids_and_protect "$mt5_pids")

        # Protect every Wine/Box64 child, not just the named ones. Wine
        # daemonizes (wineserver etc. reparent to init), so a ppid walk
        # misses most of them; match by the app's uid instead.
        win_uid=""
        for p in $win_pids; do
            win_uid=$(awk '/^Uid:/{print $2}' "/proc/$p/status" 2>/dev/null)
            [ -n "$win_uid" ] && break
        done
        child_pids=""
        if [ -n "$win_uid" ]; then
            for d in /proc/[0-9]*; do
                uid=$(awk '/^Uid:/{print $2}' "$d/status" 2>/dev/null)
                if [ "$uid" = "$win_uid" ]; then
                    child_pids="$child_pids ${d#/proc/}"
                fi
            done
        else
            child_pids=$(find_descendants "$win_pids")
        fi
        child_count=0
        for p in $child_pids; do
            protect_pid "$p"
            child_count=$((child_count + 1))
        done
        phantom_cap=$(device_config get activity_manager max_phantom_processes 2>/dev/null)

        avail_kb=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null)
        free_kb=$(awk '/^MemFree:/{print $2}' /proc/meminfo 2>/dev/null)
        st_kb=$(awk '/^SwapTotal:/{print $2}' /proc/meminfo 2>/dev/null)
        sf_kb=$(awk '/^SwapFree:/{print $2}' /proc/meminfo 2>/dev/null)
        avail_mb=$((avail_kb / 1024))
        free_mb=$((free_kb / 1024))
        swap_used_mb=$(((st_kb - sf_kb) / 1024))

        # Simple log rotation at 2 MB
        if [ -f "$LOG" ]; then
            sz=$(wc -c < "$LOG" 2>/dev/null)
            if [ -n "$sz" ] && [ "$sz" -gt "$MAX_BYTES" ]; then
                mv "$LOG" "${LOG}.1" 2>/dev/null
            fi
        fi

        # Track MT5 presence: log the exact death minute and its last
        # oom_score_adj, to tell a targeted kill from an MT5 self-crash.
        mt5_adj="-"
        for p in $mt5_pids; do
            mt5_adj=$(cat "/proc/$p/oom_score_adj" 2>/dev/null)
            tr '\0' ' ' < "/proc/$p/cmdline" > /data/local/tmp/mt5_last_cmdline 2>/dev/null
            break
        done
        if [ -n "$mt5_pids" ]; then
            mt5_seen=1
            mt5_dead_cycles=0
            # Capture guest environment for watchdog relaunch.
            for p in $ws_pids; do
                cp "/proc/$p/environ" /data/local/tmp/mt5_guest_environ 2>/dev/null
                break
            done
        elif [ "$mt5_seen" = "1" ] && [ -n "$win_pids" ]; then
            echo "$(date '+%Y-%m-%d %H:%M:%S') | MT5 DIED while container alive (avail=${avail_mb}M children=${child_count})" >> "$LOG" 2>/dev/null
            # Capture kill evidence before it rotates away: lmkd/phantom
            # lines from logcat, kernel OOM lines from dmesg, pressure.
            {
                echo "=== MT5 death evidence $(date '+%Y-%m-%d %H:%M:%S') ==="
                logcat -d -t 400 2>/dev/null | grep -iE "lmkd|lowmemorykiller|phantom|kill.*terminal|terminal.*kill|com.winlator" | tail -40
                dmesg 2>/dev/null | grep -iE "oom|killed process|lowmemory" | tail -20
                cat /proc/pressure/memory 2>/dev/null
                echo "--- end evidence ---"
            } >> /sdcard/Download/mt5_death_evidence.log 2>/dev/null
            mt5_seen=0
            mt5_dead_cycles=1
        elif [ -n "$win_pids" ] && [ -n "$ws_pids" ] && [ "${mt5_dead_cycles:-0}" -ge 1 ]; then
            mt5_dead_cycles=$((mt5_dead_cycles + 1))
            # Watchdog: relaunch MT5 inside the live container using the
            # captured guest environment, retrying every ~3 cycles.
            if [ $((mt5_dead_cycles % 3)) -eq 2 ] && [ -f /data/local/tmp/mt5_guest_environ ]; then
                rootfs="/data/data/com.winlator/files/rootfs"
                echo "$(date '+%Y-%m-%d %H:%M:%S') | MT5 WATCHDOG relaunch attempt" >> "$LOG" 2>/dev/null
                (
                    cd "$rootfs" || exit 1
                    env -i $(tr '\0' '\n' < /data/local/tmp/mt5_guest_environ) \
                        "$rootfs/usr/lib/ld-linux-aarch64.so.1" --library-path "$rootfs/usr/lib" \
                        "$rootfs/usr/local/bin/box64" wine 'D:\MT5\terminal64.exe' /portable \
                        >/dev/null 2>&1 &
                )
            fi
        fi

        ts=$(date '+%Y-%m-%d %H:%M:%S')
        echo "$ts | avail=${avail_mb}M free=${free_mb}M swap=${swap_used_mb}M | winlator=${win_mb}M mt5=${mt5_mb}M winesrv=${ws_mb}M termux=${tmx_mb}M node=${node_mb}M children=${child_count} phantom_cap=${phantom_cap} mt5_adj=${mt5_adj}" >> "$LOG" 2>/dev/null

        sleep 60
    done
) >/dev/null 2>&1 &
