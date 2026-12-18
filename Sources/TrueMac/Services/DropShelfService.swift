import Foundation
import AppKit
import UniformTypeIdentifiers
import ImageIO

struct ShelfItem: Identifiable, Equatable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let parentFolder: String
    let sizeBytes: Int64
    let isDirectory: Bool
    let isImage: Bool
}

@MainActor
final class DropShelfService: ObservableObject {
    @Published var items: [ShelfItem] = []
    @Published var thumbnails: [URL: NSImage] = [:]
    @Published var imageDimensions: [URL: String] = [:]
    @Published var previewItemID: UUID? = nil
    @Published var isDragHoveringDockBar: Bool = false
    @Published var isDragHoveringShelf: Bool = false
    @Published var isShelfVisible: Bool = false
    @Published var isInternalDragOutActive: Bool = false
    @Published var autoClearAfterDragOut: Bool = false
    @Published var statusMessage: String = ""
    @Published var statusIsError: Bool = false

    var onDiskSpaceChanged: (() -> Void)?
    var onExternalDragOutFinished: ((NSDragOperation) -> Void)?

    var totalSizeBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    var imageItems: [ShelfItem] {
        items.filter(\.isImage)
    }

    var previewItem: ShelfItem? {
        guard let id = previewItemID else { return nil }
        return items.first(where: { $0.id == id })
    }

    var validFileURLs: [URL] {
        items.map(\.url).filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    // MARK: - Add & Remove Items (Shelf Reference Only)

    @discardableResult
    func addURLs(_ urls: [URL]) -> Int {
        let fm = FileManager.default
        let homePath = fm.homeDirectoryForCurrentUser.path
        var existingPaths = Set(items.map { $0.url.standardizedFileURL.path })
        var addedCount = 0

        for rawURL in urls {
            guard rawURL.isFileURL else { continue }
            let url = rawURL.standardizedFileURL
            let path = url.path
            guard fm.fileExists(atPath: path), !existingPaths.contains(path) else { continue }
            existingPaths.insert(path)

            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .totalFileAllocatedSizeKey]
            let rv = try? url.resourceValues(forKeys: keys)
            let isDir = (rv?.isDirectory == true) && (rv?.isPackage != true)
            let immediateSize = isDir ? 0 : Int64(rv?.totalFileAllocatedSize ?? rv?.fileSize ?? 0)
            let parent = url.deletingLastPathComponent().path.replacingOccurrences(of: homePath, with: "~")
            let isImage = !isDir && (rv?.isPackage != true) && Self.isImageFile(url)

            let itemID = UUID()
            items.append(ShelfItem(
                id: itemID,
                url: url,
                name: url.lastPathComponent,
                parentFolder: parent,
                sizeBytes: immediateSize,
                isDirectory: isDir,
                isImage: isImage
            ))
            addedCount += 1

            if isImage {
                Task.detached(priority: .userInitiated) { [weak self] in
                    let (thumb, dims) = Self.loadThumbnailAndDimensions(for: url, maxPixelSize: 160)
                    await MainActor.run { [weak self] in
                        guard let self = self,
                              self.items.contains(where: { $0.id == itemID }) else { return }
                        if let thumb {
                            self.thumbnails[url] = thumb
                        }
                        if let dims {
                            self.imageDimensions[url] = dims
                        }
                    }
                }
            }

            // Compute folder/package size asynchronously without stalling drop UX
            if isDir || rv?.isPackage == true {
                Task.detached(priority: .utility) { [weak self] in
                    let computed = Self.computeFolderSize(at: url)
                    await MainActor.run { [weak self] in
                        guard let self = self,
                              let idx = self.items.firstIndex(where: { $0.id == itemID }) else { return }
                        let old = self.items[idx]
                        self.items[idx] = ShelfItem(
                            id: old.id,
                            url: old.url,
                            name: old.name,
                            parentFolder: old.parentFolder,
                            sizeBytes: computed,
                            isDirectory: old.isDirectory,
                            isImage: old.isImage
                        )
                    }
                }
            }
        }

        if addedCount > 0 {
            showStatus("Đã thêm \(addedCount) mục vào Ngăn chứa tạm (tổng \(items.count))", isError: false)
        }
        return addedCount
    }

    func removeItem(_ id: UUID) {
        items.removeAll { $0.id == id }
        syncAuxiliaryCaches()
    }

    func clearShelf() {
        items.removeAll()
        syncAuxiliaryCaches()
        showStatus("Đã làm trống ngăn chứa tạm (không xóa file gốc)", isError: false)
    }

    func pruneMissingFiles() {
        let fm = FileManager.default
        items.removeAll { !fm.fileExists(atPath: $0.url.path) }
        syncAuxiliaryCaches()
    }

