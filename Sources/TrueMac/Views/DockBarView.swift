import SwiftUI
import AppKit

// MARK: - Native NSVisualEffectView Bridge for True macOS Liquid Glass

struct NativeGlassBackground: NSViewRepresentable {
    let theme: DockBarTheme

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        applyTheme(to: v)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        applyTheme(to: nsView)
    }

    private func applyTheme(to v: NSVisualEffectView) {
        switch theme {
        case .liquidGlass:
            v.material = .hudWindow
            v.appearance = nil
        case .darkObsidian:
            v.material = .hudWindow
            v.appearance = NSAppearance(named: .darkAqua)
        case .frostedLight:
            v.material = .popover
            v.appearance = NSAppearance(named: .aqua)
        case .vibrantNeon:
            v.material = .hudWindow
            v.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - DockFix-Style Liquid Glass Dock Extension Bar (Scalable, Draggable, Zero Jitter)

// MARK: - Responsive 4-Tier Adaptive Space Fitting (Always 1:1 macOS Dock Height)

enum DockSpaceTier: Hashable, Sendable {
    /// Tier 1: Enough space along Dock axis for full multi-line labels & badges.
    case full
    /// Tier 2: Medium gap — keeps ALL modules visible at 1:1 Dock thickness with condensed labels.
    case compact
    /// Tier 3: Short gap — shows top `visibleCount` priority modules in compact form + `+N` overflow button.
    case priorityOverflow(visibleCount: Int)
    /// Tier 4: Ultra-short gap — compact 1-capsule summary badge that pops open all slot modules on click.
    case miniCapsule

    var isCompactStyled: Bool {
        switch self {
        case .full: return false
        case .compact, .priorityOverflow, .miniCapsule: return true
        }
    }

    var displayBadge: String {
        switch self {
        case .full: return "Full"
        case .compact: return "Compact"
        case .priorityOverflow(let k): return "Priority(\(k))+N"
        case .miniCapsule: return "Mini-Capsule"
        }
    }
}

@MainActor
final class DockBarLayoutState: ObservableObject {
    @Published var leftMaxScale: Double = 2.40
    @Published var rightMaxScale: Double = 2.40
    @Published var isVertical: Bool = false
    @Published var leftTier: DockSpaceTier = .full
    @Published var rightTier: DockSpaceTier = .full

    func maxScale(for slot: DockSlot) -> Double {
        slot == .left ? leftMaxScale : rightMaxScale
    }

    func setMaxScale(_ val: Double, for slot: DockSlot) {
        if slot == .left {
            if abs(leftMaxScale - val) > 0.005 { leftMaxScale = val }
        } else {
            if abs(rightMaxScale - val) > 0.005 { rightMaxScale = val }
        }
    }

    func tier(for slot: DockSlot) -> DockSpaceTier {
        slot == .left ? leftTier : rightTier
    }

    func setTier(_ val: DockSpaceTier, for slot: DockSlot) {
        if slot == .left {
            if leftTier != val { leftTier = val }
        } else {
            if rightTier != val { rightTier = val }
        }
    }
}

struct DockBarView: View {
    let slot: DockSlot
    @ObservedObject var layoutState: DockBarLayoutState
    @ObservedObject var settings: AppSettings
    @ObservedObject var systemMonitor: SystemMonitorService
    @ObservedObject var thermalFan: ThermalFanService
    @ObservedObject var displayManager: DisplayManagerService
    @ObservedObject var vietnameseInput: VietnameseInputService
    @ObservedObject var dropShelf: DropShelfService
    @ObservedObject var remoteService: LANRemoteService

    var onSelectTab: (TrueMacTab) -> Void
    var onOpenProcesses: (ResourceProcessKind) -> Void
    var onToggleDropShelf: () -> Void
    var onOpenOverflow: (([DockModuleID]) -> Void)? = nil
    var forcedTier: DockSpaceTier? = nil
    var forcedIsVertical: Bool? = nil
    var isPopupPreview: Bool = false
    @State private var isHoveringResizeEdge: Bool = false

    private var s: CGFloat {
        let fitted = min(settings.dockBarScale, layoutState.maxScale(for: slot))
        return CGFloat(min(2.40, max(0.35, fitted)))
    }

    private var effectiveHeight: CGFloat {
        CGFloat(settings.dockBarHeight) * s
    }

    private var isLightTheme: Bool {
        settings.dockBarTheme == .frostedLight
    }

    private var primaryText: Color {
        isLightTheme ? Color.black.opacity(0.88) : Color.white.opacity(0.95)
    }

    private var secondaryText: Color {
        isLightTheme ? Color.black.opacity(0.55) : Color.white.opacity(0.62)
    }

    private var cornerRadius: CGFloat {
        min(32, max(10, effectiveHeight * 0.31))
    }

    private var activeModules: [DockModuleID] {
        settings.visibleModules(for: slot).filter { mod in
            if mod == .display {
                guard displayManager.primaryDisplay != nil else { return false }
                return settings.showDisplayRes || settings.showDisplayRefresh || settings.showDisplayColorBit || settings.showDisplayProfile
            }
            if mod == .thermal {
                return settings.showTempInMenuBar || settings.showFanInMenuBar
            }
            return true
        }
    }

    private func isHardwareRingGroup(_ mod: DockModuleID) -> Bool {
        mod == .cpu || mod == .gpu || mod == .ram || mod == .ssd
    }

    private var isVertical: Bool {
        if let forced = forcedIsVertical { return forced }
        return layoutState.isVertical
    }

    private var activeTier: DockSpaceTier {
        if let forced = forcedTier { return forced }
        return layoutState.tier(for: slot)
    }

    private var isCompactMode: Bool {
        activeTier.isCompactStyled
    }

    private var showHandles: Bool {
        !isPopupPreview && activeTier != .miniCapsule
    }

    var body: some View {
        let modules = activeModules
        let compact = isCompactMode
        Group {
            if isVertical {
                let tightVerticalChrome = (activeTier == .miniCapsule) || {
                    if case .priorityOverflow = activeTier { return true }
                    return false
                }()
                VStack(spacing: (compact ? 1.5 : 4.0) * s) {
                    if showHandles && !tightVerticalChrome {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: (compact ? 7.0 : 8.5) * s, weight: .bold))
                            .foregroundStyle(secondaryText.opacity(0.55))
                            .frame(height: (compact ? 6.0 : 8.0) * s)
                            .help("Kéo giữ để di chuyển • Double-Click để tự canh chỉnh")
                    }

                    dockModulesContent(modules: modules)

                    if showHandles && !tightVerticalChrome {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(isHoveringResizeEdge ? Color.accentColor : secondaryText.opacity(0.35))
                            .frame(width: effectiveHeight * 0.44, height: 2.5)
                            .padding(.top, (compact ? 1.0 : 2.0) * s)
                            .onHover { hovering in
                                isHoveringResizeEdge = hovering
                            }
                            .help("Kéo mép dưới để phóng to / thu nhỏ thanh Dock Bar")
                    }
                }
                .padding(.top, (activeTier == .miniCapsule ? 3.5 : (tightVerticalChrome ? 4.5 : (compact ? 5.5 : 8.0))) * s)
                .padding(.bottom, (activeTier == .miniCapsule ? 3.5 : (tightVerticalChrome ? 4.5 : (compact ? 4.5 : 6.0))) * s)
                .frame(width: effectiveHeight)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: (compact ? 2.0 : 5.0) * s) {
                    if showHandles {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: (compact ? 7.5 : 8.5) * s, weight: .bold))
                            .foregroundStyle(secondaryText.opacity(0.55))
                            .frame(width: (compact ? 7.0 : 10.0) * s)
                            .help("Kéo giữ để di chuyển • Double-Click để tự canh chỉnh")
                    }

                    dockModulesContent(modules: modules)

                    if showHandles {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(isHoveringResizeEdge ? Color.accentColor : secondaryText.opacity(0.35))
                            .frame(width: 2.5, height: effectiveHeight * 0.42)
                            .padding(.leading, (compact ? 1.0 : 2.0) * s)
                            .onHover { hovering in
                                isHoveringResizeEdge = hovering
                            }
                            .help("Kéo mép phải để phóng to / thu nhỏ thanh Dock Bar")
                    }
                }
                .padding(.leading, (activeTier == .miniCapsule ? 5.0 : (compact ? 6.5 : 10.0)) * s)
                .padding(.trailing, (activeTier == .miniCapsule ? 5.0 : (compact ? 5.5 : 7.0)) * s)
                .frame(height: effectiveHeight)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .background(glassSurface)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(glassBorderOverlay)
        .shadow(color: .black.opacity(isLightTheme ? 0.14 : 0.30), radius: 8, x: 0, y: 3)
        .padding(8)
        .fixedSize()
    }

    @ViewBuilder
    private func dockModulesContent(modules: [DockModuleID]) -> some View {
        if modules.isEmpty {
            HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, isCompact: isCompactMode, action: { onSelectTab(.settings) }) {
                if isVertical {
                    VStack(spacing: 2 * s) {
                        Image(systemName: "macstudio.fill")
                            .font(.system(size: 13 * s, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("True")
                            .font(.system(size: 8.5 * s, weight: .bold, design: .rounded))
                            .foregroundStyle(primaryText)
                    }
                } else {
                    HStack(spacing: 5 * s) {
                        Image(systemName: "macstudio.fill")
                            .font(.system(size: 12 * s, weight: .semibold))
                            .foregroundStyle(primaryText)
                        Text("True Mac")
                            .font(.system(size: 11.5 * s, weight: .bold, design: .rounded))
                            .foregroundStyle(primaryText)
                    }
                }
            }
        } else {
            switch activeTier {
            case .full, .compact:
                ForEach(Array(modules.enumerated()), id: \.element) { idx, mod in
                    if idx > 0 && !(isHardwareRingGroup(modules[idx - 1]) && isHardwareRingGroup(mod)) {
                        glassDivider
                    }
                    moduleView(for: mod)
                }

            case .priorityOverflow(let rawCount):
                let keepCount = max(1, min(rawCount, max(1, modules.count - 1)))
                let shown = Array(modules.prefix(keepCount))
                let hidden = Array(modules.dropFirst(keepCount))
                ForEach(Array(shown.enumerated()), id: \.element) { idx, mod in
                    if idx > 0 && !(isHardwareRingGroup(shown[idx - 1]) && isHardwareRingGroup(mod)) {
                        glassDivider
                    }
                    moduleView(for: mod)
                }
                if !hidden.isEmpty {
                    glassDivider
                    overflowTriggerPill(hiddenCount: hidden.count, modulesToShow: modules)
                }

            case .miniCapsule:
                miniCapsuleTriggerPill(allModules: modules)
            }
        }
    }

    private func overflowTriggerPill(hiddenCount: Int, modulesToShow: [DockModuleID]) -> some View {
        HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, isCompact: true, action: {
            if let onOpenOverflow {
                onOpenOverflow(modulesToShow)
            } else {
                onSelectTab(.overview)
            }
        }) {
            if isVertical {
                HStack(spacing: 2 * s) {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.system(size: 11 * s, weight: .bold))
                        .foregroundStyle(Color.cyan)
                    Text("+\(hiddenCount)")
                        .font(.system(size: 8.5 * s, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(primaryText)
                }
                .frame(width: 34 * s, height: 18 * s)
            } else {
                VStack(spacing: 1 * s) {
                    Image(systemName: "ellipsis.circle.fill")
                        .font(.system(size: 12.5 * s, weight: .bold))
                        .foregroundStyle(Color.cyan)
                    Text("+\(hiddenCount)")
                        .font(.system(size: 8.5 * s, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(primaryText)
                }
                .frame(width: 24 * s)
            }
        }
        .help("Còn \(hiddenCount) mục đang thu gọn do thanh Dock macOS chiếm nhiều chỗ — Bấm để mở đầy đủ")
    }

    private func miniCapsuleTriggerPill(allModules: [DockModuleID]) -> some View {
        HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, isCompact: true, action: {
            if let onOpenOverflow {
                onOpenOverflow(allModules)
            } else {
                onSelectTab(.overview)
            }
        }) {
            VStack(spacing: 1.5 * s) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                        .fill(LinearGradient(colors: [.cyan.opacity(0.85), .blue.opacity(0.90)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 26 * s, height: 19 * s)
                    Image(systemName: slot == .left ? "gauge.with.dots.needle.33percent" : "slider.horizontal.2.square")
                        .font(.system(size: 10.5 * s, weight: .bold))
                        .foregroundStyle(.white)
                }
                Text("••• \(allModules.count)")
                    .font(.system(size: 8 * s, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(primaryText)
            }
            .frame(width: 32 * s)
        }
        .help("Bấm để mở thanh thông số & công cụ \(slot.displayName) (\(allModules.count) mục)")
    }

    @ViewBuilder
    private func moduleView(for mod: DockModuleID) -> some View {
        switch mod {
        case .cpu:
            RingMetricPill(
                label: "CPU",
                valueText: String(format: "%.0f%%", systemMonitor.stats.cpuTotalPercent),
                progress: systemMonitor.stats.cpuTotalPercent / 100.0,
                accent: loadColor(systemMonitor.stats.cpuTotalPercent, base: .cyan, mid: .blue),
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode
            ) {
                onOpenProcesses(.cpu)
            }
            .help("Click để xem tiến trình ngốn CPU cao nhất")

        case .gpu:
            RingMetricPill(
                label: "GPU",
                valueText: String(format: "%.0f%%", systemMonitor.stats.gpuTotalPercent),
                progress: systemMonitor.stats.gpuTotalPercent / 100.0,
                accent: loadColor(systemMonitor.stats.gpuTotalPercent, base: .purple, mid: .pink),
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode
            ) {
                onOpenProcesses(.gpu)
            }
            .help("Click để xem tiến trình dùng GPU cao nhất")

        case .ram:
            RingMetricPill(
                label: "RAM",
                valueText: String(format: "%.0f%%", systemMonitor.stats.ramUsedPercent),
                progress: systemMonitor.stats.ramUsedPercent / 100.0,
                accent: loadColor(systemMonitor.stats.ramUsedPercent, base: .mint, mid: .green),
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode
            ) {
                onOpenProcesses(.ram)
            }
            .help("Click để xem tiến trình chiếm RAM nhiều nhất")

        case .ssd:
            IconMetricPill(
                icon: "internaldrive.fill",
                label: "SSD",
                valueText: formatDiskFree(systemMonitor.stats.diskFreeGB),
                accent: .orange,
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode
            ) {
                onSelectTab(.storage)
            }
            .help("Click để dọn rác SSD, tìm file lớn/trùng lặp & đo tốc độ ổ cứng")

        case .thermal:
            ThermalDockPill(
                tempC: max(thermalFan.state.cpuTempC, thermalFan.state.gpuTempC),
                fanRPM: thermalFan.state.fans.first?.currentRPM,
                showTemp: settings.showTempInMenuBar,
                showFan: settings.showFanInMenuBar,
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode
            ) {
                onSelectTab(.fan)
            }

        case .display:
            if let disp = displayManager.primaryDisplay {
                DisplayDockPill(
                    display: disp,
                    showRes: settings.showDisplayRes,
                    showRefresh: settings.showDisplayRefresh,
                    showColorBit: settings.showDisplayColorBit,
                    showProfile: settings.showDisplayProfile,
                    primaryText: primaryText,
                    secondaryText: secondaryText,
                    isLight: isLightTheme,
                    scale: s,
                    isVertical: isVertical,
                    isCompact: isCompactMode
                ) {
                    onSelectTab(.display)
                }
            }

        case .input:
            InputModeDockPill(
                vietnameseInput: vietnameseInput,
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode,
                onToggle: { vietnameseInput.toggleVietnameseMode() }
            )

        case .shelf:
            DropShelfDockPill(
                shelf: dropShelf,
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode,
                action: onToggleDropShelf
            )

        case .terminal:
            HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, isCompact: isCompactMode, action: { onSelectTab(.terminal) }) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                        .fill(isLightTheme ? Color.black.opacity(0.10) : Color(red: 0.08, green: 0.14, blue: 0.12).opacity(0.85))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                                .strokeBorder(Color.green.opacity(0.55), lineWidth: 0.9)
                        )
                        .frame(width: 24 * s, height: 22 * s)
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 10.5 * s, weight: .bold))
                        .foregroundStyle(.green)
                }
            }
            .help("Danh sách lệnh Terminal đã lưu — Click để mở hoặc chạy nhanh bằng chuột phải")

        case .remote:
            HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, isCompact: isCompactMode, action: { onSelectTab(.remote) }) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                        .fill(isLightTheme ? Color.black.opacity(0.10) : Color(red: 0.08, green: 0.13, blue: 0.22).opacity(0.85))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                                .strokeBorder((remoteService.connectedClients.isEmpty ? Color.cyan : Color.green).opacity(0.65), lineWidth: 0.9)
                        )
                        .frame(width: 24 * s, height: 22 * s)
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.system(size: 10.5 * s, weight: .bold))
                        .foregroundStyle(remoteService.connectedClients.isEmpty ? .cyan : .green)
                        .frame(width: 24 * s, height: 22 * s)
                    if !remoteService.connectedClients.isEmpty {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 5 * s, height: 5 * s)
                            .offset(x: -1.5 * s, y: 1.5 * s)
                    }
                }
            }
            .help("QR Remote (Chuột/Phím/Media), Gửi File LAN & Đo tốc độ mạng LAN")

        case .clock:
            DockDigitalClockWidget(
                showDate: settings.showClockDate,
                showSeconds: settings.showClockSeconds,
                primaryText: primaryText,
                secondaryText: secondaryText,
                isLight: isLightTheme,
                scale: s,
                isVertical: isVertical,
                isCompact: isCompactMode
            ) {
                onSelectTab(.overview)
            }
        }
    }

    // MARK: - Glass Layers
    private var glassSurface: some View {
        ZStack {
            NativeGlassBackground(theme: settings.dockBarTheme)
            switch settings.dockBarTheme {
            case .liquidGlass:
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.18),
                        Color.white.opacity(0.04),
                        Color.black.opacity(0.10)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            case .darkObsidian:
                LinearGradient(
                    colors: [
                        Color(red: 0.10, green: 0.11, blue: 0.16).opacity(0.76),
                        Color(red: 0.05, green: 0.06, blue: 0.09).opacity(0.84)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            case .frostedLight:
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.68),
                        Color.white.opacity(0.46)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            case .vibrantNeon:
                LinearGradient(
                    colors: [
                        Color(red: 0.10, green: 0.12, blue: 0.24).opacity(0.72),
                        Color(red: 0.14, green: 0.08, blue: 0.22).opacity(0.78)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    private var glassBorderOverlay: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            switch settings.dockBarTheme {
            case .vibrantNeon:
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.cyan.opacity(0.75), .purple.opacity(0.7), .pink.opacity(0.65), .blue.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.15
                )
            case .frostedLight:
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.95), .black.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
            default:
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.42), .white.opacity(0.10), .white.opacity(0.20)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )
            }
        }
    }

    @ViewBuilder
    private var glassDivider: some View {
        if isVertical {
            RoundedRectangle(cornerRadius: 1)
                .fill(isLightTheme ? Color.black.opacity(0.14) : Color.white.opacity(0.18))
                .frame(width: effectiveHeight * 0.50, height: 1)
                .padding(.vertical, (isCompactMode ? 0.0 : 1.0) * s)
        } else {
            RoundedRectangle(cornerRadius: 1)
                .fill(isLightTheme ? Color.black.opacity(0.14) : Color.white.opacity(0.18))
                .frame(width: 1, height: effectiveHeight * 0.50)
                .padding(.horizontal, (isCompactMode ? 0.5 : 1.0) * s)
        }
    }

    private func loadColor(_ pct: Double, base: Color, mid: Color) -> Color {
        if pct >= 85 { return .red }
        if pct >= 68 { return .orange }
        return pct >= 40 ? mid : base
    }

    private func formatDiskFree(_ gb: Double) -> String {
        if gb >= 1000 {
            return String(format: "%.1fT", gb / 1000.0)
        }
        return String(format: "%.0fG", gb)
    }
}

