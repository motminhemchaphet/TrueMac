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
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Vị trí đặt thanh Dock Bar:")
                    .font(.caption)
                Spacer()
                Picker("", selection: Binding(
                    get: { settings.dockBarPlacement },
                    set: { val in
                        settings.dockBarPlacement = val
                        if val == .freeFloating && settings.dockBarFloatX < 0 {
                            settings.dockBarFloatX = max(20, screenWidth - 560)
                            settings.dockBarFloatY = 10
                        }
                        onSettingsChanged()
                    }
                )) {
                    ForEach(DockBarPlacement.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
            }

            HStack {
                Text("Tọa độ ngang (X):")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 105, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { settings.dockBarFloatX >= 0 ? settings.dockBarFloatX : max(0, screenWidth - 520) },
                        set: { val in
                            settings.dockBarPlacement = .freeFloating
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
                Text("Tọa độ dọc (Y):")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 105, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { settings.dockBarFloatY >= 0 ? settings.dockBarFloatY : 8 },
                        set: { val in
                            settings.dockBarPlacement = .freeFloating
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

            Text("Mẹo: Kéo giữ bất kỳ đâu để di chuyển • Kéo mép phải để phóng to/thu nhỏ • Double-Click để tự canh thẳng hàng & khớp chiều cao chuẩn với Dock macOS.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Section 2: Granular Per-Metric Toggles
    private var metricsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Bật / Tắt từng thông số hiển thị", systemImage: "checklist")
                .font(.subheadline.weight(.semibold))

            Text("Phần cứng & Nhiệt độ")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                metricToggle("%CPU (tổng tất cả nhân)", binding: $settings.showCPUInMenuBar)
                metricToggle("%GPU (tổng tất cả nhân)", binding: $settings.showGPUInMenuBar)
                metricToggle("%RAM đang dùng", binding: $settings.showRAMInMenuBar)
                metricToggle("Dung lượng ổ cứng (SSD)", binding: $settings.showDiskInMenuBar)
                metricToggle("Nhiệt độ CPU/GPU (°C)", binding: $settings.showTempInMenuBar)
                metricToggle("Tốc độ quạt (RPM)", binding: $settings.showFanInMenuBar)
            }

            Divider()

            Text("Thông số màn hình")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                metricToggle("Độ phân giải & HiDPI", binding: $settings.showDisplayRes)
                metricToggle("Tần số quét (Hz)", binding: $settings.showDisplayRefresh)
                metricToggle("Mã hóa màu & Bit (RGB/YCbCr)", binding: $settings.showDisplayColorBit)
                metricToggle("Color Profile (ICC)", binding: $settings.showDisplayProfile)
            }

            Divider()

            Text("Bộ gõ, Ngăn tạm & Đồng hồ")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                metricToggle("Nút chuyển nhanh VI / EN", binding: $settings.showInputIndicator)
                metricToggle("Ngăn chứa tạm (Kéo thả file)", binding: $settings.showShelfInDockBar)
                metricToggle("Nút Lệnh Terminal (>_)", binding: $settings.showTerminalInDockBar)
                metricToggle("Nút QR Remote & LAN", binding: $settings.showRemoteInDockBar)
                metricToggle("Đồng hồ (Dock Bar)", binding: $settings.showClockInDockBar)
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
