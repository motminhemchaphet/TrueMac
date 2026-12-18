import CoreWLAN
import Darwin
import Foundation
import Network
import SystemConfiguration

enum LANBenchMode: String, CaseIterable, Identifiable {
    case routerOrHost = "Router / IP LAN"
    case nasVolume = "NAS / Thư mục mạng"
    case mobile = "Mac ↔ Điện thoại"

    var id: String { rawValue }
}

struct LANDiscoveredHost: Identifiable, Hashable, Sendable {
    var id: String { "\(kind)-\(host)-\(volumePath ?? "")" }
    let kind: String // "router", "nas", "arp"
    let label: String
    let host: String
    let volumePath: String?
}

struct LANHostBenchmarkResult: Sendable {
    let targetTitle: String
    let targetHost: String
    let pingMinMs: Double
    let pingAvgMs: Double
    let pingMaxMs: Double
    let jitterMs: Double
    let packetLossPercent: Double
    let tcpConnectMs: Double?
    let openServices: [String]
    let phyLinkRateMbps: Double?
    let phyDescription: String
    let downloadMbps: Double?
    let uploadMbps: Double?
    let measuredAt: Date
}

@MainActor
final class LANBenchmarkService: ObservableObject {
    @Published private(set) var discoveredHosts: [LANDiscoveredHost] = []
    @Published private(set) var routerIP: String = ""
    @Published private(set) var phyRateText: String = "Đang kiểm tra..."
    @Published private(set) var phyDetailText: String = ""
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var lastResult: LANHostBenchmarkResult?
    @Published private(set) var errorMessage: String?

    func refreshNetworkEnvironment() {
        Task.detached(priority: .utility) {
            let gateway = Self.detectGatewayIP()
            let phy = Self.detectPHYLinkInfo()
            let volumes = Self.detectMountedNetworkVolumes()
            let arpHosts = Self.detectARPHosts(excludingGateway: gateway)

            var combined: [LANDiscoveredHost] = []
            if !gateway.isEmpty {
                combined.append(LANDiscoveredHost(
                    kind: "router",
                    label: "Router / Gateway (\(gateway))",
                    host: gateway,
                    volumePath: nil
                ))
            }
            combined.append(contentsOf: volumes)
            combined.append(contentsOf: arpHosts)

            await MainActor.run {
                self.routerIP = gateway
                self.phyRateText = phy.rateText
                self.phyDetailText = phy.detailText
                self.discoveredHosts = combined
            }
        }
    }

    func benchmarkRouterOrHost(host rawHost: String, customHTTPURL: String = "") {
        let trimmedHost = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, !isRunning else { return }

        isRunning = true
        progress = 0.05
        errorMessage = nil
        statusMessage = "Đang đo Ping & Jitter tới \(trimmedHost)..."

        Task.detached(priority: .userInitiated) {
            let ping = Self.runICMPPing(host: trimmedHost, count: 16)
            await MainActor.run {
                self.progress = 0.45
                self.statusMessage = "Đang kiểm tra độ trễ cổng TCP & dịch vụ trên \(trimmedHost)..."
            }

            let tcpProbe = Self.probeCommonLANPorts(host: trimmedHost)
            let phy = Self.detectPHYLinkInfo()

            var httpMbps: Double? = nil
            let cleanHTTP = customHTTPURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanHTTP.isEmpty, let url = URL(string: cleanHTTP) {
                await MainActor.run {
                    self.progress = 0.72
                    self.statusMessage = "Đang đo tốc độ tải HTTP từ \(url.host ?? trimmedHost)..."
                }
                httpMbps = Self.measureHTTPDownloadMbps(url: url)
            }

            let isRouter = (!trimmedHost.isEmpty && trimmedHost == Self.detectGatewayIP())
            let result = LANHostBenchmarkResult(
                targetTitle: isRouter ? "Router / Gateway" : "Thiết bị LAN",
                targetHost: trimmedHost,
                pingMinMs: ping.minMs,
                pingAvgMs: ping.avgMs,
                pingMaxMs: ping.maxMs,
                jitterMs: ping.jitterMs,
                packetLossPercent: ping.lossPct,
                tcpConnectMs: tcpProbe.bestRTTMs,
                openServices: tcpProbe.openServices,
                phyLinkRateMbps: phy.rateMbps,
                phyDescription: phy.rateText,
                downloadMbps: httpMbps,
                uploadMbps: nil,
                measuredAt: Date()
            )

            await MainActor.run {
                self.lastResult = result
                self.isRunning = false
                self.progress = 1.0
                if ping.lossPct >= 100.0 && tcpProbe.bestRTTMs == nil {
                    self.errorMessage = "Không thể kết nối tới \(trimmedHost) (100% packet loss)."
                    self.statusMessage = "Không phản hồi"
                } else {
                    self.statusMessage = "Hoàn tất đo tới \(trimmedHost)"
                }
            }
        }
    }

