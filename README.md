# True Mac

**True Mac** là ứng dụng tiện ích thuần **Swift / SwiftUI / AppKit** dành cho **macOS 14+ (Apple Silicon & Intel)** — mang đến thanh **Liquid Glass Dock Bar** mở rộng cạnh Dock macOS để theo dõi hệ thống thời gian thực, quản lý tiến trình CPU/GPU/RAM, tùy chỉnh màn hình (HiDPI, tần số quét, RGB/YCbCr, Color Profile), điều khiển quạt theo đường cong nhiệt độ, nhấn icon Dock để thu nhỏ kiểu Windows, và **bộ gõ Tiếng Việt Simple Telex tích hợp sẵn**.

> **Build nhẹ không cần Xcode.app** — biên dịch trực tiếp bằng Swift Package Manager (`swift build -c release`).

---

## Tính năng nổi bật

### 1. Liquid Glass Dock Bar mở rộng cạnh Dock macOS
- **Thiết kế nổi hiện đại** (4 giao diện: *Liquid Glass*, *Dark Obsidian*, *Frosted Light*, *Vibrant Neon*), hiển thị gọn dưới đáy màn hình mà không làm chật thanh Menu Bar.
- **Tự động scale tỷ lệ 1:1 theo thanh Dock macOS**: Tự động phóng to/thu nhỏ chiều cao, bo góc, vòng tròn, chữ số và đồng hồ ngay khi bạn thay đổi kích thước Dock của macOS.
- **Tương tác trực quan**:
  - **Kéo thả** bất kỳ vị trí nào trên thanh để di chuyển tự do giữa các màn hình.
  - **Kéo mép phải** để phóng to/thu nhỏ mượt mà (`55% – 240%`, vector sắc nét Retina).
  - **Double-click** để canh thẳng hàng và khớp kích thước tức thì với thanh Dock macOS (giữ nguyên bên Trái/Phải đang chọn).
  - **Click chuột phải** mở menu AppKit gốc ổn định để bật/tắt từng thông số, đổi giao diện, vị trí và kích thước.
- **Cố định độ rộng từng ô số** (`monospacedDigit`) giúp UI không bao giờ rung giật khi % thay đổi giữa 1–3 chữ số.

### 2. Giám sát phần cứng & Top Tiến trình (CPU / GPU / RAM / SSD)
- **%CPU tổng tất cả các nhân** (`host_processor_info`, thang chuẩn 0–100%).
- **%GPU tổng tất cả các nhân** (đọc trực tiếp từ `IOAccelerator` / `PerformanceStatistics`).
- **%RAM** (`host_statistics64` + `sysconf(_SC_PAGESIZE)`) & **Dung lượng SSD trống** chuẩn APFS/Finder.
- **Click vào CPU, GPU hoặc RAM** trên Dock Bar để mở ngay danh sách **Top 20 tiến trình** tiêu thụ nhiều nhất (bao gồm tiến trình GPU theo từng ứng dụng từ `IOAccelerator` user clients trên Apple Silicon), hỗ trợ tìm kiếm và **Quit / Force Quit** trực tiếp.

### 3. Quản lý Màn hình chuyên sâu (Display Inspector & Switcher)
- Hiển thị đầy đủ thông số phần cứng màn hình đang hoạt động: độ phân giải gốc & scaled, huy hiệu **HiDPI / LoDPI**, tần số quét (**Hz**), không gian màu & độ sâu bit (**RGB / YCbCr, 8-bit / 10-bit**), chuẩn kết nối (DP/HDMI), và **ICC Color Profile**.
- Chuyển nhanh **độ phân giải (lọc HiDPI / LoDPI)**, **tần số quét**, **định dạng màu phần cứng** (`IOMobileFramebuffer` / `LinkDescription`) và **ICC Color Profile** (`ColorSync`).

### 4. Điều khiển Quạt tự động theo đường cong nhiệt độ (Auto Fan Curve)
- Đọc trực tiếp cảm biến nhiệt độ **CPU / GPU** và tốc độ quạt (**RPM**) từ **AppleSMC** (hỗ trợ cả Apple Silicon M-series và Intel) không cần quyền root để theo dõi.
- Cấu hình linh hoạt ngưỡng nhiệt độ bắt đầu tăng tốc, nhiệt độ đạt tốc độ tối đa, % min/max, nguồn cảm biến (CPU / GPU / Max) và các preset (*Im lặng*, *Cân bằng*, *Mát tối đa*, *Thủ công*).
- Tích hợp sẵn daemon **`truemac-smc-helper`** cài đặt/gỡ cài đặt 1 chạm ngay trong ứng dụng khi cần ghi tốc độ quạt thực tế xuống SMC.

### 5. Nhấn icon trên Dock để thu nhỏ / mở lại kiểu Windows
- Click vào biểu tượng ứng dụng đang mở trên thanh Dock macOS để **thu nhỏ (Minimize / Hide)**, click lần nữa để **mở lại** tức thì.

