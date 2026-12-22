import Foundation
import AppKit
import IOKit
import Darwin

enum ResourceProcessKind: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case gpu = "GPU"
    case ram = "RAM"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .cpu: return "cpu"
        case .gpu: return "rectangle.3.group"
        case .ram: return "memorychip"
        }
    }
}

struct ProcessUsageItem: Identifiable, Sendable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let bundleID: String?
    let executablePath: String?
    /// Normalized all-core CPU % (0..100%) matching TrueMac's total CPU readout
    let cpuTotalPercent: Double
    /// Raw per-core CPU % (as in Activity Monitor / ps)
    let cpuRawPercent: Double
    /// Live GPU % (delta accumulatedGPUTime / elapsed wall time)
    let gpuPercent: Double
    /// Total accumulated GPU time in seconds
    let gpuTotalSeconds: Double
    /// Memory footprint in MB (phys_footprint matching Activity Monitor, fallback RSS)
    let memoryMB: Double
    /// Memory percentage of total system RAM
    let memoryPercent: Double
    let isUserApp: Bool
}

@MainActor
final class ProcessMonitorService: ObservableObject {
    @Published private(set) var topCPU: [ProcessUsageItem] = []
    @Published private(set) var topGPU: [ProcessUsageItem] = []
    @Published private(set) var topRAM: [ProcessUsageItem] = []
    @Published private(set) var isSampling: Bool = false

    private var previousGPUTimeNs: [pid_t: UInt64] = [:]
    private var previousGPUSampleDate: Date?
    nonisolated(unsafe) private var timer: Timer?
    private var activeConsumers: Int = 0
    private var inFlightSampleTask: Task<Void, Never>?
    private var warmupTask: Task<Void, Never>?
    private var sampleGeneration: UInt64 = 0
    private var iconCache: [pid_t: NSImage] = [:]

    private let coreCount: Double = Double(max(1, ProcessInfo.processInfo.processorCount))
    private let totalRAMBytes: Double = Double(ProcessInfo.processInfo.physicalMemory)

    deinit {
        timer?.invalidate()
        warmupTask?.cancel()
        inFlightSampleTask?.cancel()
    }

    func retainMonitoring() {
        activeConsumers += 1
        if activeConsumers == 1 || timer == nil {
            startTimerLoop()
        }
    }

    func releaseMonitoring() {
        activeConsumers = max(0, activeConsumers - 1)
        if activeConsumers == 0 {
            stopTimerLoop()
        }
    }

    func startMonitoring() {
        retainMonitoring()
    }

    func stopMonitoring() {
        releaseMonitoring()
    }

