import Foundation
import SwiftUI

enum FanTempSource: String, CaseIterable, Identifiable, Codable {
    case maxCpuGpu = "max"
    case cpu = "cpu"
    case gpu = "gpu"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .maxCpuGpu: return "Max (CPU / GPU)"
        case .cpu: return "CPU Only"
        case .gpu: return "GPU Only"
        }
    }
}

enum FanControlMode: String, CaseIterable, Identifiable, Codable {
    case systemAuto = "system"
    case customCurve = "curve"
    case manualFixed = "manual"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .systemAuto: return "macOS Auto"
        case .customCurve: return "Auto Curve"
        case .manualFixed: return "Manual RPM"
        }
    }
}

enum DockMinimizeAction: String, CaseIterable, Identifiable, Codable {
    case minimizeWindows = "minimize"
    case hideApp = "hide"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .minimizeWindows: return "Thu nhỏ cửa sổ (Minimize)"
        case .hideApp: return "Ẩn ứng dụng (Hide App)"
        }
    }
}

enum DockBarPlacement: String, CaseIterable, Identifiable, Codable {
    case attachRightOfDock = "attachRight"
    case attachLeftOfDock = "attachLeft"
    case bottomCenter = "bottomCenter"
    case bottomRight = "bottomRight"
    case bottomLeft = "bottomLeft"
    case topRight = "topRight"
    case freeFloating = "floating"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .attachRightOfDock: return "Nối liền cạnh phải Dock"
        case .attachLeftOfDock: return "Nối liền cạnh trái Dock"
        case .bottomCenter: return "Giữa cạnh dưới"
        case .bottomRight: return "Góc dưới phải"
        case .bottomLeft: return "Góc dưới trái"
        case .topRight: return "Góc trên phải"
        case .freeFloating: return "Tự do (Kéo thả / X-Y)"
        }
    }
}

enum DockBarTheme: String, CaseIterable, Identifiable, Codable {
    case liquidGlass = "liquid"
    case darkObsidian = "obsidian"
    case frostedLight = "light"
    case vibrantNeon = "neon"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .liquidGlass: return "Liquid Glass"
        case .darkObsidian: return "Dark Obsidian"
        case .frostedLight: return "Frosted Light"
        case .vibrantNeon: return "Vibrant Glass"
        }
    }
}

enum InputToggleShortcut: String, CaseIterable, Identifiable, Codable {
    case optionZ = "optZ"
    case ctrlSpace = "ctrlSpace"
    case none = "none"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .optionZ: return "Option + Z (⌥Z)"
        case .ctrlSpace: return "Control + Space (⌃Space)"
        case .none: return "Tắt phím tắt"
        }
    }
}

struct AutoEnglishApp: Identifiable, Codable, Hashable, Sendable {
    var id: String { bundleID }
    let bundleID: String
    var name: String
}

struct TrustedRemoteDevice: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var name: String
    let token: String
    var platform: String
    var lastIP: String
    let createdAt: Date
    var lastSeenAt: Date
}

struct LANSharedFileEntry: Identifiable, Codable, Hashable, Sendable {
    let id: String
    var path: String
    var name: String
    var sizeBytes: Int64
    var addedAt: Date
}

struct LANSpeedTestResult: Codable, Hashable, Sendable {
    var deviceName: String
    var pingAvgMs: Double
    var jitterMs: Double
    var downloadMbps: Double
    var uploadMbps: Double
    var measuredAt: Date
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    // MARK: - Dock Extension Bar (DockFix-style)
    @AppStorage("dockbar_placement") var dockBarPlacementRaw: String = DockBarPlacement.attachLeftOfDock.rawValue
    @AppStorage("dockbar_theme") var dockBarThemeRaw: String = DockBarTheme.liquidGlass.rawValue
    @AppStorage("dockbar_showClock") var showClockInDockBar: Bool = true
    @AppStorage("dockbar_showDate") var showClockDate: Bool = true
    @AppStorage("dockbar_showSeconds") var showClockSeconds: Bool = false
    @AppStorage("dockbar_showShelf") var showShelfInDockBar: Bool = true
    @AppStorage("dockbar_showTerminal") var showTerminalInDockBar: Bool = true
    @AppStorage("dockbar_showRemote") var showRemoteInDockBar: Bool = true
    @AppStorage("dropshelf_autoRevealOnDrag") var dropShelfAutoRevealOnDrag: Bool = true
    @AppStorage("dropshelf_autoCollapseAfterDrag") var dropShelfAutoCollapseAfterDrag: Bool = true
    @AppStorage("dockbar_scale") var dockBarScale: Double = 1.0
    @AppStorage("dockbar_height") var dockBarHeight: Double = 52.0
    @AppStorage("dockbar_autoSyncMacDockSize") var autoSyncMacDockSize: Bool = true
    @AppStorage("dockbar_floatX") var dockBarFloatX: Double = -1
    @AppStorage("dockbar_floatY") var dockBarFloatY: Double = -1

