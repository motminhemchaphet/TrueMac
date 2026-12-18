import Foundation
import AppKit

enum TerminalAppChoice: String, CaseIterable, Identifiable, Codable, Sendable {
    case terminalApp = "terminal"
    case iTerm2 = "iterm2"
    case warp = "warp"
    case ghostty = "ghostty"
    case inlineOutput = "inline"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .terminalApp: return "Terminal.app"
        case .iTerm2: return "iTerm2"
        case .warp: return "Warp"
        case .ghostty: return "Ghostty"
        case .inlineOutput: return "Chạy ngầm (Xem log)"
        }
    }

    var bundleIdentifier: String? {
        switch self {
        case .terminalApp: return "com.apple.Terminal"
        case .iTerm2: return "com.googlecode.iterm2"
        case .warp: return "dev.warp.Warp-Stable"
        case .ghostty: return "com.mitchellh.ghostty"
        case .inlineOutput: return nil
        }
    }
}

struct SavedTerminalCommand: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var name: String
    var command: String
    var workingDirectory: String
    var category: String
    var terminalChoice: TerminalAppChoice
    var isPinned: Bool
    var lastRunAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        command: String,
        workingDirectory: String = "",
        category: String = "Tuỳ chọn",
        terminalChoice: TerminalAppChoice = .terminalApp,
        isPinned: Bool = false,
        lastRunAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.workingDirectory = workingDirectory
        self.category = category
        self.terminalChoice = terminalChoice
        self.isPinned = isPinned
        self.lastRunAt = lastRunAt
    }
}

@MainActor
final class TerminalCommandService: ObservableObject {
    static let categories: [String] = ["Hệ thống", "Dev", "Mạng", "Tuỳ chọn"]

    @Published var commands: [SavedTerminalCommand] = []
    @Published var statusMessage: String = ""
    @Published var statusIsError: Bool = false

    // Inline background run console state
    @Published var isRunningInline: Bool = false
    @Published var inlineCommandTitle: String = ""
    @Published var inlineOutput: String = ""
    @Published var inlineExitCode: Int32? = nil

    private let storageKey = "truemac_saved_terminal_commands_v1"
    private let seededKey = "truemac_saved_terminal_commands_seeded_v1"

    init() {
        loadCommands()
    }

    var sortedCommands: [SavedTerminalCommand] {
        commands.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - CRUD

    func addCommand(_ cmd: SavedTerminalCommand) {
        commands.insert(cmd, at: 0)
        saveCommands()
        showStatus("Đã lưu lệnh \"\(cmd.name)\"", isError: false)
    }

    func updateCommand(_ cmd: SavedTerminalCommand) {
        if let idx = commands.firstIndex(where: { $0.id == cmd.id }) {
            commands[idx] = cmd
            saveCommands()
            showStatus("Đã cập nhật lệnh \"\(cmd.name)\"", isError: false)
        }
    }

    func deleteCommand(_ id: UUID) {
        if let item = commands.first(where: { $0.id == id }) {
            commands.removeAll { $0.id == id }
            saveCommands()
            showStatus("Đã xóa lệnh \"\(item.name)\"", isError: false)
        }
    }

    func togglePin(_ id: UUID) {
        if let idx = commands.firstIndex(where: { $0.id == id }) {
            commands[idx].isPinned.toggle()
            saveCommands()
        }
    }

    func copyCommandToClipboard(_ cmd: SavedTerminalCommand) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(fullShellInvocation(for: cmd), forType: .string)
        showStatus("Đã sao chép lệnh \"\(cmd.name)\" vào Clipboard", isError: false)
    }

    func pickWorkingDirectory() -> String? {
        let panel = NSOpenPanel()
        panel.title = "Chọn thư mục làm việc cho lệnh Terminal"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return url.path.replacingOccurrences(of: home, with: "~")
    }

    // MARK: - Execution Engine

    func runCommand(_ cmd: SavedTerminalCommand) {
        let trimmed = cmd.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showStatus("Câu lệnh đang trống", isError: true)
            return
        }

        // Update lastRunAt timestamp
        if let idx = commands.firstIndex(where: { $0.id == cmd.id }) {
            commands[idx].lastRunAt = Date()
            saveCommands()
        }

        if cmd.terminalChoice == .inlineOutput {
            runInline(cmd)
            return
        }

        let invocation = fullShellInvocation(for: cmd)
        let targetApp = cmd.terminalChoice

