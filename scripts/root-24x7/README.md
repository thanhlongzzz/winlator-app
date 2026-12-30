# Hướng dẫn A–Z: Chạy Winlator/MT5 24/7 + Điều khiển từ xa (máy Android đã Root)

Bộ script này giúp:
1. **`adbd_local.sh`**: Tự bật `adbd` TCP cổng `5555` khi khởi động lại và **khóa firewall chỉ cho `127.0.0.1` / `::1`** (để Termux gọi `tango-mirror` nội bộ an toàn, không mở cổng 5555 ra LAN).
2. **`mt5_oom_guard.sh`**: Tinh chỉnh Kernel VM để tránh bị **Linux OOM Killer** giết nhầm khi tắt màn hình lâu, gắn `oom_score_adj=-800` mỗi 60 giây cho `com.winlator`, `wineserver`, `winedevice.exe`, `terminal64.exe`, `com.termux`, `node`, và ghi log RAM ra `/sdcard/Download/mt5_ram_watch.log` (tự xoay vòng khi quá 2 MB).

---

## Kiến trúc tổng thể

```text
[Bạn ở ngoài] ──HTTPS──> [Cloudflare Access + Tunnel]
                              │
                   [cloudflared trên ImmortalWrt]
                              │  http://192.168.10.101:8010
                              ▼
              [Termux trên máy Android đã root]
               tango-mirror (--port, --token, --no-signal, --no-page)
                              │  adb 127.0.0.1:5555 (nội bộ)
                              ▼
             [Android / Winlator + MT5 (terminal64.exe)]
```

---

## A. Chuẩn bị

- Điện thoại Android đã root bằng **Magisk** (có thư mục `/data/adb/service.d/`).
- Đã cài: **Winlator** (`com.winlator`) và **Termux** (`com.termux`).
- PC có `adb` (nếu cài từ máy tính).
- Router **ImmortalWrt** đã chạy `cloudflared` (nếu muốn truy cập từ ngoài mạng).
- Gán IP tĩnh cho điện thoại trên ImmortalWrt (*Network → DHCP and DNS → Static Leases*, ví dụ `192.168.10.101`).

> **Lưu ý xuống dòng (LF):** Cả hai file `.sh` phải dùng định dạng dòng **LF** (Unix), không dùng CRLF (Windows).

---

## B. Cài đặt lần đầu từ PC (qua `adb`)

Mở PowerShell tại thư mục repo `winlator-app`:

```powershell
# 1. Đẩy 2 script lên máy
adb push scripts\root-24x7\adbd_local.sh /data/local/tmp/adbd_local.sh
adb push scripts\root-24x7\mt5_oom_guard.sh /data/local/tmp/mt5_oom_guard.sh

# 2. Cài vào Magisk service.d và cấp quyền thực thi
adb shell "su -c 'mv /data/local/tmp/adbd_local.sh /data/adb/service.d/adbd_local.sh && mv /data/local/tmp/mt5_oom_guard.sh /data/adb/service.d/mt5_oom_guard.sh && chmod 755 /data/adb/service.d/adbd_local.sh /data/adb/service.d/mt5_oom_guard.sh && chown root:root /data/adb/service.d/adbd_local.sh /data/adb/service.d/mt5_oom_guard.sh'"

# 3. Whitelist Winlator & Termux khỏi Doze/background restriction
adb shell "su -c 'dumpsys deviceidle whitelist +com.winlator; dumpsys deviceidle whitelist +com.termux; cmd appops set com.winlator RUN_ANY_IN_BACKGROUND allow; cmd appops set com.termux RUN_ANY_IN_BACKGROUND allow; device_config put activity_manager max_phantom_processes 2147483647'"
```

---

## C. Cài gói & cấu hình trong Termux (trên điện thoại)

Mở app **Termux** (chạy ở shell bình thường, **không** gõ `su`):

```bash
pkg update && pkg upgrade -y
pkg install nodejs android-tools -y
termux-wake-lock
```

Chạy `adbd_local.sh` và kết nối ADB loopback:

```bash
su -c "nohup sh /data/adb/service.d/adbd_local.sh >/dev/null 2>&1 &"
sleep 4
adb connect 127.0.0.1:5555
adb devices
```

> Lần đầu chạy `adb connect 127.0.0.1:5555`, điện thoại sẽ hiện hộp thoại **Allow USB debugging** → tích **Always allow** rồi bấm **Allow**. Chạy lại `adb devices` phải thấy `127.0.0.1:5555  device`.

Khởi chạy `tango-mirror` (khuyến nghị khi đã đi qua `cloudflared` của ImmortalWrt):