    // MARK: - Vietnamese Simple Telex Input Method
    @AppStorage("ime_engineEnabled") var imeEngineEnabled: Bool = true
    @AppStorage("ime_vietnameseActive") var imeVietnameseActive: Bool = true
    @AppStorage("ime_showIndicator") var showInputIndicator: Bool = true
    @AppStorage("ime_fixBrowserAutocomplete") var imeFixBrowserAutocomplete: Bool = true
    @AppStorage("ime_sendStepByStep") var imeSendStepByStep: Bool = false
    @AppStorage("ime_toggleShortcut") var imeToggleShortcutRaw: String = InputToggleShortcut.optionZ.rawValue
    @AppStorage("ime_autoEnglishAppsJSON") var autoEnglishAppsJSON: String = "[]"

    var imeToggleShortcut: InputToggleShortcut {
        get { InputToggleShortcut(rawValue: imeToggleShortcutRaw) ?? .optionZ }
        set { imeToggleShortcutRaw = newValue.rawValue; objectWillChange.send() }
    }

    var autoEnglishApps: [AutoEnglishApp] {
        get {
            guard let data = autoEnglishAppsJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([AutoEnglishApp].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let str = String(data: data, encoding: .utf8) {
                autoEnglishAppsJSON = str
                objectWillChange.send()
            }
        }
    }

    func addAutoEnglishApp(bundleID: String, name: String) {
        var list = autoEnglishApps
        guard !list.contains(where: { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }) else { return }
        list.append(AutoEnglishApp(bundleID: bundleID, name: name))
        list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        autoEnglishApps = list
    }

    func removeAutoEnglishApp(bundleID: String) {
        autoEnglishApps = autoEnglishApps.filter { $0.bundleID.caseInsensitiveCompare(bundleID) != .orderedSame }
    }

    var dockBarPlacement: DockBarPlacement {
        get { DockBarPlacement(rawValue: dockBarPlacementRaw) ?? .attachLeftOfDock }
        set { dockBarPlacementRaw = newValue.rawValue; objectWillChange.send() }
    }

    var dockBarTheme: DockBarTheme {
        get { DockBarTheme(rawValue: dockBarThemeRaw) ?? .liquidGlass }
        set { dockBarThemeRaw = newValue.rawValue; objectWillChange.send() }
    }

    // MARK: - Dock Bar Metric Toggles (Individual Granular Controls)
    @AppStorage("mb_showCPU") var showCPUInMenuBar: Bool = true
    @AppStorage("mb_showGPU") var showGPUInMenuBar: Bool = true
    @AppStorage("mb_showRAM") var showRAMInMenuBar: Bool = true
    @AppStorage("mb_showDisk") var showDiskInMenuBar: Bool = true
    @AppStorage("mb_showTemp") var showTempInMenuBar: Bool = false
    @AppStorage("mb_showFan") var showFanInMenuBar: Bool = false
    @AppStorage("mb_showDisplayRes") var showDisplayRes: Bool = true
    @AppStorage("mb_showDisplayRefresh") var showDisplayRefresh: Bool = true
    @AppStorage("mb_showDisplayColorBit") var showDisplayColorBit: Bool = true
    @AppStorage("mb_showDisplayProfile") var showDisplayProfile: Bool = true
    @AppStorage("poll_interval") var pollingInterval: Double = 2.0

    var hasAnyDisplayMetricEnabled: Bool {
        showDisplayRes || showDisplayRefresh || showDisplayColorBit || showDisplayProfile
    }

    // MARK: - Dock Click-to-Minimize
    @AppStorage("dock_clickToMinimize") var dockClickToMinimize: Bool = true
    @AppStorage("dock_minimizeAction") var dockMinimizeActionRaw: String = DockMinimizeAction.minimizeWindows.rawValue

    var dockMinimizeAction: DockMinimizeAction {
        get { DockMinimizeAction(rawValue: dockMinimizeActionRaw) ?? .minimizeWindows }
        set { dockMinimizeActionRaw = newValue.rawValue; objectWillChange.send() }
    }

    // MARK: - Auto Fan Curve Settings
    @AppStorage("fan_mode") var fanModeRaw: String = FanControlMode.systemAuto.rawValue
    @AppStorage("fan_tempSource") var fanTempSourceRaw: String = FanTempSource.maxCpuGpu.rawValue
    /// Temperature (°C) at which fan starts ramping up above minimum speed
    @AppStorage("fan_startTemp") var fanStartTemp: Double = 55.0
    /// Temperature (°C) at which fan reaches maximum speed
    @AppStorage("fan_maxTemp") var fanMaxTemp: Double = 85.0
    /// Minimum fan speed percentage (0-100%) within [F0Mn, F0Mx]
    @AppStorage("fan_minPercent") var fanMinPercent: Double = 10.0
    /// Maximum fan speed percentage (0-100%) within [F0Mn, F0Mx]
    @AppStorage("fan_maxPercent") var fanMaxPercent: Double = 100.0
    /// Manual speed percentage when in Manual mode
    @AppStorage("fan_manualPercent") var fanManualPercent: Double = 50.0

    var fanMode: FanControlMode {
        get { FanControlMode(rawValue: fanModeRaw) ?? .systemAuto }
        set { fanModeRaw = newValue.rawValue; objectWillChange.send() }
    }

    var fanTempSource: FanTempSource {
        get { FanTempSource(rawValue: fanTempSourceRaw) ?? .maxCpuGpu }
        set { fanTempSourceRaw = newValue.rawValue; objectWillChange.send() }
    }

    func applyFanPreset(_ name: String) {
        switch name {
        case "silent":
            fanMode = .customCurve
            fanStartTemp = 65
            fanMaxTemp = 92
            fanMinPercent = 0
            fanMaxPercent = 85
        case "balanced":
            fanMode = .customCurve
            fanStartTemp = 55
            fanMaxTemp = 85
            fanMinPercent = 10
            fanMaxPercent = 100
        case "cool":
            fanMode = .customCurve
            fanStartTemp = 45
            fanMaxTemp = 75
            fanMinPercent = 25
            fanMaxPercent = 100
        case "max":
            fanMode = .manualFixed
            fanManualPercent = 100
        default:
            fanMode = .systemAuto
        }
    }

    // MARK: - QR Remote & LAN File Transfer
    @AppStorage("remote_enabled") var remoteServerEnabled: Bool = true
    @AppStorage("remote_port") var remoteServerPort: Int = 58210
    @AppStorage("remote_secret") var remotePairingSecret: String = ""
    @AppStorage("remote_pin") var remotePairingPIN: String = ""
    @AppStorage("remote_trustedDevicesJSON") var trustedRemoteDevicesJSON: String = "[]"
    @AppStorage("remote_receiveFolderPath") var remoteReceiveFolderPath: String = ""
    @AppStorage("remote_trackpadSensitivity") var remoteTrackpadSensitivity: Double = 1.0

    var resolvedRemoteReceiveFolder: URL {
        if !remoteReceiveFolderPath.isEmpty {
            return URL(fileURLWithPath: remoteReceiveFolderPath, isDirectory: true)
        }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        return downloads.appendingPathComponent("TrueMac Share", isDirectory: true)
    }

    func ensureRemoteCredentials() {
        if remotePairingSecret.isEmpty {
            remotePairingSecret = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
        if remotePairingPIN.count != 6 {
            remotePairingPIN = String(format: "%06d", Int.random(in: 100000...999999))
        }
    }

    func regenerateRemoteCredentials() {
        remotePairingSecret = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        remotePairingPIN = String(format: "%06d", Int.random(in: 100000...999999))
        objectWillChange.send()
    }

    var trustedRemoteDevices: [TrustedRemoteDevice] {
        get {
            guard let data = trustedRemoteDevicesJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([TrustedRemoteDevice].self, from: data) else {
                return []
            }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let str = String(data: data, encoding: .utf8) {
                trustedRemoteDevicesJSON = str
                objectWillChange.send()
            }
        }
    }
}