    private func startTimerLoop() {
        timer?.invalidate()
        warmupTask?.cancel()
        // Immediate sample + quick second pass after 0.65s so GPU % delta populates right away!
        sampleNow()
        warmupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, let self = self, self.timer != nil else { return }
            self.sampleNow()
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sampleNow()
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    private func stopTimerLoop() {
        timer?.invalidate()
        timer = nil
        warmupTask?.cancel()
        warmupTask = nil
    }

    func cachedIcon(for item: ProcessUsageItem) -> NSImage {
        if let existing = iconCache[item.pid] {
            return existing
        }
        let img: NSImage = {
            if let app = NSRunningApplication(processIdentifier: item.pid), let icon = app.icon {
                return icon
            }
            if let bid = item.bundleID,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
            return NSImage(systemSymbolName: "gearshape.2.fill", accessibilityDescription: nil) ?? NSImage()
        }()
        if iconCache.count > 256 {
            iconCache.removeAll(keepingCapacity: true)
        }
        iconCache[item.pid] = img
        return img
    }

    func sampleNow() {
        if inFlightSampleTask != nil { return }
        sampleGeneration &+= 1
        let gen = sampleGeneration
        let prevGPU = previousGPUTimeNs
        let prevDate = previousGPUSampleDate
        let cores = coreCount
        let totalRAM = totalRAMBytes

        // Snapshot running NSRunningApplications on MainActor for friendly names & icons
        var appLookup: [pid_t: (name: String, bundleID: String?, isRegular: Bool)] = [:]
        for app in NSWorkspace.shared.runningApplications {
            appLookup[app.processIdentifier] = (
                name: app.localizedName ?? "",
                bundleID: app.bundleIdentifier,
                isRegular: app.activationPolicy == .regular
            )
        }
        let lookupSnapshot = appLookup

        isSampling = true
        inFlightSampleTask = Task.detached(priority: .userInitiated) { [weak self] in
            let now = Date()
            let gpuCurrentNs = Self.readPerProcessGPUTimeNs()
            let elapsedNs: Double = {
                guard let prevD = prevDate else { return 0 }
                return max(0.05, now.timeIntervalSince(prevD)) * 1_000_000_000.0
            }()

            let psRows = Self.readPSProcesses()
            var byPID: [pid_t: ProcessUsageItem] = [:]
            byPID.reserveCapacity(psRows.count)

            for row in psRows {
                let appMeta = lookupSnapshot[row.pid]
                let displayName: String = {
                    if let n = appMeta?.name, !n.isEmpty { return n }
                    return row.name
                }()

                // Use accurate phys_footprint via proc_pid_rusage when permitted, fallback to ps RSS
                let footprintBytes = Self.readPhysFootprintBytes(pid: row.pid) ?? (row.rssKB * 1024.0)
                let memMB = footprintBytes / 1_048_576.0
                let memPct = totalRAM > 0 ? min(100.0, (footprintBytes / totalRAM) * 100.0) : 0

                let curGPU = gpuCurrentNs[row.pid] ?? 0
                var gpuPct: Double = 0
                if elapsedNs > 0, let prev = prevGPU[row.pid], curGPU >= prev {
                    gpuPct = min(100.0, (Double(curGPU - prev) / elapsedNs) * 100.0)
                }

                let cpuAllCore = min(100.0, row.pcpu / cores)

                byPID[row.pid] = ProcessUsageItem(
                    pid: row.pid,
                    name: displayName,
                    bundleID: appMeta?.bundleID,
                    executablePath: row.fullCommand,
                    cpuTotalPercent: cpuAllCore,
                    cpuRawPercent: row.pcpu,
                    gpuPercent: gpuPct,
                    gpuTotalSeconds: Double(curGPU) / 1_000_000_000.0,
                    memoryMB: memMB,
                    memoryPercent: memPct,
                    isUserApp: appMeta?.isRegular ?? false
                )
            }

            let allItems = Array(byPID.values)

            let sortedCPU = allItems
                .filter { $0.cpuRawPercent > 0.05 }
                .sorted { a, b in
                    if a.cpuRawPercent != b.cpuRawPercent { return a.cpuRawPercent > b.cpuRawPercent }
                    return a.memoryMB > b.memoryMB
                }
                .prefix(20)

            let sortedGPU = allItems
                .filter { $0.gpuPercent > 0.01 || $0.gpuTotalSeconds > 0.01 }
                .sorted { a, b in
                    // Active GPU % first; break ties with accumulated GPU time
                    if abs(a.gpuPercent - b.gpuPercent) > 0.05 {
                        return a.gpuPercent > b.gpuPercent
                    }
                    return a.gpuTotalSeconds > b.gpuTotalSeconds
                }
                .prefix(20)

            let sortedRAM = allItems
                .filter { $0.memoryMB >= 1.0 }
                .sorted { $0.memoryMB > $1.memoryMB }
                .prefix(20)

            let cpuOut = Array(sortedCPU)
            let gpuOut = Array(sortedGPU)
            let ramOut = Array(sortedRAM)

            let alivePIDs = Set(byPID.keys)
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.inFlightSampleTask = nil
                guard self.sampleGeneration == gen else {
                    self.isSampling = false
                    return
                }
                self.iconCache = self.iconCache.filter { alivePIDs.contains($0.key) }
                self.previousGPUTimeNs = gpuCurrentNs
                self.previousGPUSampleDate = now
                self.topCPU = cpuOut
                self.topGPU = gpuOut
                self.topRAM = ramOut
                self.isSampling = false
            }
        }
    }