    func handleDragOutCompleted(draggedURLs: [URL], operation: NSDragOperation) {
        isInternalDragOutActive = false
        pruneMissingFiles()
        guard operation != [] else { return }

        if autoClearAfterDragOut || operation == .move {
            let set = Set(draggedURLs.map { $0.standardizedFileURL.path })
            items.removeAll { set.contains($0.url.standardizedFileURL.path) }
            syncAuxiliaryCaches()
            if operation == .move {
                showStatus("Đã di chuyển \(draggedURLs.count) mục sang vị trí mới", isError: false)
            } else {
                showStatus("Đã thả \(draggedURLs.count) mục và tự dọn ngăn tạm", isError: false)
            }
        } else {
            showStatus("Đã kéo \(draggedURLs.count) mục sang ứng dụng khác", isError: false)
        }
        onExternalDragOutFinished?(operation)
    }

    // MARK: - Quick File Actions (Share / Copy / Move / Trash / Add)

    func addFilesViaPicker() {
        let panel = NSOpenPanel()
        panel.title = "Thêm tệp hoặc thư mục vào Ngăn chứa tạm"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            _ = addURLs(panel.urls)
        }
    }

    func copyAllToClipboard() {
        pruneMissingFiles()
        let urls = validFileURLs
        guard !urls.isEmpty else {
            showStatus("Ngăn chứa tạm đang trống", isError: true)
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        showStatus("Đã Copy \(urls.count) mục — nhấn ⌘V ở Finder/Zalo/Mail để dán!", isError: false)
    }

    func shareAll(from anchorView: NSView) {
        pruneMissingFiles()
        let urls = validFileURLs
        guard !urls.isEmpty else {
            showStatus("Ngăn chứa tạm đang trống", isError: true)
            return
        }
        let picker = NSSharingServicePicker(items: urls)
        picker.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
    }

    func copyAllToChosenFolder() {
        pruneMissingFiles()
        let urls = validFileURLs
        guard !urls.isEmpty else { return }

        guard let destFolder = pickDestinationFolder(
            title: "Chọn thư mục đích để SAO CHÉP \(urls.count) mục",
            prompt: "Sao chép vào đây"
        ) else { return }

        let fm = FileManager.default
        var okCount = 0
        var failCount = 0

        for src in urls {
            let target = uniqueDestinationURL(in: destFolder, fileName: src.lastPathComponent)
            do {
                try fm.copyItem(at: src, to: target)
                okCount += 1
            } catch {
                failCount += 1
            }
        }

        if okCount > 0 {
            let extra = failCount > 0 ? " (\(failCount) lỗi)" : ""
            showStatus("Đã sao chép \(okCount) mục vào \(destFolder.lastPathComponent)\(extra)", isError: false)
            onDiskSpaceChanged?()
        } else {
            showStatus("Không thể sao chép vào \(destFolder.lastPathComponent)", isError: true)
        }
    }

    func moveAllToChosenFolder() {
        pruneMissingFiles()
        let currentItems = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard !currentItems.isEmpty else { return }

        guard let destFolder = pickDestinationFolder(
            title: "Chọn thư mục đích để DI CHUYỂN \(currentItems.count) mục",
            prompt: "Di chuyển vào đây"
        ) else { return }

        let fm = FileManager.default
        var movedIDs = Set<UUID>()
        var failCount = 0

        for item in currentItems {
            // Skip if already inside destination folder
            if item.url.deletingLastPathComponent().standardizedFileURL == destFolder.standardizedFileURL {
                movedIDs.insert(item.id)
                continue
            }
            let target = uniqueDestinationURL(in: destFolder, fileName: item.url.lastPathComponent)
            do {
                try fm.moveItem(at: item.url, to: target)
                movedIDs.insert(item.id)
            } catch {
                failCount += 1
            }
        }

        items.removeAll { movedIDs.contains($0.id) }
        syncAuxiliaryCaches()
        if !movedIDs.isEmpty {
            let extra = failCount > 0 ? " (\(failCount) lỗi)" : ""
            showStatus("Đã di chuyển \(movedIDs.count) mục vào \(destFolder.lastPathComponent)\(extra)", isError: false)
            onDiskSpaceChanged?()
        } else {
            showStatus("Không thể di chuyển sang \(destFolder.lastPathComponent)", isError: true)
        }
    }

    func trashItemOnDisk(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        do {
            try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
            items.removeAll { $0.id == id }
            syncAuxiliaryCaches()
            showStatus("Đã đưa \"\(item.name)\" vào Thùng rác", isError: false)
            onDiskSpaceChanged?()
        } catch {
            showStatus("Không thể xóa \"\(item.name)\" (lỗi quyền truy cập)", isError: true)
        }
    }

    func trashAllOnDisk() {
        pruneMissingFiles()
        let targets = items
        guard !targets.isEmpty else { return }

        var trashedIDs = Set<UUID>()
        var freedBytes: Int64 = 0
        var failCount = 0

        for item in targets {
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                trashedIDs.insert(item.id)
                freedBytes += item.sizeBytes
            } catch {
                failCount += 1
            }
        }

        items.removeAll { trashedIDs.contains($0.id) }
        syncAuxiliaryCaches()
        if !trashedIDs.isEmpty {
            let extra = failCount > 0 ? " (\(failCount) lỗi)" : ""
            showStatus("Đã đưa \(trashedIDs.count) mục vào Thùng rác (\(Self.formatBytes(freedBytes)))\(extra)", isError: false)
            onDiskSpaceChanged?()
        } else {
            showStatus("Không thể đưa các tệp vào Thùng rác", isError: true)
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openItem(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func openPreview(for id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        previewItemID = id
    }

    func closePreview() {
        previewItemID = nil
    }

    func stepPreview(delta: Int) {
        let images = imageItems
        guard !images.isEmpty else {
            previewItemID = nil
            return
        }
        guard let currentID = previewItemID,
              let idx = images.firstIndex(where: { $0.id == currentID }) else {
            previewItemID = images.first?.id
            return
        }
        let nextIdx = (idx + delta + images.count) % images.count
        previewItemID = images[nextIdx].id
    }

    func copyImageToClipboard(_ item: ShelfItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        var objects: [NSPasteboardWriting] = [item.url as NSURL]
        if let img = NSImage(contentsOf: item.url) ?? thumbnails[item.url] {
            objects.insert(img, at: 0)
        }
        pb.writeObjects(objects)
        showStatus("Đã copy ảnh \"\(item.name)\" vào Clipboard", isError: false)
    }

    private func syncAuxiliaryCaches() {
        let activeURLs = Set(items.map(\.url))
        thumbnails = thumbnails.filter { activeURLs.contains($0.key) }
        imageDimensions = imageDimensions.filter { activeURLs.contains($0.key) }
        if let pid = previewItemID, !items.contains(where: { $0.id == pid }) {
            previewItemID = nil
        }
    }

    nonisolated static func isImageFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        if let ut = UTType(filenameExtension: ext), ut.conforms(to: .image) {
            return true
        }
        let extraExts: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tiff", "tif", "bmp", "svg", "icns", "avif", "raw", "dng", "cr2", "nef", "arw"]
        return extraExts.contains(ext)
    }

    nonisolated static func loadThumbnailAndDimensions(for url: URL, maxPixelSize: CGFloat = 160) -> (NSImage?, String?) {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        var dimsText: String? = nil

        if let src = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) {
            if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = props[kCGImagePropertyPixelWidth] as? Int,
               let h = props[kCGImagePropertyPixelHeight] as? Int,
               w > 0, h > 0 {
                let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
                // Swap W/H for rotated EXIF orientations 5...8
                if orientation >= 5 && orientation <= 8 {
                    dimsText = "\(h)×\(w)"
                } else {
                    dimsText = "\(w)×\(h)"
                }
            }

            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
            ]
            if let cgThumb = CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOpts as CFDictionary) {
                let nsThumb = NSImage(cgImage: cgThumb, size: NSSize(width: cgThumb.width, height: cgThumb.height))
                return (nsThumb, dimsText)
            }
        }

        // Fallback for SVG / vector / formats handled directly by NSImage
        if let fallback = NSImage(contentsOf: url) {
            let size = fallback.size
            if dimsText == nil && size.width > 0 && size.height > 0 {
                dimsText = "\(Int(size.width))×\(Int(size.height))"
            }
            return (fallback, dimsText)
        }
        return (nil, dimsText)
    }

    nonisolated static func loadPreviewImage(for url: URL, maxPixelSize: CGFloat = 1400) -> NSImage? {
        loadThumbnailAndDimensions(for: url, maxPixelSize: maxPixelSize).0
    }

    // MARK: - Helpers

    private func pickDestinationFolder(title: String, prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func uniqueDestinationURL(in folder: URL, fileName: String) -> URL {
        let fm = FileManager.default
        let initial = folder.appendingPathComponent(fileName)
        if !fm.fileExists(atPath: initial.path) {
            return initial
        }
        let ext = initial.pathExtension
        let base = initial.deletingPathExtension().lastPathComponent
        var idx = 2
        while true {
            let candidateName = ext.isEmpty ? "\(base) (\(idx))" : "\(base) (\(idx)).\(ext)"
            let candidate = folder.appendingPathComponent(candidateName)
            if !fm.fileExists(atPath: candidate.path) {
                return candidate
            }
            idx += 1
        }
    }

    private func showStatus(_ msg: String, isError: Bool) {
        statusMessage = msg
        statusIsError = isError
    }

    private nonisolated static func computeFolderSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: []) else {
            return 0
        }
        var total: Int64 = 0
        var count = 0
        while let obj = enumerator.nextObject() {
            count += 1
            if count > 25_000 { break } // Keep UI snappy even for massive folders
            guard let child = obj as? URL,
                  let rv = try? child.resourceValues(forKeys: keys),
                  rv.isSymbolicLink != true,
                  rv.isRegularFile == true else { continue }
            total += Int64(rv.totalFileAllocatedSize ?? rv.fileSize ?? 0)
        }
        return total
    }
}
