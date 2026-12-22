import Foundation
import IOKit
import Darwin
import AppKit

struct FanInfo: Identifiable, Sendable {
    let id: Int
    var name: String
    var currentRPM: Double
    var minRPM: Double
    var maxRPM: Double
    var targetRPM: Double
    var isManual: Bool

    var speedPercent: Double {
        guard maxRPM > minRPM else { return 0 }
        return min(100, max(0, ((currentRPM - minRPM) / (maxRPM - minRPM)) * 100.0))
    }
}

struct ThermalFanState: Sendable {
    var cpuTempC: Double = 0
    var cpuPeakTempC: Double = 0
    var gpuTempC: Double = 0
    var gpuPeakTempC: Double = 0
    var fans: [FanInfo] = []
    var helperInstalled: Bool = false
    var helperStatusMessage: String = ""
    var lastAppliedTargetRPM: Double? = nil
    var appliedTargetRPMByFan: [Int: Double] = [:]
    var activeControlTempC: Double = 0
}

@MainActor
final class ThermalFanService: ObservableObject {
    @Published private(set) var state = ThermalFanState()

    private var smcConn: io_connect_t = 0
    private var discoveredCPUTempKeys: [String] = []
    private var discoveredGPUTempKeys: [String] = []
    private var timer: Timer?
    private var lastAppliedRPM: Double = -1
    private var lastAppliedMode: FanControlMode?
    private var lastCommandHeartbeat: CFAbsoluteTime = 0

    private let socketPath = "/var/run/truemac-smc.sock"
    private let helperInstallPath = "/Library/PrivilegedHelperTools/com.truemac.smchelper"
    private let plistInstallPath = "/Library/LaunchDaemons/com.truemac.smchelper.plist"

    init() {
        openSMC()
        discoverThermalKeys()
        checkHelperStatus()
        sampleAndControl()
    }

    deinit {
        if smcConn != 0 {
            IOServiceClose(smcConn)
        }
    }

    func start(interval: TimeInterval) {
        timer?.invalidate()
        let safeInterval = max(1.0, min(10.0, interval))
        timer = Timer.scheduledTimer(withTimeInterval: safeInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleAndControl()
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        restoreAutoControlOnExitIfNeeded()
    }

    /// Safely releases manual AppleSMC fan override back to macOS `thermalmonitord` on app exit.
    func restoreAutoControlOnExitIfNeeded() {
        guard AppSettings.shared.fanMode != .systemAuto || (lastAppliedMode != nil && lastAppliedMode != .systemAuto) else {
            return
        }
        let allRes = sendHelperCommand("auto all")
        if !allRes.hasPrefix("OK") {
            for fan in state.fans {
                _ = sendHelperCommand("auto \(fan.id)")
            }
        }
        lastAppliedMode = .systemAuto
        lastAppliedRPM = -1
    }

    // MARK: - Low-level SMC Reader (No root needed)
    private func openSMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        IOServiceOpen(service, mach_task_self_, 0, &smcConn)
    }

