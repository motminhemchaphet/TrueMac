import AppKit
import CoreGraphics
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation
import Network

struct LANInterfaceInfo: Identifiable, Hashable, Sendable {
    var id: String { "\(ifName)-\(ip)" }
    let ifName: String
    let label: String
    let ip: String
}

struct ActiveRemoteClient: Identifiable, Hashable, Sendable {
    let id: String
    var deviceId: String
    var name: String
    var ip: String
    var remembered: Bool
    var connectedAt: Date
}

struct ReceivedLANFile: Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let name: String
    let sizeBytes: Int64
    let receivedAt: Date
    let fromDevice: String
}

struct ActiveFileTransfer: Sendable {
    let direction: String // "upload" or "download"
    let fileName: String
    let progress: Double
    let speedMBps: Double
}

@MainActor
final class LANRemoteService: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var serverError: String?
    @Published private(set) var activePort: Int = 58210
    @Published private(set) var interfaces: [LANInterfaceInfo] = []
    @Published var selectedInterfaceIP: String = ""
    @Published private(set) var connectedClients: [ActiveRemoteClient] = []
    @Published var sharedFiles: [LANSharedFileEntry] = []
    @Published private(set) var receivedFiles: [ReceivedLANFile] = []
    @Published private(set) var activeTransfer: ActiveFileTransfer?
    @Published private(set) var lastSpeedTest: LANSpeedTestResult?
    @Published private(set) var qrImage: NSImage?
    @Published private(set) var lanLinkInfo: String = "Đang kiểm tra mạng LAN..."

    private let settings: AppSettings
    let lanBenchmark = LANBenchmarkService()
    private let sharedState = RemoteServerSharedState()
    private let inputExecutor = RemoteInputExecutor()
    private let serverQueue = DispatchQueue(label: "com.truemac.lanremote.server", qos: .userInteractive)
    private var listener: NWListener?
    private var pathMonitor: NWPathMonitor?

    private var activeConnections: [String: LANClientConnection] = [:]

    var primaryConnectURL: String {
        let ip = currentBindIP
        return "http://\(ip):\(activePort)/?pair=\(settings.remotePairingSecret)"
    }

    var bookmarkURL: String {
        "http://\(currentBindIP):\(activePort)/"
    }

    var currentBindIP: String {
        if !selectedInterfaceIP.isEmpty, interfaces.contains(where: { $0.ip == selectedInterfaceIP }) {
            return selectedInterfaceIP
        }
        return interfaces.first?.ip ?? "127.0.0.1"
    }

    init(settings: AppSettings) {
        self.settings = settings
        settings.ensureRemoteCredentials()
        ensureReceiveFolderExists()
        syncSharedState()
        refreshInterfaces()
        scanReceiveFolder()
        startNetworkPathMonitor()

        if settings.remoteServerEnabled {
            startServer()
        }
    }

    func stop() {
        pathMonitor?.cancel()
        pathMonitor = nil
        stopServer()
    }

    func syncSharedState() {
        settings.ensureRemoteCredentials()
        let trustedByToken = Dictionary(
            settings.trustedRemoteDevices.map { ($0.token, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let filesById = Dictionary(
            sharedFiles.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        sharedState.update(
            pairingSecret: settings.remotePairingSecret,
            pairingPIN: settings.remotePairingPIN,
            trustedByToken: trustedByToken,
            sharedFilesById: filesById,
            receiveFolder: settings.resolvedRemoteReceiveFolder,
            sensitivityBoost: settings.remoteTrackpadSensitivity
        )
        regenerateQRCode()
    }

    func regenerateCredentials() {
        settings.regenerateRemoteCredentials()
        sharedState.clearSessionTokens()
        syncSharedState()
    }

    func toggleServer(_ enabled: Bool) {
        settings.remoteServerEnabled = enabled
        if enabled {
            startServer()
        } else {
            stopServer()
        }
    }

    func restartServer() {
        stopServer()
        if settings.remoteServerEnabled {
            startServer()
        }
    }

    func startServer() {
        guard listener == nil else { return }
        serverError = nil
        syncSharedState()
        refreshInterfaces()

        let preferredPort = UInt16(clamping: max(1024, min(65535, settings.remoteServerPort)))
        startListening(on: preferredPort, allowFallback: true)
    }

    private func startListening(on port: UInt16, allowFallback: Bool) {
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwPort = NWEndpoint.Port(rawValue: port) ?? .any
            let newListener = try NWListener(using: params, on: nwPort)

            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self = self, self.listener === newListener else { return }
                    switch state {
                    case .ready:
                        if let actualPort = newListener.port?.rawValue {
                            self.activePort = Int(actualPort)
                        } else {
                            self.activePort = Int(port)
                        }
                        self.isRunning = true
                        self.serverError = nil
                        self.regenerateQRCode()
                    case .failed(let err):
                        self.listener?.cancel()
                        self.listener = nil
                        self.isRunning = false
                        if allowFallback && port != 0 {
                            self.startListening(on: 0, allowFallback: false)
                        } else {
                            self.serverError = err.localizedDescription
                        }
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] nwConn in
                Task { @MainActor [weak self] in
                    self?.acceptConnection(nwConn)
                }
            }

            newListener.start(queue: serverQueue)
            self.listener = newListener
        } catch {
            if allowFallback && port != 0 {
                startListening(on: 0, allowFallback: false)
            } else {
                serverError = error.localizedDescription
                isRunning = false
            }
        }
    }

    func stopServer() {
        listener?.cancel()
        listener = nil
        isRunning = false
        sharedState.clearSessionTokens()
        for (_, conn) in activeConnections {
            conn.close()
        }
        activeConnections.removeAll()
        connectedClients.removeAll()
    }

    private func acceptConnection(_ nwConn: NWConnection) {
        let connId = UUID().uuidString
        let conn = LANClientConnection(
            connectionId: connId,
            nwConnection: nwConn,
            sharedState: sharedState,
            inputExecutor: inputExecutor,
            onAuthenticate: { [weak self] clientInfo, newlyTrusted in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if let dev = newlyTrusted {
                        var list = self.settings.trustedRemoteDevices
                        if let idx = list.firstIndex(where: { $0.token == dev.token }) {
                            list[idx].lastSeenAt = dev.lastSeenAt
                            list[idx].lastIP = dev.lastIP
                            list[idx].name = dev.name
                        } else {
                            list.insert(dev, at: 0)
                        }
                        self.settings.trustedRemoteDevices = list
                        self.syncSharedState()
                    }
                    self.connectedClients.removeAll { $0.id == clientInfo.id }
                    self.connectedClients.append(clientInfo)
                }
            },
            onRenameDevice: { [weak self] devId, newName in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    var list = self.settings.trustedRemoteDevices
                    if let idx = list.firstIndex(where: { $0.id == devId }) {
                        list[idx].name = newName
                        self.settings.trustedRemoteDevices = list
                        self.syncSharedState()
                    }
                    for i in self.connectedClients.indices where self.connectedClients[i].deviceId == devId {
                        self.connectedClients[i].name = newName
                    }
                }
            },
            onFileReceived: { [weak self] fileInfo in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.activeTransfer = nil
                    self.receivedFiles.insert(fileInfo, at: 0)
                    if self.receivedFiles.count > 100 {
                        self.receivedFiles.removeLast(self.receivedFiles.count - 100)
                    }
                }
            },
            onTransferProgress: { [weak self] transfer in
                Task { @MainActor [weak self] in
                    self?.activeTransfer = transfer
                }
            },
            onSpeedTestResult: { [weak self] result in
                Task { @MainActor [weak self] in
                    self?.lastSpeedTest = result
                }
            },
            onDisconnect: { [weak self] cid in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.activeConnections.removeValue(forKey: cid)
                    self.connectedClients.removeAll { $0.id == cid }
                }
            }
        )
        activeConnections[connId] = conn
        conn.start()
    }

    // MARK: - Device Management

    func renameTrustedDevice(_ device: TrustedRemoteDevice, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = settings.trustedRemoteDevices
        if let idx = list.firstIndex(where: { $0.id == device.id }) {
            list[idx].name = trimmed
            settings.trustedRemoteDevices = list
            syncSharedState()
        }
        for i in connectedClients.indices where connectedClients[i].deviceId == device.id {
            connectedClients[i].name = trimmed
        }
    }

    func revokeTrustedDevice(_ device: TrustedRemoteDevice) {
        settings.trustedRemoteDevices = settings.trustedRemoteDevices.filter { $0.id != device.id }
        syncSharedState()
        for (cid, conn) in activeConnections where conn.currentDeviceId == device.id {
            conn.close()
            activeConnections.removeValue(forKey: cid)
        }
        connectedClients.removeAll { $0.deviceId == device.id }
    }

    func isDeviceOnline(_ device: TrustedRemoteDevice) -> Bool {
        connectedClients.contains(where: { $0.deviceId == device.id || $0.ip == device.lastIP && $0.name == device.name })
    }

    // MARK: - LAN Shared Files (Mac <-> Phone)

    @discardableResult
    func addSharedURLs(_ urls: [URL]) -> Int {
        var added = 0
        for url in urls {
            guard url.isFileURL else { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { continue }
            if sharedFiles.contains(where: { $0.path == url.path }) { continue }
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let entry = LANSharedFileEntry(
                id: UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased(),
                path: url.path,
                name: url.lastPathComponent,
                sizeBytes: size,
                addedAt: Date()
            )
            sharedFiles.insert(entry, at: 0)
            added += 1
        }
        if added > 0 {
            syncSharedState()
            broadcastFilesUpdated()
        }
        return added
    }

    func removeSharedFile(_ entry: LANSharedFileEntry) {
        sharedFiles.removeAll { $0.id == entry.id }
        syncSharedState()
        broadcastFilesUpdated()
    }

    func clearSharedFiles() {
        sharedFiles.removeAll()
        syncSharedState()
        broadcastFilesUpdated()
    }

    private func broadcastFilesUpdated() {
        let msg = "{\"type\":\"files_updated\"}"
        for (_, conn) in activeConnections {
            conn.sendWebSocketTextIfAuthenticated(msg)
        }
    }

    func ensureReceiveFolderExists() {
        try? FileManager.default.createDirectory(at: settings.resolvedRemoteReceiveFolder, withIntermediateDirectories: true)
    }

    func scanReceiveFolder() {
        let folder = settings.resolvedRemoteReceiveFolder
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var list: [ReceivedLANFile] = []
        for url in items {
            let rv = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            guard rv?.isRegularFile == true else { continue }
            list.append(ReceivedLANFile(
                id: url.path,
                url: url,
                name: url.lastPathComponent,
                sizeBytes: Int64(rv?.fileSize ?? 0),
                receivedAt: rv?.contentModificationDate ?? Date(),
                fromDevice: "Thư mục nhận LAN"
            ))
        }
        list.sort { $0.receivedAt > $1.receivedAt }
        receivedFiles = Array(list.prefix(60))
    }

    func openReceiveFolderInFinder() {
        ensureReceiveFolderExists()
        NSWorkspace.shared.open(settings.resolvedRemoteReceiveFolder)
    }

    func revealFileInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - Interfaces & QR Code

    func refreshInterfaces() {
        var found: [LANInterfaceInfo] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            interfaces = []
            return
        }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp, !isLoopback, let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(decoding: host.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") {
                        let label: String
                        if name == "en0" { label = "Wi-Fi (en0)" }
                        else if name.hasPrefix("en") { label = "Ethernet / USB (\(name))" }
                        else if name.hasPrefix("bridge") { label = "Bridge (\(name))" }
                        else { label = name }
                        found.append(LANInterfaceInfo(ifName: name, label: label, ip: ip))
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }

        // Prioritize en0 (primary Wi-Fi) then other en* interfaces
        found.sort { a, b in
            if a.ifName == "en0" && b.ifName != "en0" { return true }
            if b.ifName == "en0" && a.ifName != "en0" { return false }
            if a.ifName.hasPrefix("en") && !b.ifName.hasPrefix("en") { return true }
            if b.ifName.hasPrefix("en") && !a.ifName.hasPrefix("en") { return false }
            return a.ifName < b.ifName
        }

        interfaces = found
        if selectedInterfaceIP.isEmpty || !found.contains(where: { $0.ip == selectedInterfaceIP }) {
            selectedInterfaceIP = found.first?.ip ?? ""
        }
        regenerateQRCode()
    }

    func regenerateQRCode() {
        let str = primaryConnectURL
        guard let data = str.data(using: .utf8) else { return }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        qrImage = img
    }

    private func startNetworkPathMonitor() {
        let mon = NWPathMonitor()
        mon.pathUpdateHandler = { [weak self] path in
            let statusTxt: String
            if path.status == .satisfied {
                if path.usesInterfaceType(.wiredEthernet) {
                    statusTxt = "Ethernet LAN (Cáp mạng)"
                } else if path.usesInterfaceType(.wifi) {
                    statusTxt = "Wi-Fi nội bộ sẵn sàng"
                } else {
                    statusTxt = "Mạng nội bộ sẵn sàng"
                }
            } else {
                statusTxt = "Chưa có kết nối Wi-Fi / LAN"
            }
            Task { @MainActor [weak self] in
                self?.lanLinkInfo = statusTxt
                self?.refreshInterfaces()
            }
        }
        mon.start(queue: serverQueue)
        pathMonitor = mon
    }
}

