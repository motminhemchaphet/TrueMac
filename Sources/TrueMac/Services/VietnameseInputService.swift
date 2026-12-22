import Foundation
@preconcurrency import AppKit
@preconcurrency import ApplicationServices
import Carbon.HIToolbox

private let kTrueMacSyntheticEventTag: Int64 = 0x544D_564E // "TMVN"

enum BrowserInputContext: String, Sendable {
    case nonBrowser = "Atomic (Gốc)"
    case browserAddressBar = "Omnibox"
    case browserWebContent = "Web / Chat (Atomic)"
    case stepByStepApp = "Step-by-Step (Safari/Mail)"
    case terminalApp = "Terminal (CLI)"
    case spotlightApp = "Spotlight (AX)"
}

// MARK: - Dedicated Background-Thread Event Tap Core (OpenKey + PHTV Reference Architecture)

private struct InputRuntimeConfig: Sendable {
    var engineEnabled: Bool = true
    var vietnameseActive: Bool = true
    var autoEnglishForCurrentApp: Bool = false
    var autoEnglishBundleIDs: Set<String> = []
    var fixBrowserAutocomplete: Bool = true
    var sendStepByStep: Bool = false
    var toggleShortcut: InputToggleShortcut = .optionZ
    var activeFrontBundleID: String = ""
    var activeFrontPID: pid_t = 0
    var unicodeVirtualKey: CGKeyCode = 0
    var debugLog: Bool = false
}

// MARK: - Lightweight async diagnostic logger (~/Library/Logs/TrueMac/ime-debug.log)

final class IMEDebugLog: @unchecked Sendable {
    static let shared = IMEDebugLog()
    private let queue = DispatchQueue(label: "com.truemac.ime.log", qos: .utility)
    private var handle: FileHandle?
    let url: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/TrueMac/ime-debug.log")

    func log(_ line: String) {
        let t = String(format: "%.4f", ProcessInfo.processInfo.systemUptime)
        queue.async { [self] in
            if handle == nil {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: nil)
                }
                handle = try? FileHandle(forWritingTo: url)
                _ = try? handle?.seekToEnd()
            }
            if let data = "\(t) \(line)\n".data(using: .utf8) {
                try? handle?.write(contentsOf: data)
            }
        }
    }
}

private final class InputTapWorker: @unchecked Sendable {
    private let lock = NSLock()
    private var config = InputRuntimeConfig()
    private var engine = SimpleTelexEngine()

    private let syntheticEventSource: CGEventSource? = CGEventSource(stateID: .privateState)
    private var lastTargetPID: pid_t = 0
    private var pidBundleCache: [pid_t: String] = [:]
    /// Tracks physical keys currently held down during fast rollover typing (used to avoid virtualKey collision)
    private var pressedPhysicalKeys: Set<CGKeyCode> = []

    // Address-bar AX detection cache (500ms TTL, invalidated on focus/click/shortcut)
    private var cachedAddressBarResult: Bool = false
    private var cachedAddressBarTime: UInt64 = 0
    private var cachedAddressBarPID: pid_t = 0
    private var addressBarFreshFocusProbes: Int = 3

    fileprivate var eventTap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var runLoopSource: CFRunLoopSource?
    private var thread: Thread?
    private var isRunningFlag: Bool = false
    private var isStartingFlag: Bool = false

    var onToggleShortcutPressed: (@Sendable () -> Void)?
    var onDebugUpdate: (@Sendable (String, String, BrowserInputContext) -> Void)?
    var onTapStateChanged: (@Sendable (Bool, String) -> Void)?

    // MARK: - App Compatibility Profiles (Aligned with OpenKey & PHTV 2026)

    private static let browserBundleIDs: Set<String> = [
        "com.google.chrome",
        "com.google.chrome.canary",
        "com.google.chrome.beta",
        "com.google.chrome.dev",
        "org.chromium.chromium",
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "company.thebrowser.browser",
        "com.thebrowser.browser",
        "company.thebrowser.dia",
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.brave.browser.nightly",
        "com.microsoft.edgemac",
        "com.microsoft.edgemac.dev",
        "com.microsoft.edgemac.beta",
        "com.microsoft.edgemac.canary",
        "com.microsoft.edge",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "app.zen-browser.zen",
        "com.floorp.floorp",
        "net.waterfox.waterfox",
        "com.vivaldi.vivaldi",
        "com.operasoftware.opera",
        "com.operasoftware.operagx",
        "com.coccoc.coccoc",
        "com.coccoc.browser",
        "com.kagi.kagimacos",
        "com.duckduckgo.macos.browser",
        "ai.perplexity.comet",
        "com.openai.atlas",
        "net.imput.helium"
    ]

    private static let browserBundlePrefixes: [String] = [
        "com.google.chrome.app.",
        "com.brave.browser.app.",
        "com.microsoft.edgemac.app.",
        "com.apple.safari.webapp."
    ]

