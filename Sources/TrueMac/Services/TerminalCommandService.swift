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
    static let categories: [String] = ["Hệ thống", "Dọn dẹp", "Dev", "Mạng", "macOS", "Tuỳ chọn"]

    @Published var commands: [SavedTerminalCommand] = []
    @Published var statusMessage: String = ""
    @Published var statusIsError: Bool = false
    @Published var preferMacOSTerminalApp: Bool = UserDefaults.standard.bool(forKey: "truemac_terminal_prefer_macos_app") {
        didSet {
            UserDefaults.standard.set(preferMacOSTerminalApp, forKey: "truemac_terminal_prefer_macos_app")
        }
    }

    // Inline background run console state
    @Published var isRunningInline: Bool = false
    @Published var inlineCommandTitle: String = ""
    @Published var inlineOutput: String = ""
    @Published var inlineExitCode: Int32? = nil
    private var activeInlineProcess: Process? = nil

    private let storageKey = "truemac_saved_terminal_commands_v1"
    private let seededKey = "truemac_saved_terminal_commands_seeded_v1"
    private let seededV2Key = "truemac_saved_terminal_commands_seeded_v2"
    private let seededV3Key = "truemac_saved_terminal_commands_seeded_v3"
    private let seededV4Key = "truemac_saved_terminal_commands_seeded_v4"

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
        let path = url.path
        if path == home {
            return "~"
        } else if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    // MARK: - Execution Engine

    func runCommand(_ cmd: SavedTerminalCommand, forceMacOSTerminal: Bool = false) {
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

        let effectiveChoice: TerminalAppChoice = (forceMacOSTerminal || preferMacOSTerminalApp) ? .terminalApp : cmd.terminalChoice

        if effectiveChoice == .inlineOutput {
            runInline(cmd)
            return
        }

        let invocation = fullShellInvocation(for: cmd)
        let targetApp = effectiveChoice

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

    func stopInlineCommand() {
        if let proc = activeInlineProcess, proc.isRunning {
            proc.terminate()
        }
        activeInlineProcess = nil
        isRunningInline = false
        showStatus("Đã dừng lệnh chạy ngầm", isError: false)
    }

    func dismissInlineConsole() {
        if isRunningInline {
            stopInlineCommand()
        }
        inlineOutput = ""
        inlineExitCode = nil
    }

    private func runInline(_ cmd: SavedTerminalCommand) {
        guard !isRunningInline else {
            showStatus("Đang có một lệnh chạy ngầm khác, hãy nhấn Dừng trước khi chạy lệnh mới.", isError: true)
            return
        }
        isRunningInline = true
        inlineCommandTitle = cmd.name
        inlineOutput = "$ \(cmd.command)\n\nĐang thực thi...\n"
        inlineExitCode = nil

        let invocation = fullShellInvocation(for: cmd)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        proc.arguments = ["-lc", invocation]
        proc.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        activeInlineProcess = proc

        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                let text = String(data: data, encoding: .utf8) ?? ""
                let code = proc.terminationStatus
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    if self.activeInlineProcess === proc {
                        self.activeInlineProcess = nil
                        self.isRunningInline = false
                    }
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
                    if self.activeInlineProcess === proc {
                        self.activeInlineProcess = nil
                        self.isRunningInline = false
                    }
                    self.inlineExitCode = -1
                    self.inlineOutput = "Lỗi thực thi: \(error.localizedDescription)"
                    self.showStatus("Không thể thực thi lệnh ngầm", isError: true)
                }
            }
        }
    }

    private func fullShellInvocation(for cmd: SavedTerminalCommand) -> String {
        let normalizedCmd = cmd.command
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let dir = cmd.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !dir.isEmpty else { return normalizedCmd }
        let expandedDir = (dir as NSString).expandingTildeInPath
        let escapedDir = expandedDir.replacingOccurrences(of: "'", with: "'\\''")
        return "cd '\(escapedDir)' && {\n\(normalizedCmd)\n}"
    }

    private nonisolated static func launchInExternalTerminal(
        invocation: String,
        choice: TerminalAppChoice,
        title: String
    ) -> (success: Bool, usedAppName: String, error: String?) {
        let cleanInvocation = invocation
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let isSimpleSingleLine = !cleanInvocation.contains("\n") && !cleanInvocation.contains("#")

        // 1. If Terminal.app is chosen and command is a clean single line, try crisp AppleScript `do script`
        if choice == .terminalApp && isSimpleSingleLine {
            let escaped = cleanInvocation
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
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

        // 2. If iTerm2 is chosen and command is a clean single line, try iTerm2 AppleScript
        if choice == .iTerm2 && isSimpleSingleLine,
           NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.googlecode.iterm2") != nil {
            let escaped = cleanInvocation
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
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

        // 3. Universal bulletproof launcher (handles multiline scripts, `#` comments, quotes, `$()`, Warp, Ghostty, Terminal.app, iTerm2):
        let singleQuotedTitle = title
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "'", with: "'\\''")
        let scriptContent = """
        #!/bin/zsh
        printf '\\033[1;36m▶ True Mac — %s\\033[0m\\n' '\(singleQuotedTitle)'
        \(cleanInvocation)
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
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    // MARK: - Persistence & Starter Templates

    static let builtInPresetCommands: [SavedTerminalCommand] = [
        // Dev
        SavedTerminalCommand(
            name: "Cập nhật Homebrew",
            command: "brew update && brew upgrade",
            category: "Dev",
            terminalChoice: .terminalApp,
            isPinned: true
        ),
        SavedTerminalCommand(
            name: "Kiểm tra môi trường Homebrew (Doctor)",
            command: "brew doctor",
            category: "Dev",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Giải phóng nhanh Port đang bị kẹt",
            command: "printf 'Nhập số Port cần tắt (VD 3000): '; read port; pids=$(lsof -ti :\"$port\"); [ -n \"$pids\" ] && echo \"$pids\" | xargs kill -9 && echo \"✅ Đã tắt port $port\" || echo \"Không có tiến trình chạy trên port $port\"",
            category: "Dev",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xem phiên bản Swift, Git, Node & Python",
            command: "echo \"Swift: $(swift --version 2>/dev/null | head -n1)\"; git --version 2>/dev/null; which node >/dev/null && echo \"Node: $(node -v) | npm: $(npm -v)\"; which python3 >/dev/null && python3 --version",
            category: "Dev",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Liệt kê gói Homebrew & Casks đã cài",
            command: "echo '=== Formulae ===' && brew leaves && echo '\\n=== Casks ===' && brew list --cask",
            category: "Dev",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Dọn Docker images & build cache dư thừa",
            command: "docker system df && docker system prune -f",
            category: "Dev",
            terminalChoice: .terminalApp,
            isPinned: false
        ),

        // Mạng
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
            name: "Xem IP nội bộ, Gateway & IP Public",
            command: "iface=$(route get default 2>/dev/null | awk '/interface:/{print $2}'); gw=$(route get default 2>/dev/null | awk '/gateway:/{print $2}'); localip=$(ipconfig getifaddr \"$iface\" 2>/dev/null); pubip=$(curl -s --max-time 4 https://api.ipify.org); echo \"Interface: $iface\\nLocal IP:  $localip\\nGateway:   $gw\\nPublic IP: $pubip\"",
            category: "Mạng",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Ping kiểm tra độ trễ 1.1.1.1 & 8.8.8.8",
            command: "ping -c 4 1.1.1.1 && echo '---' && ping -c 4 8.8.8.8",
            category: "Mạng",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Quét thiết bị đang online trong mạng LAN",
            command: "arp -a | grep -v 'incomplete'",
            category: "Mạng",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xem thông số Wi-Fi & tốc độ kết nối",
            command: "system_profiler SPAirPortDataType 2>/dev/null | awk '/Current Network Information:/,/Other Local Wi-Fi Networks:/' | head -n 16",
            category: "Mạng",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Khởi động lại kết nối Wi-Fi (en0)",
            command: "networksetup -setairportpower en0 off && sleep 1 && networksetup -setairportpower en0 on && echo '📶 Đã khởi động lại Wi-Fi (en0)!'",
            category: "Mạng",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),

        // Hệ thống
        SavedTerminalCommand(
            name: "Thông tin macOS & Uptime",
            command: "sw_vers && uname -m && uptime",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Kiểm tra Pin & Chu kỳ sạc",
            command: "pmset -g batt && system_profiler SPPowerDataType 2>/dev/null | grep -E 'Cycle Count|Condition|Maximum Capacity|State of Charge' || true",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xem app đang ngăn Mac ngủ (Assertions)",
            command: "pmset -g assertions",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Dung lượng phân vùng & Ổ đĩa (df -h)",
            command: "df -h / /System/Volumes/Data",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Giải phóng RAM Cache bị chiếm dụng (Purge)",
            command: "sudo purge && echo '✅ Đã làm mới bộ nhớ RAM Cache!'",
            category: "Hệ thống",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Giữ Mac không ngủ trong 1 giờ (Caffeinate)",
            command: "echo '☕ Đang giữ Mac thức 60 phút (nhấn Ctrl+C để dừng)...' && caffeinate -dims -t 3600",
            category: "Hệ thống",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Lịch sử khởi động / tắt máy gần đây",
            command: "last reboot | head -n 15",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Kiểm tra bảo mật SIP & Gatekeeper",
            command: "csrutil status; spctl --status || true",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),

        // Dọn dẹp
        SavedTerminalCommand(
            name: "Đo dung lượng Cache Dev (Xcode/npm/Brew)",
            command: "du -sh ~/Library/Developer/Xcode/DerivedData ~/Library/Caches/CocoaPods ~/.npm ~/.pnpm-store ~/Library/Caches/Homebrew 2>/dev/null || true",
            category: "Dọn dẹp",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Dọn sạch cache & gói cũ của Homebrew",
            command: "brew cleanup --prune=all && brew autoremove && echo '✅ Đã dọn sạch cache Homebrew!'",
            category: "Dọn dẹp",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Tìm Top 20 file nặng (>100MB) trong Home",
            command: "find ~ -maxdepth 4 -type f -size +100M -exec ls -lh {} + 2>/dev/null | sort -k5 -hr | head -n 20",
            category: "Dọn dẹp",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xoá sạch Xcode DerivedData",
            command: "du -sh ~/Library/Developer/Xcode/DerivedData 2>/dev/null; rm -rf ~/Library/Developer/Xcode/DerivedData/* && echo '✅ Đã dọn Xcode DerivedData!'",
            category: "Dọn dẹp",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Đánh lại chỉ mục tìm kiếm Spotlight",
            command: "sudo mdutil -E / && echo '🔍 Đang xây dựng lại chỉ mục Spotlight!'",
            category: "Dọn dẹp",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Làm mới Cache Font hệ thống",
            command: "sudo atsutil databases -remove && atsutil server -shutdown && atsutil server -ping && echo '✅ Đã làm mới Font Cache!'",
            category: "Dọn dẹp",
            terminalChoice: .terminalApp,
            isPinned: false
        ),

        // macOS
        SavedTerminalCommand(
            name: "Hiện / Ẩn file ẩn trong Finder (Bật/Tắt)",
            command: "cur=$(defaults read com.apple.finder AppleShowAllFiles 2>/dev/null || echo 0); if [ \"$cur\" = \"1\" ] || [ \"$cur\" = \"TRUE\" ] || [ \"$cur\" = \"true\" ]; then defaults write com.apple.finder AppleShowAllFiles -bool false; echo '🙈 Đã ẨN file ẩn'; else defaults write com.apple.finder AppleShowAllFiles -bool true; echo '👁️ Đã HIỆN file ẩn'; fi; killall Finder",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Gỡ lỗi \"App bị hỏng\" / Quarantine (xattr)",
            command: "printf 'Kéo thả app/file vào đây rồi nhấn Enter: '; IFS= read -r target; target=\"${target#\"${target%%[![:space:]]*}\"}\"; target=\"${target%\"${target##*[![:space:]]}\"}\"; target=\"${target//\\\\ / }\"; xattr -cr \"$target\" && echo '✅ Đã gỡ thuộc tính quarantine!'",
            category: "macOS",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Khởi động lại Finder, Dock & Control Center",
            command: "killall Finder Dock SystemUIServer && echo '✅ Đã làm mới Finder, Dock & Menu Bar!'",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Làm mới menu \"Mở bằng...\" (LaunchServices)",
            command: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -kill -r -domain local -domain system -domain user && echo '✅ Đã làm mới LaunchServices!'",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Đổi Screenshot giữa PNG và JPG",
            command: "cur=$(defaults read com.apple.screencapture type 2>/dev/null || echo png); if [ \"$cur\" = \"jpg\" ]; then defaults write com.apple.screencapture type png; echo '📸 Đã đổi Screenshot về PNG'; else defaults write com.apple.screencapture type jpg; echo '📸 Đã đổi Screenshot sang JPG (nhẹ hơn)'; fi; killall SystemUIServer",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Tắt độ trễ ẩn/hiện Dock (Instant Dock)",
            command: "defaults write com.apple.dock autohide-delay -float 0 && defaults write com.apple.dock autohide-time-modifier -float 0.15 && killall Dock && echo '⚡ Dock hiện tức thì!'",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Khôi phục tốc độ Dock macOS mặc định",
            command: "defaults delete com.apple.dock autohide-delay 2>/dev/null; defaults delete com.apple.dock autohide-time-modifier 2>/dev/null; killall Dock && echo '↩️ Đã khôi phục tốc độ Dock mặc định!'",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),

        // Hệ thống (bổ sung nâng cao)
        SavedTerminalCommand(
            name: "Kiểm tra sức khỏe SSD (SMART & TRIM)",
            command: "diskutil info / | grep -E 'Device Node|Protocol|Solid State|SMART Status|Disk Size' && system_profiler SPNVMeDataType 2>/dev/null | grep -E 'Model|Capacity|TRIM|S.M.A.R.T' || true",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Áp lực RAM & Top 15 tiến trình ngốn RAM",
            command: "memory_pressure | head -n 6 && echo '\\n=== Top 15 RAM ===' && ps -axo pid,rss,%mem,comm -m | head -n 16 | awk 'NR==1{print $0} NR>1{printf \"%6s %7.1f MB %5s%%  %s\\n\", $1, $2/1024, $3, $4}'",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Top 15 tiến trình ngốn CPU nhất",
            command: "ps -axo pid,%cpu,%mem,comm -r | head -n 16",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Theo dõi CPU/RAM trực tiếp (top)",
            command: "top -o cpu",
            category: "Hệ thống",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xem thiết bị USB & Thunderbolt đang kết nối",
            command: "system_profiler SPUSBDataType SPThunderboltDataType 2>/dev/null | grep -E 'Product ID|Vendor|Manufacturer|Speed|Device Name|Link Speed' -B 1 | head -n 45",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Liệt kê ứng dụng & dịch vụ tự khởi động",
            command: "ls -1 ~/Library/LaunchAgents /Library/LaunchAgents /Library/LaunchDaemons 2>/dev/null",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Khóa / Tắt màn hình ngay lập tức",
            command: "pmset displaysleepnow",
            category: "Hệ thống",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Khởi động lại Âm thanh CoreAudio (sửa mất tiếng)",
            command: "sudo killall coreaudiod && echo '🔊 Đã khởi động lại hệ thống âm thanh CoreAudio!'",
            category: "Hệ thống",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Khởi động lại Bluetooth Daemon",
            command: "sudo pkill bluetoothd && echo '🦷 Đã khởi động lại Bluetooth!'",
            category: "Hệ thống",
            terminalChoice: .terminalApp,
            isPinned: false
        ),

        // Dọn dẹp (bổ sung nâng cao)
        SavedTerminalCommand(
            name: "Xem bản chụp Time Machine ẩn chiếm SSD",
            command: "tmutil listlocalsnapshots /",
            category: "Dọn dẹp",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xoá bản chụp Time Machine nội bộ (giải phóng SSD)",
            command: "tmutil thinlocalsnapshots / 999999999999 4 && echo '✅ Đã dọn bản chụp Time Machine nội bộ!'",
            category: "Dọn dẹp",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Đo dung lượng từng thư mục trong Home (~)",
            command: "du -sh ~/* 2>/dev/null | sort -hr | head -n 20",
            category: "Dọn dẹp",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xoá dữ liệu Clipboard hiện tại",
            command: "pbcopy < /dev/null && echo '📋 Đã xoá sạch bộ nhớ tạm Clipboard!'",
            category: "Dọn dẹp",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Dọn sạch toàn bộ Thùng rác (~/.Trash)",
            command: "rm -rf ~/.Trash/* && echo '🗑️ Đã dọn sạch Thùng rác!'",
            category: "Dọn dẹp",
            terminalChoice: .terminalApp,
            isPinned: false
        ),

        // Dev (bổ sung nâng cao)
        SavedTerminalCommand(
            name: "Xem & Copy Public SSH Key vào Clipboard",
            command: "key=$(ls ~/.ssh/*.pub 2>/dev/null | head -n1); [ -n \"$key\" ] && cat \"$key\" && cat \"$key\" | pbcopy && echo \"\\n✅ Đã copy $key vào Clipboard!\" || echo 'Chưa tìm thấy SSH key tại ~/.ssh/'",
            category: "Dev",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xem cây lịch sử Git (15 commit gần nhất)",
            command: "printf 'Kéo thư mục Repo Git vào đây rồi nhấn Enter: '; IFS= read -r dir; dir=\"${dir#\"${dir%%[![:space:]]*}\"}\"; dir=\"${dir%\"${dir##*[![:space:]]}\"}\"; dir=\"${dir//\\\\ / }\"; cd \"$dir\" && git status -sb && git log --oneline --graph --decorate -n 15",
            category: "Dev",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Dọn các nhánh Git local đã merge xong",
            command: "printf 'Kéo thư mục Repo Git vào đây rồi nhấn Enter: '; IFS= read -r dir; dir=\"${dir#\"${dir%%[![:space:]]*}\"}\"; dir=\"${dir%\"${dir##*[![:space:]]}\"}\"; dir=\"${dir//\\\\ / }\"; cd \"$dir\" && branches=$(git branch --merged | grep -Ev '(^\\*|main|master|dev)'); [ -n \"$branches\" ] && echo \"$branches\" | xargs git branch -d && echo '✅ Đã dọn các nhánh Git đã merge!' || echo 'Không có nhánh thừa nào cần dọn.'",
            category: "Dev",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Bật nhanh Web Server chia sẻ thư mục (Port 8000)",
            command: "printf 'Kéo thư mục cần chia sẻ (Enter = Desktop): '; IFS= read -r dir; dir=\"${dir#\"${dir%%[![:space:]]*}\"}\"; dir=\"${dir%\"${dir##*[![:space:]]}\"}\"; dir=\"${dir//\\\\ / }\"; cd \"${dir:-$HOME/Desktop}\" && echo '🌐 Đang chia sẻ tại http://localhost:8000 (Ctrl+C để tắt)' && python3 -m http.server 8000",
            category: "Dev",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Kiểm tra mã băm SHA-256 của một file",
            command: "printf 'Kéo thả file cần tính SHA-256 vào đây: '; IFS= read -r f; f=\"${f#\"${f%%[![:space:]]*}\"}\"; f=\"${f%\"${f##*[![:space:]]}\"}\"; f=\"${f//\\\\ / }\"; shasum -a 256 \"$f\"",
            category: "Dev",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Kiểm tra gói Homebrew & npm global có bản mới",
            command: "which brew >/dev/null && brew outdated; which npm >/dev/null && npm outdated -g || true",
            category: "Dev",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),

        // Mạng (bổ sung nâng cao)
        SavedTerminalCommand(
            name: "Đo tốc độ mạng thật bằng Apple networkQuality",
            command: "networkQuality",
            category: "Mạng",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xem DNS Server đang dùng thực tế (scutil)",
            command: "scutil --dns | awk '/nameserver\\[/{print $0}' | sort -u",
            category: "Mạng",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Xem lưu lượng mạng từng app (nettop)",
            command: "nettop -P -L 1 -J bytes_in,bytes_out | head -n 25",
            category: "Mạng",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Kiểm tra chứng chỉ SSL & hạn sử dụng Domain",
            command: "printf 'Nhập domain cần kiểm tra (VD google.com): '; read host; echo | openssl s_client -servername \"$host\" -connect \"$host\":443 2>/dev/null | openssl x509 -noout -dates -subject -issuer",
            category: "Mạng",
            terminalChoice: .terminalApp,
            isPinned: false
        ),

        // macOS (bổ sung nâng cao)
        SavedTerminalCommand(
            name: "Kiểm tra bản cập nhật macOS mới nhất",
            command: "softwareupdate -l",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Bật / Tắt bóng đổ khi chụp cửa sổ Screenshot",
            command: "cur=$(defaults read com.apple.screencapture disable-shadow 2>/dev/null || echo 0); if [ \"$cur\" = \"1\" ] || [ \"$cur\" = \"TRUE\" ] || [ \"$cur\" = \"true\" ]; then defaults write com.apple.screencapture disable-shadow -bool false; echo '🖼️ Đã BẬT bóng đổ Screenshot'; else defaults write com.apple.screencapture disable-shadow -bool true; echo '🖼️ Đã TẮT bóng đổ Screenshot'; fi; killall SystemUIServer",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Hẹn giờ tự động tắt màn hình sau X phút",
            command: "printf 'Hẹn tắt màn hình sau bao nhiêu phút? (VD 30): '; read mins; sleep $((mins * 60)) && pmset displaysleepnow",
            category: "macOS",
            terminalChoice: .terminalApp,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Mở nhanh thư mục hệ thống ẩn ~/Library",
            command: "open ~/Library && echo '📂 Đã mở ~/Library trong Finder!'",
            category: "macOS",
            terminalChoice: .inlineOutput,
            isPinned: false
        ),
        SavedTerminalCommand(
            name: "Ép thoát ứng dụng bị treo (Force Kill)",
            command: "printf 'Nhập tên ứng dụng bị treo (VD Safari, Xcode): '; read appname; killall -9 \"$appname\" && echo \"💥 Đã đóng cưỡng bức $appname\"",
            category: "macOS",
            terminalChoice: .terminalApp,
            isPinned: false
        )
    ]

    @discardableResult
    func restoreBuiltInPresets(silentIfZero: Bool = false) -> Int {
        var existingCommands = Set(commands.map { $0.command.trimmingCharacters(in: .whitespacesAndNewlines) })
        var existingNames = Set(commands.map { $0.name.lowercased() })
        var addedCount = 0

        for preset in Self.builtInPresetCommands {
            let trimmedCmd = preset.command.trimmingCharacters(in: .whitespacesAndNewlines)
            if existingCommands.contains(trimmedCmd) || existingNames.contains(preset.name.lowercased()) {
                continue
            }
            commands.append(preset)
            existingCommands.insert(trimmedCmd)
            existingNames.insert(preset.name.lowercased())
            addedCount += 1
        }

        if addedCount > 0 {
            saveCommands()
            showStatus("Đã thêm \(addedCount) lệnh Terminal hữu ích vào danh sách", isError: false)
        } else if !silentIfZero {
            showStatus("Tất cả \(Self.builtInPresetCommands.count) lệnh mẫu hữu ích đều đã có sẵn", isError: false)
        }
        return addedCount
    }

    private func loadCommands() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([SavedTerminalCommand].self, from: data) {
            commands = decoded
        } else if !UserDefaults.standard.bool(forKey: seededKey) {
            commands = Self.builtInPresetCommands
            UserDefaults.standard.set(true, forKey: seededKey)
            UserDefaults.standard.set(true, forKey: seededV2Key)
            UserDefaults.standard.set(true, forKey: seededV3Key)
            saveCommands()
            return
        }

        // Non-destructive upgrade: append newly added built-in utility commands once without overwriting user edits
        if !UserDefaults.standard.bool(forKey: seededV2Key)
            || !UserDefaults.standard.bool(forKey: seededV3Key)
            || !UserDefaults.standard.bool(forKey: seededV4Key) {
            UserDefaults.standard.set(true, forKey: seededKey)
            UserDefaults.standard.set(true, forKey: seededV2Key)
            UserDefaults.standard.set(true, forKey: seededV3Key)
            UserDefaults.standard.set(true, forKey: seededV4Key)

            // Refresh existing untouched preset shell snippets that improved drag-path trimming
            let presetByName = Dictionary(uniqueKeysWithValues: Self.builtInPresetCommands.map { ($0.name, $0.command) })
            let upgradeNames: Set<String> = [
                "Gỡ lỗi \"App bị hỏng\" / Quarantine (xattr)",
                "Xem cây lịch sử Git (15 commit gần nhất)",
                "Dọn các nhánh Git local đã merge xong",
                "Bật nhanh Web Server chia sẻ thư mục (Port 8000)",
                "Kiểm tra mã băm SHA-256 của một file"
            ]
            for i in commands.indices where upgradeNames.contains(commands[i].name) {
                if let updated = presetByName[commands[i].name], commands[i].command.contains("; read ") {
                    commands[i].command = updated
                }
            }
            _ = restoreBuiltInPresets(silentIfZero: true)
            saveCommands()
            statusMessage = ""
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
