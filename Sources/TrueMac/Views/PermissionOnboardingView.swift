import SwiftUI

struct PermissionOnboardingView: View {
    @ObservedObject var vietnameseInput: VietnameseInputService
    @ObservedObject var dockService: DockMinimizeService
    var onContinue: () -> Void

    private var allReady: Bool {
        vietnameseInput.isAccessibilityGranted && vietnameseInput.isTapRunning
    }

    var body: some View {
        VStack(spacing: 16) {
            // Header
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [.blue, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 56, height: 56)
                    Image(systemName: "macstudio.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.white)
                }
                .shadow(color: .blue.opacity(0.35), radius: 10, y: 4)

                Text("Chào mừng đến với True Mac")
                    .font(.title2.weight(.bold))

                Text("True Mac chỉ cần duy nhất 1 quyền Trợ năng (Accessibility) để kích hoạt bộ gõ Tiếng Việt Simple Telex, nhấn icon Dock thu nhỏ app và tự động canh thẳng hàng với thanh Dock macOS.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Single Clean Accessibility Permission Row
            HStack(spacing: 12) {
                Image(systemName: vietnameseInput.isAccessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(vietnameseInput.isAccessibilityGranted ? .green : .orange)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Trợ năng (Accessibility)")
                            .font(.subheadline.weight(.semibold))
                        Text(vietnameseInput.isAccessibilityGranted ? "Đã cấp" : "Chưa cấp")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background((vietnameseInput.isAccessibilityGranted ? Color.green : Color.orange).opacity(0.18), in: Capsule())
                            .foregroundStyle(vietnameseInput.isAccessibilityGranted ? .green : .orange)
                    }
                    Text("Bật công tắc True Mac trong Cài đặt hệ thống → Quyền riêng tư & Bảo mật → Trợ năng (Accessibility), sau đó bấm Khởi động lại.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Button("Mở Accessibility") {
                    vietnameseInput.requestAccessibilityPermission()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(12)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))

            // Actions bar
            HStack(spacing: 8) {
                Button("Xóa quyền cũ & Cấp lại") {
                    vietnameseInput.resetStalePermissionsAndPrompt()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Dùng nếu bạn vừa cập nhật True Mac và công tắc cũ trong Accessibility vẫn đang bật nhưng app chưa nhận")

                Button("Mở file .app") {
                    vietnameseInput.revealAppInFinder()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Mở vị trí TrueMac.app trong Finder")

                Spacer()

                if allReady {
                    Button("Bắt đầu sử dụng") {
                        onContinue()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                } else {
                    Button("Khởi động lại True Mac") {
                        vietnameseInput.relaunchApp()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)

                    Button("Để sau") {
                        onContinue()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 490)
        .onChange(of: allReady) { _, ready in
            if ready {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    onContinue()
                }
            }
        }
    }
}