    private static let stepByStepBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.apple.mail",
        "com.alfredapp.alfred",
        "com.apple.loginwindow",
        "com.apple.securityagent"
    ]

    private static let terminalBundleIDs: Set<String> = [
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "com.mitchellh.ghostty",
        "io.alacritty",
        "net.kovidgoyal.kitty",
        "com.github.wez.wezterm",
        "org.tabby",
        "co.zeit.hyper",
        "com.termius-dmg.mac",
        "com.raphaelamorim.rio",
        "com.cmuxterm.app"
    ]

    private static let spotlightBundleIDs: Set<String> = [
        "com.apple.spotlight",
        "com.apple.systemuiserver",
        "com.raycast.macos"
    ]

    private static let niceSpaceBundleIDs: Set<String> = [
        "com.sublimetext.3",
        "com.sublimetext.2"
    ]

    private static let ansiLetterKeyMap: [Int: Character] = [
        kVK_ANSI_A: "a", kVK_ANSI_B: "b", kVK_ANSI_C: "c", kVK_ANSI_D: "d",
        kVK_ANSI_E: "e", kVK_ANSI_F: "f", kVK_ANSI_G: "g", kVK_ANSI_H: "h",
        kVK_ANSI_I: "i", kVK_ANSI_J: "j", kVK_ANSI_K: "k", kVK_ANSI_L: "l",
        kVK_ANSI_M: "m", kVK_ANSI_N: "n", kVK_ANSI_O: "o", kVK_ANSI_P: "p",
        kVK_ANSI_Q: "q", kVK_ANSI_R: "r", kVK_ANSI_S: "s", kVK_ANSI_T: "t",
        kVK_ANSI_U: "u", kVK_ANSI_V: "v", kVK_ANSI_W: "w", kVK_ANSI_X: "x",
        kVK_ANSI_Y: "y", kVK_ANSI_Z: "z"
    ]

    private static let reverseANSILetterKeyMap: [Character: CGKeyCode] = {
        var map: [Character: CGKeyCode] = [:]
        for (code, ch) in ansiLetterKeyMap {
            map[ch] = CGKeyCode(code)
            map[Character(ch.uppercased())] = CGKeyCode(code)
        }
        return map
    }()

    private static let machTimebaseInfo: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    private static func machElapsedMs(since start: UInt64, now: UInt64) -> UInt64 {
        guard now > start else { return 0 }
        let denom = max(UInt64(machTimebaseInfo.denom), 1)
        let nanos = (now - start) * UInt64(machTimebaseInfo.numer) / denom
        return nanos / 1_000_000
    }

    private static func isBrowserBundle(_ normalizedID: String) -> Bool {
        if browserBundleIDs.contains(normalizedID) { return true }
        return browserBundlePrefixes.contains { normalizedID.hasPrefix($0) }
    }

    private static func isStepByStepBundle(_ normalizedID: String) -> Bool {
        if stepByStepBundleIDs.contains(normalizedID) { return true }
        return normalizedID.hasPrefix("com.apple.safari.webapp.")
    }

    private static func isSpotlightBundle(_ normalizedID: String) -> Bool {
        if spotlightBundleIDs.contains(normalizedID) { return true }
        return normalizedID.hasPrefix("com.raycast.")
    }

    // MARK: - Config & Lifecycle

    func updateConfig(_ newConfig: InputRuntimeConfig, resetBuffer: Bool = false) {
        lock.lock()
        let appChanged = (config.activeFrontPID != newConfig.activeFrontPID ||
                          config.activeFrontBundleID != newConfig.activeFrontBundleID)
        config = newConfig
        if newConfig.activeFrontPID > 0 && !newConfig.activeFrontBundleID.isEmpty {
            pidBundleCache[newConfig.activeFrontPID] = newConfig.activeFrontBundleID
            if pidBundleCache.count > 64 {
                pidBundleCache.removeAll(keepingCapacity: true)
                pidBundleCache[newConfig.activeFrontPID] = newConfig.activeFrontBundleID
            }
        }
        if resetBuffer || appChanged {
            engine.reset()
        }
        if appChanged {
            cachedAddressBarTime = 0
            cachedAddressBarResult = false
            cachedAddressBarPID = 0
            addressBarFreshFocusProbes = 3
            pressedPhysicalKeys.removeAll(keepingCapacity: true)
        }
        lock.unlock()
    }

    func resetBuffer(markContextDirty: Bool = false) {
        lock.lock()
        engine.reset()
        if markContextDirty {
            cachedAddressBarTime = 0
            addressBarFreshFocusProbes = 3
        }
        lock.unlock()
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isRunningFlag
    }

    func ensureTapEnabled() {
        lock.lock()
        let tap = eventTap
        lock.unlock()
        if let tap = tap, !CGEvent.tapIsEnabled(tap: tap) {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    func start() {
        lock.lock()
        if isRunningFlag || isStartingFlag {
            let alreadyRunning = isRunningFlag
            lock.unlock()
            if alreadyRunning {
                ensureTapEnabled()
            }
            return
        }
        isStartingFlag = true
        lock.unlock()

        let workerThread = Thread { [weak self] in
            self?.runTapLoop()
        }
        workerThread.name = "com.truemac.ime.eventtap"
        workerThread.qualityOfService = .userInteractive
        lock.lock()
        self.thread = workerThread
        lock.unlock()
        workerThread.start()
    }

    func stop() {
        lock.lock()
        let tap = eventTap
        let rl = runLoop
        let src = runLoopSource
        eventTap = nil
        runLoopSource = nil
        runLoop = nil
        isRunningFlag = false
        isStartingFlag = false
        engine.reset()
        lock.unlock()

        if let tap = tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let rl = rl, let src = src {
            CFRunLoopRemoveSource(rl, src, .commonModes)
            CFRunLoopStop(rl)
        }
        onTapStateChanged?(false, "")
    }

    private func runTapLoop() {
        // Keyboard-only CGEventTap (exact PHTV pattern):
        // Keeps the privileged event tap lightweight and immune to Secure Input / mouse stalls.
        // Mouse clicks are tracked separately via NSEvent global & local monitors.
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: inputTapWorkerCallback,
            userInfo: selfPtr
        ) else {
            lock.lock()
            isRunningFlag = false
            isStartingFlag = false
            lock.unlock()
            onTapStateChanged?(false, "macOS chưa cho phép tạo CGEventTap (hãy bật True Mac trong Accessibility rồi Khởi động lại App)")
            return
        }

        let rl = CFRunLoopGetCurrent()
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(rl, src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        lock.lock()
        self.eventTap = tap
        self.runLoop = rl
        self.runLoopSource = src
        self.isRunningFlag = true
        self.isStartingFlag = false
        lock.unlock()

        onTapStateChanged?(true, "")
        CFRunLoopRun()

        CGEvent.tapEnable(tap: tap, enable: false)
        lock.lock()
        isRunningFlag = false
        lock.unlock()
    }

    // MARK: - Event Callback (OpenKey + PHTV Pattern: NEVER suppress keyUp!)

    fileprivate func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = eventTap
            lock.unlock()
            if let tap = tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }

        // Ignore our own synthetic events immediately
        if event.getIntegerValueField(.eventSourceUserData) == kTrueMacSyntheticEventTag {
            return false
        }

        lock.lock()
        let cfg = config
        if type == .keyDown {
            let downKC = CGKeyCode(clamping: event.getIntegerValueField(.keyboardEventKeycode))
            pressedPhysicalKeys.insert(downKC)
        } else if type == .keyUp {
            let upKC = CGKeyCode(clamping: event.getIntegerValueField(.keyboardEventKeycode))
            pressedPhysicalKeys.remove(upKC)
        }
        lock.unlock()

        if cfg.debugLog && (type == .keyDown || type == .keyUp) {
            let kc = event.getIntegerValueField(.keyboardEventKeycode)
            let rep = event.getIntegerValueField(.keyboardEventAutorepeat)
            let pid = event.getIntegerValueField(.eventTargetUnixProcessID)
            IMEDebugLog.shared.log("PHYS \(type == .keyDown ? "DOWN" : "UP  ") kc=\(kc) rep=\(rep) flags=0x\(String(event.flags.rawValue, radix: 16)) pid=\(pid)")
        }

        // CRITICAL (OpenKey & PHTV): NEVER suppress physical keyUp or flagsChanged!
        // Suppressing physical keyUp breaks rollover key tracking in Chrome/Electron/VS Code.
        guard type == .keyDown else {
            return false
        }

        guard cfg.engineEnabled else { return false }

        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags
        let isAutoRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let keyboardType = event.getIntegerValueField(.keyboardEventKeyboardType)

        let hasCmd = flags.contains(.maskCommand)
        let hasCtrl = flags.contains(.maskControl)
        let hasOpt = flags.contains(.maskAlternate)

        // 1. Global VI <-> EN shortcut
        switch cfg.toggleShortcut {
        case .optionZ:
            if hasOpt && !hasCmd && !hasCtrl && keyCode == kVK_ANSI_Z && !isAutoRepeat {
                resetBuffer()
                onToggleShortcutPressed?()
                return true
            }
        case .ctrlSpace:
            if hasCtrl && !hasCmd && !hasOpt && keyCode == kVK_Space && !isAutoRepeat {
                resetBuffer()
                onToggleShortcutPressed?()
                return true
            }
        case .none:
            break
        }

        // Any Cmd/Ctrl/Opt shortcut (e.g. Cmd+L Omnibox, Cmd+K Messenger, Cmd+Space Spotlight) resets buffer & AX cache
        if hasCmd || hasCtrl || hasOpt {
            resetBuffer(markContextDirty: true)
            return false
        }

        // Resolve real-time target PID & bundle ID directly from the CGEvent (catches Spotlight/overlays instantly!)
        let eventTargetPID = pid_t(event.getIntegerValueField(.eventTargetUnixProcessID))
        let effectivePID = eventTargetPID > 0 ? eventTargetPID : cfg.activeFrontPID
        let effectiveBundleID = resolveBundleID(forPID: effectivePID, fallback: cfg.activeFrontBundleID)
        let normalizedBundleID = effectiveBundleID.lowercased()

        // If target process changed since last keystroke, reset word buffer & address-bar cache cleanly
        lock.lock()
        if effectivePID > 0 && effectivePID != lastTargetPID {
            lastTargetPID = effectivePID
            engine.reset()
            cachedAddressBarTime = 0
            addressBarFreshFocusProbes = 3
        }
        lock.unlock()

        // Check English mode (manual or per-app Auto-English)
        let isAutoEnglish = cfg.autoEnglishForCurrentApp || cfg.autoEnglishBundleIDs.contains(normalizedBundleID)
        guard cfg.vietnameseActive && !isAutoEnglish else {
            resetBuffer()
            return false
        }

        // Backspace -> pop last char from buffer
        if keyCode == kVK_Delete {
            lock.lock()
            engine.handleBackspace()
            let buf = engine.currentWord
            lock.unlock()
            onDebugUpdate?("⌫", buf, classifyBaseContext(normalizedBundleID: normalizedBundleID, cfg: cfg))
            return false
        }

        // Word-breaking & navigation keys
        if keyCode == kVK_Space || keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter ||
           keyCode == kVK_Tab || keyCode == kVK_Escape || keyCode == kVK_ForwardDelete ||
           keyCode == kVK_LeftArrow || keyCode == kVK_RightArrow ||
           keyCode == kVK_UpArrow || keyCode == kVK_DownArrow ||
           keyCode == kVK_Home || keyCode == kVK_End ||
           keyCode == kVK_PageUp || keyCode == kVK_PageDown {
            let focusMayChange = (keyCode == kVK_Tab || keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter || keyCode == kVK_Escape)
            resetBuffer(markContextDirty: focusMayChange)
            return false
        }

        // Auto-repeating held key -> pass through untouched
        if isAutoRepeat {
            resetBuffer()
            return false
        }

        guard let ch = extractASCIILetter(from: event, keyCode: keyCode, flags: flags) else {
            resetBuffer()
            return false
        }

        lock.lock()
        let result = engine.processKey(ch)
        let currentBuf = engine.currentWord
        lock.unlock()

        if !result.consumed {
            onDebugUpdate?("\(ch) → giữ nguyên", currentBuf, classifyBaseContext(normalizedBundleID: normalizedBundleID, cfg: cfg))
            return false
        }

        // Determine exact injection strategy for the active target app
        let context = resolveInjectionContext(
            normalizedBundleID: normalizedBundleID,
            pid: effectivePID,
            backspaces: result.backspaceCount,
            cfg: cfg
        )

        let dbg = "\(ch) → \(result.backspaceCount)⌫ + \"\(result.replacement)\""
        onDebugUpdate?(dbg, currentBuf, context)
        if cfg.debugLog {
            IMEDebugLog.shared.log("INJ  key=\(ch) bs=\(result.backspaceCount) text=\"\(result.replacement)\" buf=\"\(currentBuf)\" ctx=\(context) app=\(normalizedBundleID) vk=\(cfg.unicodeVirtualKey)")
        }

        injectReplacement(
            backspaces: result.backspaceCount,
            text: result.replacement,
            proxy: proxy,
            keyboardType: keyboardType,
            context: context,
            normalizedBundleID: normalizedBundleID,
            cfg: cfg
        )
        return true
    }

    // MARK: - Target App & Address-Bar Detection (Fast 50ms AX Timeout + 500ms Cache)

    private func resolveBundleID(forPID pid: pid_t, fallback: String) -> String {
        guard pid > 0 else { return fallback }
        lock.lock()
        if let cached = pidBundleCache[pid] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        if let app = NSRunningApplication(processIdentifier: pid),
           let bid = app.bundleIdentifier, !bid.isEmpty {
            lock.lock()
            if pidBundleCache.count > 64 {
                pidBundleCache.removeAll(keepingCapacity: true)
            }
            pidBundleCache[pid] = bid
            lock.unlock()
            return bid
        }
        return fallback
    }

    private func classifyBaseContext(normalizedBundleID: String, cfg: InputRuntimeConfig) -> BrowserInputContext {
        if Self.isSpotlightBundle(normalizedBundleID) { return .spotlightApp }
        if Self.terminalBundleIDs.contains(normalizedBundleID) { return .terminalApp }
        if cfg.sendStepByStep || Self.isStepByStepBundle(normalizedBundleID) { return .stepByStepApp }
        if Self.isBrowserBundle(normalizedBundleID) { return .browserWebContent }
        return .nonBrowser
    }

    private func resolveInjectionContext(
        normalizedBundleID: String,
        pid: pid_t,
        backspaces: Int,
        cfg: InputRuntimeConfig
    ) -> BrowserInputContext {
        if Self.isSpotlightBundle(normalizedBundleID) {
            return .spotlightApp
        }
        if Self.terminalBundleIDs.contains(normalizedBundleID) {
            return .terminalApp
        }
        if Self.isBrowserBundle(normalizedBundleID) {
            if cfg.fixBrowserAutocomplete && backspaces > 0 && isBrowserAddressBarFocused(pid: pid, normalizedBundleID: normalizedBundleID) {
                return .browserAddressBar
            }
            if cfg.sendStepByStep || Self.isStepByStepBundle(normalizedBundleID) {
                return .stepByStepApp
            }
            return .browserWebContent
        }
        if cfg.sendStepByStep || Self.isStepByStepBundle(normalizedBundleID) {
            return .stepByStepApp
        }
        return .nonBrowser
    }

    private func isBrowserAddressBarFocused(pid: pid_t, normalizedBundleID: String) -> Bool {
        guard pid > 0 else { return false }
        let now = mach_absolute_time()

        lock.lock()
        let cachedTime = cachedAddressBarTime
        let cachedPID = cachedAddressBarPID
        let cachedResult = cachedAddressBarResult
        lock.unlock()

        if cachedTime > 0 && cachedPID == pid && Self.machElapsedMs(since: cachedTime, now: now) < 500 {
            return cachedResult
        }

        let isFreshFocus = (cachedTime == 0)
        let detected = Self.inspectBrowserAddressBarViaAX(
            pid: pid,
            normalizedBundleID: normalizedBundleID,
            freshFocus: isFreshFocus
        )

        lock.lock()
        if isFreshFocus && !detected && addressBarFreshFocusProbes > 0 {
            // Right after a focus change (e.g. clicking Chrome Omnibox or Cmd+L), the browser may still
            // report the previous AX element for a brief moment. Don't lock a negative result into the
            // 500ms cache yet so the next keystroke ("dd" -> "đ") catches the real Omnibox!
            addressBarFreshFocusProbes -= 1
            lock.unlock()
            return false
        }
        cachedAddressBarResult = detected
        cachedAddressBarPID = pid
        cachedAddressBarTime = now
        lock.unlock()

        return detected
    }

    private static func queryFocusedAXElement(pid: pid_t, timeout: Float) -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, timeout)
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
           let focusedObj = focusedRef {
            if timeout != 0.05 {
                AXUIElementSetMessagingTimeout(systemWide, 0.05)
            }
            return (focusedObj as! AXUIElement)
        }
        if timeout != 0.05 {
            AXUIElementSetMessagingTimeout(systemWide, 0.05)
        }

        // Fallback to direct application query if system-wide focus didn't return an element
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, timeout)
        var appFocusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedUIElementAttribute as CFString, &appFocusedRef) == .success,
           let appFocusedObj = appFocusedRef {
            return (appFocusedObj as! AXUIElement)
        }
        return nil
    }

    /// Distinguishes native browser Address Bar / Omnibox from web page DOM editors (Facebook Chat, Lexical, Gmail, Docs).
    /// Follows PHTV's proven detection strategy:
    /// 1. Uses `AXUIElementCreateSystemWide()` (handles Chrome multi-process helpers cleanly) with 50ms budget + 250ms retry on fresh focus.
    /// 2. Checks positive Address Bar keywords FIRST (so Chrome/Dia/Arc Views omniboxes work even if role is `AXTextArea`).
    /// 3. Checks `AXDOMClassList` / `AXDOMIdentifier` and walks up 16 parents for `AXWebArea` so web content NEVER gets `U+202F`.
    private static func inspectBrowserAddressBarViaAX(pid: pid_t, normalizedBundleID: String, freshFocus: Bool) -> Bool {
        guard let el = queryFocusedAXElement(pid: pid, timeout: 0.05)
                ?? (freshFocus ? queryFocusedAXElement(pid: pid, timeout: 0.25) : nil) else {
            return false
        }

        AXUIElementSetMessagingTimeout(el, 0.05)

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef)
        let role = (roleRef as? String) ?? ""

        // Strategy 1: Positive keyword match on title / description / roleDescription / AXIdentifier FIRST
        // (Handles Chrome English "Address and search bar", Vietnamese "Thanh địa chỉ", Safari "Smart Search", etc.)
        var keywords = ["address", "omnibox", "location", "url", "địa chỉ"]
        if normalizedBundleID.hasPrefix("com.apple.safari") {
            keywords.append("smart search")
        }
        for attr in [kAXTitleAttribute, kAXDescriptionAttribute, kAXRoleDescriptionAttribute, "AXIdentifier"] {
            var valRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr as CFString, &valRef) == .success,
               let str = (valRef as? String)?.lowercased(),
               keywords.contains(where: { str.contains($0) }) {
                return true
            }
        }

        // Strategy 2: Negative identification — webpage DOM elements (Facebook Lexical, Gmail, Docs, web <input>)
        if role == "AXWebArea" {
            return false
        }

        var domRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, "AXDOMClassList" as CFString, &domRef) == .success, domRef != nil {
            return false
        }
        var domIDRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, "AXDOMIdentifier" as CFString, &domIDRef) == .success,
           let domID = domIDRef as? String, !domID.isEmpty {
            return false
        }

        // Walk up max 16 levels looking for AXWebArea (stopping at AXToolbar / AXWindow)
        var current = el
        for _ in 0..<16 {
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parentObj = parentRef else { break }
            let parent = parentObj as! AXUIElement
            var pRoleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(parent, kAXRoleAttribute as CFString, &pRoleRef)
            let pRole = (pRoleRef as? String) ?? ""
            if pRole == "AXWebArea" {
                return false
            }
            if pRole == "AXToolbar" || pRole == "AXWindow" {
                break
            }
            current = parent
        }

        // Native browser text field outside any AXWebArea -> Address Bar / Omnibox!
        return (role == "AXTextField" || role == "AXComboBox" || role == "AXSearchField" || role == "AXTextArea")
    }

    private func extractASCIILetter(from event: CGEvent, keyCode: Int, flags: CGEventFlags) -> Character? {
        let isShift = flags.contains(.maskShift)
        let isCaps = flags.contains(.maskAlphaShift)
        let isUpper = (isShift != isCaps)

        if let lower = Self.ansiLetterKeyMap[keyCode] {
            return isUpper ? Character(lower.uppercased()) : lower
        }

        var length: Int = 0
        var chars = [UniChar](repeating: 0, count: 4)
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
        if length == 1, let scalar = UnicodeScalar(chars[0]) {
            let c = Character(scalar)
            if c.isASCII && c.isLetter {
                return c
            }
        }
        return nil
    }

    // MARK: - OpenKey + PHTV Proven Event Injection Engine

    private func configureSyntheticPair(
        down: CGEvent,
        up: CGEvent,
        keyboardType: Int64,
        flags: CGEventFlags
    ) {
        if keyboardType != 0 {
            down.setIntegerValueField(.keyboardEventKeyboardType, value: keyboardType)
            up.setIntegerValueField(.keyboardEventKeyboardType, value: keyboardType)
        }
        var cleanFlags = flags
        cleanFlags.insert(.maskNonCoalesced)
        cleanFlags.remove(.maskSecondaryFn)
        down.flags = cleanFlags
        up.flags = cleanFlags
        down.setIntegerValueField(.eventSourceUserData, value: kTrueMacSyntheticEventTag)
        up.setIntegerValueField(.eventSourceUserData, value: kTrueMacSyntheticEventTag)
    }

    private func postPair(down: CGEvent, up: CGEvent, proxy: CGEventTapProxy, toHID: Bool = false) {
        if toHID {
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        } else {
            down.tapPostEvent(proxy)
            up.tapPostEvent(proxy)
        }
    }

    private func sendBackspace(
        source: CGEventSource?,
        proxy: CGEventTapProxy,
        keyboardType: Int64,
        toHID: Bool = false
    ) {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Delete), keyDown: false) else {
            return
        }
        configureSyntheticPair(down: down, up: up, keyboardType: keyboardType, flags: .maskNonCoalesced)
        postPair(down: down, up: up, proxy: proxy, toHID: toHID)
    }

    private func sendEmptyPlaceholder(
        source: CGEventSource?,
        proxy: CGEventTapProxy,
        keyboardType: Int64,
        normalizedBundleID: String,
        vk: CGKeyCode
    ) {
        var placeholder: UniChar = Self.niceSpaceBundleIDs.contains(normalizedBundleID) ? 0x200C : 0x202F
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: false) else {
            return
        }
        configureSyntheticPair(down: down, up: up, keyboardType: keyboardType, flags: .maskNonCoalesced)
        down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &placeholder)
        up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &placeholder)
        postPair(down: down, up: up, proxy: proxy)
    }

    /// OpenKey & PHTV DEFAULT: Packs the entire replacement UTF-16 string (up to 16 code units per event)
    /// into ONE atomic `CGEvent` (`virtualKey = 0`) with ZERO `usleep`.
    /// Because `"ủa"`, `"ếng"`, `"ỗi"`, `"ược"` arrive in a single atomic event, trailing letters can NEVER drop!
    private func sendAtomicUnicodeString(
        _ text: String,
        source: CGEventSource?,
        proxy: CGEventTapProxy,
        keyboardType: Int64,
        vk: CGKeyCode,
        toHID: Bool = false
    ) {
        let units = Array(text.precomposedStringWithCanonicalMapping.utf16)
        guard !units.isEmpty else { return }

        let maxChunk = 16
        var offset = 0
        while offset < units.count {
            let end = min(offset + maxChunk, units.count)
            var chunk = Array(units[offset..<end])
            if let down = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true),
               let up = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: false) {
                configureSyntheticPair(down: down, up: up, keyboardType: keyboardType, flags: .maskNonCoalesced)
                down.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                up.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                postPair(down: down, up: up, proxy: proxy, toHID: toHID)
            }
            offset = end
        }
    }

    /// OpenKey & PHTV STEP-BY-STEP (`SendKeyCode`) for Safari / Mail / Alfred or manual compatibility mode:
    /// - Pure ASCII letters use hardware `CGKeyCode` + Shift WITHOUT `keyboardSetUnicodeString`!
    /// - Non-ASCII Vietnamese letters use `virtualKey = 0` + `keyboardSetUnicodeString`!
    /// NEVER mixes non-zero `virtualKey` with `keyboardSetUnicodeString`. ZERO `usleep`.
    private func sendStepByStep(
        _ text: String,
        source: CGEventSource?,
        proxy: CGEventTapProxy,
        keyboardType: Int64,
        vk unicodeVK: CGKeyCode
    ) {
        // For step-by-step mode, never reuse an ANSI virtualKey that is STILL physically held down
        // during fast rollover typing (macOS / Chromium drops duplicate keyDown for held keys!).
        lock.lock()
        let heldKeys = pressedPhysicalKeys
        lock.unlock()

        let precomposed = text.precomposedStringWithCanonicalMapping
        for char in precomposed {
            if char.isASCII, let vk = Self.reverseANSILetterKeyMap[char], !heldKeys.contains(vk) {
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: false) else { continue }
                let flags: CGEventFlags = char.isUppercase ? [.maskShift, .maskNonCoalesced] : .maskNonCoalesced
                configureSyntheticPair(down: down, up: up, keyboardType: keyboardType, flags: flags)
                postPair(down: down, up: up, proxy: proxy)
            } else {
                var utf16 = Array(String(char).utf16)
                guard let down = CGEvent(keyboardEventSource: source, virtualKey: unicodeVK, keyDown: true),
                      let up = CGEvent(keyboardEventSource: source, virtualKey: unicodeVK, keyDown: false) else { continue }
                configureSyntheticPair(down: down, up: up, keyboardType: keyboardType, flags: .maskNonCoalesced)
                down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
                up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: &utf16)
                postPair(down: down, up: up, proxy: proxy)
            }
        }
    }

    /// Direct Accessibility replacement for Spotlight / Raycast (exact PHTV pattern).
    private static func replaceFocusedTextViaAX(backspaceCount: Int, insertText: String) -> Bool {
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.05)

        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focusedObj = focusedRef else {
            return false
        }
        let focused = focusedObj as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, 0.05)

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXValueAttribute as CFString, &valueRef) == .success,
              let currentValue = valueRef as? String else {
            return false
        }

        var rangeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeObj = rangeRef,
              CFGetTypeID(rangeObj) == AXValueGetTypeID() else {
            return false
        }
        var selection = CFRange()
        guard AXValueGetValue(unsafeDowncast(rangeObj, to: AXValue.self), .cfRange, &selection),
              selection.location >= backspaceCount else {
            return false
        }

        let nsValue = currentValue as NSString
        let replaceStart = selection.location - backspaceCount
        let replaceLen = backspaceCount + max(0, selection.length)
        guard replaceStart >= 0, replaceStart + replaceLen <= nsValue.length else {
            return false
        }

        let precomposedInsert = insertText.precomposedStringWithCanonicalMapping
        let newValue = nsValue.replacingCharacters(in: NSRange(location: replaceStart, length: replaceLen), with: precomposedInsert)
        guard AXUIElementSetAttributeValue(focused, kAXValueAttribute as CFString, newValue as CFTypeRef) == .success else {
            return false
        }

        var newCaret = CFRange(location: replaceStart + (precomposedInsert as NSString).length, length: 0)
        if let newRange = AXValueCreate(.cfRange, &newCaret) {
            _ = AXUIElementSetAttributeValue(focused, kAXSelectedTextRangeAttribute as CFString, newRange)
        }
        return true
    }

    private func injectReplacement(
        backspaces: Int,
        text: String,
        proxy: CGEventTapProxy,
        keyboardType: Int64,
        context: BrowserInputContext,
        normalizedBundleID: String,
        cfg: InputRuntimeConfig
    ) {
        let source = syntheticEventSource ?? CGEventSource(stateID: .privateState)
        let vk = cfg.unicodeVirtualKey

        switch context {
        case .spotlightApp:
            if Self.replaceFocusedTextViaAX(backspaceCount: backspaces, insertText: text) {
                return
            }
            // Fallback to HID tap with brief settle for Spotlight if AX write failed
            for _ in 0..<backspaces {
                sendBackspace(source: source, proxy: proxy, keyboardType: keyboardType, toHID: true)
                usleep(1000)
            }
            sendAtomicUnicodeString(text, source: source, proxy: proxy, keyboardType: keyboardType, vk: vk, toHID: true)

        case .terminalApp:
            // CLI terminals process PTY bytes asynchronously -> small paced delays only for terminals
            for _ in 0..<backspaces {
                sendBackspace(source: source, proxy: proxy, keyboardType: keyboardType)
                usleep(1500)
            }
            if backspaces > 0 {
                usleep(2000)
            }
            let units = Array(text.precomposedStringWithCanonicalMapping.utf16)
            for idx in 0..<units.count {
                var u = units[idx]
                if let down = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: true),
                   let up = CGEvent(keyboardEventSource: source, virtualKey: vk, keyDown: false) {
                    configureSyntheticPair(down: down, up: up, keyboardType: keyboardType, flags: .maskNonCoalesced)
                    down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &u)
                    up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &u)
                    postPair(down: down, up: up, proxy: proxy)
                }
                if idx + 1 < units.count {
                    usleep(1000)
                }
            }

        case .browserAddressBar:
            // OpenKey + PHTV Omnibox fix: 1 placeholder (U+202F) dismisses inline URL autocomplete,
            // then (backspaces + 1) deletes placeholder + old chars, then atomic/step-by-step text! ZERO usleep.
            var totalBS = backspaces
            if cfg.fixBrowserAutocomplete && backspaces > 0 {
                sendEmptyPlaceholder(source: source, proxy: proxy, keyboardType: keyboardType, normalizedBundleID: normalizedBundleID, vk: vk)
                totalBS += 1
            }
            for _ in 0..<totalBS {
                sendBackspace(source: source, proxy: proxy, keyboardType: keyboardType)
            }
            if cfg.sendStepByStep || Self.isStepByStepBundle(normalizedBundleID) {
                sendStepByStep(text, source: source, proxy: proxy, keyboardType: keyboardType, vk: vk)
            } else {
                sendAtomicUnicodeString(text, source: source, proxy: proxy, keyboardType: keyboardType, vk: vk)
            }

        case .stepByStepApp:
            for _ in 0..<backspaces {
                sendBackspace(source: source, proxy: proxy, keyboardType: keyboardType)
            }
            sendStepByStep(text, source: source, proxy: proxy, keyboardType: keyboardType, vk: vk)

        case .browserWebContent, .nonBrowser:
            // Primary zero-latency OpenKey + PHTV path (Chrome web pages, Facebook Chat, VS Code, Antigravity, Slack, Notes...):
            // N backspaces + 1 atomic Unicode string event, ZERO usleep!
            for _ in 0..<backspaces {
                sendBackspace(source: source, proxy: proxy, keyboardType: keyboardType)
            }
            sendAtomicUnicodeString(text, source: source, proxy: proxy, keyboardType: keyboardType, vk: vk)
        }
    }
}

