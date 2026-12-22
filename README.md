<div align="center">

# True Mac

**Trả lại không gian màn hình trên macOS — Ẩn thanh Menu Bar thừa thãi, tận dụng khoảng trống cạnh Dock.**

[![Website](https://img.shields.io/badge/Website-truemac.pages.dev-0EA5E9?logo=cloudflarepages&logoColor=white)](https://truemac.pages.dev)
[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/motminhemchaphet/TrueMac/releases)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![Apple Silicon & Intel](https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-0A84FF)](https://github.com/motminhemchaphet/TrueMac/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-22C55E)](LICENSE)

> 🌐 **Trang giới thiệu & Tải bản cài đặt (.dmg Universal):** [https://truemac.pages.dev](https://truemac.pages.dev)

<br/>

<img src="docs/images/true-mac-overview.jpg" alt="True Mac — So sánh trước và sau khi ẩn Menu Bar và tận dụng vùng trống cạnh Dock" width="100%" />

</div>

---

## Tại sao True Mac ra đời?

Trên màn hình macOS hiện đại (đặc biệt là màn hình rộng 16:9, Ultrawide, 4K/5K):

1. **Thanh Menu Bar ở cạnh trên chiếm trọn một dải không gian chiều dọc quý giá** trải dài toàn bộ chiều ngang màn hình — nhưng 80% diện tích của nó lại trống rỗng hoặc chỉ chứa những menu tĩnh hiếm khi dùng tới, không hiển thị được gì thực sự hữu ích khi làm việc.
2. **Ngược lại, ở cạnh dưới màn hình, hai vùng bên trái và bên phải thanh Dock macOS lại quá trống trải và hoàn toàn bị bỏ phí** mỗi ngày.

### Giải pháp của True Mac: Tối ưu không gian hiển thị 100%

- **Bật chế độ tự động ẩn thanh Menu Bar (Auto-Hide Menu Bar)** trên macOS để giải phóng ngay diện tích chiều dọc cho cửa sổ làm việc (trình duyệt, code editor, thiết kế, tài liệu...).
- **True Mac chỉ hiển thị gọn gàng ngay tại vùng trống bên trái hoặc bên phải thanh Dock macOS** (không tạo thêm icon trên Menu Bar), cung cấp toàn bộ thông tin quan trọng nhất trong nháy mắt — **đồng bộ kích thước tự động 1:1 với thanh Dock** và tích hợp hàng loạt tiện ích thiết thực hàng ngày trong một ứng dụng duy nhất siêu nhẹ (< 1 MB).

> **Thiết lập khuyến nghị để có trải nghiệm tối ưu nhất:**
> Mở **System Settings → Control Center → Automatically hide and show the menu bar → Always** (*Cài đặt hệ thống → Trung tâm điều khiển → Tự động ẩn và hiện thanh menu → Luôn luôn*).
> Thanh Menu Bar sẽ tự ẩn gọn khi không dùng (rê chuột lên mép trên vẫn hiện ra ngay lập tức), còn mọi thông số sống, bộ gõ, đồng hồ và điều khiển hệ thống đều nằm ngay tầm mắt bên cạnh Dock cùng **True Mac**.

---

## Những tiện ích thiết thực tích hợp trong True Mac

### 1. Dual Liquid Glass Dock & Responsive 4-Tier Adaptive Dock
- **Chia đôi 2 thanh kính mờ Liquid Glass** nằm gọn hai bên thanh Dock macOS với **4 giao diện** (*Liquid Glass*, *Dark Obsidian*, *Frosted Light*, *Vibrant Neon*), cho phép tùy biến từng mục (Trái / Phải / Ẩn) và **⇄ đổi chỗ Trái ↔ Phải** 1 chạm.
- **Responsive 4-Tier Adaptive Dock (cho cả Dock Ngang & Dock Dọc):** Tự thu gọn tuần tự **Full → Compact → Priority +N → Mini-Capsule** vừa khít khoảng trống còn lại khi thanh Dock macOS dài ra, và **tự ẩn mượt mà (Fade Out)** khi hết chỗ hoặc khi Dock mở rộng chạm tới — không bao giờ che icon Dock.
- **Tự xoay Dọc 1 cột & Đồng bộ kích thước 1:1:** Tự chuyển sang bố cục 1 cột dọc khi đặt Dock macOS ở cạnh Trái/Phải; tự scale chiều cao khớp 1:1 theo cỡ Dock macOS; tự ẩn khi vào ứng dụng Full-Screen.
- **Khóa cố định vị trí & Icon Menu Bar:** Hỗ trợ giữ cố định thanh Dock tại tọa độ hiện tại chống kéo lệch, kèm icon trên Menu Bar để điều khiển nhanh & thoát app.

### 2. Giám sát phần cứng tổng nhân & Top 20 Tiến trình
- **%CPU tổng toàn bộ các nhân** (`host_processor_info`, chuẩn 0–100%), **%GPU tổng nhân** (`IOAccelerator` cho Apple Silicon & Intel), **%RAM thực tế** và **SSD còn trống** chuẩn APFS với số cố định (`monospacedDigit`) không rung UI.
- **Click trực tiếp vào CPU, GPU hoặc RAM** để soi ngay **Top 20 tiến trình** tiêu thụ nhiều nhất, lọc theo tên/PID và **Quit / Force Quit** tức thì.

### 3. Quản lý Màn hình Pro — Flexible HiDPI & True BlackOut
- Hiển thị trực tiếp độ phân giải (kèm huy hiệu **HiDPI / LoDPI**), tần số quét (**Hz**), hệ màu (**RGB / YCbCr, 8/10-bit**) và **Color Profile (ICC)** ngay trên thanh Dock.
- **Flexible HiDPI (giống BetterDisplay):** Thanh kéo chỉnh kích thước chữ/UI sắc nét chuẩn Retina trên màn 2K (1440p), Ultrawide và 4K.
- **True BlackOut (giống Lunar):** Tắt hẳn màn hình phụ bằng 1 click hoặc phím tắt `⌃⌥⌘B` (ngắt tín hiệu thật, 0% tải GPU), bật lại tất cả bằng `⌃⌥⌘0`.

### 4. Điều khiển Quạt tự động & Cảm biến nhiệt AppleSMC
- Đọc trực tiếp nhiệt độ **CPU / GPU** và tốc độ quạt (**RPM**) từ **AppleSMC** (Apple Silicon M1–M4 & Intel) không cần quyền root để theo dõi.
- Thiết lập đường cong quạt (**Auto Fan Curve**), preset (*Im lặng*, *Cân bằng*, *Mát tối đa*, *Thủ công*) kèm helper `truemac-smc-helper` cài/gỡ 1 chạm có cơ chế bảo vệ quá nhiệt (*thermal failsafe*).

### 5. Ngăn chứa tạm (Drop Shelf giống Dropover / Yoink)
- Đang kéo file từ Finder chỉ cần **lắc nhẹ chuột** là Ngăn chứa tạm tự bật ra đón file; gom nhiều file/thư mục từ nhiều nơi rồi kéo cả ngăn sang Zalo, Chrome, Mail, AirDrop trong 1 lần.
- **Ảnh thu nhỏ (Thumbnail) & Lightbox xem ảnh cỡ lớn** tích hợp sẵn, hỗ trợ Copy (`⌘C`), Chép tới, Di chuyển hoặc đưa vào Thùng rác.

### 6. Quản lý SSD, Gỡ App sạch sâu & Đo tốc độ ổ cứng
- **Quét & Dọn rác hệ thống**, tìm **file dung lượng lớn** và **file trùng lặp** chính xác bằng hash nội dung.
- **App Uninstaller sạch sâu (thay AppCleaner):** Quét và dọn sạch file tàn dư (`Application Support`, `Preferences`, `Containers`, `Caches`, `LaunchAgents`) khi gỡ ứng dụng.
- **SSD Speed Benchmark:** Đo tốc độ đọc/ghi tuần tự (MB/s) của ổ cứng trực tiếp trong tab SSD.

### 7. Kho 63+ lệnh Terminal & QR Remote LAN
- **63+ lệnh Terminal dựng sẵn** (Brew, DNS, Spotlight, mạng, Dev...): lưu lệnh hay dùng và nhấn chạy trực tiếp bằng Terminal macOS.
- **QR Remote (Chuột / Phím / Media qua trình duyệt):** Quét mã QR dùng điện thoại điều khiển máy Mac qua Wi-Fi, **ghi nhớ thiết bị**, mặc định **TẮT** khi không dùng.
- **Truyền file LAN 2 chiều & Đo tốc độ mạng nội bộ** từ Mac tới Router, NAS hoặc điện thoại (100% nội bộ, không qua đám mây).

### 8. Nhấn icon trên Dock thu nhỏ từng cửa sổ & Bộ gõ Simple Telex
- **Click icon ứng dụng trên Dock macOS** để Minimize hoặc Show lần lượt **từng cửa sổ** tiện lợi kiểu Windows.
- **Bộ gõ Tiếng Việt Simple Telex tích hợp:** Gõ `w` đứng riêng luôn ra `w`; bơm chuỗi Unicode nguyên tử trên luồng ưu tiên cao chống rớt chữ/lặp chữ trên Chrome, Facebook Chat, VS Code; tự nhận diện Omnibox và tự chuyển Tiếng Anh theo ứng dụng tùy chọn (`⌥Z` / `⌃Space`).
- **Tự kiểm tra cập nhật từ GitHub Releases** ngay trong mục Thông tin & Donate.

---

## Cài đặt nhanh

### Cách 1: Tải bản Release dựng sẵn (Khuyên dùng)
1. Tải file **`TrueMac-v1.0.0-macOS.dmg`** (hoặc `.zip`) tại trang **[Releases](https://github.com/motminhemchaphet/TrueMac/releases)**.
2. Mở file `.dmg` và kéo **`TrueMac.app`** vào thư mục **`Applications`**.
3. Mở **True Mac**, làm theo hướng dẫn cấp quyền **Accessibility (Trợ năng)** ngay ở lần chạy đầu tiên.
4. Bật **Auto-Hide Menu Bar** trong *System Settings → Control Center* để tận hưởng không gian màn hình rộng rãi tối đa!

### Cách 2: Tự build từ mã nguồn (Không cần Xcode.app)
Chỉ cần Swift Command Line Tools (`xcode-select --install`) trên macOS 14+:

```bash
git clone https://github.com/motminhemchaphet/TrueMac.git
cd TrueMac
./scripts/build-app.sh
open dist/TrueMac.app
```

---

## Yêu cầu hệ thống & Quyền

- **macOS 14.0 (Sonoma)** trở lên (tối ưu cho Apple Silicon M-series và hỗ trợ Intel).
- **Quyền Accessibility (Trợ năng)**: Dùng cho bộ gõ Tiếng Việt Simple Telex, thu nhỏ ứng dụng khi click icon Dock và đo vị trí thanh Dock macOS. Ứng dụng hoạt động hoàn toàn offline, không thu thập hay gửi bất kỳ dữ liệu nào ra ngoài.

---

## Cấu trúc mã nguồn

```text
TrueMac/
├── Package.swift                             # SwiftPM manifest (TrueMac + truemac-smc-helper)
├── Resources/Info.plist                      # Metadata gói ứng dụng macOS
├── scripts/build-app.sh                      # Script build release, đóng gói .app & code-sign
├── docs/images/true-mac-overview.jpg         # Hình minh họa giải pháp không gian hiển thị
└── Sources/
    ├── TrueMac/
    │   ├── TrueMacApp.swift                  # Điểm khởi chạy ứng dụng & vòng đời Dock Bar
    │   ├── Models/AppSettings.swift          # Cấu hình persistent (@AppStorage)
    │   ├── Services/
    │   │   ├── DockBarPanelController.swift  # NSPanel nổi, kéo thả, resize & đồng bộ Dock macOS 1:1
    │   │   ├── DockMinimizeService.swift     # Click icon Dock để minimize/restore kiểu Windows
    │   │   ├── SystemMonitorService.swift    # %CPU tổng, %GPU tổng, RAM, SSD
    │   │   ├── ProcessMonitorService.swift   # Top 20 tiến trình CPU / GPU / RAM
    │   │   ├── DisplayManagerService.swift   # Độ phân giải HiDPI, Hz, RGB/YCbCr, ColorSync ICC
    │   │   ├── ThermalFanService.swift       # Cảm biến nhiệt độ AppleSMC & Auto Fan Curve
    │   │   ├── SimpleTelexEngine.swift       # Bộ quy tắc Tiếng Việt Simple Telex thuần Swift
    │   │   └── VietnameseInputService.swift  # CGEventTap đa luồng, Atomic Unicode & Omnibox fix
    │   └── Views/                            # Giao diện SwiftUI (Dock Bar, Popover, Tabs, Onboarding)
    └── TrueMacSMCHelper/
        └── main.swift                        # Helper ghi tốc độ quạt xuống SMC qua Unix socket
```

---

## Thông tin, Liên hệ & Ủng hộ (Donate)

- **Tác giả:** Nguyễn Thanh Lâm
- **Facebook liên hệ & góp ý:** [https://www.facebook.com/cpi.tl](https://www.facebook.com/cpi.tl)
- **Trang chủ & Video giới thiệu:** [https://truemac.pages.dev](https://truemac.pages.dev)

Nếu **True Mac** hữu ích cho công việc hàng ngày của bạn, bạn có thể mời tác giả một ly cà phê qua **Techcombank (VietQR / Napas 247)**:

- **Ngân hàng:** Techcombank
- **Chủ tài khoản:** `NGUYEN THANH LAM`
- **Số tài khoản:** `1903 5456 2920 10`

<p align="left">
  <img src="docs/images/donate-qr.jpg" alt="VietQR Techcombank NGUYEN THANH LAM 1903 5456 2920 10" width="240" />
</p>

---

## Giấy phép

Phát hành theo giấy phép **MIT** — xem chi tiết tại [LICENSE](LICENSE).
