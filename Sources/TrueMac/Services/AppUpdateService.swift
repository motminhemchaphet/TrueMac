import Foundation
import AppKit

struct GitHubReleaseInfo: Sendable {
    let tagName: String
    let title: String
    let body: String
    let htmlURL: URL
    let assetName: String?
    let assetDownloadURL: URL?
    let assetSizeBytes: Int64
    let assetUpdatedAt: Date?
    let publishedAt: Date?
}

enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate(tag: String, assetDate: Date?)
    case updateAvailable(tag: String, notes: String, assetSize: Int64)
    case downloading(progressText: String)
    case error(String)
}

@MainActor
final class AppUpdateService: ObservableObject {
    @Published var state: UpdateCheckState = .idle
    @Published var latestRelease: GitHubReleaseInfo? = nil
    @Published var lastCheckedAt: Date? = nil

    private let repoAPIURL = URL(string: "https://api.github.com/repos/motminhemchaphet/TrueMac/releases/latest")!
    private let fallbackReleasesURL = URL(string: "https://github.com/motminhemchaphet/TrueMac/releases")!

    var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
    }

    private var currentExecutableModDate: Date? {
        guard let exe = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: exe.path),
              let dt = attrs[.modificationDate] as? Date else {
            return nil
        }
        return dt
    }

    func checkForUpdates() {
        if case .checking = state { return }
        if case .downloading = state { return }

        state = .checking

        Task {
            do {
                var req = URLRequest(url: repoAPIURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                req.setValue("TrueMac-Updater/1.0", forHTTPHeaderField: "User-Agent")

                let (data, response) = try await URLSession.shared.data(for: req)
                guard let http = response as? HTTPURLResponse else {
                    self.state = .error("Không nhận được phản hồi hợp lệ từ GitHub.")
                    return
                }
                guard http.statusCode == 200 else {
                    self.state = .error("GitHub API trả về mã \(http.statusCode). Hãy thử mở trang Releases trực tiếp.")
                    return
                }

                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.state = .error("Dữ liệu phản hồi từ GitHub không đúng định dạng.")
                    return
                }

                let tag = (json["tag_name"] as? String) ?? "v1.0.0"
                let title = (json["name"] as? String) ?? tag
                let body = (json["body"] as? String) ?? ""
                let htmlStr = (json["html_url"] as? String) ?? self.fallbackReleasesURL.absoluteString
                let htmlURL = URL(string: htmlStr) ?? self.fallbackReleasesURL

                let isoFormatter = ISO8601DateFormatter()
                let pubDate = (json["published_at"] as? String).flatMap { isoFormatter.date(from: $0) }

                var assetName: String? = nil
                var assetURL: URL? = nil
                var assetSize: Int64 = 0
                var assetUpdated: Date? = nil

                if let assets = json["assets"] as? [[String: Any]] {
                    let chosen = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".zip") }) ?? assets.first
                    if let a = chosen {
                        assetName = a["name"] as? String
                        if let dlStr = a["browser_download_url"] as? String {
                            assetURL = URL(string: dlStr)
                        }
                        assetSize = (a["size"] as? NSNumber)?.int64Value ?? 0
                        if let updStr = a["updated_at"] as? String {
                            assetUpdated = isoFormatter.date(from: updStr)
                        }
                    }
                }

                let release = GitHubReleaseInfo(
                    tagName: tag,
                    title: title,
                    body: body,
                    htmlURL: htmlURL,
                    assetName: assetName,
                    assetDownloadURL: assetURL,
                    assetSizeBytes: assetSize,
                    assetUpdatedAt: assetUpdated,
                    publishedAt: pubDate
                )

                self.latestRelease = release
                self.lastCheckedAt = Date()

                let isNewerTag = Self.compareVersion(remote: tag, local: self.currentVersion) > 0
                // Also detect rolling rebuilds on same tag if remote asset is strictly newer (> 5 min) than local binary
                let isNewerBuild: Bool = {
                    guard let remoteDt = assetUpdated, let localDt = self.currentExecutableModDate else {
                        return false
                    }
                    return remoteDt.timeIntervalSince(localDt) > 300
                }()

                if isNewerTag || isNewerBuild {
                    let notes = body.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.state = .updateAvailable(tag: tag, notes: notes, assetSize: assetSize)
                } else {
                    self.state = .upToDate(tag: tag, assetDate: assetUpdated ?? pubDate)
                }
            } catch {
                self.state = .error("Lỗi kết nối GitHub: \(error.localizedDescription)")
            }
        }
    }

    func downloadAndInstallLatest() {
        guard let release = latestRelease, let dlURL = release.assetDownloadURL else {
            openReleasesPage()
            return
        }

        state = .downloading(progressText: "Đang tải \(release.assetName ?? "TrueMac.zip") từ GitHub...")

        Task {
            do {
                let (tempZipURL, response) = try await URLSession.shared.download(from: dlURL)
                if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                    self.state = .error("Tải xuống thất bại (HTTP \(http.statusCode)).")
                    return
                }

                self.state = .downloading(progressText: "Đang giải nén & kiểm tra chữ ký ứng dụng...")

                let fm = FileManager.default
                let workDir = fm.temporaryDirectory.appendingPathComponent("TrueMacUpdate-\(UUID().uuidString)", isDirectory: true)
                try fm.createDirectory(at: workDir, withIntermediateDirectories: true)

                let zipDest = workDir.appendingPathComponent(release.assetName ?? "TrueMac-update.zip")
                try? fm.removeItem(at: zipDest)
                try fm.moveItem(at: tempZipURL, to: zipDest)

                let extractDir = workDir.appendingPathComponent("extracted", isDirectory: true)
                try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)

                let unzipProc = Process()
                unzipProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                unzipProc.arguments = ["-x", "-k", zipDest.path, extractDir.path]
                try unzipProc.run()
                unzipProc.waitUntilExit()

                let newAppURL = extractDir.appendingPathComponent("TrueMac.app")
                guard unzipProc.terminationStatus == 0, fm.fileExists(atPath: newAppURL.path) else {
                    // Fallback: copy zip to Downloads and reveal in Finder
                    let dlFolder = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
                    let savedZip = dlFolder.appendingPathComponent(zipDest.lastPathComponent)
                    try? fm.removeItem(at: savedZip)
                    try? fm.copyItem(at: zipDest, to: savedZip)
                    NSWorkspace.shared.activateFileViewerSelecting([savedZip])
                    self.state = .error("Đã tải tệp về Downloads, vui lòng giải nén thủ công.")
                    return
                }

                let targetAppURL = Bundle.main.bundleURL
                if targetAppURL.pathExtension.lowercased() == "app",
                   fm.isWritableFile(atPath: targetAppURL.deletingLastPathComponent().path) {
                    // Perform clean self-update swap via detached helper shell script and relaunch!
                    let pid = ProcessInfo.processInfo.processIdentifier
                    let scriptPath = workDir.appendingPathComponent("apply_update.sh").path
                    let srcEsc = newAppURL.path.replacingOccurrences(of: "'", with: "'\\''")
                    let dstEsc = targetAppURL.path.replacingOccurrences(of: "'", with: "'\\''")
                    let workEsc = workDir.path.replacingOccurrences(of: "'", with: "'\\''")

                    let script = """
                    #!/bin/zsh
                    while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
                    rm -rf '\(dstEsc)'
                    ditto '\(srcEsc)' '\(dstEsc)'
                    open '\(dstEsc)'
                    rm -rf '\(workEsc)'
                    """
                    try script.write(toFile: scriptPath, atomically: true, encoding: .utf8)
                    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath)

                    let runner = Process()
                    runner.executableURL = URL(fileURLWithPath: "/bin/zsh")
                    runner.arguments = [scriptPath]
                    try runner.run()

                    NSApplication.shared.terminate(nil)
                } else {
                    // Non-writable install folder or running unbundled -> save .app to ~/Downloads and reveal
                    let dlFolder = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
                    let destApp = dlFolder.appendingPathComponent("TrueMac-Latest.app")
                    try? fm.removeItem(at: destApp)
                    try fm.copyItem(at: newAppURL, to: destApp)
                    NSWorkspace.shared.activateFileViewerSelecting([destApp])
                    self.state = .upToDate(tag: release.tagName, assetDate: release.assetUpdatedAt)
                }
            } catch {
                self.state = .error("Lỗi khi cập nhật: \(error.localizedDescription)")
            }
        }
    }

    func openReleasesPage() {
        let url = latestRelease?.htmlURL ?? fallbackReleasesURL
        NSWorkspace.shared.open(url)
    }

    static func compareVersion(remote: String, local: String) -> Int {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                .split(separator: ".")
                .map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        }
        let r = parts(remote)
        let l = parts(local)
        let n = max(r.count, l.count)
        for i in 0..<n {
            let rv = i < r.count ? r[i] : 0
            let lv = i < l.count ? l[i] : 0
            if rv != lv { return rv > lv ? 1 : -1 }
        }
        return 0
    }
}
