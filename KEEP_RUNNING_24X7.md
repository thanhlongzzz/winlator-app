# Winlator MT5 — chạy ngầm 24/7 (keep-running mode)

Bản fork này dùng cùng package với Winlator gốc (`com.winlator`, nhãn
"Winlator MT5") và thêm mode để MT5/EA chạy tiếp khi tắt màn hình hoặc về Home.
Khác chữ ký với bản gốc nên phải gỡ bản gốc trước khi cài; sao lưu/xuất
container trước khi gỡ. Package song song đã bị loại vì binary box64 và nhiều
thư viện rootfs hardcode đường dẫn `/data/data/com.winlator/...`.

## Vì sao bản gốc bị pause

Winlator gốc gửi SIGSTOP cho mọi guest process (Box64/Wine/MT5) trong
`GuestProgramLauncherComponent.onPause()` và SIGCONT khi quay lại. Foreground
service + wakelock có sẵn chỉ chống Android kill container, tiến trình vẫn bị
pause. Mode 24/7 bỏ qua SIGSTOP đó.

## Bật mode 24/7

1. Settings → bật **Keep processes running in background (24/7)**
   (tự bật kèm Background Protection + Wakelock, và hiện hộp thoại xin miễn
   tối ưu pin — chọn cho phép), rồi bấm Confirm.
2. Cho phép thông báo cho app (notification của foreground service).
3. Cài đặt máy nên kèm theo:
   - Pin của app: **Unrestricted** / tắt tối ưu pin.
   - Android 14+: Developer options → **Disable child process restrictions**
     (phantom process killer có thể giết child process Box64/Wine ở nền).
   - ROM OEM (Xiaomi/HyperOS...): autostart + chạy nền nếu có; khóa app trong
     Recents; **không vuốt xóa** app khỏi Recents (vuốt xóa = dừng hẳn).
   - Cắm sạc + tản nhiệt khi chạy 24/7; giới hạn sạc 80% nếu ROM hỗ trợ.

## Kiểm chứng

- Heartbeat: khi session 24/7 đang chạy, app ghi 1 dòng/phút vào
  `Download/WinlatorMT5-heartbeat.log`
  (timestamp, background, locked, wakelock, childProcesses, availRamMB,
  lowMemory). Tắt màn hình 15 phút rồi mở file:
  timestamp phải liên tục, `locked=true`, `wakelock=true`.
- EA/MT5: đối chiếu MT5 Journal và log EA (OnTimer/OnTick) trong cùng khoảng
  tắt màn hình; test Home 15 phút → tắt màn hình 2 giờ → qua đêm trên demo
  trước khi cân nhắc live.

## Giới hạn đã biết

- Giai đoạn này không tự restart MT5/EA nếu process chết, không tự chạy lại
  sau reboot.
- Render GL vẫn pause khi ở nền để đỡ nóng/pin; nếu MT5/EA bị chặn ở khâu vẽ
  hình sẽ cần giữ render throttle.
- OEM kill nền, Doze (nếu chưa miễn pin), thiếu RAM vẫn có thể dừng session.

## Build

GitHub Actions: workflow **Build Winlator MT5 APK** (`.github/workflows/build-apk.yml`)
build `assembleDebug` và upload APK artifact. Local: JDK 17, Android platform
35, NDK 24.0.8215888, CMake 3.22.1, rồi `./gradlew assembleDebug`.