    func benchmarkNASFolder(_ folderURL: URL, hostHint: String = "", sizeMB: Int = 64) {
        guard !isRunning else { return }
        isRunning = true
        progress = 0.05
        errorMessage = nil
        statusMessage = "Đang chuẩn bị đo ghi/đọc trên \(folderURL.lastPathComponent)..."

        Task.detached(priority: .userInitiated) {
            let phy = Self.detectPHYLinkInfo()
            var pingStats: (minMs: Double, avgMs: Double, maxMs: Double, jitterMs: Double, lossPct: Double)? = nil
            let cleanHost = hostHint.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanHost.isEmpty {
                await MainActor.run {
                    self.statusMessage = "Bước 1/3: Đo Ping tới máy chủ \(cleanHost)..."
                }
                pingStats = Self.runICMPPing(host: cleanHost, count: 10)
            }

            await MainActor.run {
                self.progress = 0.25
                self.statusMessage = "Bước 2/3: Đang đo tốc độ GHI \(sizeMB) MB lên \(folderURL.lastPathComponent)..."
            }

            let tempFile = folderURL.appendingPathComponent(".truemac-lan-bench-\(UUID().uuidString.prefix(8)).tmp")
            let totalBytes = sizeMB * 1024 * 1024
            let chunkSize = 1024 * 1024
            var chunk = Data(repeating: 0xA7, count: chunkSize)
            chunk.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress?.assumingMemoryBound(to: UInt8.self) {
                    for i in stride(from: 0, to: chunkSize, by: 64) {
                        base[i] = UInt8((i * 31) & 0xFF)
                    }
                }
            }

            defer { try? FileManager.default.removeItem(at: tempFile) }

            var writeMbps: Double? = nil
            var readMbps: Double? = nil
            var ioError: String? = nil

            let writeFD = open(tempFile.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            if writeFD >= 0 {
                _ = fcntl(writeFD, F_NOCACHE, 1)
                let t0 = CFAbsoluteTimeGetCurrent()
                var written = 0
                var failed = false
                while written < totalBytes {
                    let rc = chunk.withUnsafeBytes { raw -> Int in
                        guard let base = raw.baseAddress else { return -1 }
                        return Darwin.write(writeFD, base, chunkSize)
                    }
                    if rc <= 0 { failed = true; break }
                    written += rc
                    let pct = 0.25 + (Double(written) / Double(totalBytes)) * 0.35
                    await MainActor.run { self.progress = pct }
                }
                fsync(writeFD)
                Darwin.close(writeFD)
                let elapsed = max(0.01, CFAbsoluteTimeGetCurrent() - t0)
                if !failed && written > 0 {
                    writeMbps = (Double(written * 8) / 1_000_000.0) / elapsed
                } else {
                    ioError = "Không ghi được dữ liệu vào \(folderURL.path) (kiểm tra quyền ghi SMB/NAS)."
                }
            } else {
                ioError = "Không mở được file test tại \(folderURL.path) (kiểm tra quyền truy cập)."
            }

            if ioError == nil {
                await MainActor.run {
                    self.progress = 0.65
                    self.statusMessage = "Bước 3/3: Đang đo tốc độ ĐỌC \(sizeMB) MB từ \(folderURL.lastPathComponent)..."
                }
                let readFD = open(tempFile.path, O_RDONLY)
                if readFD >= 0 {
                    _ = fcntl(readFD, F_NOCACHE, 1)
                    var readBuf = [UInt8](repeating: 0, count: chunkSize)
                    let t0 = CFAbsoluteTimeGetCurrent()
                    var totalRead = 0
                    while true {
                        let rc = Darwin.read(readFD, &readBuf, chunkSize)
                        if rc <= 0 { break }
                        totalRead += rc
                        let pct = 0.65 + (Double(totalRead) / Double(totalBytes)) * 0.35
                        await MainActor.run { self.progress = min(1.0, pct) }
                    }
                    Darwin.close(readFD)
                    let elapsed = max(0.01, CFAbsoluteTimeGetCurrent() - t0)
                    if totalRead > 0 {
                        readMbps = (Double(totalRead * 8) / 1_000_000.0) / elapsed
                    }
                }
            }

            let res = LANHostBenchmarkResult(
                targetTitle: "NAS / Thư mục mạng: \(folderURL.lastPathComponent)",
                targetHost: cleanHost.isEmpty ? folderURL.path : cleanHost,
                pingMinMs: pingStats?.minMs ?? 0,
                pingAvgMs: pingStats?.avgMs ?? 0,
                pingMaxMs: pingStats?.maxMs ?? 0,
                jitterMs: pingStats?.jitterMs ?? 0,
                packetLossPercent: pingStats?.lossPct ?? 0,
                tcpConnectMs: nil,
                openServices: ["SMB / Network Share"],
                phyLinkRateMbps: phy.rateMbps,
                phyDescription: phy.rateText,
                downloadMbps: readMbps,
                uploadMbps: writeMbps,
                measuredAt: Date()
            )

            await MainActor.run {
                self.lastResult = res
                self.isRunning = false
                self.progress = 1.0
                self.errorMessage = ioError
                self.statusMessage = ioError == nil ? "Hoàn tất đo NAS / Thư mục mạng" : "Đo NAS gặp lỗi"
            }
        }
    }