    func quitProcess(_ item: ProcessUsageItem, force: Bool) {
        if let app = NSRunningApplication(processIdentifier: item.pid) {
            if force {
                app.forceTerminate()
            } else {
                app.terminate()
            }
        } else {
            kill(item.pid, force ? SIGKILL : SIGTERM)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.sampleNow()
        }
    }

    // MARK: - Low-level Collectors (Off Main Thread)

    private struct PSRow {
        let pid: pid_t
        let pcpu: Double
        let rssKB: Double
        let name: String
        let fullCommand: String
    }

    private nonisolated static func readPSProcesses() -> [PSRow] {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return []
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard let output = String(data: data, encoding: .utf8) else { return [] }
        var rows: [PSRow] = []
        rows.reserveCapacity(256)

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            // Parse first 3 whitespace-separated columns: pid, pcpu, rss, then rest is comm
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 4,
                  let pid = pid_t(parts[0]),
                  let pcpu = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
                  let rss = Double(parts[2]) else { continue }

            let rawComm = String(parts[3]).trimmingCharacters(in: .whitespaces)
            let shortName = URL(fileURLWithPath: rawComm).lastPathComponent
            rows.append(PSRow(pid: pid, pcpu: pcpu, rssKB: rss, name: shortName, fullCommand: rawComm))
        }
        return rows
    }

    private nonisolated static func readPhysFootprintBytes(pid: pid_t) -> Double? {
        var rusage = rusage_info_v4()
        let res = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rPtr in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rPtr)
            }
        }
        guard res == 0, rusage.ri_phys_footprint > 0 else { return nil }
        return Double(rusage.ri_phys_footprint)
    }

    /// Reads accumulated GPU time (nanoseconds) per PID by walking registered `IOAccelerator` services'
    /// `IOUserClient` children (`AGXDeviceUserClient` / `IOGPUDeviceUserClient` are unregistered children,
    /// so we must traverse them from their registered `IOAccelerator` parent!).
    private nonisolated static func readPerProcessGPUTimeNs() -> [pid_t: UInt64] {
        var totals: [pid_t: UInt64] = [:]

        var accIter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accIter) == KERN_SUCCESS else {
            return totals
        }
        defer { IOObjectRelease(accIter) }

        var acc = IOIteratorNext(accIter)
        while acc != 0 {
            var childIter: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(acc, kIOServicePlane, &childIter) == KERN_SUCCESS {
                var child = IOIteratorNext(childIter)
                while child != 0 {
                    if let creator = IORegistryEntryCreateCFProperty(child, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                       let pid = parsePID(from: creator) {
                        var sumNs: UInt64 = 0
                        if let appUsage = IORegistryEntryCreateCFProperty(child, "AppUsage" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]] {
                            for entry in appUsage {
                                if let ns = (entry["accumulatedGPUTime"] as? NSNumber)?.uint64Value {
                                    sumNs &+= ns
                                } else if let ns = (entry["gpuCoreTime"] as? NSNumber)?.uint64Value {
                                    sumNs &+= ns
                                }
                            }
                        }
                        totals[pid, default: 0] &+= sumNs
                    }
                    IOObjectRelease(child)
                    child = IOIteratorNext(childIter)
                }
                IOObjectRelease(childIter)
            }
            IOObjectRelease(acc)
            acc = IOIteratorNext(accIter)
        }
        return totals
    }

    private nonisolated static func parsePID(from creator: String) -> pid_t? {
        // Format: "pid 412, WindowServer"
        guard let pidRange = creator.range(of: "pid ") else { return nil }
        let after = creator[pidRange.upperBound...]
        let digits = after.prefix(while: { $0.isNumber })
        return pid_t(digits)
    }
}
