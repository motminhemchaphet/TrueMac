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

### 1. Liquid Glass Dock Bar — Tận dụng thông minh vùng trống cạnh Dock
- **Thiết kế kính mờ Liquid Glass chuẩn macOS** với 4 giao diện (*Liquid Glass*, *Dark Obsidian*, *Frosted Light*, *Vibrant Neon*), hòa làm một khối liền mạch cạnh Dock gốc.
- **Tự động scale tỷ lệ 1:1 theo thanh Dock macOS**: Khi bạn phóng to hoặc thu nhỏ thanh Dock của macOS, True Mac tự động thay đổi chiều cao, bo góc và phóng to/thu nhỏ toàn bộ vòng tròn, icon, chữ số và đồng hồ tương ứng.
- **Tương tác cực kỳ tự nhiên**:
  - **Kéo thả** bất kỳ chỗ nào trên thanh để di chuyển tự do giữa các màn hình.
  - **Kéo mép phải** để tự chỉnh tỷ lệ (`55% – 240%`, sắc nét Retina).
  - **Double-click** để canh thẳng hàng và khớp kích thước tức thì với thanh Dock macOS (giữ đúng bên Trái/Phải bạn đang đặt).
  - **Click chuột phải** để bật/tắt chi tiết từng thông số (CPU, GPU, RAM, SSD, Nhiệt độ, Quạt, Độ phân giải, Hz, RGB/YCbCr, Color Profile, nút VI/EN, Đồng hồ, Ngày, Giây).
- **Chống rung giật UI**: Cố định độ rộng từng ô số (`monospacedDigit`) để thanh không bao giờ nhảy qua lại khi `%` thay đổi từ 1 sang 2–3 chữ số.

### 2. Giám sát phần cứng tổng tất cả các nhân & Top 20 Tiến trình
- **%CPU tổng toàn bộ các nhân** (`host_processor_info`, chuẩn 0–100%, không bị hiểu nhầm theo 1 nhân).
- **%GPU tổng toàn bộ các nhân** (`IOAccelerator` / `PerformanceStatistics`).
- **%RAM thực tế** (`host_statistics64`) & **Dung lượng ổ cứng SSD trống** chuẩn APFS/Finder.
- **Click trực tiếp vào CPU, GPU hoặc RAM** trên thanh True Mac để mở bảng **Top 20 tiến trình** tiêu thụ nhiều nhất (kể cả tiến trình đang dùng GPU trên Apple Silicon), hỗ trợ tìm kiếm nhanh và **Quit / Force Quit** ngay lập tức.

### 3. Quản lý Màn hình chuyên sâu (giống BetterDisplay)
- Hiển thị trực tiếp các thông số màn hình đang chạy: **Độ phân giải (kèm huy hiệu HiDPI / LoDPI)**, **Tần số quét (Hz)**, **Chuẩn màu & độ sâu bit (RGB / YCbCr, 8-bit / 10-bit)**, chuẩn tín hiệu kết nối và **Color Profile (ICC)**.
- Cho phép chuyển nhanh độ phân giải (lọc riêng HiDPI/LoDPI), tần số quét, định dạng màu phần cứng và ICC Color Profile (`ColorSync`).

### 4. Điều khiển Quạt tự động theo nhiệt độ CPU & GPU
- Đọc trực tiếp nhiệt độ **CPU / GPU** và tốc độ quạt (**RPM**) từ **AppleSMC** (hỗ trợ cả Apple Silicon M1–M4 và Intel) mà không cần quyền root để theo dõi.
- Thiết lập đường cong quạt (**Auto Fan Curve**): chọn mốc nhiệt độ bắt đầu tăng tốc, nhiệt độ quạt tối đa, mức `%` min/max, cảm biến theo dõi (CPU / GPU / Max) cùng các preset (*Im lặng*, *Cân bằng*, *Mát tối đa*, *Thủ công*).
- Tích hợp sẵn helper **`truemac-smc-helper`** cài đặt/gỡ bỏ 1 chạm khi bạn muốn chủ động điều khiển tốc độ quạt thực tế.

### 5. Nhấn icon trên Dock để thu nhỏ / mở lại kiểu Windows
- Click vào icon ứng dụng đang mở trên thanh Dock macOS để **thu nhỏ (Minimize / Hide)**, click thêm một lần nữa để **mở lại** ngay lập tức — đúng thói quen tiện lợi trên Windows.

### 6. Bộ gõ Tiếng Việt Simple Telex tích hợp sẵn
- **Chuẩn Simple Telex**: Gõ `w` / `W` đứng một mình **luôn ra `w` / `W`** (không biến thành `ư`), chỉ tác động vào nguyên âm đứng trước (`aw → ă`, `ow → ơ`, `uw → ư`, `uow → ươ`, `ua+w → ưa`, `uu+w → ưu`, `aa → â`, `ee → ê`, `oo → ô`, `dd → đ`).
- **Mượt khi gõ nhanh (Rollover-proof)**: Xử lý trên luồng `CGEventTap` ưu tiên cao riêng biệt, bơm chuỗi Unicode nguyên tử (`Atomic SendNewCharString`, không `usleep`) kết hợp mã phím ảo không xung đột phím vật lý (`vk = 66`), loại bỏ triệt để lỗi rớt chữ khi gõ nhanh trên Chrome, Facebook Chat, VS Code, Electron và app macOS gốc.
- **Tự nhận diện thanh địa chỉ trình duyệt (Omnibox)** để sửa lỗi lặp chữ (`dd → dđ`) mà không ảnh hưởng khung chat web.
- **Tự động khôi phục từ tiếng Anh/code** và **tự chuyển sang Tiếng Anh theo ứng dụng tự chọn** (ví dụ: game, terminal, IDE...).
- Phím tắt đổi nhanh **VI ↔ EN**: `⌥Z` hoặc `⌃Space` (hoặc click trực tiếp vào huy hiệu `VI/EN` trên Dock Bar).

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