private func inputTapWorkerCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo = userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let worker = Unmanaged<InputTapWorker>.fromOpaque(userInfo).takeUnretainedValue()
    let suppress = worker.handleEvent(proxy: proxy, type: type, event: event)
    return suppress ? nil : Unmanaged.passUnretained(event)
}

// MARK: - MainActor Observable Service Wrapper

@MainActor
final class VietnameseInputService: ObservableObject {
    @Published private(set) var isAccessibilityGranted: Bool = AXIsProcessTrusted()
    @Published private(set) var isTapRunning: Bool = false
    @Published private(set) var isAutoEnglishForCurrentApp: Bool = false
    @Published private(set) var activeFrontAppName: String = ""
    @Published private(set) var activeFrontBundleID: String = ""
    @Published private(set) var activeFrontPID: pid_t = 0
    @Published private(set) var lastTapError: String = ""
    @Published private(set) var lastKeyDebug: String = "Chưa nhận phím"
    @Published private(set) var currentBufferDebug: String = ""
    @Published private(set) var detectedContext: BrowserInputContext = .nonBrowser

    var isEffectivelyVietnamese: Bool {
        let s = AppSettings.shared
        return s.imeEngineEnabled && s.imeVietnameseActive && !isAutoEnglishForCurrentApp && isTapRunning
    }

