import AppKit
@preconcurrency import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

private enum RemoteSubTab: String, CaseIterable, Identifiable {
    case connect = "QR & Thiết bị"
    case files = "Gửi File LAN"
    case speed = "Đo Tốc Độ LAN"
    var id: String { rawValue }
}

struct RemoteTabView: View {
    @ObservedObject var remote: LANRemoteService
    @ObservedObject var settings: AppSettings
    @ObservedObject var dropShelf: DropShelfService

    @State private var subTab: RemoteSubTab = .connect
    @State private var copiedNote: String = ""
    @State private var editingDeviceId: String?
    @State private var editingDeviceName: String = ""
    @State private var isDropTargeted = false
    @State private var axTrusted: Bool = AXIsProcessTrusted()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                headerStatusCard

                if !axTrusted {
                    accessibilityWarningBanner
                }

                Picker("", selection: $subTab) {
                    ForEach(RemoteSubTab.allCases) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)

                switch subTab {
                case .connect:
                    connectAndDevicesSection
                case .files:
                    lanFileTransferSection
                case .speed:
                    lanSpeedTestSection
                }
            }
            .padding(14)
        }
        .onAppear {
            axTrusted = AXIsProcessTrusted()
            remote.refreshInterfaces()
            remote.scanReceiveFolder()
        }
    }

    // MARK: - Header Card

    private var headerStatusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(remote.isRunning ? Color.green.opacity(0.18) : Color.secondary.opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(remote.isRunning ? .green : .secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("QR Remote & Truyền File LAN")
                            .font(.subheadline.weight(.bold))
                        if !remote.connectedClients.isEmpty {
                            Text("\(remote.connectedClients.count) đang kết nối")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.2), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }
                    Text(remote.isRunning
                         ? "\(remote.lanLinkInfo) • \(remote.currentBindIP):\(remote.activePort)"
                         : (remote.serverError ?? "Máy chủ Remote đang tắt"))
                        .font(.caption)
                        .foregroundStyle(remote.serverError != nil ? .red : .secondary)
                }

                Spacer()

                Toggle("", isOn: Binding(
                    get: { settings.remoteServerEnabled },
                    set: { remote.toggleServer($0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
            }

            if remote.interfaces.count > 1 {
                HStack(spacing: 8) {
                    Text("Giao diện mạng:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { remote.selectedInterfaceIP },
                        set: {
                            remote.selectedInterfaceIP = $0
                            remote.regenerateQRCode()
                        }
                    )) {
                        ForEach(remote.interfaces) { iface in
                            Text("\(iface.label) — \(iface.ip)").tag(iface.ip)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private var accessibilityWarningBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cần quyền Trợ năng (Accessibility) để điều khiển Chuột & Phím")
                    .font(.caption.weight(.bold))
                Text("Chức năng gửi file và đo tốc độ vẫn chạy bình thường, nhưng di chuyển chuột/gõ phím từ điện thoại cần cấp quyền Accessibility cho True Mac.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cấp quyền") {
                let promptKey = "AXTrustedCheckOptionPrompt" as CFString
                _ = AXIsProcessTrustedWithOptions([promptKey: kCFBooleanTrue!] as CFDictionary)
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(10)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.8))
    }

    // MARK: - Sub-Tab 1: QR & Remembered Devices

    private var connectAndDevicesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                // QR Code card
                VStack(spacing: 8) {
                    if let qr = remote.qrImage {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 148, height: 148)
                            .padding(8)
                            .background(.white, in: RoundedRectangle(cornerRadius: 12))
                    } else {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(.quaternary)
                            .frame(width: 164, height: 164)
                    }
                    Text("PIN: \(formattedPIN(settings.remotePairingPIN))")
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Quét QR bằng Camera iPhone / Android")
                        .font(.subheadline.weight(.semibold))
                    Text("Điện thoại và Mac chỉ cần chung Wi-Fi / LAN. Lần đầu quét mã QR (hoặc nhập mã PIN), thiết bị sẽ được tự động ghi nhớ — lần sau chỉ cần mở lại tab hoặc Bookmark trình duyệt là điều khiển ngay!")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(remote.primaryConnectURL)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 7))

                    HStack(spacing: 6) {
                        Button {
                            copyToClipboard(remote.primaryConnectURL, note: "Đã chép link ghép nối!")
                        } label: {
                            Label("Chép link QR", systemImage: "doc.on.doc")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            copyToClipboard(remote.bookmarkURL, note: "Đã chép link Bookmark!")
                        } label: {
                            Label("Chép link gọn", systemImage: "bookmark")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            remote.regenerateCredentials()
                            copiedNote = "Đã tạo mã QR & PIN mới!"
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Tạo mã QR & PIN mới (các thiết bị đã nhớ vẫn hoạt động)")
                    }

                    if !copiedNote.isEmpty {
                        Text(copiedNote)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

            // Trackpad Sensitivity Boost + Port
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Độ nhạy con trỏ Remote (hệ số nhân trên Mac):")
                        .font(.caption)
                    Spacer()
                    Text(String(format: "%.2fx", settings.remoteTrackpadSensitivity))
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(Color.accentColor)
                }
                Slider(value: Binding(
                    get: { settings.remoteTrackpadSensitivity },
                    set: { val in
                        settings.remoteTrackpadSensitivity = val
                        remote.syncSharedState()
                    }
                ), in: 0.5...2.5, step: 0.05)
            }
            .padding(12)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))

            // Remembered Devices List
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Thiết bị đã ghi nhớ (\(settings.trustedRemoteDevices.count))")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if !settings.trustedRemoteDevices.isEmpty {
                        Button("Xoá tất cả") {
                            for dev in settings.trustedRemoteDevices {
                                remote.revokeTrustedDevice(dev)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                if settings.trustedRemoteDevices.isEmpty {
                    Text("Chưa có thiết bị nào được ghi nhớ. Khi quét mã QR trên điện thoại và kết nối, thiết bị sẽ tự động lưu tại đây để dùng lại không cần quét nữa.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(settings.trustedRemoteDevices) { dev in
                        HStack(spacing: 10) {
                            let online = remote.isDeviceOnline(dev)
                            Circle()
                                .fill(online ? Color.green : Color.secondary.opacity(0.45))
                                .frame(width: 8, height: 8)

                            if editingDeviceId == dev.id {
                                TextField("Tên thiết bị", text: $editingDeviceName)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.caption)
                                    .onSubmit {
                                        remote.renameTrustedDevice(dev, to: editingDeviceName)
                                        editingDeviceId = nil
                                    }
                                Button("Lưu") {
                                    remote.renameTrustedDevice(dev, to: editingDeviceName)
                                    editingDeviceId = nil
                                }
                                .controlSize(.mini)
                            } else {
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 6) {
                                        Text(dev.name)
                                            .font(.caption.weight(.semibold))
                                        if online {
                                            Text("Đang online")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(.green)
                                        }
                                    }
                                    Text("IP: \(dev.lastIP) • Lần cuối: \(dev.lastSeenAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()

                            Button {
                                editingDeviceId = dev.id
                                editingDeviceName = dev.name
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .buttonStyle(.borderless)
                            .help("Đổi tên thiết bị")

                            Button(role: .destructive) {
                                remote.revokeTrustedDevice(dev)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                            .help("Thu hồi quyền & xoá thiết bị này")
                        }
                        .padding(8)
                        .background(Color.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Sub-Tab 2: LAN File Transfer

    private var lanFileTransferSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let xfer = remote.activeTransfer {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Đang nhận: \(xfer.fileName)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f%% • %.1f MB/s", xfer.progress * 100, xfer.speedMBps))
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(.green)
                    }
                    ProgressView(value: xfer.progress)
                }
                .padding(10)
                .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }

            // Mac -> Phone
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Chia sẻ từ Mac → Điện thoại (\(remote.sharedFiles.count))", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if !dropShelf.items.isEmpty {
                        Button("Lấy từ Ngăn chứa tạm") {
                            remote.addSharedURLs(dropShelf.items.map(\.url))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Button("Chọn file...") {
                        pickFilesToShare()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                    if !remote.sharedFiles.isEmpty {
                        Button("Xoá list") {
                            remote.clearSharedFiles()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(
                            isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                            style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                        )
                        .background((isDropTargeted ? Color.accentColor.opacity(0.12) : Color.clear), in: RoundedRectangle(cornerRadius: 10))

                    if remote.sharedFiles.isEmpty {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.down.doc")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                            Text("Kéo thả file vào đây để điện thoại tải về qua Wi-Fi / LAN")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 18)
                    } else {
                        VStack(spacing: 6) {
                            ForEach(remote.sharedFiles) { f in
                                HStack {
                                    Image(systemName: "doc.fill")
                                        .foregroundStyle(Color.accentColor)
                                    Text(f.name)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(ByteCountFormatter.string(fromByteCount: f.sizeBytes, countStyle: .file))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Button {
                                        remote.removeSharedFile(f)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 7))
                            }
                        }
                        .padding(8)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDropProviders(providers)
                    return true
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

            // Phone -> Mac
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Đã nhận từ Điện thoại → Mac (\(remote.receivedFiles.count))", systemImage: "square.and.arrow.down")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Đổi thư mục") {
                        pickReceiveFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button("Mở Finder") {
                        remote.openReceiveFolderInFinder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Text("Lưu tại: \(settings.resolvedRemoteReceiveFolder.path)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if remote.receivedFiles.isEmpty {
                    Text("Chưa có file nào được gửi từ điện thoại. Mở tab \"Gửi File\" trên điện thoại để gửi ảnh, video hoặc tài liệu lên Mac với tốc độ LAN.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    ForEach(remote.receivedFiles.prefix(15)) { rec in
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(.green)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(rec.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text("\(ByteCountFormatter.string(fromByteCount: rec.sizeBytes, countStyle: .file)) • \(rec.fromDevice)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("+ Ngăn chứa") {
                                dropShelf.addURLs([rec.url])
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            Button("Finder") {
                                remote.revealFileInFinder(rec.url)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                        .padding(7)
                        .background(Color.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Sub-Tab 3: LAN Speed Test

    private var lanSpeedTestSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Đo tốc độ mạng LAN (Điện thoại ↔ Mac)", systemImage: "speedometer")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(remote.lanLinkInfo)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }
                Text("Bài test đo trực tiếp băng thông TCP/Wi-Fi thực tế giữa thiết bị di động đã ghép nối và máy Mac của bạn (không đi qua Internet).")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let res = remote.lastSpeedTest {
                    HStack(spacing: 10) {
                        speedStatBox(
                            title: "Download (Mac → ĐT)",
                            value: String(format: "%.1f Mbps", res.downloadMbps),
                            subtitle: String(format: "%.1f MB/s", res.downloadMbps / 8.0),
                            color: .cyan
                        )
                        speedStatBox(
                            title: "Upload (ĐT → Mac)",
                            value: String(format: "%.1f Mbps", res.uploadMbps),
                            subtitle: String(format: "%.1f MB/s", res.uploadMbps / 8.0),
                            color: .green
                        )
                        speedStatBox(
                            title: "Ping / Jitter",
                            value: String(format: "%.1f ms", res.pingAvgMs),
                            subtitle: String(format: "Jitter %.1f ms", res.jitterMs),
                            color: .orange
                        )
                    }
                    Text("Đo từ thiết bị: \(res.deviceName) • \(res.measuredAt.formatted(date: .abbreviated, time: .standard))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text("Chưa có kết quả đo LAN")
                            .font(.caption.weight(.semibold))
                        Text("Trên điện thoại đang kết nối, chuyển sang tab \"Đo LAN\" và nhấn \"Bắt đầu đo tốc độ LAN\" — kết quả Download / Upload / Ping / Jitter sẽ hiện ngay tại đây.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

            // Active Network Interfaces Overview
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Địa chỉ IP LAN khả dụng trên Mac")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("Làm mới") {
                        remote.refreshInterfaces()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                if remote.interfaces.isEmpty {
                    Text("Không phát hiện IP mạng nội bộ (hãy bật Wi-Fi hoặc cắm cáp LAN).")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    ForEach(remote.interfaces) { iface in
                        HStack {
                            Text(iface.label)
                                .font(.caption)
                            Spacer()
                            Text("\(iface.ip):\(remote.activePort)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(12)
            .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private func speedStatBox(title: String, value: String, subtitle: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(color)
            Text(subtitle)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(Color.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Helpers

    private func formattedPIN(_ pin: String) -> String {
        guard pin.count == 6 else { return pin }
        return "\(pin.prefix(3)) \(pin.suffix(3))"
    }

    private func copyToClipboard(_ value: String, note: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copiedNote = note
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            if copiedNote == note { copiedNote = "" }
        }
    }

    private func pickFilesToShare() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Chia sẻ qua LAN"
        if panel.runModal() == .OK {
            remote.addSharedURLs(panel.urls)
        }
    }

    private func pickReceiveFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Chọn thư mục lưu file"
        if panel.runModal() == .OK, let url = panel.url {
            settings.remoteReceiveFolderPath = url.path
            remote.ensureReceiveFolderExists()
            remote.syncSharedState()
            remote.scanReceiveFolder()
        }
    }

    private func handleDropProviders(_ providers: [NSItemProvider]) {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            p.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var resolvedURL: URL?
                if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    resolvedURL = url
                }
                if let u = resolvedURL {
                    Task { @MainActor in
                        remote.addSharedURLs([u])
                    }
                }
            }
        }
    }
}
