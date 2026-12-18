import SwiftUI
import AppKit
import ServiceManagement

struct SettingsTabView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var dockService: DockMinimizeService
    var onSettingsChanged: () -> Void

    @State private var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    private var screenWidth: Double {
        Double(NSScreen.main?.frame.width ?? 2560)
    }

    private var screenHeight: Double {
        Double(NSScreen.main?.frame.height ?? 1080)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                dockBarSection
                metricsSection
                dockMinimizeSection
                appBehaviorSection
            }
            .padding(14)
        }
    }

    // MARK: - Section 1: Dock Bar Scale, Theme & Free Position
    private var dockBarSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Kích thước, Giao diện & Tọa độ Dock Bar", systemImage: "dock.rectangle")
                .font(.subheadline.weight(.semibold))

            dockScaleControls
            Divider()
            dockPositionControls
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private var dockScaleControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Tự động scale theo kích thước thanh Dock của macOS", isOn: $settings.autoSyncMacDockSize)
                .font(.caption.weight(.semibold))
                .onChange(of: settings.autoSyncMacDockSize) { _, _ in onSettingsChanged() }

            HStack {
                Text("Phóng to / Thu nhỏ Dock Bar:")
                    .font(.caption)
                Spacer()
                Text("\(Int((settings.dockBarScale * 100).rounded()))%")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(Color.accentColor)
            }
            HStack(spacing: 6) {
                Slider(value: Binding(
                    get: { settings.dockBarScale },
                    set: { val in
                        settings.autoSyncMacDockSize = false
                        settings.dockBarHeight = 52.0
                        settings.dockBarScale = val
                        onSettingsChanged()
                    }
                ), in: 0.35...2.40, step: 0.05)
                ForEach([0.75, 1.0, 1.25, 1.50], id: \.self) { preset in
                    Button("\(Int(preset * 100))%") {
                        settings.autoSyncMacDockSize = false
                        settings.dockBarHeight = 52.0
                        settings.dockBarScale = preset
                        onSettingsChanged()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
    }

    private var dockPositionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Toggle("Chia đôi 2 Dock (Trái & Phải)", isOn: $settings.dockDualModeEnabled)
                    .font(.caption.weight(.semibold))
                    .onChange(of: settings.dockDualModeEnabled) { _, _ in onSettingsChanged() }

                Spacer()

                Button {
                    settings.swapLeftAndRightDocks()
                    onSettingsChanged()
                } label: {
                    Label("Đổi chỗ Trái ↔ Phải", systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!settings.dockDualModeEnabled)
            }

            HStack {
                Text("Vị trí đặt 2 Dock:")
                    .font(.caption)
                Spacer()
                Picker("", selection: Binding(
                    get: { settings.dockPairPlacement },
                    set: { val in
                        if val != .freeFloating {
                            settings.dockPositionLocked = false
                        }
                        settings.dockPairPlacement = val
                        onSettingsChanged()
                    }
                )) {
                    ForEach(DockPairPlacementMode.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .labelsHidden()
                .frame(width: 280)
            }

            HStack {
                Text("Hướng hiển thị Dock App:")
                    .font(.caption)
                Spacer()
                Picker("", selection: Binding(
                    get: { settings.dockOrientationMode },
                    set: { val in
                        settings.dockOrientationMode = val
                        onSettingsChanged()
                    }
                )) {
                    ForEach(DockOrientationMode.allCases) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .labelsHidden()
                .frame(width: 240)
            }

            Toggle("Giữ cố định Dock App tại vị trí hiện tại (khóa kéo/nhảy vị trí)", isOn: Binding(
                get: { settings.dockPositionLocked },
                set: { locked in
                    settings.dockPositionLocked = locked
                    onSettingsChanged()
                }
            ))
            .font(.caption.weight(.semibold))
            .help("Khóa 2 thanh Dock của True Mac đứng yên tại tọa độ hiện tại, không bị kéo nhầm và không tự dịch chuyển theo Dock macOS.")

            if settings.dockPairPlacement == .freeFloating {
                HStack {
                    Text("Dock Trái (X/Y):")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 105, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { settings.dockBarFloatX >= 0 ? settings.dockBarFloatX : 12 },
                            set: { val in
                                settings.dockBarFloatX = val
                                onSettingsChanged()
                            }
                        ),
                        in: 0...max(400, screenWidth - 120)
                    )
                    Text("\(Int(max(0, settings.dockBarFloatX)))px")
                        .font(.system(size: 10, design: .monospaced))
                        .frame(width: 44, alignment: .trailing)
                }

                HStack {
                    Text("Dock Trái (Cao Y):")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 105, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { settings.dockBarFloatY >= 0 ? settings.dockBarFloatY : 8 },
                            set: { val in
                                settings.dockBarFloatY = val
                                onSettingsChanged()
                            }
                        ),
                        in: 0...max(300, screenHeight - 50)
                    )
                    Text("\(Int(max(0, settings.dockBarFloatY)))px")
                        .font(.system(size: 10, design: .monospaced))
                        .frame(width: 44, alignment: .trailing)
                }
            }

            HStack {
                Text("Phong cách kính (Glass Theme):")
                    .font(.caption)
                Spacer()
                Picker("", selection: Binding(
                    get: { settings.dockBarTheme },
                    set: { val in
                        settings.dockBarTheme = val
                        onSettingsChanged()
                    }
                )) {
                    ForEach(DockBarTheme.allCases) { t in
                        Text(t.displayName).tag(t)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }

            Text("Mẹo: Kéo giữ bất kỳ đâu để di chuyển • Kéo mép phải/dưới để phóng to/thu nhỏ • Double-Click để canh 1:1 theo Dock macOS (hoặc bật Khóa cố định để đứng yên tại chỗ).")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Section 2: Dual Dock Customizer + Granular Toggles
    private var metricsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Tuỳ chỉnh từng mục cho Dock Trái & Dock Phải", systemImage: "rectangle.split.2x1")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Khôi phục mặc định") {
                    settings.resetDockModulesToDefault()
                    onSettingsChanged()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            VStack(spacing: 5) {
                ForEach(DockModuleID.allCases) { mod in
                    let side = settings.assignment(for: mod)
                    HStack(spacing: 8) {
                        Image(systemName: mod.icon)
                            .font(.system(size: 12))
                            .foregroundStyle(side == .hidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                            .frame(width: 18)

                        Text(mod.displayName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(side == .hidden ? .secondary : .primary)

                        Spacer()

                        if side != .hidden {
                            HStack(spacing: 2) {
                                Button {
                                    settings.moveModule(mod, delta: -1)
                                    onSettingsChanged()
                                } label: {
                                    Image(systemName: "arrow.up")
                                        .font(.system(size: 9.5, weight: .bold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Đưa lên trước")

                                Button {
                                    settings.moveModule(mod, delta: 1)
                                    onSettingsChanged()
                                } label: {
                                    Image(systemName: "arrow.down")
                                        .font(.system(size: 9.5, weight: .bold))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("Đưa xuống sau")
                            }
                        }

                        Picker("", selection: Binding(
                            get: { settings.assignment(for: mod) },
                            set: { newSide in
                                settings.setModule(mod, side: newSide)
                                onSettingsChanged()
                            }
                        )) {
                            ForEach(DockSideAssignment.allCases) { s in
                                Text(s.shortLabel).tag(s)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 148)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                }
            }

            Divider()

            Text("Chi tiết phụ (Nhiệt độ / Quạt, Màn hình & Đồng hồ)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                metricToggle("Nhiệt độ CPU/GPU (°C)", binding: $settings.showTempInMenuBar)
                metricToggle("Tốc độ quạt (RPM)", binding: $settings.showFanInMenuBar)
                metricToggle("Độ phân giải & HiDPI", binding: $settings.showDisplayRes)
                metricToggle("Tần số quét (Hz)", binding: $settings.showDisplayRefresh)
                metricToggle("Mã hóa màu & Bit (RGB/YCbCr)", binding: $settings.showDisplayColorBit)
                metricToggle("Color Profile (ICC)", binding: $settings.showDisplayProfile)
                metricToggle("Hiển thị ngày (T4, 16/12)", binding: $settings.showClockDate)
                    .disabled(!settings.showClockInDockBar)
                metricToggle("Hiển thị giây (:ss)", binding: $settings.showClockSeconds)
                    .disabled(!settings.showClockInDockBar)
            }

            Divider()

            HStack {
                Text("Chu kỳ cập nhật thông số:")
                    .font(.caption)
                Spacer()
                Picker("", selection: $settings.pollingInterval) {
                    Text("1 giây").tag(1.0)
                    Text("2 giây").tag(2.0)
                    Text("3 giây").tag(3.0)
                    Text("5 giây").tag(5.0)
                }
                .labelsHidden()
                .frame(width: 100)
                .onChange(of: settings.pollingInterval) { _, _ in onSettingsChanged() }
            }
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func metricToggle(_ title: String, binding: Binding<Bool>) -> some View {
        Toggle(title, isOn: Binding(
            get: { binding.wrappedValue },
            set: { newVal in
                binding.wrappedValue = newVal
                onSettingsChanged()
            }
        ))
        .font(.caption)
    }

    // MARK: - Section 3: Dock Click-to-Minimize
    private var dockMinimizeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Thanh Dock kiểu Windows (Click-to-Minimize)", systemImage: "dock.rectangle")
                .font(.subheadline.weight(.semibold))

            Toggle("Nhấn icon trên Dock để thu nhỏ / mở lại từng cửa sổ một theo từng lần nhấn", isOn: $settings.dockClickToMinimize)
                .font(.caption)
                .onChange(of: settings.dockClickToMinimize) { _, _ in
                    dockService.refreshPermissionAndState()
                }

            Picker("Hành động thu nhỏ", selection: Binding(
                get: { settings.dockMinimizeAction },
                set: { settings.dockMinimizeAction = $0 }
            )) {
                ForEach(DockMinimizeAction.allCases) { act in
                    Text(act.displayName).tag(act)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(dockService.isAccessibilityGranted ? (dockService.isRunning ? .green : .gray) : .orange)
                        .frame(width: 8, height: 8)
                    Text(dockService.isAccessibilityGranted
                         ? (dockService.isRunning ? "Quyền Accessibility đã cấp • \(dockService.lastEventNote)" : "Quyền Accessibility đã cấp (đang tắt)")
                         : "Chưa nhận quyền Accessibility (nếu đã bật trong Cài đặt, hãy xóa quyền cũ & cấp lại rồi khởi động lại App)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                if !dockService.isAccessibilityGranted {
                    HStack(spacing: 6) {
                        Button("Xóa quyền cũ & Cấp lại") {
                            dockService.resetStalePermissionsAndPrompt()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("Khởi động lại App") {
                            dockService.relaunchApp()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(8)
            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Section 4: App Behavior
    private var appBehaviorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Ứng dụng", systemImage: "gearshape")
                .font(.subheadline.weight(.semibold))

            Toggle("Khởi động True Mac cùng macOS", isOn: $launchAtLogin)
                .font(.caption)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        if enabled {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }

            HStack {
                Text("True Mac v1.0 • Native SwiftUI / IOKit / CoreDisplay")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Thoát True Mac", role: .destructive) {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(11)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}
