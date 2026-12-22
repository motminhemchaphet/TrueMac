import Foundation
import IOKit
import Darwin
import Metal

struct SystemStats: Sendable {
    /// Total aggregate CPU utilization across ALL cores (0.0 - 100.0)
    var cpuTotalPercent: Double = 0
    var cpuUserPercent: Double = 0
    var cpuSystemPercent: Double = 0
    var cpuPerCorePercent: [Double] = []
    var cpuCoreCount: Int = ProcessInfo.processInfo.processorCount

    /// Total aggregate GPU utilization across ALL GPU cores (0.0 - 100.0)
    var gpuTotalPercent: Double = 0
    var gpuRendererPercent: Double = 0
    var gpuTilerPercent: Double = 0
    var gpuName: String = "Apple GPU"
    var gpuCoreCount: Int = 0
    var gpuInUseMemoryGB: Double = 0

    /// Memory statistics
    var ramUsedGB: Double = 0
    var ramTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824.0
    var ramUsedPercent: Double = 0
    var ramWiredGB: Double = 0
    var ramCompressedGB: Double = 0

    /// Primary volume disk space (matches Finder available space)
    var diskFreeGB: Double = 0
    var diskTotalGB: Double = 0
    var diskUsedPercent: Double = 0

    /// Hardware chip / model info
    var modelIdentifier: String = ""
    var cpuBrandString: String = ""
}

@MainActor
final class SystemMonitorService: ObservableObject {
    @Published private(set) var stats = SystemStats()
    @Published private(set) var cpuHistory: [Double] = Array(repeating: 0, count: 40)
    @Published private(set) var gpuHistory: [Double] = Array(repeating: 0, count: 40)
    @Published private(set) var ramHistory: [Double] = Array(repeating: 0, count: 40)

    private var previousCoreTicks: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []
    nonisolated(unsafe) private var timer: Timer?
    private let hostPort: mach_port_t
    private let kernelPageSize: Double

    init() {
        let hp = mach_host_self()
        self.hostPort = hp
        var ps: vm_size_t = 0
        if host_page_size(hp, &ps) == KERN_SUCCESS, ps > 0 {
            self.kernelPageSize = Double(ps)
        } else {
            self.kernelPageSize = Double(sysconf(_SC_PAGESIZE))
        }
        loadStaticHardwareInfo()
        sample()
    }

    deinit {
        timer?.invalidate()
        if hostPort != MACH_PORT_NULL {
            mach_port_deallocate(mach_task_self_, hostPort)
        }
    }

    func start(interval: TimeInterval) {
        timer?.invalidate()
        let safeInterval = max(0.75, min(10.0, interval))
        timer = Timer.scheduledTimer(withTimeInterval: safeInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sample()
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func loadStaticHardwareInfo() {
        stats.modelIdentifier = sysctlString("hw.model") ?? "Mac"
        stats.cpuBrandString = sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        stats.cpuCoreCount = ProcessInfo.processInfo.processorCount

        if let device = MTLCreateSystemDefaultDevice() {
            stats.gpuName = device.name
        }
        stats.gpuCoreCount = readGPUCoreCount()
    }

    func sample() {
        var next = stats
        sampleAllCoreCPU(&next)
        sampleAllCoreGPU(&next)
        sampleRAM(&next)
        sampleDisk(&next)
        stats = next

        cpuHistory.append(next.cpuTotalPercent)
        if cpuHistory.count > 40 { cpuHistory.removeFirst() }

        gpuHistory.append(next.gpuTotalPercent)
        if gpuHistory.count > 40 { gpuHistory.removeFirst() }

        ramHistory.append(next.ramUsedPercent)
        if ramHistory.count > 40 { ramHistory.removeFirst() }
    }

    // MARK: - All-Core Aggregate CPU % (0..100% across ALL cores)
    private func sampleAllCoreCPU(_ out: inout SystemStats) {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            hostPort,
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &numCpuInfo
        )
        guard kr == KERN_SUCCESS, let info = cpuInfo else { return }
        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let coreCount = Int(cpuCount)
        out.cpuCoreCount = coreCount

        var currentTicks: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []
        currentTicks.reserveCapacity(coreCount)

        for i in 0..<coreCount {
            let base = Int(CPU_STATE_MAX) * i
            let u = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
            let s = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
            let id = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
            let n = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            currentTicks.append((u, s, id, n))
        }

        if previousCoreTicks.count == coreCount {
            var sumUser: UInt64 = 0
            var sumSystem: UInt64 = 0
            var sumNice: UInt64 = 0
            var sumIdle: UInt64 = 0
            var perCore: [Double] = []
            perCore.reserveCapacity(coreCount)

            for i in 0..<coreCount {
                let dU = UInt64(currentTicks[i].user &- previousCoreTicks[i].user)
                let dS = UInt64(currentTicks[i].system &- previousCoreTicks[i].system)
                let dN = UInt64(currentTicks[i].nice &- previousCoreTicks[i].nice)
                let dI = UInt64(currentTicks[i].idle &- previousCoreTicks[i].idle)

                sumUser += dU
                sumSystem += dS
                sumNice += dN
                sumIdle += dI

                let coreTotal = dU + dS + dN + dI
                if coreTotal > 0 {
                    perCore.append(Double(dU + dS + dN) / Double(coreTotal) * 100.0)
                } else {
                    perCore.append(0)
                }
            }

            let grandTotal = sumUser + sumSystem + sumNice + sumIdle
            if grandTotal > 0 {
                // True aggregate percentage across ALL logical cores (0% - 100%)
                out.cpuUserPercent = Double(sumUser + sumNice) / Double(grandTotal) * 100.0
                out.cpuSystemPercent = Double(sumSystem) / Double(grandTotal) * 100.0
                out.cpuTotalPercent = min(100.0, max(0.0, Double(sumUser + sumSystem + sumNice) / Double(grandTotal) * 100.0))
            }
            out.cpuPerCorePercent = perCore
        }

        previousCoreTicks = currentTicks
    }

    // MARK: - All-Core Aggregate GPU % (IOAccelerator PerformanceStatistics)
    private func sampleAllCoreGPU(_ out: inout SystemStats) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return
        }
        defer { IOObjectRelease(iterator) }

