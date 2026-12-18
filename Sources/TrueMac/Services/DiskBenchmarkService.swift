import Foundation
import Darwin

struct MountedVolumeInfo: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let freeBytes: Int64
    let totalBytes: Int64
    let isInternal: Bool
}

struct DiskBenchmarkResult: Identifiable, Codable, Sendable {
    let id: UUID
    let date: Date
    let volumeName: String
    let testSizeMB: Int
    let seqWriteMBps: Double
    let seqReadMBps: Double
    let rand4KWriteMBps: Double
    let rand4KReadMBps: Double
    let rand4KWriteIOPS: Double
    let rand4KReadIOPS: Double
}

enum DiskBenchmarkPhase: String, Sendable {
    case idle = "Sẵn sàng"
    case writingSeq = "Đang đo Ghi tuần tự (Sequential Write)..."
    case readingSeq = "Đang đo Đọc tuần tự (Sequential Read)..."
    case testing4K = "Đang đo truy xuất ngẫu nhiên 4K (IOPS)..."
    case finished = "Hoàn tất đo tốc độ"
}

@MainActor
final class DiskBenchmarkService: ObservableObject {
    @Published var volumes: [MountedVolumeInfo] = []
    @Published var selectedVolumePath: String = "/"
    @Published var testSizeMB: Int = 512

    @Published var isRunning: Bool = false
    @Published var phase: DiskBenchmarkPhase = .idle
    @Published var progress: Double = 0.0

    @Published var liveWriteMBps: Double = 0
    @Published var liveReadMBps: Double = 0
    @Published var lastResult: DiskBenchmarkResult? = nil
    @Published var history: [DiskBenchmarkResult] = []
    @Published var errorMessage: String = ""

    private var benchTask: Task<Void, Never>?
    private let historyKey = "truemac_disk_benchmark_history_v1"

    init() {
        loadHistory()
        refreshVolumes()
    }

    func refreshVolumes() {
        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeIsReadOnlyKey,
            .volumeIsInternalKey,
            .volumeIsBrowsableKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey
        ]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [URL(fileURLWithPath: "/")]

        var list: [MountedVolumeInfo] = []
        for url in urls {
            guard let rv = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if rv.volumeIsReadOnly == true { continue }
            let name = rv.volumeName ?? (url.path == "/" ? "Macintosh HD" : url.lastPathComponent)
            let free = rv.volumeAvailableCapacityForImportantUsage ?? Int64(rv.volumeAvailableCapacity ?? 0)
            let total = Int64(rv.volumeTotalCapacity ?? 0)
            guard total > 0 else { continue }
            list.append(MountedVolumeInfo(
                url: url,
                name: name,
                freeBytes: free,
                totalBytes: total,
                isInternal: rv.volumeIsInternal ?? (url.path == "/")
            ))
        }

        if list.isEmpty {
            list.append(MountedVolumeInfo(url: URL(fileURLWithPath: "/"), name: "Macintosh HD", freeBytes: 0, totalBytes: 0, isInternal: true))
        }