        Task.detached(priority: .userInitiated) { [weak self] in
            let launched = Self.launchInExternalTerminal(invocation: invocation, choice: targetApp, title: cmd.name)
            await MainActor.run { [weak self] in
                if launched.success {
                    self?.showStatus("Đã chạy \"\(cmd.name)\" trong \(launched.usedAppName)", isError: false)
                } else {
                    self?.showStatus(launched.error ?? "Không thể mở Terminal", isError: true)
                }
            }
        }
    }

    private func runInline(_ cmd: SavedTerminalCommand) {
        guard !isRunningInline else {
            showStatus("Đang có một lệnh chạy ngầm khác, vui lòng đợi xong...", isError: true)
            return
        }
        isRunningInline = true
        inlineCommandTitle = cmd.name
        inlineOutput = "$ \(cmd.command)\n\nĐang thực thi...\n"
        inlineExitCode = nil

        let invocation = fullShellInvocation(for: cmd)
        Task.detached(priority: .userInitiated) { [weak self] in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", invocation]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe

            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let text = String(data: data, encoding: .utf8) ?? ""
                let code = proc.terminationStatus
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isRunningInline = false
                    self.inlineExitCode = code
                    self.inlineOutput = text.isEmpty ? "(Lệnh hoàn tất — không có đầu ra)" : text
                    self.showStatus(
                        code == 0 ? "Lệnh \"\(cmd.name)\" hoàn tất (exit 0)" : "Lệnh \"\(cmd.name)\" kết thúc với mã lỗi \(code)",
                        isError: code != 0
                    )
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isRunningInline = false
                    self.inlineExitCode = -1
                    self.inlineOutput = "Lỗi thực thi: \(error.localizedDescription)"
                    self.showStatus("Không thể thực thi lệnh ngầm", isError: true)
                }
            }
        }
    }

    private func fullShellInvocation(for cmd: SavedTerminalCommand) -> String {
        let trimmedCmd = cmd.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = cmd.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty else { return trimmedCmd }
        let expandedDir = (dir as NSString).expandingTildeInPath
        let escapedDir = expandedDir.replacingOccurrences(of: "'", with: "'\\''")
        return "cd '\(escapedDir)' && \(trimmedCmd)"
    }

    private nonisolated static func launchInExternalTerminal(
        invocation: String,
        choice: TerminalAppChoice,
        title: String
    ) -> (success: Bool, usedAppName: String, error: String?) {
        // 1. If Terminal.app is chosen, try crisp AppleScript `do script` first (opens clean Terminal tab/window!)
        if choice == .terminalApp {
            let escaped = invocation
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "; ")
            let script = """
            tell application "Terminal"
                activate
                do script "\(escaped)"
            end tell
            """
            if runAppleScript(script) {
                return (true, "Terminal.app", nil)
            }
        }

        // 2. If iTerm2 is chosen and installed, try iTerm2 AppleScript
        if choice == .iTerm2,
           let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") {
            _ = appURL
            let escaped = invocation
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: "; ")
            let script = """
            tell application "iTerm"
                activate
                set newWin to (create window with default profile)
                tell current session of newWin
                    write text "\(escaped)"
                end tell
            end tell
            """
            if runAppleScript(script) {
                return (true, "iTerm2", nil)
            }
        }

        // 3. Universal bulletproof fallback (works for Terminal.app without Automation permission, Warp, Ghostty, iTerm2!):
        // Create an executable `.command` launcher in tmp and open it with the selected terminal app.
        let safeTitle = title.replacingOccurrences(of: "'", with: "")
        let scriptContent = """
        #!/bin/zsh
        echo "\\033[1;36m▶ True Mac — \(safeTitle)\\033[0m"
        \(invocation)
        echo ""
        echo "\\033[0;90m[Hoàn tất — Bạn có thể tiếp tục gõ lệnh hoặc đóng cửa sổ này]\\033[0m"
        exec $SHELL -l
        """

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("TrueMacCommands", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let fileURL = tmpDir.appendingPathComponent("cmd-\(UUID().uuidString.prefix(8)).command")

        do {
            try scriptContent.write(to: fileURL, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fileURL.path)
        } catch {
            return (false, choice.displayName, "Không thể tạo tệp chạy tạm: \(error.localizedDescription)")
        }

        let targetAppURL: URL? = choice.bundleIdentifier.flatMap {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        } ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")

        guard let appURL = targetAppURL else {
            NSWorkspace.shared.open(fileURL)
            return (true, "Terminal", nil)
        }

        let appName = appURL.deletingPathExtension().lastPathComponent
        let openProc = Process()
        openProc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        openProc.arguments = ["-a", appURL.path, fileURL.path]
        do {
            try openProc.run()
            openProc.waitUntilExit()
            return (openProc.terminationStatus == 0, appName, nil)
        } catch {
            return (false, appName, error.localizedDescription)
        }
    }

    private nonisolated static func runAppleScript(_ source: String) -> Bool {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Persistence & Starter Templates

    private func loadCommands() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([SavedTerminalCommand].self, from: data) {
            commands = decoded
            return
        }

        if !UserDefaults.standard.bool(forKey: seededKey) {
            commands = [
                SavedTerminalCommand(
                    name: "Cập nhật Homebrew",
                    command: "brew update && brew upgrade",
                    category: "Dev",
                    terminalChoice: .terminalApp,
                    isPinned: true
                ),
                SavedTerminalCommand(
                    name: "Xóa DNS Cache macOS",
                    command: "sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder && echo '✅ Đã làm mới DNS Cache!'",
                    category: "Mạng",
                    terminalChoice: .terminalApp,
                    isPinned: true
                ),
                SavedTerminalCommand(
                    name: "Xem các Port đang mở (Listening)",
                    command: "lsof -iTCP -sTCP:LISTEN -n -P",
                    category: "Mạng",
                    terminalChoice: .inlineOutput,
                    isPinned: false
                ),
                SavedTerminalCommand(
                    name: "Thông tin macOS & Uptime",
                    command: "sw_vers && uname -m && uptime",
                    category: "Hệ thống",
                    terminalChoice: .inlineOutput,
                    isPinned: false
                )
            ]
            UserDefaults.standard.set(true, forKey: seededKey)
            saveCommands()
        }
    }

    private func saveCommands() {
        if let data = try? JSONEncoder().encode(commands) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private func showStatus(_ msg: String, isError: Bool) {
        statusMessage = msg
        statusIsError = isError
    }
}
