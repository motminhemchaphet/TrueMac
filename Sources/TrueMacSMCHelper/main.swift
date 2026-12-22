import Foundation
import IOKit
import Darwin

// MARK: - Low-level AppleSMC Read/Write (Supports Apple Silicon M1-M4 & Intel)

final class SMCWriter {
    private var conn: io_connect_t = 0

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == KERN_SUCCESS else {
            return nil
        }
    }

    deinit {
        if conn != 0 {
            IOServiceClose(conn)
        }
    }

    private func fourCC(_ s: String) -> UInt32 {
        var r: UInt32 = 0
        for b in s.utf8.prefix(4) {
            r = (r << 8) | UInt32(b)
        }
        return r
    }

    func getKeyInfo(_ key: String) -> (dataSize: UInt32, dataType: String)? {
        var inp = [UInt8](repeating: 0, count: 80)
        var out = [UInt8](repeating: 0, count: 80)
        let k = fourCC(key)
        inp.withUnsafeMutableBytes { $0.storeBytes(of: k, toByteOffset: 0, as: UInt32.self) }
        inp[42] = 9 // kSMCGetKeyInfo
        var outSize = 80
        guard IOConnectCallStructMethod(conn, 2, &inp, 80, &out, &outSize) == KERN_SUCCESS,
              out[40] == 0 else {
            return nil
        }
        let dataSize = out.withUnsafeBytes { $0.load(fromByteOffset: 28, as: UInt32.self) }
        let dt = out.withUnsafeBytes { $0.load(fromByteOffset: 32, as: UInt32.self) }
        let dtStr = String(bytes: [
            UInt8((dt >> 24) & 0xFF),
            UInt8((dt >> 16) & 0xFF),
            UInt8((dt >> 8) & 0xFF),
            UInt8(dt & 0xFF)
        ], encoding: .ascii) ?? ""
        return (dataSize, dtStr)
    }

    func readKey(_ key: String) -> (dataType: String, bytes: [UInt8])? {
        guard let info = getKeyInfo(key) else { return nil }
        var inp = [UInt8](repeating: 0, count: 80)
        var out = [UInt8](repeating: 0, count: 80)
        let k = fourCC(key)
        inp.withUnsafeMutableBytes { $0.storeBytes(of: k, toByteOffset: 0, as: UInt32.self) }
        inp.withUnsafeMutableBytes { $0.storeBytes(of: info.dataSize, toByteOffset: 28, as: UInt32.self) }
        inp[42] = 5 // kSMCReadKey
        var outSize = 80
        guard IOConnectCallStructMethod(conn, 2, &inp, 80, &out, &outSize) == KERN_SUCCESS,
              out[40] == 0 else {
            return nil
        }
        return (info.dataType, Array(out[48..<(48 + min(Int(info.dataSize), 32))]))
    }

    @discardableResult
    func writeKey(_ key: String, bytes: [UInt8]) -> Bool {
        guard let info = getKeyInfo(key) else { return false }
        var inp = [UInt8](repeating: 0, count: 80)
        var out = [UInt8](repeating: 0, count: 80)
        let k = fourCC(key)
        inp.withUnsafeMutableBytes { $0.storeBytes(of: k, toByteOffset: 0, as: UInt32.self) }
        inp.withUnsafeMutableBytes { $0.storeBytes(of: info.dataSize, toByteOffset: 28, as: UInt32.self) }
        inp[42] = 6 // kSMCWriteKey
        for (i, b) in bytes.prefix(min(Int(info.dataSize), 32)).enumerated() {
            inp[48 + i] = b
        }
        var outSize = 80
        let kr = IOConnectCallStructMethod(conn, 2, &inp, 80, &out, &outSize)
        return kr == KERN_SUCCESS && out[40] == 0
    }

    private func decodeFloat(dataType: String, bytes: [UInt8]) -> Double? {
        if dataType == "flt " && bytes.count >= 4 {
            let f = bytes.withUnsafeBytes { $0.load(as: Float.self) }
            return Double(f)
        } else if dataType == "fpe2" && bytes.count >= 2 {
            let v = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Double(v) / 4.0
        }
        return nil
    }

    private func encodeRPM(_ rpm: Double, dataType: String) -> [UInt8] {
        if dataType == "flt " {
            var f = Float(rpm)
            return withUnsafeBytes(of: &f) { Array($0) }
        } else {
            // fpe2 (Intel Macs)
            let val = UInt16(clamping: Int(rpm * 4.0))
            return [UInt8((val >> 8) & 0xFF), UInt8(val & 0xFF)]
        }
    }

    func setFanManual(index: Int, rpm: Double) -> String {
        guard index >= 0 && index < 8 else { return "ERR invalid_fan_index" }
        guard rpm.isFinite else { return "ERR invalid_rpm" }

        let tgKey = "F\(index)Tg"
        guard let tgInfo = getKeyInfo(tgKey) else {
            return "ERR missing_target_key"
        }

        // Read safe bounds from hardware
        let minKey = "F\(index)Mn"
        let maxKey = "F\(index)Mx"
        var minRPM = 1000.0
        var maxRPM = 5000.0
        if let mn = readKey(minKey), let v = decodeFloat(dataType: mn.dataType, bytes: mn.bytes), v.isFinite {
            minRPM = v
        }
        if let mx = readKey(maxKey), let v = decodeFloat(dataType: mx.dataType, bytes: mx.bytes), v.isFinite {
            maxRPM = v
        }
        let clampedRPM = max(minRPM, min(maxRPM, rpm))

        // Unlock Apple Silicon thermal override (Ftst = 1) if key exists
        if getKeyInfo("Ftst") != nil {
            _ = writeKey("Ftst", bytes: [1])
        }

        // Enable manual mode via F{i}Md (Apple Silicon) and/or FS! (Intel)
        let mdKey = "F\(index)Md"
        var modeSet = false
        if getKeyInfo(mdKey) != nil {
            if writeKey(mdKey, bytes: [1]) {
                modeSet = true
            }
        }
        if let fsInfo = readKey("FS! "), fsInfo.bytes.count >= 2 {
            var mask = (UInt16(fsInfo.bytes[0]) << 8) | UInt16(fsInfo.bytes[1])
            mask |= UInt16(1 << index)
            if writeKey("FS! ", bytes: [UInt8((mask >> 8) & 0xFF), UInt8(mask & 0xFF)]) {
                modeSet = true
            }
        }
        guard modeSet else {
            return "ERR mode_failed (need_root)"
        }

        // Write target RPM
        let encoded = encodeRPM(clampedRPM, dataType: tgInfo.dataType)
        let ok = writeKey(tgKey, bytes: encoded)
        if ok {
            return "OK set fan=\(index) rpm=\(Int(clampedRPM)) mode=1"
        } else {
            return "ERR write_failed (need_root)"
        }
    }

    private func anyFanStillManual() -> Bool {
        if let fsInfo = readKey("FS! "), fsInfo.bytes.count >= 2 {
            let mask = (UInt16(fsInfo.bytes[0]) << 8) | UInt16(fsInfo.bytes[1])
            if mask != 0 { return true }
        }
        for i in 0..<6 {
            if let md = readKey("F\(i)Md"), let b = md.bytes.first, b != 0 {
                return true
            }
        }
        return false
    }

    func setFanAuto(index: Int) -> String {
        guard index >= 0 && index < 8 else { return "ERR invalid_fan_index" }
        var ok = false
        let mdKey = "F\(index)Md"
        if getKeyInfo(mdKey) != nil {
            if writeKey(mdKey, bytes: [0]) { ok = true }
        }
        if let fsInfo = readKey("FS! "), fsInfo.bytes.count >= 2 {
            var mask = (UInt16(fsInfo.bytes[0]) << 8) | UInt16(fsInfo.bytes[1])
            mask &= ~UInt16(1 << index)
            if writeKey("FS! ", bytes: [UInt8((mask >> 8) & 0xFF), UInt8(mask & 0xFF)]) {
                ok = true
            }
        }
        if !anyFanStillManual(), getKeyInfo("Ftst") != nil {
            _ = writeKey("Ftst", bytes: [0])
        }
        return ok ? "OK auto fan=\(index)" : "ERR auto_failed (need_root)"
    }

    @discardableResult
    func restoreAllFansAuto() -> String {
        var anyOK = false
        if let fsInfo = readKey("FS! "), fsInfo.bytes.count >= 2 {
            if writeKey("FS! ", bytes: [0, 0]) { anyOK = true }
        }
        for i in 0..<6 {
            let mdKey = "F\(i)Md"
            if getKeyInfo(mdKey) != nil {
                if writeKey(mdKey, bytes: [0]) { anyOK = true }
            }
        }
        if getKeyInfo("Ftst") != nil {
            if writeKey("Ftst", bytes: [0]) { anyOK = true }
        }
        return anyOK ? "OK auto all" : "OK auto noop"
    }
}