    var badgeText: String {
        let s = AppSettings.shared
        if !s.imeEngineEnabled { return "OFF" }
        if isAutoEnglishForCurrentApp { return "EN" }
        return s.imeVietnameseActive ? "VI" : "EN"
    }

    private let worker = InputTapWorker()

    /// Self-test / diagnostic overrides
    var debugOverrideUnicodeVK: Int? = nil { didSet { syncConfigToWorker() } }
    var debugOverrideStepByStep: Bool? = nil { didSet { syncConfigToWorker() } }
    var debugOverrideLog: Bool? = nil { didSet { syncConfigToWorker() } }

    /// Default virtual keycode attached to synthetic Unicode events.
    /// CRITICAL: Must NOT be `0` (`kVK_ANSI_A`)! When typing fast with key rollover on words containing `'a'`
    /// (e.g. "của" = `c u a→r`), physical `'a'` (`kc=0`) is still held down; macOS/Chromium drops synthetic
    /// `keyDown(vk=0)` while `kc=0` is pressed (leaving only `"c"`). Keycode `66` (`0x42`) is an unassigned,
    /// valid macOS keycode (< 128, Chromium `VKEY_UNKNOWN`) that NEVER collides with any physical key or PressAndHold.
    static let defaultUnicodeVirtualKey: Int = 66

