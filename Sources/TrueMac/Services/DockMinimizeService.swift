import Foundation
@preconcurrency import AppKit
@preconcurrency import ApplicationServices

private let kDockSyntheticReplayTag: Int64 = 0x544D_444B // 'TMDK'

@MainActor
final class DockMinimizeService: ObservableObject {
    @Published private(set) var isAccessibilityGranted: Bool = AXIsProcessTrusted()
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var lastEventNote: String = ""

    nonisolated(unsafe) fileprivate var eventTap: CFMachPort?
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?
    nonisolated(unsafe) private var permissionTimer: Timer?
    nonisolated(unsafe) private var terminateObserver: NSObjectProtocol?

    private struct PendingDockPress {
        let downEventCopy: CGEvent
        let downLocation: CGPoint
        let clickedApp: NSRunningApplication
        let pid: pid_t
        let isFrontmost: Bool
    }

    private var pendingPress: PendingDockPress?
    nonisolated(unsafe) private var holdReplayWork: DispatchWorkItem?

    private enum WindowCycleDirection {
        case minimizing
        case restoring
    }

    /// Tracks per-app minimize/restore direction so clicking a Dock icon cycles through
    /// windows one-by-one (minimize 1 per click until all minimized, then restore 1 per click).
    private var appCycleDirection: [pid_t: WindowCycleDirection] = [:]
    /// LIFO stack of windows minimized by Dock clicks per app PID for predictable 1-by-1 restore.
    private var minimizedWindowOrder: [pid_t: [AXUIElement]] = [:]