// MARK: - Lock-Protected Shared Server Snapshot (Background-Safe)

private final class RemoteServerSharedState: @unchecked Sendable {
    enum AuthVerifyOutcome {
        case success
        case invalid
        case lockedOut(secondsRemaining: Int)
    }

    private let lock = NSLock()
    private var pairingSecret: String = ""
    private var pairingPIN: String = ""
    private var trustedByToken: [String: TrustedRemoteDevice] = [:]
    private var sessionTokens = Set<String>()
    private var failedAuthByIP: [String: (count: Int, lockedUntil: CFAbsoluteTime)] = [:]
    private var sharedFilesById: [String: LANSharedFileEntry] = [:]
    private var receiveFolder: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads/TrueMac Share")
    private var sensitivityBoost: Double = 1.0

    func update(
        pairingSecret: String,
        pairingPIN: String,
        trustedByToken: [String: TrustedRemoteDevice],
        sharedFilesById: [String: LANSharedFileEntry],
        receiveFolder: URL,
        sensitivityBoost: Double
    ) {
        lock.lock()
        let pinChanged = (self.pairingPIN != pairingPIN || self.pairingSecret != pairingSecret)
        self.pairingSecret = pairingSecret
        self.pairingPIN = pairingPIN
        self.trustedByToken = trustedByToken
        self.sharedFilesById = sharedFilesById
        self.receiveFolder = receiveFolder
        self.sensitivityBoost = sensitivityBoost
        if pinChanged {
            self.failedAuthByIP.removeAll()
        }
        lock.unlock()
    }

