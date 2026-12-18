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

@MainActor
final class DockBarLayoutState: ObservableObject {
    @Published var leftMaxScale: Double = 2.40
    @Published var rightMaxScale: Double = 2.40
    @Published var isVertical: Bool = false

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
            if mod == .display { return displayManager.primaryDisplay != nil }
            return true
        }
    }

    private func isHardwareRingGroup(_ mod: DockModuleID) -> Bool {
        mod == .cpu || mod == .gpu || mod == .ram || mod == .ssd
    }

    private var isVertical: Bool {
        layoutState.isVertical
    }

    var body: some View {
        let modules = activeModules
        Group {
            if isVertical {
                VStack(spacing: 4 * s) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 8.5 * s, weight: .bold))
                        .foregroundStyle(secondaryText.opacity(0.55))
                        .frame(height: 8 * s)
                        .help("Kéo giữ để di chuyển • Double-Click để tự canh chỉnh")

                    dockModulesContent(modules: modules)

                    RoundedRectangle(cornerRadius: 2)
                        .fill(isHoveringResizeEdge ? Color.accentColor : secondaryText.opacity(0.35))
                        .frame(width: effectiveHeight * 0.44, height: 3)
                        .padding(.top, 2 * s)
                        .onHover { hovering in
                            isHoveringResizeEdge = hovering
                        }
                        .help("Kéo mép dưới để phóng to / thu nhỏ thanh Dock Bar")
                }
                .padding(.top, 8 * s)
                .padding(.bottom, 6 * s)
                .frame(width: effectiveHeight)
            } else {
                HStack(spacing: 5 * s) {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 8.5 * s, weight: .bold))
                        .foregroundStyle(secondaryText.opacity(0.55))
                        .frame(width: 10 * s)
                        .help("Kéo giữ để di chuyển • Double-Click để tự canh chỉnh")

                    dockModulesContent(modules: modules)

                    RoundedRectangle(cornerRadius: 2)
                        .fill(isHoveringResizeEdge ? Color.accentColor : secondaryText.opacity(0.35))
                        .frame(width: 3, height: effectiveHeight * 0.44)
                        .padding(.leading, 2 * s)
                        .onHover { hovering in
                            isHoveringResizeEdge = hovering
                        }
                        .help("Kéo mép phải để phóng to / thu nhỏ thanh Dock Bar")
                }
                .padding(.leading, 10 * s)
                .padding(.trailing, 7 * s)
                .frame(height: effectiveHeight)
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
            HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, action: { onSelectTab(.settings) }) {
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
            ForEach(Array(modules.enumerated()), id: \.element) { idx, mod in
                if idx > 0 && !(isHardwareRingGroup(modules[idx - 1]) && isHardwareRingGroup(mod)) {
                    glassDivider
                }
                moduleView(for: mod)
            }
        }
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
                isVertical: isVertical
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
                isVertical: isVertical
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
                isVertical: isVertical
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
                isVertical: isVertical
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
                isVertical: isVertical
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
                    isVertical: isVertical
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
                action: onToggleDropShelf
            )

        case .terminal:
            HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, action: { onSelectTab(.terminal) }) {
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
            HoverGlassPill(isLight: isLightTheme, scale: s, isVertical: isVertical, action: { onSelectTab(.remote) }) {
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
                isVertical: isVertical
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
                .padding(.vertical, 1 * s)
        } else {
            RoundedRectangle(cornerRadius: 1)
                .fill(isLightTheme ? Color.black.opacity(0.14) : Color.white.opacity(0.18))
                .frame(width: 1, height: effectiveHeight * 0.50)
                .padding(.horizontal, 1 * s)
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
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            content()
                .padding(.horizontal, (isVertical ? 3 : 6) * scale)
                .padding(.vertical, (isVertical ? 3 : 4) * scale)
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
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, action: action) {
            if isVertical {
                VStack(spacing: 1.5 * scale) {
                    ZStack {
                        Circle()
                            .stroke(accent.opacity(0.22), lineWidth: 2.3 * scale)
                        Circle()
                            .trim(from: 0, to: CGFloat(min(1.0, max(0.03, progress))))
                            .stroke(accent, style: StrokeStyle(lineWidth: 2.3 * scale, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.easeInOut(duration: 0.35), value: progress)
                        Text(label)
                            .font(.system(size: 6.2 * scale, weight: .heavy))
                            .foregroundStyle(secondaryText)
                    }
                    .frame(width: 22 * scale, height: 22 * scale)

                    Text(valueText)
                        .font(.system(size: 9.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .frame(width: 36 * scale)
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
                        Text(valueText)
                            .font(.system(size: 11.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                            .frame(width: 34 * scale, alignment: .leading)
                    }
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
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, action: action) {
            if isVertical {
                VStack(spacing: 1 * scale) {
                    Image(systemName: icon)
                        .font(.system(size: 12 * scale, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(valueText)
                        .font(.system(size: 9.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .frame(width: 38 * scale)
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
                        Text(valueText)
                            .font(.system(size: 11.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                            .frame(width: 38 * scale, alignment: .leading)
                    }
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
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, action: action) {
            if isVertical {
                VStack(spacing: 1 * scale) {
                    Image(systemName: showFan ? "fanblades.fill" : "thermometer.medium")
                        .font(.system(size: 11.5 * scale, weight: .semibold))
                        .foregroundStyle(tempC >= 78 ? .red : (tempC >= 65 ? .orange : .teal))
                    if showTemp {
                        Text(String(format: "%.0f°", tempC))
                            .font(.system(size: 9.5 * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                    }
                    if showFan {
                        Text(fanRPM != nil ? "\(Int(fanRPM!.rounded()))" : "0")
                            .font(.system(size: 8 * scale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(showTemp ? secondaryText : primaryText)
                    }
                }
                .frame(width: 38 * scale)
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
                        }
                        if showFan {
                            Text(fanRPM != nil ? "\(Int(fanRPM!.rounded())) rpm" : "Fanless")
                                .font(.system(size: 9.5 * scale, weight: .semibold, design: .monospaced))
                                .foregroundStyle(showTemp ? secondaryText : primaryText)
                                .lineLimit(1)
                        }
                    }
                    .frame(width: (showFan ? 52 : 34) * scale, alignment: .leading)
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
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, action: action) {
            if isVertical {
                VStack(spacing: 1 * scale) {
                    if showRes {
                        Text("\(display.currentHeight)p")
                            .font(.system(size: 9.5 * scale, weight: .bold, design: .monospaced))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        if display.isCurrentHiDPI {
                            Text("HiDPI")
                                .font(.system(size: 6.8 * scale, weight: .heavy))
                                .padding(.horizontal, 3 * scale)
                                .background(Color.cyan.opacity(isLight ? 0.22 : 0.28), in: RoundedRectangle(cornerRadius: 3 * scale))
                                .foregroundStyle(isLight ? .blue : .cyan)
                        }
                    }
                    if showRefresh {
                        Text("\(Int(display.currentRefreshRate.rounded()))Hz")
                            .font(.system(size: 9 * scale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(primaryText.opacity(0.90))
                    }
                    if showColorBit {
                        Text("\(display.activePixelEncoding) \(display.activeBitDepth)b")
                            .font(.system(size: 7.5 * scale, weight: .semibold, design: .monospaced))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    }
                    if showProfile {
                        Text(display.activeICCProfileName)
                            .font(.system(size: 7.5 * scale, weight: .medium))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    }
                }
                .frame(width: 42 * scale)
            } else {
                VStack(alignment: .leading, spacing: 1 * scale) {
                    if showRes || showRefresh {
                        HStack(spacing: 4 * scale) {
                            if showRes {
                                Text("\(display.currentWidth)×\(display.currentHeight)")
                                    .font(.system(size: 11 * scale, weight: .bold, design: .monospaced))
                                    .foregroundStyle(primaryText)

                                Text(display.isCurrentHiDPI ? "HiDPI" : "LoDPI")
                                    .font(.system(size: 8 * scale, weight: .heavy))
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
                            }
                        }
                    }

                    if showColorBit || showProfile {
                        HStack(spacing: 4 * scale) {
                            if showColorBit {
                                Text("\(display.activePixelEncoding) \(display.activeBitDepth)-bit")
                                    .font(.system(size: 9 * scale, weight: .semibold, design: .monospaced))
                                    .foregroundStyle((showRes || showRefresh) ? secondaryText : primaryText)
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
                    }
                }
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
    let onToggle: () -> Void

    var body: some View {
        let isVI = vietnameseInput.badgeText == "VI"
        let isAutoEN = vietnameseInput.isAutoEnglishForCurrentApp
        let pillColor: Color = isVI ? .red : (isAutoEN ? .orange : .blue)

        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, action: onToggle) {
            VStack(spacing: 1 * scale) {
                Text(vietnameseInput.badgeText)
                    .font(.system(size: 11 * scale, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 28 * scale, height: 17 * scale)
                    .background(pillColor.gradient, in: RoundedRectangle(cornerRadius: 5 * scale, style: .continuous))
                Text(isAutoEN ? "Auto" : (isVI ? "Telex" : "Eng"))
                    .font(.system(size: 8 * scale, weight: .semibold))
                    .foregroundStyle(secondaryText)
                    .frame(width: 28 * scale)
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
    let action: () -> Void

    private var count: Int { shelf.items.count }
    private var isDropActive: Bool { shelf.isDragHoveringDockBar }

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, action: action) {
            if isVertical {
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
                        Text(isDropActive ? "vào đây" : "tạm")
                            .font(.system(size: 8 * scale, weight: .semibold))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    }
                    .frame(width: 29 * scale, alignment: .leading)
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
    let action: () -> Void

    var body: some View {
        HoverGlassPill(isLight: isLight, scale: scale, isVertical: isVertical, action: action) {
            TimelineView(.periodic(from: .now, by: showSeconds ? 1.0 : 15.0)) { context in
                let now = context.date
                if isVertical {
                    VStack(alignment: .center, spacing: 0) {
                        Text(showSeconds ? ClockFormatters.hms.string(from: now) : ClockFormatters.hm.string(from: now))
                            .font(.system(size: (showSeconds ? 9.5 : 11.5) * scale, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        if showDate {
                            Text(formatDateVN(now))
                                .font(.system(size: 7.5 * scale, weight: .semibold).monospacedDigit())
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    .frame(width: 42 * scale)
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