// MARK: - Daemon Unix Socket Server (/var/run/truemac-smc.sock)

let socketPath = "/var/run/truemac-smc.sock"

final class DaemonWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private var manualActive = false
    private var lastCommandTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

    func recordManualSet() {
        lock.lock()
        manualActive = true
        lastCommandTime = CFAbsoluteTimeGetCurrent()
        lock.unlock()
    }

    func recordHeartbeat() {
        lock.lock()
        lastCommandTime = CFAbsoluteTimeGetCurrent()
        lock.unlock()
    }

    func recordAutoReset() {
        lock.lock()
        manualActive = false
        lock.unlock()
    }

    func shouldFailSafeToAuto(timeoutSeconds: Double = 45.0) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard manualActive else { return false }
        if CFAbsoluteTimeGetCurrent() - lastCommandTime > timeoutSeconds {
            manualActive = false
            return true
        }
        return false
    }
}

let daemonWatchdog = DaemonWatchdog()
let smcLock = NSLock()

func isAuthorizedPeer(_ clientFD: Int32) -> Bool {
    var euid: uid_t = 0
    var egid: gid_t = 0
    guard getpeereid(clientFD, &euid, &egid) == 0 else { return false }
    if euid == 0 { return true }
    var st = stat()
    if stat("/dev/console", &st) == 0, st.st_uid == euid {
        return true
    }
    return false
}

