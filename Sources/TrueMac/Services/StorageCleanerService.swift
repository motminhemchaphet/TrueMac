import Foundation
import AppKit
import CryptoKit

enum StorageToolMode: String, CaseIterable, Identifiable {
    case junk = "Dọn rác"
    case largeFiles = "File lớn"
    case duplicates = "Trùng lặp"
    case speedTest = "Tốc độ"
    case uninstaller = "Gỡ App"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .junk: return "sparkles"
        case .largeFiles: return "doc.badge.arrow.up"
        case .duplicates: return "doc.on.doc"
        case .speedTest: return "speedometer"
        case .uninstaller: return "xmark.app.fill"
        }
    }
}

struct InstalledAppEntry: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let appSizeBytes: Int64
}

enum AppLeftoverCategory: String, CaseIterable, Identifiable, Sendable {
    case appBundle = "Ứng dụng (.app)"
    case appSupport = "Application Support"
    case caches = "Caches"
    case preferences = "Preferences"
    case containers = "Containers"
    case savedState = "Saved State"
    case logs = "Logs"
    case launchAgents = "LaunchAgents"
    case other = "Tệp liên quan khác"

    var id: String { rawValue }
}

struct AppLeftoverItem: Identifiable, Sendable {
    let id: UUID
    let category: AppLeftoverCategory
    let name: String
    let url: URL
    let sizeBytes: Int64
    var isSelected: Bool
}

enum JunkCategoryKind: String, CaseIterable, Identifiable, Sendable {
    case appCaches = "Bộ nhớ đệm ứng dụng (User Caches)"
    case browserCaches = "Cache trình duyệt (Chrome, Brave, Edge, Arc...)"
    case devCaches = "Cache lập trình (Xcode, SwiftPM, Brew, npm, pip)"
    case logs = "Nhật ký & Báo cáo lỗi (Logs & Crash Reports)"
    case trash = "Thùng rác macOS (Trash)"
    case oldInstallers = "Bộ cài .dmg / .pkg trong Downloads"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appCaches: return "square.stack.3d.up.fill"
        case .browserCaches: return "globe"
        case .devCaches: return "hammer.fill"
        case .logs: return "doc.text.fill"
        case .trash: return "trash.fill"
        case .oldInstallers: return "shippingbox.fill"
        }
    }

    var shortName: String {
        switch self {
        case .appCaches: return "Cache ứng dụng"
        case .browserCaches: return "Cache trình duyệt"
        case .devCaches: return "Cache lập trình"
        case .logs: return "Logs & Crash"
        case .trash: return "Thùng rác"
        case .oldInstallers: return "Bộ cài .dmg/.pkg"
        }
    }
}

struct JunkItem: Identifiable, Sendable {
    let id: UUID
    let category: JunkCategoryKind
    let name: String
    let url: URL
    let sizeBytes: Int64
    let moveToTrashInsteadOfDelete: Bool
    var isSelected: Bool
}

struct LargeFileItem: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let directoryPath: String
    let sizeBytes: Int64
    let modifiedDate: Date?
    var isSelected: Bool
}

struct DuplicateFileEntry: Identifiable, Sendable {
    let id: UUID
    let url: URL
    let name: String
    let directoryPath: String
    let sizeBytes: Int64
    let modifiedDate: Date?
    let isOriginal: Bool
    var isSelected: Bool
}

struct DuplicateGroup: Identifiable, Sendable {
    let id: String // SHA-256 hex digest
    let fileSize: Int64
    var files: [DuplicateFileEntry]

    var wastedBytes: Int64 {
        fileSize * Int64(max(0, files.count - 1))
    }
}

enum ScanScopePreset: String, CaseIterable, Identifiable, Sendable {
    case home = "Thư mục Home (~)"
    case downloads = "Downloads"
    case desktop = "Desktop"
    case documents = "Documents"
    case pictures = "Pictures"
    case movies = "Movies"
    case custom = "Thư mục tùy chọn"

    var id: String { rawValue }

    func resolvedURL(customURL: URL?) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch self {
        case .home: return home
        case .downloads: return home.appendingPathComponent("Downloads")
        case .desktop: return home.appendingPathComponent("Desktop")
        case .documents: return home.appendingPathComponent("Documents")
        case .pictures: return home.appendingPathComponent("Pictures")
        case .movies: return home.appendingPathComponent("Movies")
        case .custom: return customURL ?? home
        }
    }
}

@MainActor
final class StorageCleanerService: ObservableObject {
    // System Junk state
    @Published var junkItems: [JunkItem] = []
    @Published var isScanningJunk: Bool = false
    @Published var isCleaningJunk: Bool = false
    @Published var junkHasScanned: Bool = false
    @Published var junkStatusText: String = ""

    // Large Files state
    @Published var largeFiles: [LargeFileItem] = []
    @Published var isScanningLarge: Bool = false
    @Published var largeHasScanned: Bool = false
    @Published var largeStatusText: String = ""
    @Published var largeScope: ScanScopePreset = .home
    @Published var largeCustomFolder: URL? = nil
    @Published var largeMinSizeMB: Int = 100

    // Duplicate Files state
    @Published var duplicateGroups: [DuplicateGroup] = []
    @Published var isScanningDuplicates: Bool = false
    @Published var duplicatesHasScanned: Bool = false
    @Published var duplicateStatusText: String = ""
    @Published var duplicateScope: ScanScopePreset = .downloads
    @Published var duplicateCustomFolder: URL? = nil
    @Published var duplicateMinSizeKB: Int = 1024 // 1 MB default for instant results

    // App Uninstaller state (AppCleaner style)
    @Published var installedApps: [InstalledAppEntry] = []
    @Published var isLoadingApps: Bool = false
    @Published var hasLoadedApps: Bool = false
    @Published var selectedUninstallApp: InstalledAppEntry? = nil
    @Published var leftoverItems: [AppLeftoverItem] = []
    @Published var isScanningLeftovers: Bool = false
    @Published var isUninstallingApp: Bool = false
    @Published var isTargetedForAppDrop: Bool = false