        volumes = list
        if !list.contains(where: { $0.url.path == selectedVolumePath }) {
            selectedVolumePath = list.first(where: { $0.url.path == "/" })?.url.path ?? list[0].url.path
        }
    }

    func startBenchmark() {
        guard !isRunning else { return }
        refreshVolumes()
        let selectedVol = volumes.first(where: { $0.url.path == selectedVolumePath }) ?? volumes.first!
        let sizeMB = testSizeMB

        // Require at least 2x test size free for safety
        let requiredFree = Int64(sizeMB) * 1_048_576 * 2
        if selectedVol.freeBytes > 0 && selectedVol.freeBytes < requiredFree {
            errorMessage = "Ổ đĩa \"\(selectedVol.name)\" không đủ dung lượng trống (cần tối thiểu \(sizeMB * 2) MB trống)."
            return
        }

        errorMessage = ""
        isRunning = true
        progress = 0.02
        liveWriteMBps = 0
        liveReadMBps = 0
        phase = .writingSeq

        let targetDir: URL
        if selectedVol.url.path == "/" {
            targetDir = FileManager.default.temporaryDirectory
        } else {
            targetDir = selectedVol.url
        }

        benchTask = Task.detached(priority: .userInitiated) { [weak self] in
            let onUpdate: @Sendable (DiskBenchmarkPhase, Double, Double, Double) -> Void = { [weak self] ph, prog, wSpeed, rSpeed in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.phase = ph
                    self.progress = prog
                    if wSpeed > 0 { self.liveWriteMBps = wSpeed }
                    if rSpeed > 0 { self.liveReadMBps = rSpeed }
                }
            }

            let outcome = Self.runRawBenchmark(
                directory: targetDir,
                volumeName: selectedVol.name,
                sizeMB: sizeMB,
                onUpdate: onUpdate
            )

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.isRunning = false
                switch outcome {
                case .success(let res):
                    self.phase = .finished
                    self.progress = 1.0
                    self.liveWriteMBps = res.seqWriteMBps
                    self.liveReadMBps = res.seqReadMBps
                    self.lastResult = res
                    self.history.insert(res, at: 0)
                    if self.history.count > 8 {
                        self.history = Array(self.history.prefix(8))
                    }
                    self.saveHistory()
                case .failure(let err):
                    self.phase = .idle
                    self.progress = 0
                    if !Task.isCancelled {
                        self.errorMessage = err.localizedDescription
                    }
                }
            }
        }
    }

    func cancelBenchmark() {
        benchTask?.cancel()
        benchTask = nil
        isRunning = false
        phase = .idle
        progress = 0
    }

    func clearHistory() {
        history.removeAll()
        lastResult = nil
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    private func loadHistory() {
        guard let data = UserDefaults.standard.data(forKey: historyKey),
              let decoded = try? JSONDecoder().decode([DiskBenchmarkResult].self, from: data) else {
            return
        }
        history = decoded
        lastResult = decoded.first
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }

    // MARK: - Low-Level Direct POSIX F_NOCACHE Benchmark (True Hardware NVMe/SSD Speed!)

    private struct BenchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private nonisolated static func runRawBenchmark(
        directory: URL,
        volumeName: String,
        sizeMB: Int,
        onUpdate: @escaping @Sendable (DiskBenchmarkPhase, Double, Double, Double) -> Void
    ) -> Result<DiskBenchmarkResult, BenchError> {
        let fileName = ".truemac-speedtest-\(UUID().uuidString).tmp"
        let fileURL = directory.appendingPathComponent(fileName)
        let filePath = fileURL.path

        defer {
            unlink(filePath)
        }

        let blockSize = 1_048_576 // 1 MB sequential block
        let totalBlocks = max(64, sizeMB)
        let totalBytes = Int64(totalBlocks) * Int64(blockSize)

        // Allocate 4KB page-aligned buffer filled with non-compressible pseudo-random pattern
        // (Prevents APFS / SSD controller zero-compression from inflating speed!)
        var rawBufPtr: UnsafeMutableRawPointer?
        guard posix_memalign(&rawBufPtr, 4096, blockSize) == 0, let bufPtr = rawBufPtr else {
            return .failure(BenchError(message: "Không thể cấp phát bộ đệm đo tốc độ."))
        }
        defer { free(bufPtr) }

        let u64Ptr = bufPtr.bindMemory(to: UInt64.self, capacity: blockSize / 8)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in 0..<(blockSize / 8) {
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            u64Ptr[i] = seed
        }

        // 1. SEQUENTIAL WRITE (F_NOCACHE + fsync)
        let writeFD = open(filePath, O_CREAT | O_WRONLY | O_TRUNC, 0o600)
        guard writeFD >= 0 else {
            return .failure(BenchError(message: "Không có quyền ghi vào ổ \"\(volumeName)\" (errno \(errno))."))
        }
        _ = fcntl(writeFD, F_NOCACHE, 1)

        let writeStart = CFAbsoluteTimeGetCurrent()
        var writtenTotal: Int64 = 0
        for idx in 0..<totalBlocks {
            if Task.isCancelled {
                close(writeFD)
                return .failure(BenchError(message: "Đã hủy đo tốc độ."))
            }
            // Slight variation per block so controller deduplication cannot cheat
            u64Ptr[0] = UInt64(idx) ^ 0xA5A5_5A5A_F0F0_0F0F
            let n = write(writeFD, bufPtr, blockSize)
            if n != blockSize {
                let errCode = errno
                close(writeFD)
                return .failure(BenchError(message: "Lỗi ghi dữ liệu ở block \(idx) (errno \(errCode))."))
            }
            writtenTotal += Int64(n)
            if idx % 16 == 15 || idx == totalBlocks - 1 {
                let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - writeStart)
                let curMBps = (Double(writtenTotal) / 1_048_576.0) / elapsed
                let prog = 0.05 + 0.40 * (Double(idx + 1) / Double(totalBlocks))
                onUpdate(.writingSeq, prog, curMBps, 0)
            }
        }
        fsync(writeFD)
        let writeElapsed = max(0.001, CFAbsoluteTimeGetCurrent() - writeStart)
        let seqWriteMBps = (Double(totalBytes) / 1_048_576.0) / writeElapsed
        close(writeFD)
        onUpdate(.readingSeq, 0.47, seqWriteMBps, 0)

        // 2. SEQUENTIAL READ (fresh descriptor with F_NOCACHE)
        let readFD = open(filePath, O_RDONLY)
        guard readFD >= 0 else {
            return .failure(BenchError(message: "Không thể mở lại tệp đo tốc độ đọc (errno \(errno))."))
        }
        _ = fcntl(readFD, F_NOCACHE, 1)

        let readStart = CFAbsoluteTimeGetCurrent()
        var readTotal: Int64 = 0
        for idx in 0..<totalBlocks {
            if Task.isCancelled {
                close(readFD)
                return .failure(BenchError(message: "Đã hủy đo tốc độ."))
            }
            let n = read(readFD, bufPtr, blockSize)
            if n <= 0 { break }
            readTotal += Int64(n)
            if idx % 16 == 15 || idx == totalBlocks - 1 {
                let elapsed = max(0.001, CFAbsoluteTimeGetCurrent() - readStart)
                let curMBps = (Double(readTotal) / 1_048_576.0) / elapsed
                let prog = 0.48 + 0.37 * (Double(idx + 1) / Double(totalBlocks))
                onUpdate(.readingSeq, prog, seqWriteMBps, curMBps)
            }
        }
        let readElapsed = max(0.001, CFAbsoluteTimeGetCurrent() - readStart)
        let seqReadMBps = (Double(readTotal) / 1_048_576.0) / readElapsed
        close(readFD)

        // 3. RANDOM 4K READ & WRITE (F_NOCACHE, 4KB-aligned offsets)
        onUpdate(.testing4K, 0.87, seqWriteMBps, seqReadMBps)
        let rwFD = open(filePath, O_RDWR)
        var rand4KReadMBps = 0.0
        var rand4KWriteMBps = 0.0
        var rand4KReadIOPS = 0.0
        var rand4KWriteIOPS = 0.0

        if rwFD >= 0 {
            _ = fcntl(rwFD, F_NOCACHE, 1)
            let page4K = 4096
            let maxPageIndex = max(1, Int(totalBytes / Int64(page4K)) - 1)
            let opCount = 320

            // Random 4K Read
            var rng: UInt64 = 0x1234_5678_9ABC_DEF1
            let r4Start = CFAbsoluteTimeGetCurrent()
            var r4Ops = 0
            for _ in 0..<opCount {
                if Task.isCancelled { close(rwFD); return .failure(BenchError(message: "Đã hủy đo tốc độ.")) }
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let offset = off_t(Int(rng % UInt64(maxPageIndex)) * page4K)
                if pread(rwFD, bufPtr, page4K, offset) == page4K {
                    r4Ops += 1
                }
            }
            let r4Elapsed = max(0.0005, CFAbsoluteTimeGetCurrent() - r4Start)
            rand4KReadIOPS = Double(r4Ops) / r4Elapsed
            rand4KReadMBps = (Double(r4Ops * page4K) / 1_048_576.0) / r4Elapsed

            onUpdate(.testing4K, 0.94, seqWriteMBps, seqReadMBps)

            // Random 4K Write
            let w4Start = CFAbsoluteTimeGetCurrent()
            var w4Ops = 0
            for i in 0..<opCount {
                if Task.isCancelled { close(rwFD); return .failure(BenchError(message: "Đã hủy đo tốc độ.")) }
                rng = rng &* 6364136223846793005 &+ 1442695040888963407
                let offset = off_t(Int(rng % UInt64(maxPageIndex)) * page4K)
                u64Ptr[0] = UInt64(i) ^ rng
                if pwrite(rwFD, bufPtr, page4K, offset) == page4K {
                    w4Ops += 1
                }
            }
            fsync(rwFD)
            let w4Elapsed = max(0.0005, CFAbsoluteTimeGetCurrent() - w4Start)
            rand4KWriteIOPS = Double(w4Ops) / w4Elapsed
            rand4KWriteMBps = (Double(w4Ops * page4K) / 1_048_576.0) / w4Elapsed
            close(rwFD)
        }

        return .success(DiskBenchmarkResult(
            id: UUID(),
            date: Date(),
            volumeName: volumeName,
            testSizeMB: sizeMB,
            seqWriteMBps: seqWriteMBps,
            seqReadMBps: seqReadMBps,
            rand4KWriteMBps: rand4KWriteMBps,
            rand4KReadMBps: rand4KReadMBps,
            rand4KWriteIOPS: rand4KWriteIOPS,
            rand4KReadIOPS: rand4KReadIOPS
        ))
    }
}