    init() {
        refreshPermissionAndState()
        // Periodically check if user granted Accessibility permission in System Settings
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshPermissionAndState()
            }
        }
        terminateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier ?? 0
            guard pid > 0 else { return }
            Task { @MainActor [weak self] in
                self?.appCycleDirection.removeValue(forKey: pid)
                self?.minimizedWindowOrder.removeValue(forKey: pid)
            }
        }
    }

    deinit {
        permissionTimer?.invalidate()
        holdReplayWork?.cancel()
        if let obs = terminateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        }
    }

    func refreshPermissionAndState() {
        let trusted = AXIsProcessTrusted()
        isAccessibilityGranted = trusted
        let enabled = AppSettings.shared.dockClickToMinimize

        if enabled {
            if !isRunning {
                startEventTap()
            } else if let tap = eventTap, !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        } else {
            if isRunning {
                stopEventTap()
            }
        }
    }

    func resetStalePermissionsAndPrompt() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.truemac.app"
        for service in ["Accessibility", "ListenEvent"] {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            proc.arguments = ["reset", service, bundleID]
            try? proc.run()
            proc.waitUntilExit()
        }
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

    func requestAccessibilityPermission() {
        let promptKey = "AXTrustedCheckOptionPrompt" as CFString
        let opts = [promptKey: kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startEventTap() {
        stopEventTap()
        let mask: CGEventMask =
            (1 << CGEventType.leftMouseDown.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue) |
            (1 << CGEventType.leftMouseUp.rawValue)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: dockEventTapCallback,
            userInfo: selfPtr
        ) else {
            isRunning = false
            lastEventNote = "Không thể khởi tạo CGEventTap (hãy cấp quyền Accessibility)"
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        self.isRunning = true
        self.lastEventNote = "Đang hoạt động"
    }

    private func stopEventTap() {
        holdReplayWork?.cancel()
        holdReplayWork = nil
        pendingPress = nil
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let src = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        isRunning = false
    }

    /// Cheap zero-IPC spatial filter: returns true ONLY when a Quartz cursor coordinate lies within
    /// 145pt of any active display's outer edges (where the macOS Dock can reside), so 95%+ of
    /// normal clicks inside app windows skip `AXUIElementCopyElementAtPosition` completely!
    private func isPointNearAnyScreenEdge(_ quartzPt: CGPoint) -> Bool {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        guard displayCount > 0 else { return true }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displays, &displayCount)
        let band: CGFloat = 145.0
        for id in displays.prefix(Int(displayCount)) where id != 0 {
            let b = CGDisplayBounds(id)
            guard b.insetBy(dx: -8, dy: -8).contains(quartzPt) else { continue }
            if quartzPt.y >= b.maxY - band
                || quartzPt.x <= b.minX + band
                || quartzPt.x >= b.maxX - band
                || quartzPt.y <= b.minY + band {
                return true
            }
        }
        return false
    }

    private func replayPendingMouseDownToDock(_ pending: PendingDockPress) {
        pending.downEventCopy.setIntegerValueField(.eventSourceUserData, value: kDockSyntheticReplayTag)
        pending.downEventCopy.post(tap: .cgSessionEventTap)
    }

    // MARK: - Dock Click Interception Logic (returns true if event should be suppressed)
    fileprivate func shouldSuppressMouseEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            holdReplayWork?.cancel()
            holdReplayWork = nil
            pendingPress = nil
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }

        // Ignore our own replayed Dock mouse-down events (for native Dock drag & long-press menu)
        if event.getIntegerValueField(.eventSourceUserData) == kDockSyntheticReplayTag {
            return false
        }

        guard AppSettings.shared.dockClickToMinimize else {
            holdReplayWork?.cancel()
            pendingPress = nil
            return false
        }

        if type == .leftMouseDragged {
            if let pending = pendingPress {
                let cur = event.location
                if hypot(cur.x - pending.downLocation.x, cur.y - pending.downLocation.y) >= 5.0 {
                    // User is dragging the Dock icon to reorder/remove -> replay mouseDown to Dock immediately!
                    holdReplayWork?.cancel()
                    holdReplayWork = nil
                    pendingPress = nil
                    replayPendingMouseDownToDock(pending)
                }
            }
            return false
        }

        if type == .leftMouseUp {
            guard let pending = pendingPress else {
                return false
            }
            holdReplayWork?.cancel()
            holdReplayWork = nil
            pendingPress = nil

            let cur = event.location
            if hypot(cur.x - pending.downLocation.x, cur.y - pending.downLocation.y) >= 8.0 {
                return false
            }
            _ = executeSingleWindowCycle(clickedApp: pending.clickedApp, pid: pending.pid, isFrontmost: pending.isFrontmost)
            return true
        }

        guard type == .leftMouseDown else {
            return false
        }

        // Cancel any stale pending state
        holdReplayWork?.cancel()
        holdReplayWork = nil
        pendingPress = nil

        // Ignore clicks with modifiers (Cmd+Click reveal in Finder, Opt+Click hide others, etc.)
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskAlternate) || flags.contains(.maskControl) || flags.contains(.maskShift) {
            return false
        }

        let clickLoc = event.location
        // Fast 0-IPC screen-edge check before touching Accessibility!
        guard isPointNearAnyScreenEdge(clickLoc) else {
            return false
        }

        guard let clickedApp = findRunningAppForDockIcon(at: clickLoc) else {
            return false
        }

        // Don't intercept TrueMac itself
        if clickedApp.bundleIdentifier == Bundle.main.bundleIdentifier {
            return false
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let isFrontmost = (frontApp?.processIdentifier == clickedApp.processIdentifier)
        let pid = clickedApp.processIdentifier

        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.06)
        let windows = copyStandardWindows(of: axApp)
        let visibleWindows = windows.filter { !isWindowMinimized($0) }
        let minimizedWindows = windows.filter { isWindowMinimized($0) }

        let shouldInterceptShortClick: Bool
        if isFrontmost {
            let action = AppSettings.shared.dockMinimizeAction
            if action == .hideApp {
                shouldInterceptShortClick = !visibleWindows.isEmpty
            } else {
                shouldInterceptShortClick = !visibleWindows.isEmpty || !minimizedWindows.isEmpty
            }
        } else {
            if visibleWindows.isEmpty && !minimizedWindows.isEmpty {
                shouldInterceptShortClick = true
            } else {
                if !visibleWindows.isEmpty {
                    appCycleDirection[pid] = .minimizing
                }
                shouldInterceptShortClick = false
            }
        }

        guard shouldInterceptShortClick, let eventCopy = event.copy() else {
            return false
        }

        let pending = PendingDockPress(
            downEventCopy: eventCopy,
            downLocation: clickLoc,
            clickedApp: clickedApp,
            pid: pid,
            isFrontmost: isFrontmost
        )
        pendingPress = pending

        // If user holds mouse button down (>= 0.38s) without releasing, replay mouseDown so native Dock context menu opens!
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let stillPending = self.pendingPress else { return }
            self.pendingPress = nil
            self.holdReplayWork = nil
            self.replayPendingMouseDownToDock(stillPending)
        }
        holdReplayWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38, execute: work)
        return true
    }

    @discardableResult
    private func executeSingleWindowCycle(clickedApp: NSRunningApplication, pid: pid_t, isFrontmost: Bool) -> Bool {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.08)
        let windows = copyStandardWindows(of: axApp)
        let visibleWindows = windows.filter { !isWindowMinimized($0) }
        let minimizedWindows = windows.filter { isWindowMinimized($0) }
        let appName = clickedApp.localizedName ?? "App"

        if isFrontmost {
            let action = AppSettings.shared.dockMinimizeAction

            if action == .hideApp && !visibleWindows.isEmpty {
                DispatchQueue.main.async { [weak self] in
                    clickedApp.hide()
                    self?.lastEventNote = "Đã ẩn \(appName)"
                }
                return true
            }

            if visibleWindows.isEmpty && !minimizedWindows.isEmpty {
                let target = popNextWindowToRestore(pid: pid, liveMinimized: minimizedWindows)
                let remainingMin = minimizedWindows.count - 1
                appCycleDirection[pid] = remainingMin > 0 ? .restoring : .minimizing
                DispatchQueue.main.async { [weak self] in
                    self?.restoreSingleWindow(target, app: clickedApp)
                    self?.lastEventNote = remainingMin > 0
                        ? "Mở lại 1 cửa sổ \(appName) (còn \(remainingMin) đang thu nhỏ)"
                        : "Đã mở lại hết cửa sổ \(appName)"
                }
                return true
            } else if !visibleWindows.isEmpty && minimizedWindows.isEmpty {
                let target = pickFrontmostVisibleWindow(axApp: axApp, visibleWindows: visibleWindows)
                pushMinimizedWindow(target, for: pid)
                let remainingVis = visibleWindows.count - 1
                appCycleDirection[pid] = remainingVis > 0 ? .minimizing : .restoring
                DispatchQueue.main.async { [weak self] in
                    AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                    self?.lastEventNote = remainingVis > 0
                        ? "Thu nhỏ 1 cửa sổ \(appName) (còn \(remainingVis) đang mở)"
                        : "Đã thu nhỏ cửa sổ cuối của \(appName)"
                }
                return true
            } else if !visibleWindows.isEmpty && !minimizedWindows.isEmpty {
                let direction = appCycleDirection[pid] ?? .minimizing
                if direction == .restoring {
                    let target = popNextWindowToRestore(pid: pid, liveMinimized: minimizedWindows)
                    let remainingMin = minimizedWindows.count - 1
                    appCycleDirection[pid] = remainingMin > 0 ? .restoring : .minimizing
                    DispatchQueue.main.async { [weak self] in
                        self?.restoreSingleWindow(target, app: clickedApp)
                        self?.lastEventNote = remainingMin > 0
                            ? "Mở lại 1 cửa sổ \(appName) (còn \(remainingMin) đang thu nhỏ)"
                            : "Đã mở lại hết cửa sổ \(appName)"
                    }
                } else {
                    let target = pickFrontmostVisibleWindow(axApp: axApp, visibleWindows: visibleWindows)
                    pushMinimizedWindow(target, for: pid)
                    let remainingVis = visibleWindows.count - 1
                    appCycleDirection[pid] = remainingVis > 0 ? .minimizing : .restoring
                    DispatchQueue.main.async { [weak self] in
                        AXUIElementSetAttributeValue(target, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
                        self?.lastEventNote = remainingVis > 0
                            ? "Thu nhỏ 1 cửa sổ \(appName) (còn \(remainingVis) đang mở)"
                            : "Đã thu nhỏ cửa sổ cuối của \(appName)"
                    }
                }
                return true
            }
        } else {
            if visibleWindows.isEmpty && !minimizedWindows.isEmpty {
                let target = popNextWindowToRestore(pid: pid, liveMinimized: minimizedWindows)
                let remainingMin = minimizedWindows.count - 1
                appCycleDirection[pid] = remainingMin > 0 ? .restoring : .minimizing
                DispatchQueue.main.async { [weak self] in
                    self?.restoreSingleWindow(target, app: clickedApp)
                    self?.lastEventNote = remainingMin > 0
                        ? "Mở lại 1 cửa sổ \(appName) (còn \(remainingMin) đang thu nhỏ)"
                        : "Đã mở lại \(appName)"
                }
                return true
            }
        }

        return false
    }

    private func pickFrontmostVisibleWindow(axApp: AXUIElement, visibleWindows: [AXUIElement]) -> AXUIElement {
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedRef) == .success,
           let focusedObj = focusedRef,
           let match = visibleWindows.first(where: { CFEqual($0, focusedObj) }) {
            return match
        }
        var mainRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &mainRef) == .success,
           let mainObj = mainRef,
           let match = visibleWindows.first(where: { CFEqual($0, mainObj) }) {
            return match
        }
        return visibleWindows[0]
    }

    private func pushMinimizedWindow(_ win: AXUIElement, for pid: pid_t) {
        var stack = minimizedWindowOrder[pid] ?? []
        stack.removeAll { CFEqual($0, win) }
        stack.append(win)
        minimizedWindowOrder[pid] = stack
    }

    private func popNextWindowToRestore(pid: pid_t, liveMinimized: [AXUIElement]) -> AXUIElement {
        var stack = (minimizedWindowOrder[pid] ?? []).filter { saved in
            liveMinimized.contains { CFEqual($0, saved) }
        }
        if let last = stack.popLast(),
           let liveMatch = liveMinimized.first(where: { CFEqual($0, last) }) {
            minimizedWindowOrder[pid] = stack
            return liveMatch
        }
        minimizedWindowOrder[pid] = stack
        return liveMinimized[0]
    }

    private func restoreSingleWindow(_ win: AXUIElement, app: NSRunningApplication) {
        AXUIElementSetAttributeValue(win, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(win, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(win, kAXMainAttribute as CFString, kCFBooleanTrue)
        if app.isHidden {
            app.unhide()
        }
        app.activate(options: [])
    }

    private func findRunningAppForDockIcon(at point: CGPoint) -> NSRunningApplication? {
        let systemWide = AXUIElementCreateSystemWide()
        var elementRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &elementRef) == .success,
              let element = elementRef else {
            return nil
        }

        // Verify the clicked element belongs to com.apple.dock
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard let ownerApp = NSRunningApplication(processIdentifier: pid),
              ownerApp.bundleIdentifier == "com.apple.dock" else {
            return nil
        }

        // Verify it is an Application Dock item (not Trash, Folder, Minimized Window, or Separator)
        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef)
        guard let subrole = subroleRef as? String, subrole == "AXApplicationDockItem" else {
            return nil
        }

        // Match via AXURL first (most accurate)
        var urlRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXURLAttribute as CFString, &urlRef) == .success,
           let appURL = urlRef as? URL {
            let standardized = appURL.standardizedFileURL
            if let match = NSWorkspace.shared.runningApplications.first(where: {
                $0.bundleURL?.standardizedFileURL == standardized
            }) {
                return match
            }
        }

        // Fallback: match via AXTitle
        var titleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXTitleAttribute as CFString, &titleRef) == .success,
           let title = titleRef as? String {
            return NSWorkspace.shared.runningApplications.first(where: {
                $0.localizedName == title && $0.activationPolicy == .regular
            })
        }

        return nil
    }

    private func copyStandardWindows(of axApp: AXUIElement) -> [AXUIElement] {
        var windowsRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &windowsRef) == .success,
              let allWindows = windowsRef as? [AXUIElement] else {
            return []
        }
        return allWindows.filter { win in
            var roleRef: CFTypeRef?
            var subroleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(win, kAXRoleAttribute as CFString, &roleRef)
            AXUIElementCopyAttributeValue(win, kAXSubroleAttribute as CFString, &subroleRef)
            let role = roleRef as? String ?? ""
            let subrole = subroleRef as? String ?? ""
            return role == kAXWindowRole as String && (subrole == kAXStandardWindowSubrole as String || subrole.isEmpty)
        }
    }

    private func isWindowMinimized(_ win: AXUIElement) -> Bool {
        var minRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(win, kAXMinimizedAttribute as CFString, &minRef) == .success,
           let num = minRef as? Bool {
            return num
        }
        return false
    }
}

private func dockEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo = userInfo else {
        return Unmanaged.passUnretained(event)
    }
    let service = Unmanaged<DockMinimizeService>.fromOpaque(userInfo).takeUnretainedValue()
    nonisolated(unsafe) let ev = event
    let suppress = MainActor.assumeIsolated {
        service.shouldSuppressMouseEvent(type: type, event: ev)
    }
    return suppress ? nil : Unmanaged.passUnretained(event)
}