### 6. Bộ gõ Tiếng Việt Simple Telex tích hợp sẵn
- **Chuẩn Simple Telex**: Gõ `w` / `W` đứng một mình **luôn ra `w` / `W`** (không ra `ư`), chỉ biến đổi nguyên âm đứng trước (`aw → ă`, `ow → ơ`, `uw → ư`, `uow → ươ`, `ua+w → ưa`, `uu+w → ưu`, `aa → â`, `ee → ê`, `oo → ô`, `dd → đ`).
- **Chống rớt chữ khi gõ nhanh (Rollover-proof)**: Sử dụng kiến trúc sự kiện nguyên tử (`Atomic SendNewCharString` không `usleep`) kết hợp mã phím ảo không trùng phím vật lý (`vk = 66`), giải quyết triệt để lỗi gõ nhanh mất chữ trên Chrome, Facebook Chat, VS Code, Electron và ứng dụng macOS gốc.
- **Tự động nhận diện thanh địa chỉ trình duyệt (Omnibox)** để sửa lỗi gõ lặp chữ (`dd → dđ`) mà không ảnh hưởng đến khung chat web.
- **Tự động khôi phục từ tiếng Anh / code** và **tự động chuyển sang Tiếng Anh theo từng ứng dụng** (game, IDE, terminal...) do người dùng tự chọn.
- Phím tắt chuyển nhanh **VI ↔ EN** (`⌥Z` hoặc `⌃Space`).

---

## Yêu cầu hệ thống

- **macOS 14.0 (Sonoma)** trở lên (tối ưu cho Apple Silicon M1/M2/M3/M4 và hỗ trợ Intel).
- Quyền **Accessibility (Trợ năng)** cho bộ gõ Tiếng Việt, tính năng thu nhỏ Dock kiểu Windows và tự động canh chỉnh theo Dock macOS (ứng dụng sẽ tự động hướng dẫn cấp quyền ngay lần mở đầu tiên).

---

## Cài đặt & Build từ mã nguồn

### Cách 1: Tải bản Release dựng sẵn
1. Vào mục **[Releases](../../releases)** trên GitHub và tải file `TrueMac-v1.0.0-macOS.zip`.
2. Giải nén và kéo **`TrueMac.app`** vào thư mục `/Applications`.
3. Mở **True Mac** và cấp quyền **Accessibility** theo hướng dẫn trên màn hình.

### Cách 2: Tự build từ mã nguồn (chỉ cần Swift Command Line Tools)
```bash
git clone https://github.com/motminhemchaphet/TrueMac.git
cd TrueMac
./scripts/build-app.sh
open dist/TrueMac.app
```

> **Mẹo cho lập trình viên:** Để giữ nguyên quyền Accessibility qua mỗi lần tự build lại (không phải cấp lại quyền mỗi lần biên dịch), bạn có thể tạo một chứng chỉ code-signing tự ký cục bộ tên `"TrueMac Local Signing"` trong keychain `~/.truemac-signing/truemac-signing.keychain-db` — script `scripts/build-app.sh` sẽ tự động phát hiện và dùng chứng chỉ này.

---

## Cấu trúc dự án

```text
TrueMac/
├── Package.swift                             # SwiftPM manifest (TrueMac + truemac-smc-helper)
├── Resources/Info.plist                      # App bundle metadata
├── scripts/build-app.sh                      # Release build, bundle & code-sign script
└── Sources/
    ├── TrueMac/
    │   ├── TrueMacApp.swift                  # Điểm khởi chạy ứng dụng & vòng đời Dock Bar
    │   ├── Models/AppSettings.swift          # Cấu hình lưu trữ persistent (@AppStorage)
    │   ├── Services/
    │   │   ├── DockBarPanelController.swift  # NSPanel nổi, kéo thả, resize & đồng bộ Dock macOS
    │   │   ├── DockMinimizeService.swift     # Click icon Dock để minimize/restore kiểu Windows
    │   │   ├── SystemMonitorService.swift    # %CPU tổng, %GPU tổng, RAM, SSD
    │   │   ├── ProcessMonitorService.swift   # Top 20 tiến trình CPU / GPU / RAM
    │   │   ├── DisplayManagerService.swift   # Độ phân giải HiDPI, Hz, RGB/YCbCr, ColorSync ICC
    │   │   ├── ThermalFanService.swift       # Cảm biến nhiệt độ AppleSMC & Fan Curve
    │   │   ├── SimpleTelexEngine.swift       # Bộ xử lý quy tắc Tiếng Việt Simple Telex thuần Swift
    │   │   └── VietnameseInputService.swift  # CGEventTap đa luồng, Atomic Unicode & Omnibox fix
    │   └── Views/                            # Giao diện SwiftUI (Dock Bar, Popover, Tabs, Onboarding)
    └── TrueMacSMCHelper/
        └── main.swift                        # Privileged SMC Fan helper (Unix socket daemon)
```

---

## Giấy phép

Phát hành theo giấy phép **MIT** — xem chi tiết trong file [LICENSE](LICENSE).