func handleCommand(_ raw: String, writer: SMCWriter) -> String {
    let parts = raw.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
    guard let cmd = parts.first else { return "ERR empty" }
    smcLock.lock()
    defer { smcLock.unlock() }
    switch cmd {
    case "ping":
        daemonWatchdog.recordHeartbeat()
        return "PONG truemac-smc-helper v2"
    case "set":
        guard parts.count >= 3,
              let idx = Int(parts[1]),
              let rpm = Double(parts[2]),
              rpm.isFinite else {
            return "ERR usage: set <fanIndex> <rpm>"
        }
        let res = writer.setFanManual(index: idx, rpm: rpm)
        if res.hasPrefix("OK") {
            daemonWatchdog.recordManualSet()
        }
        return res
    case "auto":
        if parts.count < 2 || parts[1] == "all" {
            daemonWatchdog.recordAutoReset()
            return writer.restoreAllFansAuto()
        }
        guard let idx = Int(parts[1]) else {
            return "ERR invalid_fan_index"
        }
        let res = writer.setFanAuto(index: idx)
        return res
    default:
        return "ERR unknown_command"
    }
}

func runDaemon(writer: SMCWriter) -> Never {
    unlink(socketPath)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
        fputs("Failed to create UNIX socket\n", stderr)
        exit(1)
    }

    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = socketPath.utf8CString
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        for (i, byte) in pathBytes.enumerated() where i < buf.count - 1 {
            buf[i] = UInt8(bitPattern: byte)
        }
    }

    let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
    let bindRes = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, addrLen)
        }
    }
    guard bindRes == 0 else {
        fputs("Failed to bind UNIX socket at \(socketPath)\n", stderr)
        exit(1)
    }

    // Restrict socket access; peer UID is strictly verified via getpeereid() against /dev/console owner
    chmod(socketPath, 0o666)
    guard listen(fd, 16) == 0 else {
        fputs("Failed to listen on socket\n", stderr)
        exit(1)
    }

    signal(SIGPIPE, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)

    let sigQueue = DispatchQueue(label: "com.truemac.smchelper.signals")
    let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: sigQueue)
    termSrc.setEventHandler {
        smcLock.lock()
        _ = writer.restoreAllFansAuto()
        smcLock.unlock()
        unlink(socketPath)
        exit(0)
    }
    termSrc.resume()

    let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: sigQueue)
    intSrc.setEventHandler {
        smcLock.lock()
        _ = writer.restoreAllFansAuto()
        smcLock.unlock()
        unlink(socketPath)
        exit(0)
    }
    intSrc.resume()

    // Watchdog: if GUI client crashes or vanishes for > 45s while manual fan control was active, revert to macOS Auto!
    let wdTimer = DispatchSource.makeTimerSource(queue: sigQueue)
    wdTimer.schedule(deadline: .now() + 10, repeating: 10)
    wdTimer.setEventHandler {
        if daemonWatchdog.shouldFailSafeToAuto(timeoutSeconds: 45.0) {
            smcLock.lock()
            _ = writer.restoreAllFansAuto()
            smcLock.unlock()
        }
    }
    wdTimer.resume()

    while true {
        let client = accept(fd, nil, nil)
        if client < 0 { continue }

        var one: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 1, tv_usec: 500_000)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard isAuthorizedPeer(client) else {
            let errMsg = "ERR unauthorized_peer\n"
            _ = errMsg.withCString { write(client, $0, strlen($0)) }
            close(client)
            continue
        }

        var buffer = [UInt8](repeating: 0, count: 256)
        let n = read(client, &buffer, buffer.count - 1)
        if n > 0 {
            let cmd = String(bytes: buffer[0..<n], encoding: .utf8) ?? ""
            let response = handleCommand(cmd, writer: writer) + "\n"
            _ = response.withCString { ptr in
                write(client, ptr, strlen(ptr))
            }
        }
        close(client)
    }
}

// MARK: - Entrypoint

guard let writer = SMCWriter() else {
    fputs("ERR cannot_open_AppleSMC\n", stderr)
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--daemon" {
    runDaemon(writer: writer)
} else if !args.isEmpty {
    print(handleCommand(args.joined(separator: " "), writer: writer))
} else {
    print("TrueMac SMC Helper\nUsage:\n  truemac-smc-helper --daemon\n  truemac-smc-helper set <fanIndex> <rpm>\n  truemac-smc-helper auto <fanIndex>")
}
