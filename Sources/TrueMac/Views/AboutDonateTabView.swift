import SwiftUI
import AppKit

struct AboutDonateTabView: View {
    @ObservedObject var updater: AppUpdateService
    @State private var copiedAccount: Bool = false

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd/MM/yyyy HH:mm"
        return df
    }()

    private let appVersion: String = {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }()

    private var qrImage: NSImage? {
        if let url = Bundle.main.url(forResource: "donate-qr", withExtension: "jpg"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // 1. App Info Card
                HStack(spacing: 12) {
                    if let appIcon = NSApp.applicationIconImage {
                        Image(nsImage: appIcon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 54, height: 54)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(colors: [.cyan, .blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 48, height: 48)
                            Image(systemName: "macstudio.fill")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("True Mac")
                                .font(.title3.weight(.bold))
                            Text("v\(appVersion)")
                                .font(.caption2.monospaced().weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.18), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                        Text("Liquid Glass Dock Bar • Giám sát phần cứng • Màn hình HiDPI • Quạt AppleSMC • Bộ gõ Simple Telex")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                }
                .padding(12)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))

                // 1.5 GitHub Releases Update Checker Card
                updateCheckerCard

                // 2. Contact & Links Card
                VStack(alignment: .leading, spacing: 8) {
                    Label("Tác giả & Liên hệ", systemImage: "person.crop.circle.badge.checkmark")
                        .font(.subheadline.weight(.semibold))

                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Nguyễn Thanh Lâm")
                                .font(.callout.weight(.semibold))
                            Text("Miễn phí & Mã nguồn mở (MIT) • macOS 14+ (Apple Silicon & Intel)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }

                    HStack(spacing: 8) {
                        Button {
                            openURL("https://www.facebook.com/cpi.tl")
                        } label: {
                            Label("Facebook", systemImage: "message.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .controlSize(.small)

                        Button {
                            openURL("https://truemac.pages.dev")
                        } label: {
                            Label("Website", systemImage: "globe")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button {
                            openURL("https://github.com/motminhemchaphet/TrueMac")
                        } label: {
                            Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(12)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))

                // 3. Donate / VietQR Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Ủng hộ phát triển (Donate)", systemImage: "heart.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.pink)
                        Spacer()
                        Text("VietQR • Napas 247")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    Text("True Mac hoàn toàn miễn phí và không quảng cáo. Nếu ứng dụng hữu ích cho công việc hàng ngày của bạn, bạn có thể mời tác giả một ly cà phê để tiếp tục duy trì & nâng cấp dự án!")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(alignment: .center, spacing: 14) {
                        if let img = qrImage {
                            Image(nsImage: img)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 170)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.primary.opacity(0.12), lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            infoRow(title: "Ngân hàng", value: "Techcombank")
                            infoRow(title: "Chủ tài khoản", value: "NGUYEN THANH LAM")
                            infoRow(title: "Số tài khoản", value: "1903 5456 2920 10", mono: true)

                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString("19035456292010", forType: .string)
                                copiedAccount = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                    copiedAccount = false
                                }
                            } label: {
                                Label(copiedAccount ? "Đã sao chép STK ✓" : "Sao chép số tài khoản", systemImage: copiedAccount ? "checkmark.circle.fill" : "doc.on.doc")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(copiedAccount ? .green : .pink)
                            .controlSize(.small)
                            .padding(.top, 4)

                            Text("Mở app ngân hàng bất kỳ trên điện thoại và quét mã QR bên cạnh.")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
                .background(Color.pink.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.pink.opacity(0.20), lineWidth: 1)
                )
            }
            .padding(14)
        }
    }

    private func infoRow(title: String, value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(mono ? .system(.callout, design: .monospaced).weight(.bold) : .callout.weight(.semibold))
                .textSelection(.enabled)
        }
    }

    private var updateCheckerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Cập nhật ứng dụng (GitHub Releases)", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.blue)
                Spacer()

                if case .checking = updater.state {
                    ProgressView().controlSize(.small)
                } else if case .downloading = updater.state {
                    ProgressView().controlSize(.small)
                }

                Button {
                    updater.checkForUpdates()
                } label: {
                    Label("Kiểm tra bản mới", systemImage: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .controlSize(.small)
                .disabled({
                    if case .checking = updater.state { return true }
                    if case .downloading = updater.state { return true }
                    return false
                }())
            }

            switch updater.state {
            case .idle:
                Text("So sánh trực tiếp với bản phát hành mới nhất tại github.com/motminhemchaphet/TrueMac.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

            case .checking:
                Text("Đang kiểm tra phiên bản mới từ GitHub Releases...")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            case .upToDate(let tag, let assetDate):
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Bạn đang dùng bản mới nhất (\(tag))!")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                        if let dt = assetDate {
                            Text("Bản phát hành gần nhất cập nhật lúc \(Self.dateFormatter.string(from: dt))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Xem Releases") {
                        updater.openReleasesPage()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

            case .updateAvailable(let tag, let notes, let sizeBytes):
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.orange)
                        Text("Có bản cập nhật mới: \(tag)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.orange)
                        if sizeBytes > 0 {
                            Text("(\(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !notes.isEmpty {
                        Text(notes)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    HStack(spacing: 8) {
                        Button {
                            updater.downloadAndInstallLatest()
                        } label: {
                            Label("Tải & Cập nhật tự động", systemImage: "arrow.down.circle.fill")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.small)

                        Button("Mở trang GitHub Releases") {
                            updater.openReleasesPage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

            case .downloading(let progressText):
                Text(progressText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.blue)

            case .error(let msg):
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(msg)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Mở GitHub") {
                        updater.openReleasesPage()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
    }

    private func openURL(_ raw: String) {
        if let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
        }
    }
}
