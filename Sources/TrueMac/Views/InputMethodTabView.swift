import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct InputMethodTabView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var vietnameseInput: VietnameseInputService
    var onSettingsChanged: () -> Void

    @State private var runningApps: [AutoEnglishApp] = []
    @State private var testInputText: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Hero Status Card
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(badgeColor.gradient)
                            .frame(width: 44, height: 44)
                        Text(vietnameseInput.badgeText)
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(statusTitle)
                            .font(.headline)
                        Text(statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button(vietnameseInput.badgeText == "VI" ? "Chuyển EN" : "Bật VI") {
                        vietnameseInput.toggleVietnameseMode()
                        onSettingsChanged()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(badgeColor)
                    .controlSize(.small)
                }
                .padding(11)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

                // Permission Diagnostic & One-Click Fix Card (shown whenever EventTap isn't active or permissions missing)
                if !vietnameseInput.isTapRunning || !vietnameseInput.isAccessibilityGranted {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .foregroundStyle(.orange)
                            Text("Quyền hệ thống cho bộ gõ Tiếng Việt")
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Button {
                                vietnameseInput.refreshPermissionAndState()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.caption2)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("Kiểm tra lại trạng thái quyền")
                        }

                        HStack(spacing: 10) {
                            permBadge("Accessibility", ok: vietnameseInput.isAccessibilityGranted)
                            permBadge("Bộ gõ EventTap", ok: vietnameseInput.isTapRunning)
                        }

                        Text("Nếu bạn đã bật công tắc True Mac trong Accessibility mà app vẫn báo chưa có quyền (do vừa cập nhật bản build mới), hãy bấm \"Xóa quyền cũ & Cấp lại\", bật lại True Mac rồi bấm \"Khởi động lại App\".")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 6) {
                            Button("Xóa quyền cũ & Cấp lại") {
                                vietnameseInput.resetStalePermissionsAndPrompt()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)

                            Button("Mở Accessibility") {
                                vietnameseInput.requestAccessibilityPermission()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Spacer()

                            Button("Khởi động lại App") {
                                vietnameseInput.relaunchApp()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
                }

                // Engine Controls & Rules
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Bật bộ gõ Tiếng Việt Simple Telex tích hợp", isOn: $settings.imeEngineEnabled)
                        .font(.callout.weight(.semibold))
                        .onChange(of: settings.imeEngineEnabled) { _, _ in
                            vietnameseInput.refreshPermissionAndState()
                            onSettingsChanged()
                        }

                    Toggle("Hiển thị nút chuyển nhanh VI / EN trên Dock Bar", isOn: $settings.showInputIndicator)
                        .font(.caption)
                        .onChange(of: settings.showInputIndicator) { _, _ in
                            onSettingsChanged()
                        }

                    Toggle("Sửa lỗi gõ lặp chữ trên thanh địa chỉ trình duyệt (Omnibox)", isOn: $settings.imeFixBrowserAutocomplete)
                        .font(.caption)
                        .onChange(of: settings.imeFixBrowserAutocomplete) { _, _ in
                            vietnameseInput.syncConfigToWorker()
                        }

                    Toggle("Gửi từng phím (Tương thích Safari / ứng dụng cũ)", isOn: $settings.imeSendStepByStep)
                        .font(.caption)
                        .onChange(of: settings.imeSendStepByStep) { _, _ in
                            vietnameseInput.syncConfigToWorker()
                        }

                    HStack {
                        Text("Phím tắt chuyển nhanh VI ↔ EN:")
                            .font(.caption)
                        Spacer()
                        Picker("", selection: Binding(
                            get: { settings.imeToggleShortcut },
                            set: { val in
                                settings.imeToggleShortcut = val
                                vietnameseInput.syncConfigToWorker()
                                onSettingsChanged()
                            }
                        )) {
                            ForEach(InputToggleShortcut.allCases) { sc in
                                Text(sc.displayName).tag(sc)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 190)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Quy tắc Simple Telex:")
                            .font(.caption.weight(.semibold))
                        Text("• Gõ W đứng một mình → ra chữ W (không ra ư)")
                        Text("• Biến đổi nguyên âm: aw → ă, ow → ơ, uw → ư, uow → ươ, aa → â, ee → ê, oo → ô, dd → đ")
                        Text("• Dấu thanh: s (sắc), f (huyền), r (hỏi), x (ngã), j (nặng), z (xóa dấu) • Gõ lặp để hoàn tác")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                    Divider()

                    // Built-in Live Vietnamese Typing Test Box + Diagnostic Readout
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Gõ thử Tiếng Việt ngay tại đây:")
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Text("\(vietnameseInput.detectedContext.rawValue) • \(vietnameseInput.lastKeyDebug)")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        HStack(spacing: 6) {
                            TextField("Thử gõ: dduowcj tieengs vieetj w window...", text: $testInputText)
                                .textFieldStyle(.roundedBorder)
                                .font(.callout)
                            if !testInputText.isEmpty {
                                Button("Xóa") { testInputText = "" }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }
                .padding(11)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

                // Auto-English Apps Section (Games, IDEs, etc.)
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Label("Tự động chuyển sang Tiếng Anh theo ứng dụng", systemImage: "gamecontroller.fill")
                                .font(.subheadline.weight(.semibold))
                            Text("Khi mở các game hoặc app bên dưới, True Mac tự tắt Tiếng Việt và tự bật lại khi thoát ra.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            pickApplicationBundle()
                        } label: {
                            Label("Chọn .app", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    // Excluded Apps List
                    if settings.autoEnglishApps.isEmpty {
                        Text("Chưa có ứng dụng nào. Hãy chọn từ danh sách đang chạy bên dưới hoặc bấm \"Chọn .app\".")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(spacing: 4) {
                            ForEach(settings.autoEnglishApps) { app in
                                HStack(spacing: 8) {
                                    appIconView(bundleID: app.bundleID)
                                        .frame(width: 22, height: 22)
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(app.name)
                                            .font(.caption.weight(.semibold))
                                        Text(app.bundleID)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer()
                                    if app.bundleID.caseInsensitiveCompare(vietnameseInput.activeFrontBundleID) == .orderedSame {
                                        Text("Đang dùng")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.orange.opacity(0.2), in: Capsule())
                                            .foregroundStyle(.orange)
                                    }
                                    Button(role: .destructive) {
                                        settings.removeAutoEnglishApp(bundleID: app.bundleID)
                                        vietnameseInput.refreshAutoEnglishForCurrentApp()
                                        onSettingsChanged()
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }

                    Divider()

                    // Quick-add from Running Apps
                    HStack {
                        Text("Thêm nhanh từ ứng dụng đang chạy:")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            runningApps = vietnameseInput.runningRegularApps()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption2)
                        }
                        .buttonStyle(.borderless)
                    }

                    let candidates = runningApps.filter { cand in
                        !settings.autoEnglishApps.contains(where: { $0.bundleID.caseInsensitiveCompare(cand.bundleID) == .orderedSame })
                    }

                    if candidates.isEmpty {
                        Text("Tất cả ứng dụng đang mở đã có trong danh sách.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 6)], spacing: 6) {
                            ForEach(candidates) { app in
                                Button {
                                    settings.addAutoEnglishApp(bundleID: app.bundleID, name: app.name)
                                    vietnameseInput.refreshAutoEnglishForCurrentApp()
                                    onSettingsChanged()
                                } label: {
                                    HStack(spacing: 5) {
                                        appIconView(bundleID: app.bundleID)
                                            .frame(width: 16, height: 16)
                                        Text(app.name)
                                            .font(.caption2.weight(.medium))
                                            .lineLimit(1)
                                        Spacer()
                                        Image(systemName: "plus.circle.fill")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 5)
                                    .background(.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(11)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            }
            .padding(14)
        }
        .onAppear {
            runningApps = vietnameseInput.runningRegularApps()
        }
    }

    private var badgeColor: Color {
        if !settings.imeEngineEnabled { return .gray }
        if vietnameseInput.isAutoEnglishForCurrentApp { return .orange }
        return settings.imeVietnameseActive ? .red : .blue
    }

    private var statusTitle: String {
        if !settings.imeEngineEnabled { return "Bộ gõ Tiếng Việt đang tắt" }
        if vietnameseInput.isAutoEnglishForCurrentApp {
            return "Tiếng Anh tự động (\(vietnameseInput.activeFrontAppName))"
        }
        return settings.imeVietnameseActive ? "Tiếng Việt — Simple Telex" : "Tiếng Anh (English)"
    }

    private var statusSubtitle: String {
        if !settings.imeEngineEnabled { return "Bật công tắc bên dưới để sử dụng Simple Telex" }
        if vietnameseInput.isAutoEnglishForCurrentApp {
            return "Ứng dụng hiện tại nằm trong danh sách tự động chuyển Tiếng Anh"
        }
        return settings.imeVietnameseActive
            ? "Gõ w → w (không ra ư) • Phím tắt: \(settings.imeToggleShortcut.displayName)"
            : "Bấm \(settings.imeToggleShortcut.displayName) hoặc nút VI/EN để gõ Tiếng Việt"
    }

    private func permBadge(_ label: String, ok: Bool) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(ok ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(ok ? .primary : .secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background((ok ? Color.green : Color.orange).opacity(0.14), in: Capsule())
    }

    private func appIconView(bundleID: String) -> some View {
        let icon: NSImage = {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
            return NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil) ?? NSImage()
        }()
        return Image(nsImage: icon)
            .resizable()
            .aspectRatio(contentMode: .fit)
    }

    private func pickApplicationBundle() {
        let panel = NSOpenPanel()
        panel.title = "Chọn Game hoặc Ứng dụng tự chuyển sang Tiếng Anh"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            for url in panel.urls {
                if let bundle = Bundle(url: url),
                   let bid = bundle.bundleIdentifier {
                    let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                        ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                        ?? url.deletingPathExtension().lastPathComponent
                    settings.addAutoEnglishApp(bundleID: bid, name: name)
                }
            }
            vietnameseInput.refreshAutoEnglishForCurrentApp()
            onSettingsChanged()
        }
    }
}
