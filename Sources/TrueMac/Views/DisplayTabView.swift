import SwiftUI

struct DisplayTabView: View {
    @ObservedObject var displayManager: DisplayManagerService
    @State private var dpiFilter: DPIFilter = .all
    @State private var subSection: DisplaySubSection = .resolution
    @State private var encodingFilter: String = "All"
    @State private var sliderIndexDraft: Double? = nil
    @State private var isDraggingSlider: Bool = false
    @State private var showFlexibleHiDPIAlert: Bool = false
    @State private var pendingFlexActionDisplay: DisplayHardwareInfo? = nil

    enum DPIFilter: String, CaseIterable {
        case all = "Tất cả"
        case hidpi = "Chỉ HiDPI"
        case lodpi = "Chỉ LoDPI"
    }

    enum DisplaySubSection: String, CaseIterable {
        case resolution = "Độ phân giải & Hz"
        case colorFormat = "RGB / YCbCr & Bit"
        case iccProfile = "Color Profile (ICC)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if let disp = displayManager.selectedDisplay {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        // Display selector if multiple displays
                        if displayManager.displays.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(displayManager.displays) { d in
                                        Button {
                                            displayManager.selectedDisplayID = d.id
                                        } label: {
                                            HStack(spacing: 4) {
                                                Image(systemName: d.isBuiltIn ? "laptopcomputer" : "display")
                                                Text(d.name)
                                            }
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(d.id == disp.id ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                                            .foregroundStyle(d.id == disp.id ? .white : .primary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        // Hardware & Active Signal Specs Card (with 1-Click BlackOut Switch!)
                        specsCard(disp)

                        // Flexible HiDPI & Retina UI Size Slider Card (BetterDisplay / S-Display style)
                        flexibleHiDPICard(disp)

                        // True BlackOut Section (Turned-off monitors, Hotkeys & Safety Info)
                        blackOutControlCard(disp)

                        // Quick Refresh Rate Switcher for Current Resolution
                        refreshRateBar(disp)

                        // Sub-section Switcher
                        Picker("", selection: $subSection) {
                            ForEach(DisplaySubSection.allCases, id: \.self) { sec in
                                Text(sec.rawValue).tag(sec)
                            }
                        }
                        .pickerStyle(.segmented)

                        switch subSection {
                        case .resolution:
                            resolutionSection(disp)
                        case .colorFormat:
                            colorFormatSection(disp)
                        case .iccProfile:
                            iccProfileSection(disp)
                        }

                        if !displayManager.statusMessage.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundStyle(.blue)
                                Text(displayManager.statusMessage)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(14)
                }
                .alert(
                    (pendingFlexActionDisplay?.flexibleHiDPIEnabled == true)
                        ? "Tắt Flexible HiDPI trên \(pendingFlexActionDisplay?.name ?? "màn hình")?"
                        : "Bật Flexible HiDPI (Retina Scaling) cho \(pendingFlexActionDisplay?.name ?? "màn hình")?",
                    isPresented: $showFlexibleHiDPIAlert
                ) {
                    Button("Hủy", role: .cancel) {}
                    if let target = pendingFlexActionDisplay {
                        if target.flexibleHiDPIEnabled {
                            Button("Tắt & Xóa cấu hình", role: .destructive) {
                                displayManager.disableFlexibleHiDPI(for: target)
                            }
                        } else {
                            Button("Bật Flexible HiDPI (Quyền Admin)") {
                                displayManager.enableFlexibleHiDPI(for: target)
                            }
                        }
                    }
                } message: {
                    if let target = pendingFlexActionDisplay, target.flexibleHiDPIEnabled {
                        Text("Sẽ gỡ tệp cấu hình Display Override tại /Library/Displays/Contents/Resources/Overrides. Khởi động lại hoặc Sleep/Wake để khôi phục danh sách mặc định.")
                    } else {
                        Text("Sẽ ghi cấu hình Display Override (scale-resolutions) để mở khóa ~81–121 mức chữ/UI sắc nét chuẩn Retina trên màn hình 2K/Ultrawide/4K. Cần nhập mật khẩu macOS một lần.")
                    }
                }
            } else {
                ContentUnavailableView("Không tìm thấy màn hình", systemImage: "display.trianglebadge.exclamationmark")
            }
        }
    }