// MARK: - Sub-Widgets (Strictly Fixed-Width × Vector Scale)

private struct HoverGlassPill<Content: View>: View {
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content()
                .padding(.horizontal, (isVertical ? (isCompact ? 2.0 : 3.0) : (isCompact ? 3.2 : 6.0)) * scale)
                .padding(.vertical, (isVertical ? (isCompact ? 1.5 : 3.0) : (isCompact ? 3.0 : 4.0)) * scale)
                .background(
                    RoundedRectangle(cornerRadius: 10 * scale, style: .continuous)
                        .fill(isHovered ? (isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14)) : Color.clear)
                )
                .scaleEffect(isHovered ? 1.03 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct RingMetricPill: View {
    let label: String
    let valueText: String
    let progress: Double
    let accent: Color
    let primaryText: Color
    let secondaryText: Color
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, isCompact: isCompact, action: action) {
            if isVertical && isCompact {
                // Ultra-compact vertical ring: fits value right inside a crisp 26pt ring to save ~35% height
                ZStack {
                    Circle()
                        .stroke(accent.opacity(0.22), lineWidth: 2.2 * scale)
                    Circle()
                        .trim(from: 0, to: CGFloat(min(1.0, max(0.03, progress))))
                        .stroke(accent, style: StrokeStyle(lineWidth: 2.2 * scale, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeInOut(duration: 0.35), value: progress)
                    VStack(spacing: -1.5 * scale) {
                        Text(label)
                            .font(.system(size: 5.2 * scale, weight: .heavy))
                            .foregroundStyle(secondaryText)
                        Text(valueText)
                            .font(.system(size: 7.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                    }
                }
                .frame(width: 26 * scale, height: 26 * scale)
            } else if isVertical || isCompact {
                VStack(spacing: (isCompact ? 1.0 : 1.5) * scale) {
                    ZStack {
                        Circle()
                            .stroke(accent.opacity(0.22), lineWidth: 2.2 * scale)
                        Circle()
                            .trim(from: 0, to: CGFloat(min(1.0, max(0.03, progress))))
                            .stroke(accent, style: StrokeStyle(lineWidth: 2.2 * scale, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.35), value: progress)
                        Text(label)
                            .font(.system(size: (isCompact ? 5.8 : 6.2) * scale, weight: .heavy))
                            .foregroundStyle(secondaryText)
                    }
                    .frame(width: (isCompact ? 20 : 22) * scale, height: (isCompact ? 20 : 22) * scale)

                    Text(valueText)
                        .font(.system(size: (isCompact ? 9.0 : 9.5) * scale, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .frame(width: (isCompact ? 31 : 36) * scale)
                }
            } else {
                HStack(spacing: 5 * scale) {
                    ZStack {
                        Circle()
                            .stroke(accent.opacity(0.22), lineWidth: 2.5 * scale)
                        Circle()
                            .trim(from: 0, to: CGFloat(min(1.0, max(0.03, progress))))
                            .stroke(accent, style: StrokeStyle(lineWidth: 2.5 * scale, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.35), value: progress)
                    }
                    .frame(width: 18 * scale, height: 18 * scale)

                    VStack(alignment: .leading, spacing: -1) {
                        Text(label)
                            .font(.system(size: 8.5 * scale, weight: .bold))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(valueText)
                            .font(.system(size: 11.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 34 * scale, alignment: .leading)
                    }
                    .fixedSize()
                }
            }
        }
    }
}

private struct IconMetricPill: View {
    let icon: String
    let label: String
    let valueText: String
    let accent: Color
    let primaryText: Color
    let secondaryText: Color
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, isCompact: isCompact, action: action) {
            if isVertical || isCompact {
                VStack(spacing: (isVertical && isCompact ? 0.5 : 1.0) * scale) {
                    Image(systemName: icon)
                        .font(.system(size: (isVertical && isCompact ? 10.0 : 11.5) * scale, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(valueText)
                        .font(.system(size: (isCompact ? 8.5 : 9.5) * scale, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .frame(width: (isCompact ? 32 : 38) * scale)
                }
            } else {
                HStack(spacing: 5 * scale) {
                    Image(systemName: icon)
                        .font(.system(size: 13 * scale, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 15 * scale)
                    VStack(alignment: .leading, spacing: -1) {
                        Text(label)
                            .font(.system(size: 8.5 * scale, weight: .bold))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(valueText)
                            .font(.system(size: 11.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 38 * scale, alignment: .leading)
                    }
                    .fixedSize()
                }
            }
        }
    }
}

private struct ThermalDockPill: View {
    let tempC: Double
    let fanRPM: Double?
    let showTemp: Bool
    let showFan: Bool
    let primaryText: Color
    let secondaryText: Color
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, isCompact: isCompact, action: action) {
            if isVertical || isCompact {
                VStack(spacing: 1 * scale) {
                    Image(systemName: showFan ? "fanblades.fill" : "thermometer.medium")
                        .font(.system(size: 11.5 * scale, weight: .semibold))
                        .foregroundStyle(tempC >= 78 ? .red : (tempC >= 65 ? .orange : .teal))
                    if showTemp {
                        Text(String(format: "%.0f°", tempC))
                            .font(.system(size: (isCompact ? 9.0 : 9.5) * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                    } else if showFan {
                        Text(fanRPM != nil ? "\(Int(fanRPM!.rounded()))" : "0")
                            .font(.system(size: 8 * scale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(primaryText)
                    }
                    if showFan && !isCompact && showTemp {
                        Text(fanRPM != nil ? "\(Int(fanRPM!.rounded()))" : "0")
                            .font(.system(size: 8 * scale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(secondaryText)
                    }
                }
                .frame(width: (isCompact ? 30 : 38) * scale)
            } else {
                HStack(spacing: 5 * scale) {
                    Image(systemName: showFan ? "fanblades.fill" : "thermometer.medium")
                        .font(.system(size: 13 * scale, weight: .semibold))
                        .foregroundStyle(tempC >= 78 ? .red : (tempC >= 65 ? .orange : .teal))
                        .frame(width: 15 * scale)

                    VStack(alignment: .leading, spacing: -1) {
                        if showTemp {
                            Text(String(format: "%.0f°C", tempC))
                                .font(.system(size: 11 * scale, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        if showFan {
                            Text(fanRPM != nil ? "\(Int(fanRPM!.rounded())) rpm" : "Fanless")
                                .font(.system(size: 9.5 * scale, weight: .semibold, design: .monospaced))
                                .foregroundStyle(showTemp ? secondaryText : primaryText)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                    .frame(minWidth: (showFan ? 52 : 34) * scale, alignment: .leading)
                    .fixedSize()
                }
            }
        }
    }
}

private struct DisplayDockPill: View {
    let display: DisplayHardwareInfo
    let showRes: Bool
    let showRefresh: Bool
    let showColorBit: Bool
    let showProfile: Bool
    let primaryText: Color
    let secondaryText: Color
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, isCompact: isCompact, action: action) {
            if isVertical || isCompact {
                VStack(spacing: (isVertical && isCompact ? 0.5 : 1.0) * scale) {
                    if showRes {
                        Text("\(display.currentHeight)p")
                            .font(.system(size: (isVertical && isCompact ? 9.0 : 9.5) * scale, weight: .bold, design: .monospaced))
                            .foregroundStyle(display.isCurrentHiDPI ? (isLight ? Color.blue : Color.cyan) : primaryText)
                            .lineLimit(1)
                    }
                    if showRefresh && !(isVertical && isCompact && showRes) {
                        Text("\(Int(display.currentRefreshRate.rounded()))Hz")
                            .font(.system(size: 8.5 * scale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(showRes ? secondaryText : primaryText)
                            .lineLimit(1)
                    }
                    if !showRes && !showRefresh {
                        if showColorBit {
                            Text("\(display.activePixelEncoding) \(display.activeBitDepth)b")
                                .font(.system(size: 8 * scale, weight: .semibold, design: .monospaced))
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                        } else if showProfile {
                            Text(display.activeICCProfileName)
                                .font(.system(size: 8 * scale, weight: .medium))
                                .foregroundStyle(primaryText)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(width: (isCompact ? 38 : 40) * scale)
            } else {
                VStack(alignment: .leading, spacing: 1 * scale) {
                    if showRes || showRefresh {
                        HStack(spacing: 4 * scale) {
                            if showRes {
                                Text("\(String(display.currentWidth))×\(String(display.currentHeight))")
                                    .font(.system(size: 11 * scale, weight: .bold, design: .monospaced))
                                    .foregroundStyle(primaryText)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)

                                Text(display.isCurrentHiDPI ? "HiDPI" : "LoDPI")
                                    .font(.system(size: 8 * scale, weight: .heavy))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 4 * scale)
                                    .padding(.vertical, 1 * scale)
                                    .background(
                                        (display.isCurrentHiDPI ? Color.cyan : Color.gray).opacity(isLight ? 0.22 : 0.28),
                                        in: RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
                                    )
                                    .foregroundStyle(display.isCurrentHiDPI ? (isLight ? .blue : .cyan) : secondaryText)
                            }

                            if showRefresh {
                                Text("\(Int(display.currentRefreshRate.rounded()))Hz")
                                    .font(.system(size: 10 * scale, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(primaryText.opacity(0.90))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                        .fixedSize()
                    }

                    if showColorBit || showProfile {
                        HStack(spacing: 4 * scale) {
                            if showColorBit {
                                Text("\(display.activePixelEncoding) \(display.activeBitDepth)-bit")
                                    .font(.system(size: 9 * scale, weight: .semibold, design: .monospaced))
                                    .foregroundStyle((showRes || showRefresh) ? secondaryText : primaryText)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            if showColorBit && showProfile {
                                Text("•")
                                    .font(.system(size: 8 * scale))
                                    .foregroundStyle(secondaryText.opacity(0.6))
                            }
                            if showProfile {
                                Text(display.activeICCProfileName)
                                    .font(.system(size: 9 * scale, weight: .medium))
                                    .foregroundStyle((showRes || showRefresh || showColorBit) ? secondaryText : primaryText)
                                    .lineLimit(1)
                                    .frame(maxWidth: 92 * scale, alignment: .leading)
                            }
                        }
                        .fixedSize()
                    }
                }
                .fixedSize()
            }
        }
    }
}

private struct InputModeDockPill: View {
    @ObservedObject var vietnameseInput: VietnameseInputService
    let primaryText: Color
    let secondaryText: Color
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let onToggle: () -> Void

    var body: some View {
        let isVI = vietnameseInput.badgeText == "VI"
        let isAutoEN = vietnameseInput.isAutoEnglishForCurrentApp
        let pillColor: Color = isVI ? .red : (isAutoEN ? .orange : .blue)

        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, isCompact: isCompact, action: onToggle) {
            if isCompact {
                Text(vietnameseInput.badgeText)
                    .font(.system(size: 10.5 * scale, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 26 * scale, height: 22 * scale)
                    .background(pillColor.gradient, in: RoundedRectangle(cornerRadius: 6 * scale, style: .continuous))
            } else {
                VStack(spacing: 1 * scale) {
                    Text(vietnameseInput.badgeText)
                        .font(.system(size: 11 * scale, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 28 * scale, height: 17 * scale)
                        .background(pillColor.gradient, in: RoundedRectangle(cornerRadius: 5 * scale, style: .continuous))
                    Text(isAutoEN ? "Auto" : (isVI ? "Telex" : "Eng"))
                        .font(.system(size: 8 * scale, weight: .semibold))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 28 * scale)
                }
            }
        }
        .help(isAutoEN
              ? "Tự động chuyển Tiếng Anh cho \(vietnameseInput.activeFrontAppName) (Click để bật lại VI)"
              : "Bộ gõ Simple Telex (Click hoặc ⌥Z để đổi VI/EN)")
    }
}

// MARK: - Drop Shelf Dock Pill ("Ngăn chứa tạm" — Drag & Drop Target + Quick Toggle)

private struct DropShelfDockPill: View {
    @ObservedObject var shelf: DropShelfService
    let primaryText: Color
    let secondaryText: Color
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let action: () -> Void

    private var count: Int { shelf.items.count }
    private var isDropActive: Bool { shelf.isDragHoveringDockBar }

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, isCompact: isCompact, action: action) {
            if isCompact {
                ZStack(alignment: .topTrailing) {
                    trayIcon
                    if count > 0 {
                        Text("\(min(99, count))")
                            .font(.system(size: 7.5 * scale, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3 * scale)
                            .padding(.vertical, 0.5 * scale)
                            .background(Color.orange, in: Capsule())
                            .offset(x: 4 * scale, y: -3 * scale)
                    }
                }
                .scaleEffect(isDropActive ? 1.07 : 1.0)
                .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isDropActive)
            } else if isVertical {
                VStack(spacing: 1.5 * scale) {
                    trayIcon
                    Text(isDropActive ? "THẢ" : (count > 0 ? "\(count) tệp" : "Ngăn"))
                        .font(.system(size: 8.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isDropActive ? .cyan : primaryText)
                        .lineLimit(1)
                }
                .frame(width: 36 * scale)
                .scaleEffect(isDropActive ? 1.07 : 1.0)
                .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isDropActive)
            } else {
                HStack(spacing: 4 * scale) {
                    trayIcon

                    VStack(alignment: .leading, spacing: 0) {
                        Text(isDropActive ? "THẢ" : (count > 0 ? "\(count) tệp" : "Ngăn"))
                            .font(.system(size: 10 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(isDropActive ? .cyan : primaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(isDropActive ? "vào đây" : "tạm")
                            .font(.system(size: 8 * scale, weight: .semibold))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .frame(minWidth: 29 * scale, alignment: .leading)
                    .fixedSize()
                }
                .scaleEffect(isDropActive ? 1.07 : 1.0)
                .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isDropActive)
            }
        }
        .help(count > 0
              ? "Ngăn chứa tạm đang giữ \(count) mục — Click để mở hoặc kéo thả thêm file trực tiếp vào thanh này"
              : "Ngăn chứa tạm — Click để mở hoặc kéo thả file từ Finder trực tiếp vào thanh True Mac")
    }

    private var trayIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                .fill(
                    isDropActive
                        ? AnyShapeStyle(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : (count > 0 || shelf.isShelfVisible
                            ? AnyShapeStyle(LinearGradient(colors: [Color.cyan.opacity(0.88), Color.blue.opacity(0.92)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : AnyShapeStyle(isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.14)))
                )
                .frame(width: 24 * scale, height: 22 * scale)
                .overlay(
                    RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
                        .strokeBorder(isDropActive ? Color.white.opacity(0.85) : Color.clear, lineWidth: 1.4)
                )

            Image(systemName: isDropActive ? "arrow.down.doc.fill" : "tray.and.arrow.down.fill")
                .font(.system(size: 10.5 * scale, weight: .bold))
                .foregroundStyle((isDropActive || count > 0 || shelf.isShelfVisible) ? .white : primaryText)
        }
    }
}

// MARK: - Clean Digital Clock Widget (Cached Formatters, Ultra-Low CPU)

private enum ClockFormatters {
    static let hm: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
    static let hms: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

private struct DockDigitalClockWidget: View {
    let showDate: Bool
    let showSeconds: Bool
    let primaryText: Color
    let secondaryText: Color
    let isLight: Bool
    let scale: CGFloat
    var isVertical: Bool = false
    var isCompact: Bool = false
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, isCompact: isCompact, action: action) {
            TimelineView(.periodic(from: .now, by: showSeconds ? 1.0 : 15.0)) { context in
                let now = context.date
                if isVertical || isCompact {
                    Text(showSeconds ? ClockFormatters.hms.string(from: now) : ClockFormatters.hm.string(from: now))
                        .font(.system(size: (showSeconds ? 9.5 : 12.5) * scale, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: (isCompact ? 38 : 40) * scale)
                } else {
                    VStack(alignment: .trailing, spacing: -1) {
                        Text(showSeconds ? ClockFormatters.hms.string(from: now) : ClockFormatters.hm.string(from: now))
                            .font(.system(size: (showDate ? 13 : 15) * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        if showDate {
                            Text(formatDateVN(now))
                                .font(.system(size: 9 * scale, weight: .semibold).monospacedDigit())
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: (showSeconds ? 66 : 52) * scale, alignment: .trailing)
                }
            }
        }
    }

    private func formatDateVN(_ date: Date) -> String {
        let cal = Calendar.current
        let weekday = cal.component(.weekday, from: date)
        let dayName = weekday == 1 ? "CN" : "T\(weekday)"
        let day = cal.component(.day, from: date)
        let month = cal.component(.month, from: date)
        return String(format: "%@, %02d/%02d", dayName, day, month)
    }
}