        var maxDeviceUtil: Double = 0
        var maxRendererUtil: Double = 0
        var maxTilerUtil: Double = 0
        var inUseBytes: Double = 0

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = propsRef?.takeRetainedValue() as? [String: Any],
                  let perf = props["PerformanceStatistics"] as? [String: Any] else {
                continue
            }

            if let dev = (perf["Device Utilization %"] as? NSNumber)?.doubleValue {
                maxDeviceUtil = max(maxDeviceUtil, dev)
            } else if let dev = (perf["GPU Activity(%)"] as? NSNumber)?.doubleValue {
                maxDeviceUtil = max(maxDeviceUtil, dev)
            } else if let dev = (perf["GPU Core Utilization"] as? NSNumber)?.doubleValue {
                maxDeviceUtil = max(maxDeviceUtil, dev / 10_000_000.0)
            }

            if let ren = (perf["Renderer Utilization %"] as? NSNumber)?.doubleValue {
                maxRendererUtil = max(maxRendererUtil, ren)
            }
            if let til = (perf["Tiler Utilization %"] as? NSNumber)?.doubleValue {
                maxTilerUtil = max(maxTilerUtil, til)
            }
            if let mem = (perf["In use system memory"] as? NSNumber)?.doubleValue {
                inUseBytes = max(inUseBytes, mem)
            }
        }

        // Device Utilization % on Apple Silicon AGX / Metal represents total aggregate GPU usage across all GPU cores
        out.gpuTotalPercent = min(100.0, max(0.0, maxDeviceUtil))
        out.gpuRendererPercent = min(100.0, max(0.0, maxRendererUtil))
        out.gpuTilerPercent = min(100.0, max(0.0, maxTilerUtil))
        out.gpuInUseMemoryGB = inUseBytes / 1_073_741_824.0
    }

    private func readGPUCoreCount() -> Int {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else {
            return 0
        }
        defer { IOObjectRelease(iterator) }
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let count = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                return count.intValue
            }
        }
        return 0
    }

    // MARK: - RAM
    private func sampleRAM(_ out: inout SystemStats) {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(hostPort, HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }

        let pageSize = kernelPageSize
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let internalPages = vmStats.internal_page_count > vmStats.purgeable_count
            ? Double(vmStats.internal_page_count - vmStats.purgeable_count)
            : 0
        let appMemory = internalPages * pageSize
        let wired = Double(vmStats.wire_count) * pageSize
        let compressed = Double(vmStats.compressor_page_count) * pageSize
        let usedBytes = max(0, appMemory + wired + compressed)

        out.ramTotalGB = totalBytes / 1_073_741_824.0
        out.ramUsedGB = usedBytes / 1_073_741_824.0
        out.ramWiredGB = wired / 1_073_741_824.0
        out.ramCompressedGB = compressed / 1_073_741_824.0
        out.ramUsedPercent = totalBytes > 0 ? min(100.0, (usedBytes / totalBytes) * 100.0) : 0
    }

    // MARK: - Disk Free Space (APFS / Finder Accurate)
    private func sampleDisk(_ out: inout SystemStats) {
        let rootURL = URL(fileURLWithPath: "/")
        if let vals = try? rootURL.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]) {
            let total = Double(vals.volumeTotalCapacity ?? 0)
            let free = Double(vals.volumeAvailableCapacityForImportantUsage ?? Int64(vals.volumeAvailableCapacity ?? 0))
            // Use decimal GB (10^9) matching macOS Finder & Storage Settings
            out.diskTotalGB = total / 1_000_000_000.0
            out.diskFreeGB = free / 1_000_000_000.0
            out.diskUsedPercent = total > 0 ? min(100.0, max(0.0, ((total - free) / total) * 100.0)) : 0
        }
    }

    private func sysctlString(_ name: String) -> String? {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &buf, &size, nil, 0)
        return String(decoding: buf.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}