    nonisolated(unsafe) private var workspaceObserver: NSObjectProtocol?
    nonisolated(unsafe) private var globalMouseMonitor: Any?
    nonisolated(unsafe) private var localMouseMonitor: Any?
    nonisolated(unsafe) private var permissionTimer: Timer?

    init() {
        worker.onToggleShortcutPressed = { [weak self] in
            Task { @MainActor [weak self] in
                self?.toggleVietnameseMode()
            }
        }
        worker.onDebugUpdate = { [weak self] dbg, buf, ctx in
            Task { @MainActor [weak self] in
                self?.lastKeyDebug = dbg
                self?.currentBufferDebug = buf
                self?.detectedContext = ctx
            }
        }
        worker.onTapStateChanged = { [weak self] running, err in
            Task { @MainActor [weak self] in
                self?.isTapRunning = running
                self?.lastTapError = err
            }
        }

        // Observe mouse clicks outside the privileged CGEventTap (exact PHTV pattern)
        let workerRef = worker
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            workerRef.resetBuffer(markContextDirty: true)
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { ev in
            workerRef.resetBuffer(markContextDirty: true)
            return ev
        }

        updateFrontmostAppState(NSWorkspace.shared.frontmostApplication)
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                self?.updateFrontmostAppState(app)
            }
        }

        refreshPermissionAndState()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissionAndState()
            }
        }
    }

    deinit {
        permissionTimer?.invalidate()
        if let obs = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let gm = globalMouseMonitor {
            NSEvent.removeMonitor(gm)
        }
        if let lm = localMouseMonitor {
            NSEvent.removeMonitor(lm)
        }
        worker.stop()
    }

    func syncConfigToWorker(resetBuffer: Bool = false) {
        let s = AppSettings.shared
        let excludedSet = Set(s.autoEnglishApps.map { $0.bundleID.lowercased() })
        let cfg = InputRuntimeConfig(
            engineEnabled: s.imeEngineEnabled,
            vietnameseActive: s.imeVietnameseActive,
            autoEnglishForCurrentApp: isAutoEnglishForCurrentApp,
            autoEnglishBundleIDs: excludedSet,
            fixBrowserAutocomplete: s.imeFixBrowserAutocomplete,
            sendStepByStep: debugOverrideStepByStep ?? s.imeSendStepByStep,
            toggleShortcut: s.imeToggleShortcut,
            activeFrontBundleID: activeFrontBundleID,
            activeFrontPID: activeFrontPID,
            unicodeVirtualKey: CGKeyCode(clamping: debugOverrideUnicodeVK
                ?? (UserDefaults.standard.object(forKey: "ime_unicodeVK") as? Int)
                ?? Self.defaultUnicodeVirtualKey),
            debugLog: debugOverrideLog ?? UserDefaults.standard.bool(forKey: "ime_debugLog")
        )
        worker.updateConfig(cfg, resetBuffer: resetBuffer)
    }

    func toggleVietnameseMode() {
        let s = AppSettings.shared
        if !s.imeEngineEnabled {
            s.imeEngineEnabled = true
            s.imeVietnameseActive = true
        } else if isAutoEnglishForCurrentApp {
            isAutoEnglishForCurrentApp = false
            s.imeVietnameseActive = true
        } else {
            s.imeVietnameseActive.toggle()
        }
        currentBufferDebug = ""
        syncConfigToWorker(resetBuffer: true)
        refreshPermissionAndState()
        objectWillChange.send()
    }

    func refreshAutoEnglishForCurrentApp() {
        updateFrontmostAppState(NSWorkspace.shared.frontmostApplication)
    }

    private func updateFrontmostAppState(_ app: NSRunningApplication?) {
        currentBufferDebug = ""
        if let app = app {
            let bid = app.bundleIdentifier ?? ""
            let name = app.localizedName ?? bid
            activeFrontBundleID = bid
            activeFrontAppName = name
            activeFrontPID = app.processIdentifier

            let excluded = AppSettings.shared.autoEnglishApps
            let shouldForceEnglish = excluded.contains {
                $0.bundleID.caseInsensitiveCompare(bid) == .orderedSame
            }
            isAutoEnglishForCurrentApp = shouldForceEnglish
        }
        syncConfigToWorker(resetBuffer: true)
        objectWillChange.send()
    }

    func refreshPermissionAndState() {
        isAccessibilityGranted = AXIsProcessTrusted()
        syncConfigToWorker(resetBuffer: false)

        if AppSettings.shared.imeEngineEnabled {
            if !worker.isRunning {
                worker.start()
            } else {
                worker.ensureTapEnabled()
                if !isTapRunning { isTapRunning = true }
            }
        } else {
            if worker.isRunning {
                worker.stop()
            }
        }
    }

    func requestAccessibilityPermission() {
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let opts = [promptKey: kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    func resetStalePermissionsAndPrompt() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.truemac.app"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        proc.arguments = ["reset", "Accessibility", bundleID]
        try? proc.run()
        proc.waitUntilExit()
        requestAccessibilityPermission()
    }

    func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    func runningRegularApps() -> [AutoEnglishApp] {
        let selfID = Bundle.main.bundleIdentifier ?? ""
        var seen = Set<String>()
        var result: [AutoEnglishApp] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, !bid.isEmpty, bid != selfID else { continue }
            if seen.insert(bid).inserted {
                result.append(AutoEnglishApp(bundleID: bid, name: app.localizedName ?? bid))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