    private func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for b in s.utf8.prefix(4) { r = (r << 8) | UInt32(b) }
        return r
    }

    private func readSMCRaw(_ key: String) -> (dataType: String, bytes: [UInt8])? {
        guard smcConn != 0 else { return nil }
        var inp = [UInt8](repeating: 0, count: 80)
        var out = [UInt8](repeating: 0, count: 80)
        let k = fourCC(key)
        inp.withUnsafeMutableBytes { $0.storeBytes(of: k, toByteOffset: 0, as: UInt32.self) }
        inp[42] = 9 // kSMCGetKeyInfo
        var outSize = 80
        guard IOConnectCallStructMethod(smcConn, 2, &inp, 80, &out, &outSize) == KERN_SUCCESS,
              out[40] == 0 else { return nil }

        let dataSize = out.withUnsafeBytes { $0.load(fromByteOffset: 28, as: UInt32.self) }
        let dt = out.withUnsafeBytes { $0.load(fromByteOffset: 32, as: UInt32.self) }
        let dtStr = String(bytes: [
            UInt8((dt >> 24) & 0xFF),
            UInt8((dt >> 16) & 0xFF),
            UInt8((dt >> 8) & 0xFF),
            UInt8(dt & 0xFF)
        ], encoding: .ascii) ?? ""

        inp.withUnsafeMutableBytes { $0.storeBytes(of: dataSize, toByteOffset: 28, as: UInt32.self) }
        inp[42] = 5 // kSMCReadKey
        outSize = 80
        guard IOConnectCallStructMethod(smcConn, 2, &inp, 80, &out, &outSize) == KERN_SUCCESS,
              out[40] == 0 else { return nil }

        return (dtStr, Array(out[48..<(48 + min(Int(dataSize), 32))]))
    }

    private func readSMCDouble(_ key: String) -> Double? {
        guard let (dt, bytes) = readSMCRaw(key) else { return nil }
        switch dt {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let val = bytes.withUnsafeBytes { $0.load(as: Float.self) }
            return Double(val)
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
            return Double(raw) / 256.0
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(raw) / 4.0
        case "ui8 ":
            guard bytes.count >= 1 else { return nil }
            return Double(bytes[0])
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
        default:
            return nil
        }
    }

    private func discoverThermalKeys() {
        guard smcConn != 0 else { return }
        var cpuKeys: [String] = []
        var gpuKeys: [String] = []

        if let (_, b) = readSMCRaw("#KEY"), b.count == 4 {
            let total = (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
            for idx in 0..<min(total, 4096) {
                var inp = [UInt8](repeating: 0, count: 80)
                var out = [UInt8](repeating: 0, count: 80)
                inp[42] = 8 // kSMCGetKeyFromIndex
                inp.withUnsafeMutableBytes { $0.storeBytes(of: idx, toByteOffset: 44, as: UInt32.self) }
                var outSize = 80
                guard IOConnectCallStructMethod(smcConn, 2, &inp, 80, &out, &outSize) == KERN_SUCCESS else { continue }
                let kVal = out.withUnsafeBytes { $0.load(fromByteOffset: 0, as: UInt32.self) }
                let key = String(bytes: [
                    UInt8((kVal >> 24) & 0xFF),
                    UInt8((kVal >> 16) & 0xFF),
                    UInt8((kVal >> 8) & 0xFF),
                    UInt8(kVal & 0xFF)
                ], encoding: .ascii) ?? ""

                // Apple Silicon M1-M4: Tp* (P-cores), Te* (E-cores), Tg* (GPU cores)
                // Intel Macs: TC* (CPU), TG* (GPU)
                if key.hasPrefix("Tp") || key.hasPrefix("Te") || key.hasPrefix("TC0") || key.hasPrefix("TC1") {
                    if let val = readSMCDouble(key), val > 15 && val < 120 {
                        cpuKeys.append(key)
                    }
                } else if key.hasPrefix("Tg") || key.hasPrefix("TG0") {
                    if let val = readSMCDouble(key), val > 15 && val < 120 {
                        gpuKeys.append(key)
                    }
                }
            }
        }

        // Fallbacks if enumeration skipped
        if cpuKeys.isEmpty {
            cpuKeys = ["Tp01", "Tp05", "Tp09", "Tp0f", "Te05", "Te09", "TC0P", "TC0D"]
        }
        if gpuKeys.isEmpty {
            gpuKeys = ["Tg05", "Tg0D", "Tg0f", "Tg0C", "TG0P", "TG0D"]
        }

        discoveredCPUTempKeys = cpuKeys
        discoveredGPUTempKeys = gpuKeys
    }

    // MARK: - Sample Temps & Fans + Evaluate Auto Fan Curve
    func sampleAndControl(forceApply: Bool = false) {
        var next = state

        // 1. CPU Temperatures
        let cpuVals = discoveredCPUTempKeys.compactMap { readSMCDouble($0) }.filter { $0 > 10 && $0 < 125 }
        if !cpuVals.isEmpty {
            next.cpuTempC = cpuVals.reduce(0, +) / Double(cpuVals.count)
            next.cpuPeakTempC = cpuVals.max() ?? next.cpuTempC
        }

        // 2. GPU Temperatures
        let gpuVals = discoveredGPUTempKeys.compactMap { readSMCDouble($0) }.filter { $0 > 10 && $0 < 125 }
        if !gpuVals.isEmpty {
            next.gpuTempC = gpuVals.reduce(0, +) / Double(gpuVals.count)
            next.gpuPeakTempC = gpuVals.max() ?? next.gpuTempC
        }

        // 3. Fans
        let fanCount = Int(readSMCDouble("FNum") ?? 0)
        let intelManualMask: UInt16 = {
            if let (_, bytes) = readSMCRaw("FS! "), bytes.count >= 2 {
                return (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            }
            return 0
        }()
        var fans: [FanInfo] = []
        for i in 0..<min(fanCount, 4) {
            let cur = readSMCDouble("F\(i)Ac") ?? 0
            let mn = readSMCDouble("F\(i)Mn") ?? 1000
            let mx = readSMCDouble("F\(i)Mx") ?? 5000
            let tg = readSMCDouble("F\(i)Tg") ?? cur
            let isManualMode: Bool = {
                if let md = readSMCDouble("F\(i)Md") {
                    return Int(md) != 0
                }
                return (intelManualMask & UInt16(1 << i)) != 0
            }()
            let label = fanCount == 1 ? "Main System Fan" : (i == 0 ? "Left Fan" : "Right Fan \(i + 1)")
            fans.append(FanInfo(
                id: i,
                name: label,
                currentRPM: cur,
                minRPM: mn,
                maxRPM: mx,
                targetRPM: tg,
                isManual: isManualMode
            ))
        }
        next.fans = fans

        // 4. Determine control temperature according to user preference
        let settings = AppSettings.shared
        let controlTemp: Double
        switch settings.fanTempSource {
        case .maxCpuGpu:
            controlTemp = max(next.cpuTempC, next.gpuTempC)
        case .cpu:
            controlTemp = next.cpuTempC
        case .gpu:
            controlTemp = next.gpuTempC
        }
        next.activeControlTempC = controlTemp

        // 5. Evaluate Fan Curve & Apply via Helper
        let helperAlive = pingHelper()
        next.helperInstalled = helperAlive

        if !fans.isEmpty {
            let mode = settings.fanMode
            let now = CFAbsoluteTimeGetCurrent()
            let heartbeatDue = (now - lastCommandHeartbeat) >= 18.0
            switch mode {
            case .systemAuto:
                next.lastAppliedTargetRPM = nil
                next.appliedTargetRPMByFan = [:]
                if forceApply || lastAppliedMode != .systemAuto {
                    if helperAlive {
                        var allOK = true
                        var lastRes = ""
                        for fan in fans {
                            lastRes = sendHelperCommand("auto \(fan.id)")
                            if !lastRes.hasPrefix("OK") { allOK = false }
                        }
                        next.helperStatusMessage = allOK ? "Đang để macOS tự động điều khiển" : lastRes
                        if allOK {
                            lastAppliedMode = .systemAuto
                            lastAppliedRPM = -1
                            lastCommandHeartbeat = now
                        }
                    } else {
                        next.helperStatusMessage = "macOS tự động điều khiển"
                    }
                }

            case .customCurve:
                // Safety fallback: if temperature sensors failed to read (<= 5°C), never drive fans to 0% — fall back to macOS Auto!
                guard controlTemp > 5.0 else {
                    next.lastAppliedTargetRPM = nil
                    next.appliedTargetRPMByFan = [:]
                    if helperAlive {
                        for fan in fans { _ = sendHelperCommand("auto \(fan.id)") }
                    }
                    next.helperStatusMessage = "Không đọc được cảm biến nhiệt — tự trả về macOS Auto để bảo vệ máy"
                    break
                }

                let targetPercent = computeCurvePercent(
                    temp: controlTemp,
                    startTemp: settings.fanStartTemp,
                    maxTemp: settings.fanMaxTemp,
                    minPct: settings.fanMinPercent,
                    maxPct: settings.fanMaxPercent
                )
                let primaryFan = fans[0]
                let desiredRPM = primaryFan.minRPM + (primaryFan.maxRPM - primaryFan.minRPM) * (targetPercent / 100.0)

                if helperAlive {
                    var perFan: [Int: Double] = [:]
                    for fan in fans {
                        perFan[fan.id] = fan.minRPM + (fan.maxRPM - fan.minRPM) * (targetPercent / 100.0)
                    }
                    next.lastAppliedTargetRPM = desiredRPM
                    next.appliedTargetRPMByFan = perFan

                    let delta = abs(desiredRPM - lastAppliedRPM)
                    if forceApply || lastAppliedMode != .customCurve || delta >= 60 || heartbeatDue {
                        var allOK = true
                        var lastRes = ""
                        for fan in fans {
                            let fanRPM = perFan[fan.id] ?? desiredRPM
                            lastRes = sendHelperCommand("set \(fan.id) \(Int(fanRPM.rounded()))")
                            if !lastRes.hasPrefix("OK") { allOK = false }
                        }
                        if allOK {
                            next.helperStatusMessage = "Auto Curve: \(Int(controlTemp.rounded()))°C → \(Int(desiredRPM.rounded())) RPM"
                            lastAppliedRPM = desiredRPM
                            lastAppliedMode = .customCurve
                            lastCommandHeartbeat = now
                        } else {
                            next.helperStatusMessage = lastRes
                        }
                    }
                } else {
                    next.lastAppliedTargetRPM = nil
                    next.appliedTargetRPMByFan = [:]
                    next.helperStatusMessage = "Cần cài Fan Helper (quyền Admin 1 lần) để ghi tốc độ quạt"
                }

            case .manualFixed:
                let primaryFan = fans[0]
                let desiredRPM = primaryFan.minRPM + (primaryFan.maxRPM - primaryFan.minRPM) * (settings.fanManualPercent / 100.0)

                if helperAlive {
                    var perFan: [Int: Double] = [:]
                    for fan in fans {
                        perFan[fan.id] = fan.minRPM + (fan.maxRPM - fan.minRPM) * (settings.fanManualPercent / 100.0)
                    }
                    next.lastAppliedTargetRPM = desiredRPM
                    next.appliedTargetRPMByFan = perFan

                    let delta = abs(desiredRPM - lastAppliedRPM)
                    if forceApply || lastAppliedMode != .manualFixed || delta >= 30 || heartbeatDue {
                        var allOK = true
                        var lastRes = ""
                        for fan in fans {
                            let fanRPM = perFan[fan.id] ?? desiredRPM
                            lastRes = sendHelperCommand("set \(fan.id) \(Int(fanRPM.rounded()))")
                            if !lastRes.hasPrefix("OK") { allOK = false }
                        }
                        if allOK {
                            next.helperStatusMessage = "Manual: \(Int(desiredRPM.rounded())) RPM (\(Int(settings.fanManualPercent))%)"
                            lastAppliedRPM = desiredRPM
                            lastAppliedMode = .manualFixed
                            lastCommandHeartbeat = now
                        } else {
                            next.helperStatusMessage = lastRes
                        }
                    }
                } else {
                    next.lastAppliedTargetRPM = nil
                    next.appliedTargetRPMByFan = [:]
                    next.helperStatusMessage = "Cần cài Fan Helper (quyền Admin 1 lần) để ghi tốc độ quạt"
                }
            }
        } else {
            next.helperStatusMessage = "Máy Mac này không có quạt vật lý (Fanless)"
        }

        state = next
    }

    func computeCurvePercent(temp: Double, startTemp: Double, maxTemp: Double, minPct: Double, maxPct: Double) -> Double {
        let safeMaxTemp = max(startTemp + 5.0, maxTemp)
        if temp <= startTemp {
            return minPct
        }
        if temp >= safeMaxTemp {
            return maxPct
        }
        let ratio = (temp - startTemp) / (safeMaxTemp - startTemp)
        return minPct + ratio * (maxPct - minPct)
    }

    func applySettingsNow() {
        sampleAndControl(forceApply: true)
    }

    // MARK: - Privileged Helper IPC & 1-Click Installer
    func checkHelperStatus() {
        state.helperInstalled = pingHelper()
    }

    private func pingHelper() -> Bool {
        sendHelperCommand("ping").hasPrefix("PONG")
    }

    private func sendHelperCommand(_ command: String) -> String {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return "ERR socket" }
        defer { close(fd) }

        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        // Short timeout so UI never blocks
        var tv = timeval(tv_sec: 0, tv_usec: 300_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = socketPath.utf8CString
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() where i < buf.count - 1 {
                buf[i] = UInt8(bitPattern: b)
            }
        }

        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard res == 0 else { return "ERR not_running" }

        let payload = command + "\n"
        _ = payload.withCString { ptr in
            write(fd, ptr, strlen(ptr))
        }

        var readBuf = [UInt8](repeating: 0, count: 256)
        let n = read(fd, &readBuf, readBuf.count - 1)
        if n > 0 {
            return String(bytes: readBuf[0..<n], encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "ERR decode"
        }
        return "ERR no_reply"
    }

    func installPrivilegedHelper() {
        guard let helperSource = locateBundledHelper() else {
            state.helperStatusMessage = "Không tìm thấy binary truemac-smc-helper"
            return
        }

        let plistContent = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>com.truemac.smchelper</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(helperInstallPath)</string>
                <string>--daemon</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
        </dict>
        </plist>
        """

        let tempPlist = NSTemporaryDirectory() + "com.truemac.smchelper-\(UUID().uuidString).plist"
        do {
            try plistContent.write(toFile: tempPlist, atomically: true, encoding: .utf8)
        } catch {
            state.helperStatusMessage = "Không thể tạo tệp cấu hình tạm cho Fan Helper."
            return
        }
        defer { try? FileManager.default.removeItem(atPath: tempPlist) }

        func shQuote(_ s: String) -> String {
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let qSrc = shQuote(helperSource)
        let qTmp = shQuote(tempPlist)
        let qHelperDst = shQuote(helperInstallPath)
        let qPlistDst = shQuote(plistInstallPath)
        let shellScript = """
        mkdir -p /Library/PrivilegedHelperTools && \
        cp \(qSrc) \(qHelperDst) && \
        chown root:wheel \(qHelperDst) && \
        chmod 755 \(qHelperDst) && \
        cp \(qTmp) \(qPlistDst) && \
        chown root:wheel \(qPlistDst) && \
        chmod 644 \(qPlistDst) && \
        (launchctl bootout system/com.truemac.smchelper 2>/dev/null || true) && \
        launchctl bootstrap system \(qPlistDst)
        """

        NSApp.activate(ignoringOtherApps: true)
        runAdminShellScript(shellScript)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.sampleAndControl(forceApply: true)
        }
    }

    func uninstallPrivilegedHelper() {
        // Restore macOS automatic fan control before removing helper
        _ = sendHelperCommand("auto all")
        for fan in state.fans {
            _ = sendHelperCommand("auto \(fan.id)")
        }
        func shQuote(_ s: String) -> String {
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let shellScript = """
        (launchctl bootout system/com.truemac.smchelper 2>/dev/null || true); \
        rm -f \(shQuote(plistInstallPath)) \(shQuote(helperInstallPath)) \(shQuote(socketPath))
        """
        NSApp.activate(ignoringOtherApps: true)
        runAdminShellScript(shellScript)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            AppSettings.shared.fanMode = .systemAuto
            self?.sampleAndControl(forceApply: true)
        }
    }

    private func locateBundledHelper() -> String? {
        let exeURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        let sibling = exeURL.deletingLastPathComponent().appendingPathComponent("truemac-smc-helper").path
        if FileManager.default.isExecutableFile(atPath: sibling) {
            return sibling
        }
        return nil
    }

    private func runAdminShellScript(_ script: String) {
        let appleScript = "do shell script \"\(script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"
        var errorDict: NSDictionary?
        if let scriptObj = NSAppleScript(source: appleScript) {
            scriptObj.executeAndReturnError(&errorDict)
            if let err = errorDict {
                state.helperStatusMessage = "Đã hủy hoặc lỗi cấp quyền: \(err[NSAppleScript.errorBriefMessage] ?? "Unknown")"
            }
        }
    }
}