    // Last action feedback
    @Published var lastActionMessage: String = ""
    @Published var lastActionIsError: Bool = false

    var onDiskSpaceChanged: (() -> Void)?

    private var junkTask: Task<Void, Never>?
    private var largeTask: Task<Void, Never>?
    private var duplicateTask: Task<Void, Never>?
    private var uninstallerScanTask: Task<Void, Never>?

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    // MARK: - Computed Summaries

    var totalJunkBytes: Int64 {
        junkItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedJunkBytes: Int64 {
        junkItems.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedJunkCount: Int {
        junkItems.filter(\.isSelected).count
    }

    var totalLargeBytes: Int64 {
        largeFiles.reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedLargeBytes: Int64 {
        largeFiles.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedLargeCount: Int {
        largeFiles.filter(\.isSelected).count
    }

    var totalDuplicateWastedBytes: Int64 {
        duplicateGroups.reduce(0) { $0 + $1.wastedBytes }
    }

    var selectedDuplicateBytes: Int64 {
        duplicateGroups.flatMap(\.files).filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedDuplicateCount: Int {
        duplicateGroups.flatMap(\.files).filter(\.isSelected).count
    }

    var selectedLeftoverBytes: Int64 {
        leftoverItems.filter(\.isSelected).reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedLeftoverCount: Int {
        leftoverItems.filter(\.isSelected).count
    }

    // MARK: - Cancel Active Tasks

    func cancelJunkScan() {
        junkTask?.cancel()
        junkTask = nil
        isScanningJunk = false
        junkStatusText = "Đã hủy quét rác."
    }

    func cancelLargeScan() {
        largeTask?.cancel()
        largeTask = nil
        isScanningLarge = false
        largeStatusText = "Đã hủy quét file lớn."
    }

    func cancelDuplicateScan() {
        duplicateTask?.cancel()
        duplicateTask = nil
        isScanningDuplicates = false
        duplicateStatusText = "Đã hủy tìm file trùng lặp."
    }

    // MARK: - 1. System Junk Scan & Clean

    func scanSystemJunk() {
        junkTask?.cancel()
        isScanningJunk = true
        lastActionMessage = ""
        junkStatusText = "Đang quét bộ nhớ đệm, logs & thùng rác..."

        junkTask = Task.detached(priority: .userInitiated) { [weak self] in
            let found = Self.performJunkScan()
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.junkItems = found
                self.isScanningJunk = false
                self.junkHasScanned = true
                if found.isEmpty {
                    self.junkStatusText = "Hệ thống đang rất sạch — không tìm thấy mục rác đáng kể."
                } else {
                    let total = found.reduce(Int64(0)) { $0 + $1.sizeBytes }
                    self.junkStatusText = "Tìm thấy \(found.count) mục rác (\(Self.formatBytes(total)))."
                }
            }
        }
    }

    func toggleJunkCategory(_ category: JunkCategoryKind, selected: Bool) {
        for idx in junkItems.indices where junkItems[idx].category == category {
            junkItems[idx].isSelected = selected
        }
    }

    func toggleJunkItem(_ id: UUID) {
        if let idx = junkItems.firstIndex(where: { $0.id == id }) {
            junkItems[idx].isSelected.toggle()
        }
    }

    func cleanSelectedJunk() {
        let targets = junkItems.filter(\.isSelected)
        guard !targets.isEmpty, !isCleaningJunk else { return }

        isCleaningJunk = true
        lastActionMessage = ""
        lastActionIsError = false

        Task.detached(priority: .userInitiated) { [weak self] in
            let fm = FileManager.default
            var freedBytes: Int64 = 0
            var cleanedIDs = Set<UUID>()
            var skippedCount = 0

            for item in targets {
                if item.moveToTrashInsteadOfDelete {
                    do {
                        try fm.trashItem(at: item.url, resultingItemURL: nil)
                        freedBytes += item.sizeBytes
                        cleanedIDs.insert(item.id)
                    } catch {
                        skippedCount += 1
                    }
                } else {
                    // For directory caches/logs, remove contents inside if root dir is protected, else remove item itself
                    do {
                        try fm.removeItem(at: item.url)
                        freedBytes += item.sizeBytes
                        cleanedIDs.insert(item.id)
                    } catch {
                        // Fallback: delete individual children inside directory (skips locked files gracefully)
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: item.url.path, isDirectory: &isDir), isDir.boolValue,
                           let children = try? fm.contentsOfDirectory(at: item.url, includingPropertiesForKeys: nil) {
                            var subFreed: Int64 = 0
                            for child in children {
                                let childSize = Self.directoryOrFileSize(at: child)
                                if (try? fm.removeItem(at: child)) != nil {
                                    subFreed += childSize
                                }
                            }
                            if subFreed > 0 {
                                freedBytes += subFreed
                                cleanedIDs.insert(item.id)
                            } else {
                                skippedCount += 1
                            }
                        } else {
                            skippedCount += 1
                        }
                    }
                }
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.junkItems.removeAll { cleanedIDs.contains($0.id) }
                self.isCleaningJunk = false
                if freedBytes > 0 {
                    let extra = skippedCount > 0 ? " (\(skippedCount) mục đang dùng nên bỏ qua)" : ""
                    self.lastActionMessage = "Đã dọn sạch \(cleanedIDs.count) mục — giải phóng \(Self.formatBytes(freedBytes))\(extra)"
                    self.lastActionIsError = false
                } else {
                    self.lastActionMessage = "Không thể dọn các mục đang được hệ thống sử dụng (\(skippedCount) mục)."
                    self.lastActionIsError = true
                }
                self.onDiskSpaceChanged?()
            }
        }
    }

    // MARK: - 2. Large Files Finder

    func scanLargeFiles() {
        largeTask?.cancel()
        isScanningLarge = true
        lastActionMessage = ""
        let rootURL = largeScope.resolvedURL(customURL: largeCustomFolder)
        let minBytes = Int64(max(10, largeMinSizeMB)) * 1_048_576
        largeStatusText = "Đang quét file ≥ \(largeMinSizeMB) MB trong \(rootURL.lastPathComponent)..."

        largeTask = Task.detached(priority: .userInitiated) { [weak self] in
            let progressHandler: @Sendable (String) -> Void = { [weak self] msg in
                Task { @MainActor [weak self] in
                    self?.largeStatusText = msg
                }
            }
            let outcome = Self.scanLargeFilesSync(
                rootURL: rootURL,
                minBytes: minBytes,
                onProgress: progressHandler
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isScanningLarge = false
                if let errorMsg = outcome.errorMessage {
                    self.largeStatusText = errorMsg
                    return
                }
                self.largeFiles = outcome.items
                self.largeHasScanned = true
                if outcome.items.isEmpty {
                    self.largeStatusText = "Đã duyệt \(outcome.scannedCount) tệp — không có file nào ≥ \(self.largeMinSizeMB) MB."
                } else {
                    let sum = outcome.items.reduce(Int64(0)) { $0 + $1.sizeBytes }
                    self.largeStatusText = "Tìm thấy \(outcome.items.count) file lớn (tổng \(Self.formatBytes(sum)))."
                }
            }
        }
    }

    private nonisolated static func scanLargeFilesSync(
        rootURL: URL,
        minBytes: Int64,
        onProgress: @escaping @Sendable (String) -> Void
    ) -> (items: [LargeFileItem], scannedCount: Int, errorMessage: String?) {
        var scannedCount = 0
        var results: [LargeFileItem] = []
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let rootStdPath = rootURL.standardizedFileURL.path

        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
            .fileSizeKey, .totalFileAllocatedSizeKey, .contentModificationDateKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants, .skipsHiddenFiles]
        ) else {
            return ([], 0, "Không có quyền đọc thư mục \(rootURL.lastPathComponent).")
        }

        let skippedTopFolders: Set<String> = [
            "Library", ".Trash", "node_modules", ".git", ".build", "DerivedData", "Pods", ".venv", "venv"
        ]

        while let obj = enumerator.nextObject() {
            if Task.isCancelled { return ([], scannedCount, nil) }
            guard let url = obj as? URL,
                  let rv = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if rv.isSymbolicLink == true { continue }

            if rv.isDirectory == true {
                let name = url.lastPathComponent
                if skippedTopFolders.contains(name) && url.standardizedFileURL.path != rootStdPath {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard rv.isRegularFile == true else { continue }
            scannedCount += 1
            if scannedCount % 400 == 0 {
                onProgress("Đã duyệt \(scannedCount) tệp • Tìm thấy \(results.count) file lớn...")
            }

            let size = Int64(rv.totalFileAllocatedSize ?? rv.fileSize ?? 0)
            if size >= minBytes {
                let parent = url.deletingLastPathComponent().path.replacingOccurrences(of: homePath, with: "~")
                results.append(LargeFileItem(
                    id: UUID(),
                    url: url,
                    name: url.lastPathComponent,
                    directoryPath: parent,
                    sizeBytes: size,
                    modifiedDate: rv.contentModificationDate,
                    isSelected: false
                ))
            }
        }

        results.sort { $0.sizeBytes > $1.sizeBytes }
        if results.count > 250 {
            results = Array(results.prefix(250))
        }
        return (results, scannedCount, nil)
    }

    func toggleLargeFile(_ id: UUID) {
        if let idx = largeFiles.firstIndex(where: { $0.id == id }) {
            largeFiles[idx].isSelected.toggle()
        }
    }

    func trashLargeFiles(ids: Set<UUID>) {
        let targets = largeFiles.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        var trashedIDs = Set<UUID>()
        var freedBytes: Int64 = 0
        var failed = 0

        for item in targets {
            do {
                try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                trashedIDs.insert(item.id)
                freedBytes += item.sizeBytes
            } catch {
                failed += 1
            }
        }

        largeFiles.removeAll { trashedIDs.contains($0.id) }
        if !trashedIDs.isEmpty {
            let extra = failed > 0 ? " (\(failed) file lỗi quyền)" : ""
            lastActionMessage = "Đã đưa \(trashedIDs.count) file lớn vào Thùng rác (\(Self.formatBytes(freedBytes)))\(extra)"
            lastActionIsError = false
            onDiskSpaceChanged?()
        } else {
            lastActionMessage = "Không thể chuyển file vào Thùng rác (kiểm tra quyền truy cập thư mục)."
            lastActionIsError = true
        }
    }

    // MARK: - 3. Duplicate Files Finder (3-Stage Fast SHA-256)

    func scanDuplicateFiles() {
        duplicateTask?.cancel()
        isScanningDuplicates = true
        lastActionMessage = ""
        let rootURL = duplicateScope.resolvedURL(customURL: duplicateCustomFolder)
        let minBytes = Int64(max(10, duplicateMinSizeKB)) * 1024
        duplicateStatusText = "Bước 1/3: Đang nhóm file cùng dung lượng trong \(rootURL.lastPathComponent)..."

        duplicateTask = Task.detached(priority: .userInitiated) { [weak self] in
            let progressHandler: @Sendable (String) -> Void = { [weak self] msg in
                Task { @MainActor [weak self] in
                    self?.duplicateStatusText = msg
                }
            }
            let outcome = Self.scanDuplicateFilesSync(
                rootURL: rootURL,
                minBytes: minBytes,
                onProgress: progressHandler
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isScanningDuplicates = false
                if let errMsg = outcome.errorMessage {
                    self.duplicateStatusText = errMsg
                    return
                }
                self.duplicateGroups = outcome.groups
                self.duplicatesHasScanned = true
                if outcome.groups.isEmpty {
                    self.duplicateStatusText = "Đã duyệt \(outcome.scannedCount) tệp — không phát hiện file trùng lặp nào!"
                } else {
                    let wasted = outcome.groups.reduce(Int64(0)) { $0 + $1.wastedBytes }
                    self.duplicateStatusText = "Tìm thấy \(outcome.groups.count) nhóm trùng lặp • Có thể tiết kiệm \(Self.formatBytes(wasted))."
                }
            }
        }
    }

    private nonisolated static func scanDuplicateFilesSync(
        rootURL: URL,
        minBytes: Int64,
        onProgress: @escaping @Sendable (String) -> Void
    ) -> (groups: [DuplicateGroup], scannedCount: Int, errorMessage: String?) {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        let rootStdPath = rootURL.standardizedFileURL.path
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey,
            .fileSizeKey, .contentModificationDateKey
        ]

        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants, .skipsHiddenFiles]
        ) else {
            return ([], 0, "Không có quyền đọc thư mục \(rootURL.lastPathComponent).")
        }

        let skippedFolders: Set<String> = [
            "Library", ".Trash", "node_modules", ".git", ".build", "DerivedData", "Pods", ".venv", "venv"
        ]

        struct Candidate {
            let url: URL
            let size: Int64
            let modDate: Date?
        }

        var bySize: [Int64: [Candidate]] = [:]
        var scannedFiles = 0

        while let obj = enumerator.nextObject() {
            if Task.isCancelled { return ([], scannedFiles, nil) }
            guard let url = obj as? URL,
                  let rv = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if rv.isSymbolicLink == true { continue }

            if rv.isDirectory == true {
                let name = url.lastPathComponent
                if skippedFolders.contains(name) && url.standardizedFileURL.path != rootStdPath {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard rv.isRegularFile == true else { continue }
            let size = Int64(rv.fileSize ?? 0)
            guard size >= minBytes else { continue }

            scannedFiles += 1
            if scannedFiles % 400 == 0 {
                onProgress("Bước 1/3: Đã lập chỉ mục \(scannedFiles) tệp...")
            }
            bySize[size, default: []].append(Candidate(url: url, size: size, modDate: rv.contentModificationDate))
        }

        // Stage 2: Partial SHA-256 (first 4KB + last 4KB) only on same-size groups
        let sizeGroups = bySize.values.filter { $0.count >= 2 }
        let partialCandidateCount = sizeGroups.reduce(0) { $0 + $1.count }
        onProgress("Bước 2/3: Kiểm tra nhanh \(partialCandidateCount) tệp cùng dung lượng...")

        var byPartialHash: [String: [Candidate]] = [:]
        var partialDone = 0
        for group in sizeGroups {
            for cand in group {
                if Task.isCancelled { return ([], scannedFiles, nil) }
                if let ph = partialHash(url: cand.url, size: cand.size) {
                    byPartialHash["\(cand.size)_\(ph)", default: []].append(cand)
                }
                partialDone += 1
                if partialDone % 120 == 0 {
                    onProgress("Bước 2/3: So sánh nhanh (\(partialDone)/\(partialCandidateCount))...")
                }
            }
        }

        // Stage 3: Full streaming SHA-256 on partial-hash collisions (100% byte-identical guarantee!)
        let partialGroups = byPartialHash.values.filter { $0.count >= 2 }
        let fullCandidateCount = partialGroups.reduce(0) { $0 + $1.count }
        onProgress("Bước 3/3: Xác thực SHA-256 toàn phần (\(fullCandidateCount) tệp)...")

        var byFullHash: [String: [Candidate]] = [:]
        var fullDone = 0
        for group in partialGroups {
            for cand in group {
                if Task.isCancelled { return ([], scannedFiles, nil) }
                if let fh = fullSHA256(url: cand.url) {
                    byFullHash[fh, default: []].append(cand)
                }
                fullDone += 1
                if fullDone % 40 == 0 {
                    onProgress("Bước 3/3: Xác thực SHA-256 (\(fullDone)/\(fullCandidateCount))...")
                }
            }
        }

        var groups: [DuplicateGroup] = []
        for (digest, cands) in byFullHash where cands.count >= 2 {
            let sorted = cands.sorted { lhs, rhs in
                let d1 = lhs.modDate ?? .distantFuture
                let d2 = rhs.modDate ?? .distantFuture
                if d1 != d2 { return d1 < d2 }
                if lhs.url.path.count != rhs.url.path.count { return lhs.url.path.count < rhs.url.path.count }
                return lhs.url.path < rhs.url.path
            }
            let entries = sorted.enumerated().map { idx, c in
                DuplicateFileEntry(
                    id: UUID(),
                    url: c.url,
                    name: c.url.lastPathComponent,
                    directoryPath: c.url.deletingLastPathComponent().path.replacingOccurrences(of: homePath, with: "~"),
                    sizeBytes: c.size,
                    modifiedDate: c.modDate,
                    isOriginal: idx == 0,
                    isSelected: false
                )
            }
            groups.append(DuplicateGroup(id: digest, fileSize: sorted[0].size, files: entries))
        }

        groups.sort { $0.wastedBytes > $1.wastedBytes }
        if groups.count > 150 {
            groups = Array(groups.prefix(150))
        }
        return (groups, scannedFiles, nil)
    }

    func smartSelectDuplicatesKeepOriginals() {
        for gIdx in duplicateGroups.indices {
            for fIdx in duplicateGroups[gIdx].files.indices {
                duplicateGroups[gIdx].files[fIdx].isSelected = !duplicateGroups[gIdx].files[fIdx].isOriginal
            }
        }
    }

    func deselectAllDuplicates() {
        for gIdx in duplicateGroups.indices {
            for fIdx in duplicateGroups[gIdx].files.indices {
                duplicateGroups[gIdx].files[fIdx].isSelected = false
            }
        }
    }

    func toggleDuplicateFile(groupID: String, fileID: UUID) {
        guard let gIdx = duplicateGroups.firstIndex(where: { $0.id == groupID }),
              let fIdx = duplicateGroups[gIdx].files.firstIndex(where: { $0.id == fileID }) else { return }
        duplicateGroups[gIdx].files[fIdx].isSelected.toggle()
    }

    func trashSelectedDuplicates() {
        var trashedIDs = Set<UUID>()
        var freedBytes: Int64 = 0
        var failed = 0

        for group in duplicateGroups {
            for entry in group.files where entry.isSelected {
                do {
                    try FileManager.default.trashItem(at: entry.url, resultingItemURL: nil)
                    trashedIDs.insert(entry.id)
                    freedBytes += entry.sizeBytes
                } catch {
                    failed += 1
                }
            }
        }

        for gIdx in duplicateGroups.indices {
            duplicateGroups[gIdx].files.removeAll { trashedIDs.contains($0.id) }
        }
        duplicateGroups.removeAll { $0.files.count < 2 }

        if !trashedIDs.isEmpty {
            let extra = failed > 0 ? " (\(failed) file lỗi quyền)" : ""
            lastActionMessage = "Đã đưa \(trashedIDs.count) bản trùng vào Thùng rác — tiết kiệm \(Self.formatBytes(freedBytes))\(extra)"
            lastActionIsError = false
            onDiskSpaceChanged?()
        } else if failed > 0 {
            lastActionMessage = "Không thể chuyển file trùng vào Thùng rác (kiểm tra quyền thư mục)."
            lastActionIsError = true
        }
    }

    // MARK: - Finder Helpers

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func pickCustomFolder(forLarge: Bool) {
        let panel = NSOpenPanel()
        panel.title = "Chọn thư mục cần quét"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            if forLarge {
                largeCustomFolder = url
                largeScope = .custom
                scanLargeFiles()
            } else {
                duplicateCustomFolder = url
                duplicateScope = .custom
                scanDuplicateFiles()
            }
        }
    }

    // MARK: - Background Pure Helpers (nonisolated)

    private nonisolated static func performJunkScan() -> [JunkItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var items: [JunkItem] = []
        var visitedPaths = Set<String>()

        func markVisited(_ url: URL) -> Bool {
            let p = url.standardizedFileURL.path
            if visitedPaths.contains(p) { return false }
            visitedPaths.insert(p)
            return true
        }

        // 1. Browser Caches (curated safe cache folders)
        let browserCandidates: [(String, URL)] = [
            ("Google Chrome Cache", home.appendingPathComponent("Library/Caches/Google/Chrome")),
            ("Brave Browser Cache", home.appendingPathComponent("Library/Caches/BraveSoftware/Brave-Browser")),
            ("Microsoft Edge Cache", home.appendingPathComponent("Library/Caches/Microsoft Edge")),
            ("Arc Browser Cache", home.appendingPathComponent("Library/Caches/company.thebrowser.Browser")),
            ("Firefox Cache", home.appendingPathComponent("Library/Caches/Firefox")),
            ("Vivaldi Cache", home.appendingPathComponent("Library/Caches/Vivaldi")),
            ("Opera Cache", home.appendingPathComponent("Library/Caches/com.operasoftware.Opera")),
            ("Cốc Cốc Cache", home.appendingPathComponent("Library/Caches/Coccoc"))
        ]
        for (name, url) in browserCandidates {
            guard fm.fileExists(atPath: url.path), markVisited(url) else { continue }
            let sz = directoryOrFileSize(at: url)
            if sz >= 512 * 1024 {
                items.append(JunkItem(
                    id: UUID(), category: .browserCaches, name: name, url: url,
                    sizeBytes: sz, moveToTrashInsteadOfDelete: false, isSelected: true
                ))
            }
        }

        // 2. Developer & Package Manager Caches
        let devCandidates: [(String, URL)] = [
            ("Xcode DerivedData", home.appendingPathComponent("Library/Developer/Xcode/DerivedData")),
            ("Xcode Device Logs", home.appendingPathComponent("Library/Developer/Xcode/iOS Device Logs")),
            ("CoreSimulator Caches", home.appendingPathComponent("Library/Developer/CoreSimulator/Caches")),
            ("SwiftPM Cache", home.appendingPathComponent("Library/Caches/org.swift.swiftpm")),
            ("Homebrew Cache", home.appendingPathComponent("Library/Caches/Homebrew")),
            ("pip Python Cache", home.appendingPathComponent("Library/Caches/pip")),
            ("Yarn Cache", home.appendingPathComponent("Library/Caches/Yarn")),
            ("npm Cache (_cacache)", home.appendingPathComponent(".npm/_cacache")),
            ("Gradle Cache", home.appendingPathComponent(".gradle/caches")),
            ("Cargo Registry Cache", home.appendingPathComponent(".cargo/registry/cache"))
        ]
        for (name, url) in devCandidates {
            guard fm.fileExists(atPath: url.path), markVisited(url) else { continue }
            let sz = directoryOrFileSize(at: url)
            if sz >= 512 * 1024 {
                items.append(JunkItem(
                    id: UUID(), category: .devCaches, name: name, url: url,
                    sizeBytes: sz, moveToTrashInsteadOfDelete: false, isSelected: true
                ))
            }
        }

        // 3. User App Caches (~/Library/Caches, skipping protected Apple & already-categorized folders)
        let protectedCaches: Set<String> = [
            "CloudKit", "com.apple.bird", "com.apple.Safari", "com.apple.Safari.SafeBrowsing",
            "com.apple.HomeKit", "com.apple.iCloudHelper", "com.apple.helpd", "FamilyCircle",
            "GeoServices", "com.apple.nsurlsessiond", "com.apple.Spotlight", "com.apple.parsecd",
            "com.apple.TCC", "com.apple.accountsd", "com.apple.passd", "com.truemac.app",
            "Google", "BraveSoftware", "Microsoft Edge", "company.thebrowser.Browser",
            "Firefox", "Vivaldi", "com.operasoftware.Opera", "Coccoc",
            "org.swift.swiftpm", "Homebrew", "pip", "Yarn"
        ]
        let userCachesRoot = home.appendingPathComponent("Library/Caches")
        if let children = try? fm.contentsOfDirectory(at: userCachesRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for child in children {
                let name = child.lastPathComponent
                if protectedCaches.contains(name) || name.hasPrefix("com.apple.Cloud") { continue }
                guard markVisited(child) else { continue }
                let sz = directoryOrFileSize(at: child)
                if sz >= 1_048_576 { // >= 1 MB for clean, meaningful list
                    items.append(JunkItem(
                        id: UUID(), category: .appCaches, name: name, url: child,
                        sizeBytes: sz, moveToTrashInsteadOfDelete: false, isSelected: true
                    ))
                }
            }
        }

        // 4. User Logs & Diagnostic Crash Reports
        let logRoots: [(String, URL)] = [
            ("Nhật ký ứng dụng (~/Library/Logs)", home.appendingPathComponent("Library/Logs")),
            ("Báo cáo lỗi (DiagnosticReports)", home.appendingPathComponent("Library/Logs/DiagnosticReports")),
            ("CrashReporter", home.appendingPathComponent("Library/Application Support/CrashReporter"))
        ]
        for (_, root) in logRoots {
            guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for child in children {
                if child.lastPathComponent == "DiagnosticReports" { continue }
                guard markVisited(child) else { continue }
                let sz = directoryOrFileSize(at: child)
                if sz >= 256 * 1024 {
                    items.append(JunkItem(
                        id: UUID(), category: .logs, name: child.lastPathComponent, url: child,
                        sizeBytes: sz, moveToTrashInsteadOfDelete: false, isSelected: true
                    ))
                }
            }
        }

        // 5. macOS Trash (~/.Trash)
        let trashURL = home.appendingPathComponent(".Trash")
        if let trashChildren = try? fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil) {
            for child in trashChildren {
                if child.lastPathComponent == ".DS_Store" { continue }
                guard markVisited(child) else { continue }
                let sz = directoryOrFileSize(at: child)
                if sz > 0 {
                    items.append(JunkItem(
                        id: UUID(), category: .trash, name: child.lastPathComponent, url: child,
                        sizeBytes: sz, moveToTrashInsteadOfDelete: false, isSelected: true
                    ))
                }
            }
        }

        // 6. Old Installer Packages (.dmg / .pkg) in ~/Downloads (UNCHECKED by default for safety!)
        let downloadsURL = home.appendingPathComponent("Downloads")
        if let dlChildren = try? fm.contentsOfDirectory(at: downloadsURL, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) {
            for child in dlChildren {
                let ext = child.pathExtension.lowercased()
                guard ext == "dmg" || ext == "pkg" else { continue }
                guard markVisited(child) else { continue }
                let sz = directoryOrFileSize(at: child)
                if sz >= 1_048_576 {
                    items.append(JunkItem(
                        id: UUID(), category: .oldInstallers, name: child.lastPathComponent, url: child,
                        sizeBytes: sz, moveToTrashInsteadOfDelete: true, isSelected: false
                    ))
                }
            }
        }

        items.sort { $0.sizeBytes > $1.sizeBytes }
        return items
    }

    private nonisolated static func directoryOrFileSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileSizeKey, .isDirectoryKey]
        guard let rv = try? url.resourceValues(forKeys: keys) else { return 0 }
        if rv.isSymbolicLink == true { return 0 }
        if rv.isRegularFile == true {
            return Int64(rv.totalFileAllocatedSize ?? rv.fileSize ?? 0)
        }
        guard rv.isDirectory == true,
              let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: []) else {
            return 0
        }
        var total: Int64 = 0
        for case let child as URL in enumerator {
            guard let crv = try? child.resourceValues(forKeys: keys) else { continue }
            if crv.isSymbolicLink == true { continue }
            if crv.isRegularFile == true {
                total += Int64(crv.totalFileAllocatedSize ?? crv.fileSize ?? 0)
            }
        }
        return total
    }

    private nonisolated static func partialHash(url: URL, size: Int64) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        let sampleLen = 4096
        if let head = try? fh.read(upToCount: sampleLen) {
            hasher.update(data: head)
        }
        if size > Int64(sampleLen) {
            let tailOffset = UInt64(max(0, size - Int64(sampleLen)))
            try? fh.seek(toOffset: tailOffset)
            if let tail = try? fh.read(upToCount: sampleLen) {
                hasher.update(data: tail)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func fullSHA256(url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        let chunkSize = 262_144 // 256 KB
        while true {
            if Task.isCancelled { return nil }
            guard let data = try? fh.read(upToCount: chunkSize), !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 4. Deep App Uninstaller (AppCleaner-Grade Leftover Scanner)

    func loadInstalledApps(force: Bool = false) {
        if isLoadingApps || (hasLoadedApps && !force) { return }
        isLoadingApps = true

        Task.detached(priority: .userInitiated) { [weak self] in
            let apps = Self.scanInstalledAppsSync()
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.installedApps = apps
                self.isLoadingApps = false
                self.hasLoadedApps = true
            }
        }
    }

    func pickAppToUninstall() {
        let panel = NSOpenPanel()
        panel.title = "Chọn ứng dụng (.app) muốn gỡ sạch"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url, url.pathExtension.lowercased() == "app" {
            inspectDroppedOrSelectedApp(at: url)
        }
    }

    func inspectDroppedOrSelectedApp(at rawURL: URL) {
        let url = rawURL.standardizedFileURL
        guard url.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: url.path) else {
            lastActionMessage = "Vui lòng chọn hoặc kéo thả một tệp ứng dụng (.app) hợp lệ."
            lastActionIsError = true
            return
        }
        if url.path.hasPrefix("/System/Applications") || url.path.hasPrefix("/System/Library") {
            lastActionMessage = "Không thể gỡ bỏ ứng dụng hệ thống của macOS."
            lastActionIsError = true
            return
        }
        if let entry = Self.buildInstalledAppEntry(at: url, computeSize: true) {
            if !installedApps.contains(where: { $0.url.path == entry.url.path }) {
                installedApps.insert(entry, at: 0)
            }
            selectAppForUninstall(entry)
        }
    }

    func selectAppForUninstall(_ app: InstalledAppEntry) {
        uninstallerScanTask?.cancel()
        selectedUninstallApp = app
        leftoverItems = []
        isScanningLeftovers = true
        lastActionMessage = ""

        uninstallerScanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let items = Self.scanAppLeftoversSync(for: app)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.leftoverItems = items
                self.isScanningLeftovers = false
            }
        }
    }

    func toggleLeftoverItem(_ id: UUID) {
        if let idx = leftoverItems.firstIndex(where: { $0.id == id }) {
            leftoverItems[idx].isSelected.toggle()
        }
    }

    func isAppCurrentlyRunning(_ app: InstalledAppEntry) -> Bool {
        guard !app.bundleID.isEmpty else { return false }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
    }

    func uninstallSelectedApp() {
        guard let app = selectedUninstallApp else { return }
        let targets = leftoverItems.filter(\.isSelected)
        guard !targets.isEmpty, !isUninstallingApp else { return }

        if app.bundleID == Bundle.main.bundleIdentifier {
            lastActionMessage = "Không thể tự gỡ bỏ True Mac khi ứng dụng đang chạy."
            lastActionIsError = true
            return
        }

        isUninstallingApp = true
        lastActionMessage = ""
        lastActionIsError = false

        // Terminate running instances of the target app cleanly first
        if !app.bundleID.isEmpty {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            for inst in running {
                _ = inst.terminate()
            }
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            if !app.bundleID.isEmpty {
                try? await Task.sleep(nanoseconds: 400_000_000)
                let stillRunning = await MainActor.run {
                    NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                }
                for inst in stillRunning where !inst.isTerminated {
                    _ = await MainActor.run { inst.forceTerminate() }
                }
                if !stillRunning.isEmpty {
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
            let fm = FileManager.default
            var freedBytes: Int64 = 0
            var removedIDs = Set<UUID>()
            var protectedURLs: [(UUID, URL, Int64)] = []
            var failedCount = 0

            for item in targets {
                guard fm.fileExists(atPath: item.url.path) else {
                    removedIDs.insert(item.id)
                    continue
                }
                do {
                    try fm.trashItem(at: item.url, resultingItemURL: nil)
                    removedIDs.insert(item.id)
                    freedBytes += item.sizeBytes
                } catch {
                    if item.category == .appBundle || item.url.path.hasPrefix("/Applications/") {
                        protectedURLs.append((item.id, item.url, item.sizeBytes))
                    } else {
                        failedCount += 1
                    }
                }
            }

            // If /Applications/<App>.app is root-owned, move to user Trash via AppleScript admin prompt
            if !protectedURLs.isEmpty {
                let trashPath = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path
                var cmds: [String] = []
                for (_, u, _) in protectedURLs {
                    let src = u.path.replacingOccurrences(of: "'", with: "'\\''")
                    let baseName = u.deletingPathExtension().lastPathComponent
                    let ext = u.pathExtension
                    let ts = Int(Date().timeIntervalSince1970)
                    let dstName = ext.isEmpty ? "\(baseName)-\(ts)" : "\(baseName)-\(ts).\(ext)"
                    let dst = "\(trashPath)/\(dstName)".replacingOccurrences(of: "'", with: "'\\''")
                    cmds.append("mv '\(src)' '\(dst)'")
                }
                let joined = cmds.joined(separator: " && ")
                let escaped = joined.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
                let appleScript = "do shell script \"\(escaped)\" with administrator privileges"
                let ok = await MainActor.run { () -> Bool in
                    NSApp.activate(ignoringOtherApps: true)
                    var err: NSDictionary?
                    if let script = NSAppleScript(source: appleScript) {
                        script.executeAndReturnError(&err)
                        return err == nil
                    }
                    return false
                }
                if ok {
                    for (id, _, sz) in protectedURLs {
                        removedIDs.insert(id)
                        freedBytes += sz
                    }
                } else {
                    failedCount += protectedURLs.count
                }
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isUninstallingApp = false
                let removedAllApp = removedIDs.contains(where: { id in
                    self.leftoverItems.first(where: { $0.id == id })?.category == .appBundle
                })
                self.leftoverItems.removeAll { removedIDs.contains($0.id) }
                if removedAllApp {
                    self.installedApps.removeAll { $0.url.path == app.url.path }
                    self.selectedUninstallApp = nil
                }
                if freedBytes > 0 || !removedIDs.isEmpty {
                    let extra = failedCount > 0 ? " (\(failedCount) mục không đủ quyền)" : ""
                    self.lastActionMessage = "Đã gỡ sạch \(app.name) (\(removedIDs.count) mục vào Thùng rác — giải phóng \(Self.formatBytes(freedBytes)))\(extra)"
                    self.lastActionIsError = false
                    self.onDiskSpaceChanged?()
                } else {
                    self.lastActionMessage = "Không thể gỡ bỏ \(app.name) (\(failedCount) mục lỗi quyền)."
                    self.lastActionIsError = true
                }
            }
        }
    }

    private nonisolated static func buildInstalledAppEntry(at url: URL, computeSize: Bool) -> InstalledAppEntry? {
        let bundle = Bundle(url: url)
        let info = bundle?.infoDictionary
        let displayName = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let bundleID = bundle?.bundleIdentifier ?? ""
        let version = (info?["CFBundleShortVersionString"] as? String) ?? ""
        let size = computeSize ? directoryOrFileSize(at: url) : 0
        return InstalledAppEntry(
            url: url,
            name: displayName,
            bundleID: bundleID,
            version: version,
            appSizeBytes: size
        )
    }

    private nonisolated static func scanInstalledAppsSync() -> [InstalledAppEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications"),
            home.appendingPathComponent("Applications")
        ]

        var entries: [InstalledAppEntry] = []
        var seenPaths = Set<String>()
        let selfPath = Bundle.main.bundleURL.standardizedFileURL.path

        func inspectDir(_ dir: URL, depth: Int) {
            guard let children = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                return
            }
            for child in children {
                let std = child.standardizedFileURL
                if std.pathExtension.lowercased() == "app" {
                    guard std.path != selfPath, !seenPaths.contains(std.path) else { continue }
                    seenPaths.insert(std.path)
                    if let entry = buildInstalledAppEntry(at: std, computeSize: false) {
                        // Never list Apple system apps
                        if entry.bundleID.hasPrefix("com.apple.") && !std.path.hasPrefix(home.path) {
                            continue
                        }
                        entries.append(entry)
                    }
                } else if depth == 0 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: std.path, isDirectory: &isDir), isDir.boolValue {
                        inspectDir(std, depth: 1)
                    }
                }
            }
        }

        for r in roots {
            inspectDir(r, depth: 0)
        }

        return entries.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private nonisolated static func scanAppLeftoversSync(for app: InstalledAppEntry) -> [AppLeftoverItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let lib = home.appendingPathComponent("Library")
        var items: [AppLeftoverItem] = []
        var seen = Set<String>()

        func appendIfExists(_ url: URL, category: AppLeftoverCategory) {
            let std = url.standardizedFileURL
            guard fm.fileExists(atPath: std.path), !seen.contains(std.path) else { return }
            seen.insert(std.path)
            let sz = directoryOrFileSize(at: std)
            items.append(AppLeftoverItem(
                id: UUID(),
                category: category,
                name: std.lastPathComponent,
                url: std,
                sizeBytes: sz,
                isSelected: true
            ))
        }

        // 1. Main .app bundle
        appendIfExists(app.url, category: .appBundle)

        let rawBundleID = app.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleLower = rawBundleID.lowercased()
        let appName = app.url.deletingPathExtension().lastPathComponent
        let cleanName = app.name.trimmingCharacters(in: .whitespacesAndNewlines)

        // Exact token-boundary matching for safely identifying leftover folders & plists
        // (Avoids raw substring matching so uninstalling `com.foo.App` NEVER touches `com.foo.AppPro`!)
        func matchesToken(_ folderName: String, allowAppName: Bool) -> Bool {
            let lower = folderName.lowercased()
            if !bundleLower.isEmpty && bundleLower.count >= 5 {
                if lower == bundleLower
                    || lower == bundleLower + ".plist"
                    || lower.hasPrefix(bundleLower + ".")
                    || lower.hasPrefix(bundleLower + "-")
                    || lower.hasSuffix("." + bundleLower)
                    || lower.contains("." + bundleLower + ".") {
                    return true
                }
            }
            if allowAppName {
                let candidates = [appName, cleanName].filter { $0.count >= 3 }
                for cand in candidates {
                    let cl = cand.lowercased()
                    if lower == cl || lower == cl + ".plist" {
                        return true
                    }
                }
            }
            return false
        }

        let searchDirs: [(URL, AppLeftoverCategory, Bool)] = [
            (lib.appendingPathComponent("Application Support"), .appSupport, true),
            (lib.appendingPathComponent("Caches"), .caches, true),
            (lib.appendingPathComponent("Preferences"), .preferences, false),
            (lib.appendingPathComponent("Preferences/ByHost"), .preferences, false),
            (lib.appendingPathComponent("Containers"), .containers, false),
            (lib.appendingPathComponent("Group Containers"), .containers, false),
            (lib.appendingPathComponent("Application Scripts"), .containers, false),
            (lib.appendingPathComponent("Saved Application State"), .savedState, false),
            (lib.appendingPathComponent("Logs"), .logs, true),
            (lib.appendingPathComponent("LaunchAgents"), .launchAgents, false),
            (lib.appendingPathComponent("HTTPStorages"), .other, false),
            (lib.appendingPathComponent("WebKit"), .other, false),
            (lib.appendingPathComponent("Cookies"), .other, false)
        ]

        for (dirURL, category, allowAppName) in searchDirs {
            guard let children = try? fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for child in children {
                let name = child.lastPathComponent
                if name == "com.truemac.app" { continue }
                if matchesToken(name, allowAppName: allowAppName) {
                    appendIfExists(child, category: category)
                }
            }
        }

        // Also match ~/Library/Logs/DiagnosticReports/<AppName>*
        let diagDir = lib.appendingPathComponent("Logs/DiagnosticReports")
        if let diags = try? fm.contentsOfDirectory(at: diagDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
           appName.count >= 4 {
            for d in diags where d.lastPathComponent.lowercased().hasPrefix(appName.lowercased()) {
                appendIfExists(d, category: .logs)
            }
        }

        items.sort { lhs, rhs in
            if (lhs.category == .appBundle) != (rhs.category == .appBundle) {
                return lhs.category == .appBundle
            }
            return lhs.sizeBytes > rhs.sizeBytes
        }
        return items
    }
}