    // MARK: - Low-level LAN Inspection Helpers (Nonisolated)

    nonisolated private static func detectGatewayIP() -> String {
        if let store = SCDynamicStoreCreate(nil, "TrueMacLAN" as CFString, nil, nil),
           let dict = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
           let router = dict["Router"] as? String, !router.isEmpty {
            return router
        }
        let output = runQuickCommand("/sbin/route", args: ["-n", "get", "default"])
        for line in output.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("gateway:") {
                return trimmed.replacingOccurrences(of: "gateway:", with: "").trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    nonisolated private static func detectPHYLinkInfo() -> (rateMbps: Double?, rateText: String, detailText: String) {
        if let iface = CWWiFiClient.shared().interface(), iface.powerOn() {
            let rate = iface.transmitRate()
            if rate > 0 {
                let rssi = iface.rssiValue()
                let noise = iface.noiseMeasurement()
                let band: String
                if let ch = iface.wlanChannel() {
                    switch ch.channelBand {
                    case .band6GHz: band = "6 GHz"
                    case .band5GHz: band = "5 GHz"
                    case .band2GHz: band = "2.4 GHz"
                    default: band = "Wi-Fi"
                    }
                } else {
                    band = "Wi-Fi"
                }
                return (
                    rate,
                    String(format: "Wi-Fi %@: %.0f Mbps", band, rate),
                    "Tín hiệu RSSI \(rssi) dBm • Nhiễu \(noise) dBm"
                )
            }
        }

        // Check active Ethernet interfaces
        let ifconfig = runQuickCommand("/sbin/ifconfig", args: [])
        let blocks = ifconfig.components(separatedBy: "\nen")
        for b in blocks where b.contains("status: active") && b.contains("media:") {
            for line in b.components(separatedBy: "\n") where line.contains("media:") {
                if line.contains("10Gbase") { return (10000, "Ethernet: 10 Gbps", line.trimmingCharacters(in: .whitespaces)) }
                if line.contains("5000base") { return (5000, "Ethernet: 5 Gbps", line.trimmingCharacters(in: .whitespaces)) }
                if line.contains("2500base") { return (2500, "Ethernet: 2.5 Gbps", line.trimmingCharacters(in: .whitespaces)) }
                if line.contains("1000base") { return (1000, "Ethernet: 1000 Mbps (Gigabit)", line.trimmingCharacters(in: .whitespaces)) }
                if line.contains("100base") { return (100, "Ethernet: 100 Mbps", line.trimmingCharacters(in: .whitespaces)) }
            }
        }
        return (nil, "Mạng LAN nội bộ", "Chưa xác định link PHY")
    }

    nonisolated private static func detectMountedNetworkVolumes() -> [LANDiscoveredHost] {
        let keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeNameKey, .volumeURLForRemountingKey]
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else {
            return []
        }
        var result: [LANDiscoveredHost] = []
        for url in urls {
            guard let rv = try? url.resourceValues(forKeys: Set(keys)),
                  rv.volumeIsLocal == false else { continue }
            let name = rv.volumeName ?? url.lastPathComponent
            let host = rv.volumeURLForRemounting?.host ?? ""
            result.append(LANDiscoveredHost(
                kind: "nas",
                label: "NAS / Share: \(name)" + (host.isEmpty ? "" : " (\(host))"),
                host: host,
                volumePath: url.path
            ))
        }
        return result
    }

    nonisolated private static func detectARPHosts(excludingGateway: String) -> [LANDiscoveredHost] {
        let out = runQuickCommand("/usr/sbin/arp", args: ["-an"])
        var hosts: [LANDiscoveredHost] = []
        var seen = Set<String>([excludingGateway])
        for line in out.components(separatedBy: "\n") {
            guard let start = line.firstIndex(of: "("),
                  let end = line.firstIndex(of: ")"),
                  end > start else { continue }
            let ip = String(line[line.index(after: start)..<end])
            guard !seen.contains(ip),
                  !ip.hasSuffix(".255"),
                  !ip.hasPrefix("224."),
                  !ip.hasPrefix("239."),
                  !ip.hasPrefix("169.254."),
                  !line.contains("incomplete") else { continue }
            seen.insert(ip)
            hosts.append(LANDiscoveredHost(
                kind: "arp",
                label: "Thiết bị LAN (\(ip))",
                host: ip,
                volumePath: nil
            ))
            if hosts.count >= 12 { break }
        }
        return hosts
    }

    nonisolated private static func runICMPPing(host: String, count: Int) -> (minMs: Double, avgMs: Double, maxMs: Double, jitterMs: Double, lossPct: Double) {
        let out = runQuickCommand("/sbin/ping", args: ["-c", "\(count)", "-i", "0.08", "-W", "900", host])
        var lossPct = 100.0
        var minMs = 0.0, avgMs = 0.0, maxMs = 0.0, jitterMs = 0.0

        for line in out.components(separatedBy: "\n") {
            if line.contains("packet loss") {
                for token in line.components(separatedBy: " ") where token.hasSuffix("%") {
                    if let val = Double(token.dropLast()) { lossPct = val }
                }
            } else if line.contains("round-trip min/avg/max/stddev") || line.contains("rtt min/avg/max") {
                if let eq = line.firstIndex(of: "=") {
                    let rhs = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                    let numsStr = rhs.components(separatedBy: " ").first ?? ""
                    let parts = numsStr.split(separator: "/").compactMap { Double($0) }
                    if parts.count >= 4 {
                        minMs = parts[0]
                        avgMs = parts[1]
                        maxMs = parts[2]
                        jitterMs = parts[3]
                    }
                }
            }
        }
        return (minMs, avgMs, maxMs, jitterMs, lossPct)
    }

    nonisolated private static func probeCommonLANPorts(host: String) -> (bestRTTMs: Double?, openServices: [String]) {
        let targets: [(UInt16, String)] = [
            (80, "HTTP (80)"),
            (443, "HTTPS (443)"),
            (445, "SMB/NAS (445)"),
            (5000, "DSM (5000)"),
            (8080, "Web (8080)"),
            (5201, "iPerf3 (5201)"),
            (22, "SSH (22)")
        ]
        final class ProbeAccumulator: @unchecked Sendable {
            let lock = NSLock()
            var open: [String] = []
            var bestRTT: Double? = nil
            func record(name: String, rtt: Double) {
                lock.lock()
                open.append(name)
                if bestRTT == nil || rtt < bestRTT! { bestRTT = rtt }
                lock.unlock()
            }
            func snapshot() -> (Double?, [String]) {
                lock.lock()
                defer { lock.unlock() }
                return (bestRTT, open)
            }
        }
        let acc = ProbeAccumulator()
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "com.truemac.lanprobe", attributes: .concurrent)

        for (port, name) in targets {
            group.enter()
            let t0 = CFAbsoluteTimeGetCurrent()
            let conn = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
            final class Box: @unchecked Sendable {
                let lock = NSLock()
                var done = false
                func finishOnce() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    if done { return false }
                    done = true
                    return true
                }
            }
            let box = Box()

            queue.asyncAfter(deadline: .now() + 0.55) {
                if box.finishOnce() {
                    conn.cancel()
                    group.leave()
                }
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let rtt = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                    if box.finishOnce() {
                        acc.record(name: name, rtt: rtt)
                        conn.cancel()
                        group.leave()
                    }
                case .failed:
                    if box.finishOnce() {
                        conn.cancel()
                        group.leave()
                    }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }
        group.wait()
        return acc.snapshot()
    }

    nonisolated private static func measureHTTPDownloadMbps(url: URL) -> Double? {
        let sem = DispatchSemaphore(value: 0)
        final class ResBox: @unchecked Sendable { var mbps: Double? }
        let box = ResBox()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.0
        cfg.timeoutIntervalForResource = 12.0
        let session = URLSession(configuration: cfg)
        let t0 = CFAbsoluteTimeGetCurrent()
        session.dataTask(with: url) { data, resp, _ in
            let elapsed = max(0.01, CFAbsoluteTimeGetCurrent() - t0)
            if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), let data = data, data.count > 16_384 {
                box.mbps = (Double(data.count * 8) / 1_000_000.0) / elapsed
            }
            sem.signal()
        }.resume()
        sem.wait()
        return box.mbps
    }

    nonisolated private static func runQuickCommand(_ launchPath: String, args: [String]) -> String {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            proc.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }
}
