import Foundation
@preconcurrency import AppKit
@preconcurrency import ApplicationServices

@MainActor
final class DockMinimizeService: ObservableObject {
    @Published private(set) var isAccessibilityGranted: Bool = AXIsProcessTrusted()
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var lastEventNote: String = ""

    nonisolated(unsafe) fileprivate var eventTap: CFMachPort?
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?
    nonisolated(unsafe) private var permissionTimer: Timer?
    fileprivate var suppressNextMouseUp: Bool = false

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
    }

    deinit {
        permissionTimer?.invalidate()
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
        let mask: CGEventMask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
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

    // MARK: - Dock Click Interception Logic (returns true if event should be suppressed)
    fileprivate func shouldSuppressMouseEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return false
        }

        guard AppSettings.shared.dockClickToMinimize else {
            return false
        }

        // Ignore clicks with modifiers (Cmd+Click reveal in Finder, Opt+Click hide others, etc.)
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskAlternate) || flags.contains(.maskControl) || flags.contains(.maskShift) {
            return false
        }

        if type == .leftMouseUp {
            if suppressNextMouseUp {
                suppressNextMouseUp = false
                return true
            }
            return false
        }

        guard type == .leftMouseDown else {
            return false
        }

        let clickLoc = event.location
        guard let clickedApp = findRunningAppForDockIcon(at: clickLoc) else {
            return false
        }

        // Don't intercept Finder desktop clicks or TrueMac itself
        if clickedApp.bundleIdentifier == Bundle.main.bundleIdentifier {
            return false
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let isFrontmost = (frontApp?.processIdentifier == clickedApp.processIdentifier)
        let pid = clickedApp.processIdentifier

        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 0.08)
        let windows = copyStandardWindows(of: axApp)
        let visibleWindows = windows.filter { !isWindowMinimized($0) }
        let minimizedWindows = windows.filter { isWindowMinimized($0) }
        let appName = clickedApp.localizedName ?? "App"

        if isFrontmost {
            let action = AppSettings.shared.dockMinimizeAction

            // If user explicitly chose Hide App (Cmd+H) and windows are visible, hide the app
            if action == .hideApp && !visibleWindows.isEmpty {
                suppressNextMouseUp = true
                DispatchQueue.main.async { [weak self] in
                    clickedApp.hide()
                    self?.lastEventNote = "Đã ẩn \(appName)"
                }
                return true
            }

            if visibleWindows.isEmpty && !minimizedWindows.isEmpty {
                // All windows minimized -> Restore 1 window per click
                suppressNextMouseUp = true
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
                // All windows visible -> Minimize ONLY 1 (frontmost) window per click
                suppressNextMouseUp = true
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
                // Mixed state: follow current cycle direction (minimize 1-by-1 OR restore 1-by-1)
                let direction = appCycleDirection[pid] ?? .minimizing
                suppressNextMouseUp = true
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
            // App is NOT frontmost:
            if visibleWindows.isEmpty && !minimizedWindows.isEmpty {
                // All windows are minimized -> Restore ONLY 1 window on this click & enter restoring cycle!
                suppressNextMouseUp = true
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
            } else if !visibleWindows.isEmpty {
                // Background app already has visible windows -> let macOS focus it normally,
                // and reset direction to .minimizing so subsequent clicks minimize 1 window at a time.
                appCycleDirection[pid] = .minimizing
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
