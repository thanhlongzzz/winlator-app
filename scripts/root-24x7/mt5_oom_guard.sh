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

    while true; do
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

        ts=$(date '+%Y-%m-%d %H:%M:%S')
        echo "$ts | avail=${avail_mb}M free=${free_mb}M swap=${swap_used_mb}M | winlator=${win_mb}M mt5=${mt5_mb}M winesrv=${ws_mb}M termux=${tmx_mb}M node=${node_mb}M" >> "$LOG" 2>/dev/null

        sleep 60
    done
) >/dev/null 2>&1 &
