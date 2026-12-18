import SwiftUI
import AppKit

// MARK: - Native AppKit Multi-File Drag Source (Supports dragging 1 OR ALL files together!)

private final class MultiFileDragSourceNSView: NSView, NSDraggingSource {
    var urlsProvider: () -> [URL] = { [] }
    var onDragStarted: () -> Void = {}
    var onDragCompleted: ([URL], NSDragOperation) -> Void = { _, _ in }

    private var mouseDownEvent: NSEvent?
    private var mouseDownPoint: NSPoint = .zero
    private var activeDraggedURLs: [URL] = []

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownEvent = event
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startEvent = mouseDownEvent else { return }
        let currentPt = convert(event.locationInWindow, from: nil)
        guard hypot(currentPt.x - mouseDownPoint.x, currentPt.y - mouseDownPoint.y) >= 4.0 else { return }

        let urls = urlsProvider().filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }

        mouseDownEvent = nil
        activeDraggedURLs = urls
        onDragStarted()

        var draggingItems: [NSDraggingItem] = []
        for (idx, url) in urls.enumerated() {
            let nsURL = url as NSURL
            let item = NSDraggingItem(pasteboardWriter: nsURL)

            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 44, height: 44)
            let offset = CGFloat(min(idx, 4)) * 5.0
            let frame = NSRect(
                x: currentPt.x - 22 + offset,
                y: currentPt.y - 22 - offset,
                width: 44,
                height: 44
            )
            item.setDraggingFrame(frame, contents: icon)
            draggingItems.append(item)
        }

        let session = beginDraggingSession(with: draggingItems, event: startEvent, source: self)
        session.draggingFormation = urls.count > 1 ? .pile : .none
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownEvent = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return [.copy, .move, .link, .generic]
        case .withinApplication:
            return [.copy, .move]
        @unknown default:
            return [.copy, .move]
        }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let urls = activeDraggedURLs
        activeDraggedURLs = []
        DispatchQueue.main.async { [onDragCompleted] in
            onDragCompleted(urls, operation)
        }
    }
}

/// Overlay that turns any SwiftUI handle/row into a genuine multi-file AppKit `NSDraggingSource`.
private struct NativeMultiFileDragOverlay: NSViewRepresentable {
    let urls: [URL]
    let onDragStarted: () -> Void
    let onDragCompleted: ([URL], NSDragOperation) -> Void

    func makeNSView(context: Context) -> MultiFileDragSourceNSView {
        let v = MultiFileDragSourceNSView()
        v.urlsProvider = { urls }
        v.onDragStarted = onDragStarted
        v.onDragCompleted = onDragCompleted
        return v
    }

    func updateNSView(_ nsView: MultiFileDragSourceNSView, context: Context) {
        nsView.urlsProvider = { urls }
        nsView.onDragStarted = onDragStarted
        nsView.onDragCompleted = onDragCompleted
    }
}

/// Native button anchor for presenting `NSSharingServicePicker` (AirDrop, Mail, Messages, etc.).
private struct NativeShareButton: NSViewRepresentable {
    let title: String
    let isEnabled: Bool
    let onShare: (NSView) -> Void

    final class Coordinator: NSObject {
        var onShare: (NSView) -> Void
        init(onShare: @escaping (NSView) -> Void) { self.onShare = onShare }
        @objc func clicked(_ sender: NSButton) {
            onShare(sender)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onShare: onShare)
    }

    func makeNSView(context: Context) -> NSButton {
        let btn = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.clicked(_:)))
        btn.bezelStyle = .rounded
        btn.controlSize = .small
        btn.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: "Chia sẻ")
        btn.imagePosition = .imageLeading
        btn.isEnabled = isEnabled
        return btn
    }

    func updateNSView(_ nsView: NSButton, context: Context) {
        context.coordinator.onShare = onShare
        nsView.title = title
        nsView.isEnabled = isEnabled
    }
}

