#!/system/bin/sh
# Magisk boot script: enable ADB over TCP 5555 on loopback only (127.0.0.1 / ::1)
# so Termux (tango-mirror) can connect locally without exposing port 5555 to LAN.

until [ "$(getprop sys.boot_completed)" = "1" ]; do
    sleep 2
done

setprop service.adb.tcp.port 5555
stop adbd
start adbd

# Restrict TCP 5555 to loopback only
iptables -C INPUT -p tcp --dport 5555 -s 127.0.0.1 -j ACCEPT 2>/dev/null || \
    iptables -I INPUT -p tcp --dport 5555 -s 127.0.0.1 -j ACCEPT
iptables -C INPUT -p tcp --dport 5555 ! -s 127.0.0.1 -j DROP 2>/dev/null || \
    iptables -I INPUT 2 -p tcp --dport 5555 ! -s 127.0.0.1 -j DROP

ip6tables -C INPUT -p tcp --dport 5555 -s ::1 -j ACCEPT 2>/dev/null || \
    ip6tables -I INPUT -p tcp --dport 5555 -s ::1 -j ACCEPT
ip6tables -C INPUT -p tcp --dport 5555 ! -s ::1 -j DROP 2>/dev/null || \
    ip6tables -I INPUT 2 -p tcp --dport 5555 ! -s ::1 -j DROP