```bash
npx tango-mirror --port 8010 --token MatKhauManhCuaBan --shell --no-signal --no-page
```

- `--port 8010`: cổng lắng nghe (đổi tùy ý, nhớ đổi tương ứng trong Cloudflare Tunnel).
- `--token`: mật khẩu bắt buộc để xem & điều khiển.
- `--shell`: bật nút terminal `>_` trên giao diện web.
- `--no-signal --no-page`: tự host UI tại máy, không gửi tín hiệu ra broker công cộng ngoài.

---

## D. Kích hoạt `mt5_oom_guard.sh` ngay (không cần reboot)

```bash
su -c "sh /data/adb/service.d/mt5_oom_guard.sh"
```

*(Từ lần khởi động máy tiếp theo, Magisk sẽ tự động chạy cả `adbd_local.sh` và `mt5_oom_guard.sh`.)*

---

## E. Kiểm tra đang hoạt động bình thường

### 1. Kiểm tra `adbd_local.sh` & firewall
```bash
su -c "getprop service.adb.tcp.port"
su -c "iptables -S INPUT | grep 5555"
su -c "ip6tables -S INPUT | grep 5555"
```

### 2. Kiểm tra `mt5_oom_guard.sh` (VM + `oom_score_adj` + log RAM)
```bash
su -c "cat /proc/sys/vm/watermark_scale_factor /proc/sys/vm/min_free_kbytes /proc/sys/vm/swappiness"
# Kỳ vọng: 120, 65536, 100

su -c 'for p in $(pidof com.winlator wineserver com.termux node 2>/dev/null); do echo "$p ($(cat /proc/$p/comm)): oom=$(cat /proc/$p/oom_score_adj)"; done'
# Kỳ vọng: oom=-800

tail -n 10 /sdcard/Download/mt5_ram_watch.log
```

---

## F. Chạy lại khi đổi script hoặc dừng/bật thủ công

- **Chạy lại `mt5_oom_guard.sh` sau khi sửa script** (chú ý **không** dùng `pkill -f mt5_oom_guard.sh` trực tiếp trong `su -c` vì nó sẽ tự kill chính shell đang chạy):
  ```powershell
  adb push scripts\root-24x7\mt5_oom_guard.sh /data/local/tmp/mt5_oom_guard.sh
  adb shell "su -c 'mv /data/local/tmp/mt5_oom_guard.sh /data/adb/service.d/mt5_oom_guard.sh && chmod 755 /data/adb/service.d/mt5_oom_guard.sh'"
  # Cách an toàn nhất để nạp lại bản mới: khởi động lại máy, hoặc kill đúng PID của vòng lặp rồi chạy lại:
  adb shell "su -c 'sh /data/adb/service.d/mt5_oom_guard.sh'"
  ```

- **Chạy lại `adbd_local.sh`** (lưu ý `adb` USB sẽ chớp ngắt 1–2 giây):
  ```bash
  su -c "nohup sh /data/adb/service.d/adbd_local.sh >/dev/null 2>&1 &"
  ```

---

## G. Gỡ bỏ hoặc cài đặt lại sạch sẽ

```bash
# Gỡ 2 boot script
su -c "rm -f /data/adb/service.d/adbd_local.sh /data/adb/service.d/mt5_oom_guard.sh"

# Xóa log RAM cũ (tùy chọn)
rm -f /sdcard/Download/mt5_ram_watch.log /sdcard/Download/mt5_ram_watch.log.1

# Khởi động lại máy để khôi phục mặc định VM, iptables và adbd
reboot
```

Khi flash ROM mới hoặc đổi máy:
1. Root lại bằng Magisk.
2. Cài lại Winlator + Termux.
3. Làm lại từ **Mục B → E**.

*(Dữ liệu MT5 đã được tự liên kết sang `/sdcard/Download/MT5/MetaQuotes` nên không mất khi cài lại Winlator.)*

---

## H. Cấu hình Cloudflare Tunnel (ImmortalWrt)

1. Vào **Cloudflare Zero Trust → Networks → Tunnels → Public Hostname**:
   - Subdomain: `mt5.yourdomain.com`
   - Type: **`HTTP`**
   - URL: **`192.168.10.101:8010`** *(thay IP/port theo máy bạn)*
2. Bật **Cloudflare Access** (Zero Trust → Access → Applications) khóa theo email của bạn để thêm lớp xác thực bên ngoài `--token`.
3. Khi cần dùng chuột phải / `Ctrl+C` / `Ctrl+V` chuẩn PC nhất, có thể chạy song song `scrcpy -K -M` (`--keyboard=uhid --mouse=uhid`) qua `cloudflared access tcp` hoặc WireGuard/Tailscale trên ImmortalWrt.