// MARK: - Floating Drop Shelf View ("Ngăn chứa tạm")

struct DropShelfView: View {
    @ObservedObject var shelf: DropShelfService
    @ObservedObject var settings: AppSettings
    var onClose: () -> Void

    @State private var showTrashAllConfirm: Bool = false

    private var isLightTheme: Bool {
        settings.dockBarTheme == .frostedLight
    }

    private var primaryText: Color {
        isLightTheme ? Color.black.opacity(0.90) : Color.white.opacity(0.95)
    }

    private var secondaryText: Color {
        isLightTheme ? Color.black.opacity(0.55) : Color.white.opacity(0.62)
    }

    var body: some View {
        VStack(spacing: 0) {
            // 1. Header Bar (draggable window handle)
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 26, height: 26)
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text("Ngăn chứa tạm")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(primaryText)
                        if !shelf.items.isEmpty {
                            Text("\(shelf.items.count) mục • \(DropShelfService.formatBytes(shelf.totalSizeBytes))")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.cyan.opacity(0.22), in: Capsule())
                                .foregroundStyle(isLightTheme ? .blue : .cyan)
                        }
                    }
                    Text("Kéo file từ nhiều nơi vào đây • Kéo ra app khác bất cứ lúc nào")
                        .font(.system(size: 9.5))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }

                Spacer()

                Button {
                    shelf.addFilesViaPicker()
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .frame(width: 22, height: 22)
                        .background(primaryText.opacity(0.10), in: Circle())
                        .foregroundStyle(primaryText)
                }
                .buttonStyle(.plain)
                .help("Chọn thêm tệp / thư mục từ Finder")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .frame(width: 22, height: 22)
                        .background(primaryText.opacity(0.10), in: Circle())
                        .foregroundStyle(secondaryText)
                }
                .buttonStyle(.plain)
                .help("Ẩn ngăn chứa tạm (vẫn giữ nguyên danh sách file)")
            }
            .padding(.horizontal, 12)
            .padding(.top, 11)
            .padding(.bottom, 9)

            Divider().opacity(0.45)

            // 2. Drag-All Multi-File Handle (when items exist)
            if !shelf.items.isEmpty {
                dragAllBanner
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
            }

            // 3. Status Feedback Toast
            if !shelf.statusMessage.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: shelf.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(shelf.statusIsError ? .orange : .green)
                    Text(shelf.statusMessage)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(primaryText)
                        .lineLimit(2)
                    Spacer()
                    Button {
                        shelf.statusMessage = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background((shelf.statusIsError ? Color.orange : Color.green).opacity(0.16), in: RoundedRectangle(cornerRadius: 8))
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }

            // 4. Main Drop Area / File List
            if shelf.items.isEmpty {
                emptyDropZone
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(shelf.items) { item in
                            shelfItemRow(item)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 230)
            }

            // 5. Action Buttons & Footer
            if !shelf.items.isEmpty {
                Divider().opacity(0.45).padding(.top, 4)

                // Quick actions: Share / Copy (Cmd+V) / Copy To / Move To / Trash
                VStack(spacing: 7) {
                    HStack(spacing: 6) {
                        NativeShareButton(title: "Chia sẻ", isEnabled: !shelf.items.isEmpty) { anchor in
                            shelf.shareAll(from: anchor)
                        }
                        .frame(height: 24)

                        Button {
                            shelf.copyAllToClipboard()
                        } label: {
                            Label("Copy", systemImage: "doc.on.clipboard")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Sao chép toàn bộ tệp vào Clipboard để nhấn ⌘V ở Finder / Zalo / Mail")

                        Button {
                            shelf.copyAllToChosenFolder()
                        } label: {
                            Label("Chép tới...", systemImage: "folder.badge.plus")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Sao chép toàn bộ tệp sang thư mục khác")

                        Button {
                            shelf.moveAllToChosenFolder()
                        } label: {
                            Label("Di chuyển", systemImage: "arrow.right.doc.on.clipboard")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Di chuyển toàn bộ tệp sang thư mục khác")

                        Button {
                            showTrashAllConfirm = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Đưa toàn bộ tệp trong ngăn vào Thùng rác macOS")
                    }

                    HStack {
                        Toggle("Tự dọn sau khi kéo đi", isOn: $shelf.autoClearAfterDragOut)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 10))
                            .foregroundStyle(secondaryText)

                        Toggle("Tự bật/thu khi kéo file", isOn: $settings.dropShelfAutoRevealOnDrag)
                            .toggleStyle(.checkbox)
                            .font(.system(size: 10))
                            .foregroundStyle(secondaryText)
                            .help("Lắc nhẹ chuột hoặc chạm cạnh màn hình khi đang kéo file từ Finder để tự mở ngăn tạm, và tự thu gọn sau khi thả xong")

                        Spacer()

                        Button {
                            shelf.clearShelf()
                        } label: {
                            Text("Làm trống")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plain)
                        .help("Chỉ gỡ khỏi ngăn tạm, không xóa file gốc trên máy")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
        }
        .frame(width: 404)
        .background(glassBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    shelf.isDragHoveringShelf
                        ? AnyShapeStyle(LinearGradient(colors: [.cyan, .blue, .purple], startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(LinearGradient(colors: [Color.white.opacity(isLightTheme ? 0.75 : 0.34), Color.white.opacity(0.10)], startPoint: .top, endPoint: .bottom)),
                    lineWidth: shelf.isDragHoveringShelf ? 2.5 : 1.0
                )
        )
        .shadow(color: .black.opacity(isLightTheme ? 0.18 : 0.38), radius: 16, x: 0, y: 8)
        .padding(10)
        .alert("Đưa tất cả tệp trong ngăn vào Thùng rác?", isPresented: $showTrashAllConfirm) {
            Button("Hủy", role: .cancel) {}
            Button("Đưa vào Thùng rác (\(shelf.items.count) mục)", role: .destructive) {
                shelf.trashAllOnDisk()
            }
        } message: {
            Text("Sẽ chuyển \(shelf.items.count) tệp/thư mục gốc (\(DropShelfService.formatBytes(shelf.totalSizeBytes))) vào Thùng rác macOS. Bạn vẫn có thể khôi phục từ Thùng rác.")
        }
    }

    // MARK: - Subviews

    private var dragAllBanner: some View {
        ZStack {
            HStack(spacing: 10) {
                // Stacked miniature file icons
                ZStack(alignment: .leading) {
                    ForEach(Array(shelf.items.prefix(3).enumerated()), id: \.element.id) { idx, item in
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                            .resizable()
                            .frame(width: 28, height: 28)
                            .offset(x: CGFloat(idx) * 10)
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    }
                }
                .frame(width: CGFloat(min(shelf.items.count, 3) - 1) * 10 + 30, height: 30, alignment: .leading)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Kéo cả ngăn (\(shelf.items.count) mục) sang app khác")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Giữ & kéo thanh này vào Finder, Zalo, Mail, Chrome, AirDrop...")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "hand.draw.fill")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(
                LinearGradient(
                    colors: [Color.blue.opacity(0.85), Color.indigo.opacity(0.85), Color.purple.opacity(0.80)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.9)
            )

            // Native multi-file drag source directly over the banner!
            NativeMultiFileDragOverlay(
                urls: shelf.validFileURLs,
                onDragStarted: {
                    shelf.isInternalDragOutActive = true
                },
                onDragCompleted: { urls, op in
                    shelf.handleDragOutCompleted(draggedURLs: urls, operation: op)
                }
            )
        }
        .frame(height: 48)
        .help("Giữ chuột và kéo để thả toàn bộ \(shelf.items.count) mục vào bất kỳ ứng dụng nào")
    }

    private var emptyDropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: shelf.isDragHoveringShelf ? "arrow.down.doc.fill" : "tray.and.arrow.down")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(shelf.isDragHoveringShelf ? .cyan : secondaryText)
                .scaleEffect(shelf.isDragHoveringShelf ? 1.12 : 1.0)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: shelf.isDragHoveringShelf)

            Text(shelf.isDragHoveringShelf ? "Thả vào đây để giữ tạm!" : "Kéo thả tệp / thư mục vào đây")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primaryText)

            Text("Gom nhiều file từ các thư mục khác nhau, hoặc lắc nhẹ chuột / đưa ra cạnh màn hình khi đang kéo file từ Finder để ngăn tạm tự bật ra.")
                .font(.caption2)
                .foregroundStyle(secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)

            Button {
                shelf.addFilesViaPicker()
            } label: {
                Label("Hoặc chọn tệp từ Finder...", systemImage: "plus.circle")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    shelf.isDragHoveringShelf ? Color.cyan : primaryText.opacity(0.18),
                    style: StrokeStyle(lineWidth: shelf.isDragHoveringShelf ? 2.0 : 1.2, dash: [6, 4])
                )
                .background(
                    (shelf.isDragHoveringShelf ? Color.cyan.opacity(0.12) : primaryText.opacity(0.03))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                )
        )
        .padding(12)
    }

    private func shelfItemRow(_ item: ShelfItem) -> some View {
        HStack(spacing: 8) {
            // Left draggable portion (icon + filename + path)
            ZStack {
                HStack(spacing: 8) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                        .resizable()
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 4) {
                            Text(item.parentFolder)
                                .font(.system(size: 9.5))
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                                .truncationMode(.head)
                            if item.sizeBytes > 0 {
                                Text("• \(DropShelfService.formatBytes(item.sizeBytes))")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(secondaryText)
                            } else if item.isDirectory {
                                Text("• Thư mục")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(secondaryText)
                            }
                        }
                    }

                    Spacer(minLength: 4)
                }

                // Individual native drag source for dragging just this 1 file out!
                NativeMultiFileDragOverlay(
                    urls: [item.url],
                    onDragStarted: {
                        shelf.isInternalDragOutActive = true
                    },
                    onDragCompleted: { urls, op in
                        shelf.handleDragOutCompleted(draggedURLs: urls, operation: op)
                    }
                )
            }
            .frame(maxWidth: .infinity)
            .help("Kéo mục này sang ứng dụng khác")

            // Right utility buttons (Finder, Trash, Remove from shelf)
            HStack(spacing: 4) {
                Button {
                    shelf.revealInFinder(item.url)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5))
                        .foregroundStyle(secondaryText)
                        .frame(width: 22, height: 22)
                        .background(primaryText.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Mở vị trí file trong Finder")

                Button {
                    shelf.trashItemOnDisk(item.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.red.opacity(0.85))
                        .frame(width: 22, height: 22)
                        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Đưa file này vào Thùng rác macOS")

                Button {
                    shelf.removeItem(item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(secondaryText)
                        .frame(width: 22, height: 22)
                        .background(primaryText.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("Gỡ khỏi ngăn tạm (không xóa file gốc)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(primaryText.opacity(isLightTheme ? 0.05 : 0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var glassBackground: some View {
        ZStack {
            NativeGlassBackground(theme: settings.dockBarTheme)
            switch settings.dockBarTheme {
            case .frostedLight:
                Color.white.opacity(0.72)
            case .darkObsidian:
                Color(red: 0.06, green: 0.07, blue: 0.11).opacity(0.88)
            case .vibrantNeon:
                LinearGradient(
                    colors: [
                        Color(red: 0.09, green: 0.11, blue: 0.22).opacity(0.84),
                        Color(red: 0.13, green: 0.07, blue: 0.20).opacity(0.88)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .liquidGlass:
                Color(red: 0.09, green: 0.11, blue: 0.16).opacity(0.70)
            }
        }
    }
}