    func verifyPairOrPIN(pair: String, pin: String, clientIP: String) -> AuthVerifyOutcome {
        lock.lock()
        defer { lock.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        if let entry = failedAuthByIP[clientIP], entry.lockedUntil > now {
            return .lockedOut(secondsRemaining: max(1, Int(ceil(entry.lockedUntil - now))))
        }
        let secretOK = !pairingSecret.isEmpty && pair == pairingSecret
        let pinOK = !pairingPIN.isEmpty && pin == pairingPIN
        if secretOK || pinOK {
            failedAuthByIP.removeValue(forKey: clientIP)
            return .success
        }
        var cur = failedAuthByIP[clientIP] ?? (count: 0, lockedUntil: 0)
        if cur.lockedUntil > 0 && cur.lockedUntil <= now {
            cur = (count: 0, lockedUntil: 0)
        }
        cur.count += 1
        if cur.count >= 5 {
            cur.lockedUntil = now + 30.0
            cur.count = 0
            failedAuthByIP[clientIP] = cur
            return .lockedOut(secondsRemaining: 30)
        }
        failedAuthByIP[clientIP] = cur
        return .invalid
    }

    func trustedDevice(forToken token: String) -> TrustedRemoteDevice? {
        guard !token.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return trustedByToken[token]
    }

    func registerTrustedDeviceImmediate(_ dev: TrustedRemoteDevice) {
        lock.lock()
        trustedByToken[dev.token] = dev
        lock.unlock()
    }

    func addSessionToken(_ token: String) {
        lock.lock()
        sessionTokens.insert(token)
        lock.unlock()
    }

    func removeSessionToken(_ token: String) {
        guard !token.isEmpty else { return }
        lock.lock()
        sessionTokens.remove(token)
        lock.unlock()
    }

    func clearSessionTokens() {
        lock.lock()
        sessionTokens.removeAll()
        lock.unlock()
    }

    func isSessionToken(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        return sessionTokens.contains(token)
    }

    func isValidToken(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        return trustedByToken[token] != nil || sessionTokens.contains(token)
    }

    func listSharedFiles() -> [LANSharedFileEntry] {
        lock.lock()
        defer { lock.unlock() }
        return sharedFilesById.values.sorted { $0.addedAt > $1.addedAt }
    }

    func sharedFile(id: String) -> LANSharedFileEntry? {
        lock.lock()
        defer { lock.unlock() }
        return sharedFilesById[id]
    }

    func getReceiveFolder() -> URL {
        lock.lock()
        defer { lock.unlock() }
        return receiveFolder
    }

    func getSensitivityBoost() -> Double {
        lock.lock()
        defer { lock.unlock() }
        return sensitivityBoost
    }
}

// MARK: - Per-Connection HTTP/1.1 + RFC 6455 WebSocket Handler

private final class LANClientConnection: @unchecked Sendable {
    enum Mode {
        case httpHeaders
        case webSocket
        case streamingUpload(handle: FileHandle, url: URL, fileName: String, totalBytes: Int64, receivedBytes: Int64, startTime: CFAbsoluteTime, lastProgressReport: CFAbsoluteTime)
        case streamingSpeedUpload(totalBytes: Int64, receivedBytes: Int64)
        case streamingResponse
        case closing
        case closed
    }

    let connectionId: String
    private let nw: NWConnection
    private let queue: DispatchQueue
    private let sharedState: RemoteServerSharedState
    private let inputExecutor: RemoteInputExecutor

    private let metaLock = NSLock()
    private var _deviceId: String = ""
    var currentDeviceId: String {
        metaLock.lock()
        defer { metaLock.unlock() }
        return _deviceId
    }
    private func setDeviceId(_ val: String) {
        metaLock.lock()
        _deviceId = val
        metaLock.unlock()
    }