    // MARK: - Specs Card
    private func specsCard(_ disp: DisplayHardwareInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(disp.name)
                            .font(.headline)
                        if disp.isMain {
                            Text("Main")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.accentColor.opacity(0.2), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                        Text(disp.isCurrentHiDPI ? "HiDPI \(String(format: "%.0f×", disp.scaleFactor))" : "LoDPI 1×")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(disp.isCurrentHiDPI ? Color.blue.opacity(0.2) : Color.gray.opacity(0.2), in: Capsule())
                            .foregroundStyle(disp.isCurrentHiDPI ? .blue : .secondary)
                    }
                    Text("\(disp.manufacturer) • \(disp.diagonalInches > 0 ? String(format: "%.1f\" (%d×%d mm • %d PPI)", disp.diagonalInches, disp.physicalWidthMM, disp.physicalHeightMM, disp.nativePPI) : "Display")\(disp.manufactureYear > 0 ? " • W\(disp.manufactureWeek)/\(disp.manufactureYear)" : "")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                // 1-Click True BlackOut Toggle Switch (disconnects external signal; guarded for last screen)
                Toggle(isOn: Binding(
                    get: { true },
                    set: { newVal in
                        if !newVal {
                            displayManager.blackOutDisplay(disp)
                        }
                    }
                )) {
                    EmptyView()
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(.cyan)
                .disabled(!displayManager.canSafelyTurnOffSelectedDisplay)
                .help(displayManager.canSafelyTurnOffSelectedDisplay
                      ? "BlackOut: Tắt hẳn tín hiệu màn hình \(disp.name) (0% GPU)"
                      : "Bảo vệ an toàn: Không thể tắt màn hình duy nhất đang bật")

                Button {
                    displayManager.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Quét lại thông số màn hình")
            }

            Divider()

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                specCell("Đang hiển thị", "\(disp.currentWidth) × \(disp.currentHeight)", sub: "px \(disp.currentPixelWidth)×\(disp.currentPixelHeight)")
                specCell("Tấm nền gốc", "\(disp.nativePixelWidth) × \(disp.nativePixelHeight)", sub: "Dải \(disp.minRefreshRate)–\(disp.maxRefreshRate) Hz")
                specCell("Tần số quét", String(format: "%.2f Hz", disp.currentRefreshRate), sub: disp.supportsVRR ? "VRR hỗ trợ" : "Fixed Refresh")

                specCell("Mã hóa & Bit", "\(disp.activePixelEncoding) • \(disp.activeBitDepth)-bit", sub: "\(disp.activeRangeName) • \(disp.isHDREnabled ? "HDR" : "SDR")")
                specCell("Color Profile", disp.activeICCProfileName, sub: disp.activeColorSpaceName)
                specCell("Kết nối", disp.transportLabel, sub: disp.pixelClockMHz > 0 ? String(format: "%.1f MHz", disp.pixelClockMHz) : (disp.supportsHDR ? "HDR Ready" : "Standard"))
            }
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func specCell(_ title: String, _ value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)
            Text(sub)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    // MARK: - Flexible HiDPI & Retina UI Size Slider Card

    private func flexibleHiDPICard(_ disp: DisplayHardwareInfo) -> some View {
        let steps = displayManager.flexibleSliderSteps(for: disp)
        let maxIdx = max(0, steps.count - 1)
        let currentIdx = steps.firstIndex(where: {
            $0.width == disp.currentWidth && $0.height == disp.currentHeight
        }) ?? max(0, min(maxIdx, maxIdx / 2))

        let activeIndexDouble = isDraggingSlider
            ? min(Double(maxIdx), max(0, sliderIndexDraft ?? Double(currentIdx)))
            : Double(currentIdx)
        let previewIdx = steps.isEmpty ? 0 : min(maxIdx, max(0, Int(activeIndexDouble.rounded())))
        let previewMode = steps.isEmpty ? nil : steps[previewIdx]

        let sizeLabelText: String = {
            if let pm = previewMode {
                let zoom = displayManager.textZoomPercentage(for: pm, nativePixelWidth: disp.nativePixelWidth)
                let dpiSuffix = pm.isHiDPI ? "HiDPI" : "1×"
                return "\(pm.width)×\(pm.height) (\(dpiSuffix)) • chữ \(zoom)%"
            }
            return "\(disp.currentWidth)×\(disp.currentHeight)"
        }()

        let potentialOverrideCount = disp.nativePixelWidth >= 3400 ? 121 : 81
        let shownCount = disp.flexibleHiDPICount > 0 ? disp.flexibleHiDPICount : max(steps.count, potentialOverrideCount)

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Kích thước chữ / UI (Retina HiDPI)", systemImage: "textformat.size")
                    .font(.caption.weight(.bold))
                Spacer()
                Text(sizeLabelText)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.cyan)
            }