    private var mode: Mode = .httpHeaders
    private var buffer = Data()
    private var isAuthenticated = false
    private var ephemeralSessionToken: String = ""
    private var failedAuthCountOnSocket: Int = 0
    private var hasDragLock: Bool = false
    private var deviceName: String = "Mobile"
    private var lastClientIP: String = "LAN"

    private let onAuthenticate: @Sendable (ActiveRemoteClient, TrustedRemoteDevice?) -> Void
    private let onRenameDevice: @Sendable (String, String) -> Void
    private let onFileReceived: @Sendable (ReceivedLANFile) -> Void
    private let onTransferProgress: @Sendable (ActiveFileTransfer?) -> Void
    private let onSpeedTestResult: @Sendable (LANSpeedTestResult) -> Void
    private let onDisconnect: @Sendable (String) -> Void

    init(
        connectionId: String,
        nwConnection: NWConnection,
        sharedState: RemoteServerSharedState,
        inputExecutor: RemoteInputExecutor,
        onAuthenticate: @escaping @Sendable (ActiveRemoteClient, TrustedRemoteDevice?) -> Void,
        onRenameDevice: @escaping @Sendable (String, String) -> Void,
        onFileReceived: @escaping @Sendable (ReceivedLANFile) -> Void,
        onTransferProgress: @escaping @Sendable (ActiveFileTransfer?) -> Void,
        onSpeedTestResult: @escaping @Sendable (LANSpeedTestResult) -> Void,
        onDisconnect: @escaping @Sendable (String) -> Void
    ) {
        self.connectionId = connectionId
        self.nw = nwConnection
        self.queue = DispatchQueue(label: "com.truemac.lanremote.conn.\(connectionId.prefix(8))", qos: .userInteractive)
        self.sharedState = sharedState
        self.inputExecutor = inputExecutor
        self.onAuthenticate = onAuthenticate
        self.onRenameDevice = onRenameDevice
        self.onFileReceived = onFileReceived
        self.onTransferProgress = onTransferProgress
        self.onSpeedTestResult = onSpeedTestResult
        self.onDisconnect = onDisconnect

        if case let .hostPort(host, _) = nwConnection.endpoint {
            self.lastClientIP = "\(host)".replacingOccurrences(of: "%.*", with: "", options: .regularExpression)
        }
    }

    func start() {
        nw.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receiveNext()
            case .failed, .cancelled:
                self?.cleanupAndDisconnect()
            default:
                break
            }
        }
        nw.start(queue: queue)
    }

    func close() {
        queue.async { [weak self] in
            self?.cleanupAndDisconnect()
        }
    }

    func sendWebSocketTextIfAuthenticated(_ text: String) {
        queue.async { [weak self] in
            guard let self = self, self.isAuthenticated, case .webSocket = self.mode else { return }
            self.sendWebSocketFrame(opcode: 0x1, payload: Data(text.utf8))
        }
    }

    private func cleanupAndDisconnect() {
        if case let .streamingUpload(handle, url, _, totalBytes, receivedBytes, _, _) = mode {
            try? handle.close()
            if receivedBytes < totalBytes {
                try? FileManager.default.removeItem(at: url)
            }
            onTransferProgress(nil)
        }
        guard !isClosed else { return }
        mode = .closed
        if hasDragLock {
            hasDragLock = false
            inputExecutor.mouseClick(button: "left", action: "up")
        }
        if !ephemeralSessionToken.isEmpty {
            sharedState.removeSessionToken(ephemeralSessionToken)
            ephemeralSessionToken = ""
        }
        nw.cancel()
        onDisconnect(connectionId)
    }

    private func finishSendAndClose() {
        guard !isClosed else { return }
        mode = .closing
        nw.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cleanupAndDisconnect()
        })
    }

    private var isClosed: Bool {
        if case .closed = mode { return true }
        return false
    }

    private var isSendingOrClosing: Bool {
        switch mode {
        case .streamingResponse, .closing, .closed:
            return true
        default:
            return false
        }
    }

    private func receiveNext() {
        guard !isSendingOrClosing else { return }
        nw.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self = self, !self.isClosed else { return }
            if let data = data, !data.isEmpty {
                self.handleIncomingBytes(data)
            }
            if let _ = error {
                self.cleanupAndDisconnect()
                return
            }
            if isComplete {
                // If we already switched to streaming an HTTP response, ignore client half-close EOF until response finishes!
                if self.isSendingOrClosing {
                    return
                }
                if case let .streamingUpload(handle, url, fileName, totalBytes, receivedBytes, _, _) = self.mode {
                    try? handle.close()
                    self.mode = .closing
                    if receivedBytes >= totalBytes && totalBytes > 0 {
                        let rec = ReceivedLANFile(
                            id: url.path,
                            url: url,
                            name: fileName,
                            sizeBytes: receivedBytes,
                            receivedAt: Date(),
                            fromDevice: self.deviceName
                        )
                        self.onFileReceived(rec)
                    } else {
                        try? FileManager.default.removeItem(at: url)
                    }
                    self.onTransferProgress(nil)
                }
                self.cleanupAndDisconnect()
            } else if !self.isSendingOrClosing {
                self.receiveNext()
            }
        }
    }

    private func handleIncomingBytes(_ chunk: Data) {
        switch mode {
        case .httpHeaders:
            buffer.append(chunk)
            if buffer.count > 65_536 && buffer.range(of: Data("\r\n\r\n".utf8)) == nil {
                buffer.removeAll(keepingCapacity: false)
                mode = .closing
                sendSimpleHTTP(status: "431 Request Header Fields Too Large", body: "Headers too large")
                return
            }
            while case .httpHeaders = mode, let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer[..<headerEnd.lowerBound]
                let leftover = Data(buffer[headerEnd.upperBound...])
                buffer.removeAll(keepingCapacity: true)
                processHTTPRequest(headerData: Data(headerData), bodyLeftover: leftover)
            }

        case .streamingUpload(let handle, let url, let fileName, let totalBytes, var receivedBytes, let startTime, var lastReport):
            let needed = totalBytes - receivedBytes
            let toWrite = needed > 0 ? chunk.prefix(Int(min(Int64(chunk.count), needed))) : Data()
            if !toWrite.isEmpty {
                do {
                    try handle.write(contentsOf: toWrite)
                    receivedBytes += Int64(toWrite.count)
                } catch {
                    try? handle.close()
                    try? FileManager.default.removeItem(at: url)
                    onTransferProgress(nil)
                    mode = .closing
                    sendSimpleHTTP(status: "500 Internal Server Error", contentType: "application/json", body: "{\"error\":\"disk_write_failed\"}", keepAlive: false)
                    return
                }
            }
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastReport >= 0.12 {
                let elapsed = max(0.05, now - startTime)
                let mbps = (Double(receivedBytes) / 1_048_576.0) / elapsed
                let prog = totalBytes > 0 ? Double(receivedBytes) / Double(totalBytes) : 0
                onTransferProgress(ActiveFileTransfer(direction: "upload", fileName: fileName, progress: min(1.0, prog), speedMBps: mbps))
                lastReport = now
            }
            if receivedBytes >= totalBytes {
                try? handle.close()
                onTransferProgress(nil)
                onFileReceived(ReceivedLANFile(
                    id: url.path,
                    url: url,
                    name: fileName,
                    sizeBytes: receivedBytes,
                    receivedAt: Date(),
                    fromDevice: deviceName
                ))
                mode = .httpHeaders
                let resp = "{\"ok\":true,\"name\":\"\(escapeJSON(fileName))\",\"bytes\":\(receivedBytes)}"
                sendSimpleHTTP(status: "200 OK", contentType: "application/json", body: resp, keepAlive: false)
            } else {
                mode = .streamingUpload(
                    handle: handle,
                    url: url,
                    fileName: fileName,
                    totalBytes: totalBytes,
                    receivedBytes: receivedBytes,
                    startTime: startTime,
                    lastProgressReport: lastReport
                )
            }

        case .streamingSpeedUpload(let totalBytes, var receivedBytes):
            receivedBytes += Int64(chunk.count)
            if receivedBytes >= totalBytes {
                mode = .httpHeaders
                sendSimpleHTTP(status: "200 OK", contentType: "application/json", body: "{\"ok\":true,\"bytes\":\(receivedBytes)}", keepAlive: false)
            } else {
                mode = .streamingSpeedUpload(totalBytes: totalBytes, receivedBytes: receivedBytes)
            }

        case .webSocket:
            buffer.append(chunk)
            drainWebSocketFrames()

        case .streamingResponse, .closing, .closed:
            break
        }
    }

    // MARK: - HTTP Request Routing

    private func processHTTPRequest(headerData: Data, bodyLeftover: Data) {
        guard let headerStr = String(data: headerData, encoding: .utf8) else {
            sendSimpleHTTP(status: "400 Bad Request", body: "Invalid headers")
            return
        }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleHTTP(status: "400 Bad Request", body: "Empty request")
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleHTTP(status: "400 Bad Request", body: "Malformed request line")
            return
        }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        // Parse path & query
        let comps = URLComponents(string: rawTarget)
        let path = comps?.path ?? rawTarget
        var query: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            if let v = item.value { query[item.name] = v }
        }

        // WebSocket Upgrade (Protect against Cross-Site WebSocket Hijacking via path & Origin validation)
        if headers["upgrade"]?.lowercased() == "websocket", let wsKey = headers["sec-websocket-key"] {
            guard path == "/ws" else {
                sendSimpleHTTP(status: "404 Not Found", body: "Invalid WebSocket path")
                return
            }
            if let origin = headers["origin"], !origin.isEmpty {
                let originHost = URL(string: origin)?.host?.lowercased() ?? ""
                let reqHostHeader = headers["host"]?.lowercased() ?? ""
                let reqHostOnly: String = {
                    if reqHostHeader.hasPrefix("["), let closeBracket = reqHostHeader.firstIndex(of: "]") {
                        return String(reqHostHeader[...closeBracket])
                    }
                    return String(reqHostHeader.split(separator: ":").first ?? "")
                }()
                if originHost.isEmpty || (!reqHostOnly.isEmpty && originHost != reqHostOnly) {
                    sendSimpleHTTP(status: "403 Forbidden", body: "Cross-origin WebSocket rejected")
                    return
                }
            }
            let accept = computeWebSocketAccept(key: wsKey)
            let resp = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
            mode = .webSocket
            buffer = bodyLeftover
            nw.send(content: Data(resp.utf8), completion: .contentProcessed { _ in })
            drainWebSocketFrames()
            return
        }

        let token = headers["x-device-token"] ?? query["token"] ?? ""
        let authorized = sharedState.isValidToken(token)

        if method == "GET" && (path == "/" || path == "/index.html") {
            let macName = Host.current().localizedName ?? "Mac"
            let html = RemoteWebPage.html(macName: macName)
            sendSimpleHTTP(status: "200 OK", contentType: "text/html; charset=utf-8", body: html)
            return
        }

        if method == "GET" && path == "/api/ping" {
            guard authorized else {
                sendSimpleHTTP(status: "401 Unauthorized", contentType: "application/json", body: "{\"error\":\"unauthorized\"}")
                return
            }
            sendSimpleHTTP(status: "200 OK", contentType: "application/json", body: "{\"ok\":true}")
            return
        }

        if method == "GET" && path == "/api/files" {
            guard authorized else {
                sendSimpleHTTP(status: "401 Unauthorized", contentType: "application/json", body: "{\"error\":\"unauthorized\"}")
                return
            }
            let list = sharedState.listSharedFiles().map {
                ["id": $0.id, "name": $0.name, "sizeBytes": $0.sizeBytes] as [String: Any]
            }
            if let data = try? JSONSerialization.data(withJSONObject: list),
               let json = String(data: data, encoding: .utf8) {
                sendSimpleHTTP(status: "200 OK", contentType: "application/json", body: json)
            } else {
                sendSimpleHTTP(status: "200 OK", contentType: "application/json", body: "[]")
            }
            return
        }

        if method == "GET" && path.hasPrefix("/api/files/") {
            guard authorized else {
                sendSimpleHTTP(status: "401 Unauthorized", body: "Unauthorized")
                return
            }
            let id = String(path.dropFirst("/api/files/".count))
            guard let entry = sharedState.sharedFile(id: id),
                  FileManager.default.fileExists(atPath: entry.path) else {
                sendSimpleHTTP(status: "404 Not Found", body: "File not found")
                return
            }
            streamSharedFile(entry, rangeHeader: headers["range"])
            return
        }

        if method == "POST" && path == "/api/upload" {
            guard authorized else {
                sendSimpleHTTP(status: "401 Unauthorized", contentType: "application/json", body: "{\"error\":\"unauthorized\"}")
                return
            }
            let contentLength = Int64(headers["content-length"] ?? "0") ?? 0
            let rawName = query["name"] ?? headers["x-file-name"] ?? "file-\(Int(Date().timeIntervalSince1970))"
            let safeName = sanitizeFilename(rawName)
            let folder = sharedState.getReceiveFolder()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destURL = uniqueDestinationURL(folder: folder, name: safeName)
            FileManager.default.createFile(atPath: destURL.path, contents: nil)
            guard let handle = try? FileHandle(forWritingTo: destURL) else {
                sendSimpleHTTP(status: "500 Internal Server Error", body: "Cannot create file")
                return
            }
            mode = .streamingUpload(
                handle: handle,
                url: destURL,
                fileName: destURL.lastPathComponent,
                totalBytes: contentLength,
                receivedBytes: 0,
                startTime: CFAbsoluteTimeGetCurrent(),
                lastProgressReport: 0
            )
            if !bodyLeftover.isEmpty || contentLength == 0 {
                handleIncomingBytes(bodyLeftover)
            }
            return
        }

        if method == "GET" && path == "/api/speedtest/download" {
            guard authorized else {
                sendSimpleHTTP(status: "401 Unauthorized", body: "Unauthorized")
                return
            }
            let reqBytes = Int64(query["bytes"] ?? "") ?? (32 * 1024 * 1024)
            let totalBytes = max(1_048_576, min(134_217_728, reqBytes))
            streamSpeedTestDownload(totalBytes: totalBytes)
            return
        }

        if method == "POST" && path == "/api/speedtest/upload" {
            guard authorized else {
                sendSimpleHTTP(status: "401 Unauthorized", body: "Unauthorized")
                return
            }
            let contentLength = Int64(headers["content-length"] ?? "0") ?? 0
            mode = .streamingSpeedUpload(totalBytes: contentLength, receivedBytes: 0)
            if !bodyLeftover.isEmpty || contentLength == 0 {
                handleIncomingBytes(bodyLeftover)
            }
            return
        }

        sendSimpleHTTP(status: "404 Not Found", body: "Not found")
    }

    private func streamSharedFile(_ entry: LANSharedFileEntry, rangeHeader: String?) {
        let url = URL(fileURLWithPath: entry.path)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: entry.path),
              let totalSize = (attrs[.size] as? NSNumber)?.int64Value,
              let handle = try? FileHandle(forReadingFrom: url) else {
            sendSimpleHTTP(status: "404 Not Found", body: "Cannot read file")
            return
        }

        var startByte: Int64 = 0
        var endByte: Int64 = max(0, totalSize - 1)
        var isPartial = false

        if totalSize > 0, let range = rangeHeader?.lowercased(), range.hasPrefix("bytes=") {
            let spec = String(range.dropFirst("bytes=".count)).trimmingCharacters(in: .whitespaces)
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false)
            if bounds.count == 2 {
                if bounds[0].isEmpty, let suffixLen = Int64(bounds[1]), suffixLen > 0 {
                    startByte = max(0, totalSize - suffixLen)
                    endByte = totalSize - 1
                    isPartial = true
                } else if let s = Int64(bounds[0]), s >= 0 {
                    if s >= totalSize {
                        try? handle.close()
                        let hdr416 = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(totalSize)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                        mode = .closing
                        nw.send(content: Data(hdr416.utf8), completion: .contentProcessed { [weak self] _ in
                            self?.finishSendAndClose()
                        })
                        return
                    }
                    startByte = s
                    if let e = Int64(bounds[1]), e >= startByte {
                        endByte = min(e, totalSize - 1)
                    } else {
                        endByte = totalSize - 1
                    }
                    isPartial = true
                }
            }
        }

        mode = .streamingResponse
        let length = totalSize == 0 ? 0 : (endByte - startByte + 1)
        if startByte > 0 {
            try? handle.seek(toOffset: UInt64(startByte))
        }

        let encodedName = entry.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "file"
        var hdr = isPartial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
        hdr += "Content-Type: application/octet-stream\r\n"
        hdr += "Content-Disposition: attachment; filename=\"\(entry.name.replacingOccurrences(of: "\"", with: ""))\"; filename*=UTF-8''\(encodedName)\r\n"
        hdr += "Accept-Ranges: bytes\r\n"
        if isPartial {
            hdr += "Content-Range: bytes \(startByte)-\(endByte)/\(totalSize)\r\n"
        }
        hdr += "Content-Length: \(length)\r\nConnection: close\r\n\r\n"

        nw.send(content: Data(hdr.utf8), completion: .contentProcessed { [weak self] err in
            guard let self = self, err == nil else {
                try? handle.close()
                self?.cleanupAndDisconnect()
                return
            }
            self.sendNextFileChunk(handle: handle, remaining: length)
        })
    }

    private func sendNextFileChunk(handle: FileHandle, remaining: Int64) {
        if isClosed {
            try? handle.close()
            return
        }
        if remaining <= 0 {
            try? handle.close()
            finishSendAndClose()
            return
        }
        let chunkLimit = Int(min(262_144, remaining))
        guard let data = try? handle.read(upToCount: chunkLimit), !data.isEmpty else {
            try? handle.close()
            finishSendAndClose()
            return
        }
        let nextRemaining = remaining - Int64(data.count)
        nw.send(content: data, completion: .contentProcessed { [weak self] err in
            guard let self = self, err == nil else {
                try? handle.close()
                self?.cleanupAndDisconnect()
                return
            }
            self.queue.async {
                self.sendNextFileChunk(handle: handle, remaining: nextRemaining)
            }
        })
    }

    private static let speedTestPayloadChunk: Data = {
        var bytes = [UInt8](repeating: 0x5A, count: 262_144)
        for i in stride(from: 0, to: bytes.count, by: 17) {
            bytes[i] = UInt8(i & 0xFF)
        }
        return Data(bytes)
    }()

    private func streamSpeedTestDownload(totalBytes: Int64) {
        mode = .streamingResponse
        let hdr = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nCache-Control: no-store\r\nContent-Length: \(totalBytes)\r\nConnection: close\r\n\r\n"
        nw.send(content: Data(hdr.utf8), completion: .contentProcessed { [weak self] err in
            guard let self = self, err == nil else {
                self?.cleanupAndDisconnect()
                return
            }
            self.queue.async {
                self.sendNextSpeedChunk(remaining: totalBytes)
            }
        })
    }

    private func sendNextSpeedChunk(remaining: Int64) {
        if isClosed { return }
        if remaining <= 0 {
            finishSendAndClose()
            return
        }
        let chunk = Self.speedTestPayloadChunk
        let payload = remaining >= Int64(chunk.count) ? chunk : chunk.prefix(Int(remaining))
        let nextRemaining = remaining - Int64(payload.count)
        nw.send(content: payload, completion: .contentProcessed { [weak self] err in
            guard let self = self, err == nil else {
                self?.cleanupAndDisconnect()
                return
            }
            self.queue.async {
                self.sendNextSpeedChunk(remaining: nextRemaining)
            }
        })
    }

    private func sendSimpleHTTP(status: String, contentType: String = "text/plain; charset=utf-8", body: String, keepAlive: Bool = false) {
        if !keepAlive && !isClosed {
            mode = .closing
        }
        let bodyData = Data(body.utf8)
        let connHeader = keepAlive ? "keep-alive" : "close"
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nCache-Control: no-store\r\nContent-Length: \(bodyData.count)\r\nConnection: \(connHeader)\r\n\r\n"
        var full = Data(header.utf8)
        full.append(bodyData)
        nw.send(content: full, isComplete: !keepAlive, completion: .contentProcessed { [weak self] _ in
            if !keepAlive {
                self?.cleanupAndDisconnect()
            }
        })
    }

    // MARK: - WebSocket Frame Parser & Command Execution

    private func drainWebSocketFrames() {
        while let (opcode, payload) = popWebSocketFrame() {
            switch opcode {
            case 0x8: // Close
                sendWebSocketFrame(opcode: 0x8, payload: Data())
                finishSendAndClose()
                return
            case 0x9: // Ping
                sendWebSocketFrame(opcode: 0xA, payload: payload)
            case 0x1, 0x0: // Text
                if let str = String(data: payload, encoding: .utf8) {
                    handleWebSocketJSON(str)
                }
            default:
                break
            }
        }
    }

    private func popWebSocketFrame() -> (UInt8, Data)? {
        guard buffer.count >= 2 else { return nil }
        let b0 = buffer[buffer.startIndex]
        let b1 = buffer[buffer.startIndex + 1]
        let opcode = b0 & 0x0F
        let masked = (b1 & 0x80) != 0
        var length = UInt64(b1 & 0x7F)
        var offset = 2

        if length == 126 {
            guard buffer.count >= 4 else { return nil }
            length = UInt64(buffer[buffer.startIndex + 2]) << 8 | UInt64(buffer[buffer.startIndex + 3])
            offset = 4
        } else if length == 127 {
            guard buffer.count >= 10 else { return nil }
            length = 0
            for i in 0..<8 {
                length = (length << 8) | UInt64(buffer[buffer.startIndex + 2 + i])
            }
            offset = 10
        }

        let maskOffset = offset
        if masked { offset += 4 }
        guard length <= 2_097_152 else {
            cleanupAndDisconnect()
            return nil
        }
        let totalNeeded = offset + Int(length)
        guard buffer.count >= totalNeeded else { return nil }

        var payload = Data(buffer[(buffer.startIndex + offset)..<(buffer.startIndex + totalNeeded)])
        if masked {
            let maskStart = buffer.startIndex + maskOffset
            let m0 = buffer[maskStart]
            let m1 = buffer[maskStart + 1]
            let m2 = buffer[maskStart + 2]
            let m3 = buffer[maskStart + 3]
            let maskBytes = [m0, m1, m2, m3]
            for i in 0..<payload.count {
                payload[i] ^= maskBytes[i & 3]
            }
        }

        buffer.removeFirst(totalNeeded)
        return (opcode, payload)
    }

    private func sendWebSocketFrame(opcode: UInt8, payload: Data) {
        var frame = Data()
        frame.append(0x80 | opcode)
        let len = payload.count
        if len < 126 {
            frame.append(UInt8(len))
        } else if len <= 65_535 {
            frame.append(126)
            frame.append(UInt8((len >> 8) & 0xFF))
            frame.append(UInt8(len & 0xFF))
        } else {
            frame.append(127)
            let ulen = UInt64(len)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((ulen >> shift) & 0xFF))
            }
        }
        frame.append(payload)
        nw.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func handleWebSocketJSON(_ jsonStr: String) {
        guard let data = jsonStr.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else { return }

        if type == "auth" {
            let pair = obj["pair"] as? String ?? ""
            let pin = obj["pin"] as? String ?? ""
            let existingToken = obj["token"] as? String ?? ""
            let requestedName = (obj["name"] as? String ?? "Mobile").trimmingCharacters(in: .whitespacesAndNewlines)
            let remember = (obj["remember"] as? Bool) ?? true
            let safeName = requestedName.isEmpty ? "Mobile" : String(requestedName.prefix(40))

            if let trusted = sharedState.trustedDevice(forToken: existingToken) {
                isAuthenticated = true
                setDeviceId(trusted.id)
                deviceName = trusted.name
                var updated = trusted
                updated.lastSeenAt = Date()
                updated.lastIP = lastClientIP
                sharedState.registerTrustedDeviceImmediate(updated)
                let client = ActiveRemoteClient(
                    id: connectionId,
                    deviceId: trusted.id,
                    name: trusted.name,
                    ip: lastClientIP,
                    remembered: true,
                    connectedAt: Date()
                )
                onAuthenticate(client, updated)
                let reply = "{\"type\":\"auth_ok\",\"token\":\"\(trusted.token)\",\"deviceName\":\"\(escapeJSON(trusted.name))\",\"remembered\":true}"
                sendWebSocketFrame(opcode: 0x1, payload: Data(reply.utf8))
                return
            }

            if !existingToken.isEmpty && sharedState.isSessionToken(existingToken) {
                let devId = currentDeviceId.isEmpty ? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() : currentDeviceId
                isAuthenticated = true
                setDeviceId(devId)
                deviceName = safeName
                ephemeralSessionToken = existingToken
                let client = ActiveRemoteClient(
                    id: connectionId,
                    deviceId: devId,
                    name: safeName,
                    ip: lastClientIP,
                    remembered: false,
                    connectedAt: Date()
                )
                onAuthenticate(client, nil)
                let reply = "{\"type\":\"auth_ok\",\"token\":\"\(existingToken)\",\"deviceName\":\"\(escapeJSON(safeName))\",\"remembered\":false}"
                sendWebSocketFrame(opcode: 0x1, payload: Data(reply.utf8))
                return
            }

            // Only count brute-force attempt if client actually supplied a pair secret or PIN
            if !pair.isEmpty || !pin.isEmpty {
                switch sharedState.verifyPairOrPIN(pair: pair, pin: pin, clientIP: lastClientIP) {
                case .success:
                    let newToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                    let devId = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
                    isAuthenticated = true
                    setDeviceId(devId)
                    deviceName = safeName
                    failedAuthCountOnSocket = 0
                    var newlyTrusted: TrustedRemoteDevice? = nil
                    if remember {
                        let dev = TrustedRemoteDevice(
                            id: devId,
                            name: safeName,
                            token: newToken,
                            platform: "Mobile Browser",
                            lastIP: lastClientIP,
                            createdAt: Date(),
                            lastSeenAt: Date()
                        )
                        sharedState.registerTrustedDeviceImmediate(dev)
                        newlyTrusted = dev
                    } else {
                        ephemeralSessionToken = newToken
                        sharedState.addSessionToken(newToken)
                    }
                    let client = ActiveRemoteClient(
                        id: connectionId,
                        deviceId: devId,
                        name: safeName,
                        ip: lastClientIP,
                        remembered: remember,
                        connectedAt: Date()
                    )
                    onAuthenticate(client, newlyTrusted)
                    let reply = "{\"type\":\"auth_ok\",\"token\":\"\(newToken)\",\"deviceName\":\"\(escapeJSON(safeName))\",\"remembered\":\(remember ? "true" : "false")}"
                    sendWebSocketFrame(opcode: 0x1, payload: Data(reply.utf8))
                    return

                case .lockedOut(let secs):
                    sendWebSocketFrame(opcode: 0x1, payload: Data("{\"type\":\"auth_required\",\"reason\":\"Nhập sai mã PIN quá nhiều lần. Vui lòng đợi \(secs) giây rồi thử lại.\"}".utf8))
                    finishSendAndClose()
                    return

                case .invalid:
                    failedAuthCountOnSocket += 1
                    sendWebSocketFrame(opcode: 0x1, payload: Data("{\"type\":\"auth_required\",\"reason\":\"Mã PIN hoặc mã QR không đúng. Vui lòng kiểm tra lại trên True Mac.\"}".utf8))
                    if failedAuthCountOnSocket >= 3 {
                        finishSendAndClose()
                    }
                    return
                }
            }

            sendWebSocketFrame(opcode: 0x1, payload: Data("{\"type\":\"auth_required\",\"reason\":\"Thiết bị chưa được ghi nhớ hoặc mã QR đã đổi. Nhập mã PIN trên True Mac hoặc quét QR lại.\"}".utf8))
            return
        }

        guard isAuthenticated else {
            sendWebSocketFrame(opcode: 0x1, payload: Data("{\"type\":\"auth_required\"}".utf8))
            return
        }

        switch type {
        case "move":
            let boost = sharedState.getSensitivityBoost()
            let dx = (obj["dx"] as? Double ?? 0) * boost
            let dy = (obj["dy"] as? Double ?? 0) * boost
            inputExecutor.moveMouse(dx: dx, dy: dy)

        case "click":
            let btn = obj["button"] as? String ?? "left"
            let action = obj["action"] as? String ?? "click"
            if btn == "left" {
                hasDragLock = (action == "down")
            }
            inputExecutor.mouseClick(button: btn, action: action)

        case "scroll":
            let dx = obj["dx"] as? Double ?? 0
            let dy = obj["dy"] as? Double ?? 0
            inputExecutor.scroll(dx: dx, dy: dy)

        case "text":
            let txt = obj["text"] as? String ?? ""
            inputExecutor.typeUnicodeText(txt)

        case "key":
            let key = obj["key"] as? String ?? ""
            let mods = obj["modifiers"] as? [String] ?? []
            inputExecutor.pressKey(key, modifiers: mods)

        case "media":
            let action = obj["action"] as? String ?? ""
            inputExecutor.pressMediaKey(action)

        case "rename":
            let nextName = (obj["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !nextName.isEmpty {
                deviceName = String(nextName.prefix(40))
                onRenameDevice(currentDeviceId, deviceName)
            }

        case "speedtest_report":
            let res = LANSpeedTestResult(
                deviceName: deviceName,
                pingAvgMs: obj["pingAvgMs"] as? Double ?? 0,
                jitterMs: obj["jitterMs"] as? Double ?? 0,
                downloadMbps: obj["downloadMbps"] as? Double ?? 0,
                uploadMbps: obj["uploadMbps"] as? Double ?? 0,
                measuredAt: Date()
            )
            onSpeedTestResult(res)

        default:
            break
        }
    }

    // MARK: - Helpers

    private func computeWebSocketAccept(key: String) -> String {
        let magic = key.trimmingCharacters(in: .whitespacesAndNewlines) + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
        return Data(digest).base64EncodedString()
    }

    private func sanitizeFilename(_ raw: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
        let cleaned = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "file-\(Int(Date().timeIntervalSince1970))" : cleaned
    }

    private func uniqueDestinationURL(folder: URL, name: String) -> URL {
        let fm = FileManager.default
        var candidate = folder.appendingPathComponent(name)
        if !fm.fileExists(atPath: candidate.path) { return candidate }
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        for idx in 1...999 {
            let nextName = ext.isEmpty ? "\(stem) (\(idx))" : "\(stem) (\(idx)).\(ext)"
            candidate = folder.appendingPathComponent(nextName)
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return folder.appendingPathComponent("\(UUID().uuidString.prefix(6))-\(name)")
    }

    private func escapeJSON(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}