            if steps.count >= 2 {
                VStack(spacing: 3) {
                    Slider(
                        value: Binding(
                            get: { activeIndexDouble },
                            set: { newVal in
                                isDraggingSlider = true
                                sliderIndexDraft = newVal
                            }
                        ),
                        in: 0...Double(maxIdx),
                        step: 1.0,
                        onEditingChanged: { editing in
                            isDraggingSlider = editing
                            if !editing, let draft = sliderIndexDraft {
                                let chosenIdx = min(maxIdx, max(0, Int(draft.rounded())))
                                let targetMode = steps[chosenIdx]
                                sliderIndexDraft = nil
                                displayManager.applyMode(targetMode, to: disp.id)
                            }
                        }
                    )
                    .tint(.blue)

                    HStack {
                        Text("Chữ lớn hơn")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Khuyên dùng")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("Nhiều không gian")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Màn hình hiện tại chỉ có \(steps.count) mức tỷ lệ chuẩn — hãy bật Flexible HiDPI bên dưới để mở khóa thêm.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack(spacing: 8) {
                Image(systemName: disp.flexibleHiDPIEnabled ? "checkmark.seal.fill" : "wand.and.stars")
                    .font(.callout)
                    .foregroundStyle(disp.flexibleHiDPIEnabled ? .green : .cyan)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Flexible HiDPI (Giống BetterDisplay)")
                            .font(.caption.weight(.semibold))
                        if disp.flexibleHiDPIEnabled {
                            badge("Đang bật • +\(shownCount) kích cỡ", color: .green)
                        } else {
                            badge("+\(potentialOverrideCount) kích cỡ Retina", color: .cyan)
                        }
                    }
                    Text("Mở khóa hàng chục mức scale HiDPI sắc nét trên màn 2K (1440p), Ultrawide & 4K.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                Button(disp.flexibleHiDPIEnabled ? "Tắt..." : "Bật...") {
                    pendingFlexActionDisplay = disp
                    showFlexibleHiDPIAlert = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - True BlackOut Control Card (Signal Disconnect + Safety + Hotkeys)

    private func blackOutControlCard(_ disp: DisplayHardwareInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "moon.zzz.fill")
                    .font(.callout)
                    .foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("True BlackOut (Ngắt tín hiệu màn hình)")
                            .font(.caption.weight(.bold))
                        badge("SAFE", color: .green)
                    }
                    Text("Tắt hẳn tín hiệu màn hình phụ (0% tải GPU, không chỉ giảm sáng) và bật lại tức thì.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                Button {
                    displayManager.blackOutDisplay(disp)
                } label: {
                    Label("Tắt màn hình này", systemImage: "power")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)
                .controlSize(.small)
                .disabled(!displayManager.canSafelyTurnOffSelectedDisplay)
                .help(displayManager.canSafelyTurnOffSelectedDisplay
                      ? "Ngắt hoàn toàn tín hiệu của \(disp.name)"
                      : "An toàn: Không thể tắt khi chỉ có 1 màn hình đang hoạt động")
            }

            if !displayManager.blackedOutDisplays.isEmpty {
                Divider()
                Text("Màn hình đang tắt (Turned Off):")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)

                ForEach(displayManager.blackedOutDisplays) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "display.trianglebadge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name)
                                .font(.caption.weight(.semibold))
                            Text(item.specSummary)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("Bật lại (Turn On)") {
                            displayManager.restoreBlackedOutDisplay(item)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.mini)

                        Button {
                            displayManager.dismissBlackedOutRecord(item)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Xóa khỏi danh sách theo dõi")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                }
            }

            Divider()

            HStack(spacing: 10) {
                Toggle("Giữ màn hình tắt sau khi khởi động lại", isOn: $displayManager.keepBlackOutAfterRestart)
                    .toggleStyle(.checkbox)
                    .font(.caption2)
                Spacer()
                Button {
                    displayManager.turnAllDisplaysOn()
                } label: {
                    Label("Bật lại tất cả (⌃⌥⌘0)", systemImage: "sun.max.fill")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 12) {
                Label("⌃⌥⌘B: Tắt màn hình dưới con trỏ", systemImage: "keyboard")
                Spacer()
                Label("⌃⌥⌘0: Bật lại tất cả", systemImage: "arrow.uturn.backward")
            }
            .font(.system(size: 9.5, design: .monospaced))
            .foregroundStyle(.secondary)
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Refresh Rate Bar
    private func refreshRateBar(_ disp: DisplayHardwareInfo) -> some View {
        let sameResRates = Array(Set(
            disp.modes
                .filter { $0.width == disp.currentWidth && $0.height == disp.currentHeight && $0.isHiDPI == disp.isCurrentHiDPI }
                .map { Int($0.refreshRate.rounded()) }
        )).sorted(by: >)

        return Group {
            if !sameResRates.isEmpty {
                HStack(spacing: 8) {
                    Text("Tần số quét:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(sameResRates, id: \.self) { hz in
                                let isCurrent = abs(disp.currentRefreshRate - Double(hz)) < 0.8
                                Button {
                                    displayManager.switchRefreshRate(Double(hz), for: disp)
                                } label: {
                                    Text("\(hz) Hz")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(isCurrent ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                                        .foregroundStyle(isCurrent ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Resolution List (Grouped by Resolution + HiDPI/LoDPI)
    private func resolutionSection(_ disp: DisplayHardwareInfo) -> some View {
        // Group modes by (width, height, isHiDPI) so each resolution row is clean & shows its available Hz
        struct ResGroup: Identifiable {
            let id: String
            let width: Int
            let height: Int
            let pixelWidth: Int
            let pixelHeight: Int
            let isHiDPI: Bool
            let isNative: Bool
            let modes: [DisplayResolutionMode]
            var isCurrent: Bool { modes.contains(where: \.isCurrent) }
            var bestMode: DisplayResolutionMode {
                modes.first(where: \.isCurrent) ?? modes.max(by: { $0.refreshRate < $1.refreshRate })!
            }
        }

        let filtered = disp.modes.filter { m in
            switch dpiFilter {
            case .all: return true
            case .hidpi: return m.isHiDPI
            case .lodpi: return !m.isHiDPI
            }
        }

        var grouped: [ResGroup] = []
        var order: [String] = []
        var bucket: [String: [DisplayResolutionMode]] = [:]
        for m in filtered {
            let key = "\(m.width)x\(m.height)_\(m.isHiDPI ? "H" : "L")"
            if bucket[key] == nil { order.append(key) }
            bucket[key, default: []].append(m)
        }
        for key in order {
            if let list = bucket[key], let first = list.first {
                grouped.append(ResGroup(
                    id: key,
                    width: first.width,
                    height: first.height,
                    pixelWidth: first.pixelWidth,
                    pixelHeight: first.pixelHeight,
                    isHiDPI: first.isHiDPI,
                    isNative: first.isNative,
                    modes: list.sorted(by: { $0.refreshRate > $1.refreshRate })
                ))
            }
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("DPI", selection: $dpiFilter) {
                    ForEach(DPIFilter.allCases, id: \.self) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 240)
                Spacer()
                Text("\(grouped.count) chế độ")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 4) {
                ForEach(grouped) { group in
                    HStack(spacing: 8) {
                        Button {
                            // Preserve current refresh rate if supported, else pick highest
                            let preferred = group.modes.first(where: { abs($0.refreshRate - disp.currentRefreshRate) < 1.0 }) ?? group.bestMode
                            displayManager.applyMode(preferred, to: disp.id)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: group.isCurrent ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(group.isCurrent ? Color.accentColor : Color.secondary.opacity(0.5))

                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 5) {
                                        Text("\(group.width) × \(group.height)")
                                            .font(.system(size: 12.5, weight: group.isCurrent ? .bold : .medium, design: .monospaced))
                                        Text(group.isHiDPI ? "HiDPI" : "LoDPI")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(group.isHiDPI ? Color.blue.opacity(0.2) : Color.gray.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                                            .foregroundStyle(group.isHiDPI ? .blue : .secondary)
                                        if group.isNative {
                                            Text("Native")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.green.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                                                .foregroundStyle(.green)
                                        }
                                    }
                                    Text("Render: \(group.pixelWidth) × \(group.pixelHeight) px")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        // Individual refresh rate pills on the right
                        HStack(spacing: 3) {
                            ForEach(group.modes.prefix(4)) { m in
                                Button {
                                    displayManager.applyMode(m, to: disp.id)
                                } label: {
                                    Text("\(Int(m.refreshRate.rounded()))Hz")
                                        .font(.system(size: 10, weight: m.isCurrent ? .bold : .regular, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(m.isCurrent ? Color.accentColor : Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                                        .foregroundStyle(m.isCurrent ? .white : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(group.isCurrent ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    // MARK: - BetterDisplay-Style Color Format (RGB / YCbCr / Bit Depth / Dynamic Range)
    private func colorFormatSection(_ disp: DisplayHardwareInfo) -> some View {
        let encodings = ["All", "RGB", "YCbCr 4:4:4", "YCbCr 4:2:2", "YCbCr 4:2:0"]
        let filtered = disp.colorFormats.filter { fmt in
            encodingFilter == "All" || fmt.encodingName == encodingFilter
        }

        return VStack(alignment: .leading, spacing: 8) {
            Text("Chế độ mã hóa tín hiệu phần cứng (ColorElements từ màn hình):")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(encodings, id: \.self) { enc in
                        Button {
                            encodingFilter = enc
                        } label: {
                            Text(enc)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(encodingFilter == enc ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                                .foregroundStyle(encodingFilter == enc ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if filtered.isEmpty {
                Text("Màn hình này không công bố bảng ColorElements riêng cho định dạng đã chọn (hoặc là màn hình tích hợp).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else {
                VStack(spacing: 4) {
                    ForEach(filtered) { fmt in
                        let isActive = disp.activeColorFormatID == fmt.id
                        HStack(spacing: 8) {
                            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isActive ? Color.accentColor : Color.secondary.opacity(0.5))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(fmt.encodingName)
                                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    badge("\(fmt.bitDepth)-bit", color: fmt.bitDepth >= 10 ? .purple : .gray)
                                    badge(fmt.rangeName, color: fmt.dynamicRange == 1 ? .green : .orange)
                                    badge(fmt.eotfName, color: fmt.eotf == 0 ? .blue : .pink)
                                    if fmt.supportsDSC {
                                        badge("DSC", color: .teal)
                                    }
                                }
                                Text("Colorimetry: \(fmt.colorimetryName) • Element #\(fmt.elementID)")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()

                            Button("Áp dụng") {
                                displayManager.applyColorFormat(fmt, to: disp)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)

                            Button {
                                displayManager.applyColorFormatWithAdmin(fmt, to: disp)
                            } label: {
                                Image(systemName: "lock.shield")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Ghi cấu hình LinkDescription vào /Library/Preferences (quyền Admin) giống BetterDisplay")
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(isActive ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    // MARK: - ICC Color Profile Switcher
    private func iccProfileSection(_ disp: DisplayHardwareInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Chuyển đổi Color Profile (ICC) tức thì qua ColorSync:")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(spacing: 4) {
                ForEach(disp.iccProfiles) { profile in
                    let isActive = profile.id == disp.activeICCProfileURL
                    Button {
                        displayManager.applyICCProfile(profile, to: disp)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isActive ? Color.accentColor : Color.secondary.opacity(0.5))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(profile.name)
                                        .font(.system(size: 12, weight: isActive ? .bold : .medium))
                                    if profile.isFactory {
                                        badge("Factory", color: .green)
                                    }
                                }
                                Text(profile.url.lastPathComponent)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(isActive ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(color)
    }
}
