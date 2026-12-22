import SwiftUI
import AppKit
import Combine
@preconcurrency import ApplicationServices
import IOKit.hid

@main
struct TrueMacEntry {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // Floating Dock Bars + Menu Bar status icon (no Dock clutter)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var popover: NSPopover!
    private var standaloneWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var dockBarController: DockBarPanelController!
    private var dropShelfController: DropShelfPanelController!

    private let navigation = DashboardNavigation()
    private let settings = AppSettings.shared
    private let systemMonitor = SystemMonitorService()
    private let processMonitor = ProcessMonitorService()
    private let storageCleaner = StorageCleanerService()
    private let diskBenchmark = DiskBenchmarkService()
    private let terminalCommands = TerminalCommandService()
    private let remoteService = LANRemoteService(settings: AppSettings.shared)
    private let appUpdater = AppUpdateService()
    private let dropShelf = DropShelfService()
    private let thermalFan = ThermalFanService()
    private let displayManager = DisplayManagerService()
    private let dockService = DockMinimizeService()
    private let vietnameseInput = VietnameseInputService()

    private var cancellables = Set<AnyCancellable>()
    private var pendingSettingsLayoutRefresh: Bool = false
    nonisolated(unsafe) private var outsideClickMonitor: Any?
    nonisolated(unsafe) private var appSwitchObserver: NSObjectProtocol?
    nonisolated(unsafe) private var resignActiveObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings.migrateDefaultClockIfNeeded()
        storageCleaner.onDiskSpaceChanged = { [weak self] in
            self?.systemMonitor.sample()
        }
        dropShelf.onDiskSpaceChanged = { [weak self] in
            self?.systemMonitor.sample()
        }
        dropShelfController = DropShelfPanelController(shelf: dropShelf, settings: settings)
        setupPopover()
        setupDockBar()
        setupStatusBarItem()
        dropShelfController.startDragAutoRevealMonitor { [weak self] in
            self?.dockBarController?.panelFrame
        }
        setupAutoDismissMonitors()
        bindUpdates()
        restartTimers()

        // Show Dock Bar right away & Menu Bar status icon
        dockBarController.show()

        // If user launched True Mac directly from Downloads or App Translocation, offer 1-click Move to /Applications
        if offerMoveToApplicationsIfNeeded() {
            return
        }

        // Automatically prompt & guide user to grant required permissions on first launch / when missing
        checkInitialPermissions()

        // Optional end-to-end IME self-test (`open -n TrueMac.app --args --ime-selftest`)
        IMESelfTest.startIfRequested(service: vietnameseInput)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dockBarController?.show()
        openStandaloneWindow()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let mon = outsideClickMonitor {
            NSEvent.removeMonitor(mon)
            outsideClickMonitor = nil
        }
        if let obs = appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            appSwitchObserver = nil
        }
        if let obs = resignActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            resignActiveObserver = nil
        }
        systemMonitor.stop()
        thermalFan.stop()
        remoteService.stop()
        processMonitor.stopMonitoring()
        displayManager.restoreOnQuitIfNeeded()
        dropShelfController?.hide()
        dockBarController?.hide()
    }

    /// Automatically dismisses True Mac's open Popover or Standalone window whenever the user clicks
    /// outside on the Desktop or switches to any other application window (while keeping the Dock Bar visible).
    private func setupAutoDismissMonitors() {
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismissDashboardIfAppropriate()
            }
        }

        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let isSelf = (app?.bundleIdentifier == Bundle.main.bundleIdentifier)
            if !isSelf {
                Task { @MainActor [weak self] in
                    self?.dismissDashboardIfAppropriate()
                }
            }
        }

        resignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dismissDashboardIfAppropriate()
            }
        }
    }

    private func dismissDashboardIfAppropriate() {
        // Never dismiss while a system modal sheet/file picker (e.g. choosing an Auto-English .app) is open
        guard NSApp.modalWindow == nil else { return }

        let clickPt = NSEvent.mouseLocation
        // If click landed inside the popover or standalone window itself, keep it open
        if let popWin = popover?.contentViewController?.view.window, popWin.isVisible, popWin.frame.contains(clickPt) {
            return
        }
        if let win = standaloneWindow, win.isVisible, win.frame.contains(clickPt) {
            return
        }

        if popover?.isShown == true {
            popover.performClose(nil)
        }
        if let win = standaloneWindow, win.isVisible {
            win.orderOut(nil)
        }
    }

    private func checkInitialPermissions() {
        let axOK = AXIsProcessTrusted()
        if !axOK {
            let promptKey = "AXTrustedCheckOptionPrompt" as CFString
            let opts = [promptKey: kCFBooleanTrue!] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.dockBarController?.show()
                self?.showPermissionOnboardingWindow()
            }
        }
    }

    /// Detects if the app was launched from ~/Downloads, a mounted DMG (/Volumes/), or macOS App Translocation and offers a 1-click move to /Applications.
    @discardableResult
    private func offerMoveToApplicationsIfNeeded() -> Bool {
        let bundleURL = Bundle.main.bundleURL.standardizedFileURL
        let path = bundleURL.path
        let downloadsPath = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path
        let isTranslocated = path.contains("/AppTranslocation/")
        let isInDownloads = path.hasPrefix(downloadsPath + "/")
        let isOnMountedDMG = path.hasPrefix("/Volumes/")
        guard isTranslocated || isInDownloads || isOnMountedDMG else { return false }

        let targetURL = URL(fileURLWithPath: "/Applications/TrueMac.app")
        let stagingURL = URL(fileURLWithPath: "/Applications/.TrueMac-installing.app")
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Chuyển True Mac vào thư mục Applications?"
        alert.informativeText = "Bạn đang mở True Mac trực tiếp từ bộ cài DMG, thư mục Tải về hoặc vùng tạm macOS. Chuyển vào thư mục Applications giúp giữ ổn định quyền Trợ năng và tự động cập nhật mượt mà."
        alert.addButton(withTitle: "Chuyển vào Applications & Mở lại")
        alert.addButton(withTitle: "Để sau")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        let fm = FileManager.default
        do {
            // If running from AppTranslocation, try resolving ~/Downloads/TrueMac.app so we copy cleanly
            var sourceURL = bundleURL
            if isTranslocated {
                let dlCandidate = URL(fileURLWithPath: downloadsPath).appendingPathComponent(bundleURL.lastPathComponent)
                if fm.fileExists(atPath: dlCandidate.path) {
                    sourceURL = dlCandidate
                }
            }

            // Stage copy first so an existing /Applications/TrueMac.app is never deleted if copy fails!
            try? fm.removeItem(at: stagingURL)
            try fm.copyItem(at: sourceURL, to: stagingURL)
            if fm.fileExists(atPath: targetURL.path) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: stagingURL)
            } else {
                try fm.moveItem(at: stagingURL, to: targetURL)
            }

            let openProc = Process()
            openProc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            openProc.arguments = ["-n", targetURL.path]
            try openProc.run()
            NSApp.terminate(nil)
            return true
        } catch {
            try? fm.removeItem(at: stagingURL)
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
            return false
        }
    }

    private func showPermissionOnboardingWindow() {
        if let existing = onboardingWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = PermissionOnboardingView(
            vietnameseInput: vietnameseInput,
            dockService: dockService,
            onContinue: { [weak self] in
                self?.onboardingWindow?.close()
                self?.onboardingWindow = nil
                self?.dockBarController?.refreshLayout(animated: true)
            }
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 490, height: 270),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "True Mac — Thiết lập quyền hệ thống"
        win.center()
        win.isReleasedWhenClosed = false
        win.level = .floating
        win.contentViewController = NSHostingController(rootView: view)
        onboardingWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupPopover() {
        let contentView = MainPopoverView(
            navigation: navigation,
            settings: settings,
            systemMonitor: systemMonitor,
            processMonitor: processMonitor,
            storageCleaner: storageCleaner,
            diskBenchmark: diskBenchmark,
            terminalCommands: terminalCommands,
            remoteService: remoteService,
            dropShelf: dropShelf,
            appUpdater: appUpdater,
            thermalFan: thermalFan,
            displayManager: displayManager,
            dockService: dockService,
            vietnameseInput: vietnameseInput,
            onOpenStandaloneWindow: { [weak self] in
                self?.openStandaloneWindow()
            },
            onSettingsChanged: { [weak self] in
                self?.restartTimers()
                self?.dockBarController?.refreshLayout(animated: true)
            }
        )
        let hosting = NSHostingController(rootView: contentView)
        popover = NSPopover()
        popover.contentSize = NSSize(width: 760, height: 670)
        popover.behavior = .transient
        popover.contentViewController = hosting
    }

    private func setupDockBar() {
        dockBarController = DockBarPanelController(
            settings: settings,
            systemMonitor: systemMonitor,
            thermalFan: thermalFan,
            displayManager: displayManager,
            vietnameseInput: vietnameseInput,
            dropShelf: dropShelf,
            terminalCommands: terminalCommands,
            remoteService: remoteService,
            onSelectTab: { [weak self] tab, anchorView in
                self?.openPopoverAboveDock(tab: tab, anchorView: anchorView)
            },
            onOpenProcesses: { [weak self] kind, anchorView in
                self?.openProcessesAboveDock(kind: kind, anchorView: anchorView)
            }
        )
        dockBarController.onToggleDropShelf = { [weak self] in
            guard let self = self else { return }
            self.dropShelfController.toggle(
                anchoredAbove: self.dockBarController.panelFrame,
                preferredEdge: self.dockBarController.preferredPopoverEdge
            )
        }
        dockBarController.onFilesDroppedOnDockBar = { [weak self] urls in
            guard let self = self else { return }
            let added = self.dropShelf.addURLs(urls)
            if added > 0 || !self.dropShelf.items.isEmpty {
                self.dropShelfController.show(
                    anchoredAbove: self.dockBarController.panelFrame,
                    preferredEdge: self.dockBarController.preferredPopoverEdge
                )
            }
        }
        dockBarController.onFullScreenVisibilityChanged = { [weak self] hidden in
            self?.dropShelfController.setHiddenForFullScreen(hidden)
        }
        dockBarController.onAutoHideForFullScreen = { [weak self] in
            guard let self = self, NSApp.modalWindow == nil else { return }
            if self.popover?.isShown == true {
                self.popover.performClose(nil)
            }
            if let win = self.standaloneWindow, win.isVisible {
                win.orderOut(nil)
            }
        }
    }

    private func bindUpdates() {
        dropShelf.$items
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.dropShelfController?.refreshSizeIfVisible()
                self?.dockBarController?.refreshLayout(animated: true)
            }
            .store(in: &cancellables)
        displayManager.$displays
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.dockBarController?.refreshLayout(animated: true)
            }
            .store(in: &cancellables)

        settings.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, !self.pendingSettingsLayoutRefresh else { return }
                self.pendingSettingsLayoutRefresh = true
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    self.pendingSettingsLayoutRefresh = false
                    self.dockBarController?.refreshLayout(animated: true)
                }
            }
            .store(in: &cancellables)
    }

    private func restartTimers() {
        systemMonitor.start(interval: settings.pollingInterval)
        thermalFan.start(interval: max(1.5, settings.pollingInterval))
    }

    private func openProcessesAboveDock(kind: ResourceProcessKind, anchorView: NSView) {
        if popover.isShown && navigation.selectedTab == .processes && navigation.selectedProcessKind == kind {
            popover.performClose(nil)
            return
        }
        navigation.selectedProcessKind = kind
        navigation.selectedTab = .processes
        processMonitor.sampleNow()
        if popover.isShown {
            popover.performClose(nil)
        }
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: dockBarController.preferredPopoverEdge)
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func openPopoverAboveDock(tab: TrueMacTab, anchorView: NSView, preferredEdge: NSRectEdge? = nil) {
        if popover.isShown && navigation.selectedTab == tab {
            popover.performClose(nil)
            return
        }
        navigation.selectedTab = tab
        displayManager.refresh()
        dockService.refreshPermissionAndState()
        vietnameseInput.refreshPermissionAndState()
        if popover.isShown {
            popover.performClose(nil)
        }
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: preferredEdge ?? dockBarController.preferredPopoverEdge)
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func openStandaloneWindow() {
        popover.performClose(nil)
        if let win = standaloneWindow {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let contentView = MainPopoverView(
            navigation: navigation,
            settings: settings,
            systemMonitor: systemMonitor,
            processMonitor: processMonitor,
            storageCleaner: storageCleaner,
            diskBenchmark: diskBenchmark,
            terminalCommands: terminalCommands,
            remoteService: remoteService,
            dropShelf: dropShelf,
            appUpdater: appUpdater,
            thermalFan: thermalFan,
            displayManager: displayManager,
            dockService: dockService,
            vietnameseInput: vietnameseInput,
            onOpenStandaloneWindow: {},
            onSettingsChanged: { [weak self] in
                self?.restartTimers()
                self?.dockBarController?.refreshLayout(animated: true)
            }
        )
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "True Mac"
        win.center()
        win.isReleasedWhenClosed = false
        win.contentViewController = NSHostingController(rootView: contentView)
        standaloneWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - macOS Menu Bar Status Item

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let btn = item.button {
            if let img = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "True Mac") {
                img.isTemplate = true
                btn.image = img
            } else {
                btn.title = "TM"
            }
            btn.toolTip = "True Mac — Tiện ích cạnh Dock & Hệ thống"
        }

        let menu = NSMenu(title: "True Mac")
        menu.delegate = self
        item.menu = menu

        self.statusMenu = menu
        self.statusItem = item
        rebuildStatusBarMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu == statusMenu {
            rebuildStatusBarMenu()
        }
    }

    private func rebuildStatusBarMenu() {
        guard let menu = statusMenu else { return }
        menu.removeAllItems()

        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let header = NSMenuItem(title: "True Mac v\(version)", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())

        menu.addItem(makeMenuItem("Mở bảng điều khiển True Mac", action: #selector(menuOpenDashboard)))
        menu.addItem(makeMenuItem("Mở cửa sổ riêng", action: #selector(menuOpenStandalone)))
        menu.addItem(.separator())

        menu.addItem(makeMenuItem("⇄ Đổi chỗ 2 Dock (Trái ↔ Phải)", action: #selector(menuSwapDocks)))
        menu.addItem(makeMenuItem("Canh thẳng hàng với Dock macOS", action: #selector(menuAlignDock)))

        let lockItem = makeMenuItem("Giữ cố định Dock tại vị trí hiện tại", action: #selector(menuTogglePositionLock))
        lockItem.state = settings.dockPositionLocked ? .on : .off
        menu.addItem(lockItem)

        menu.addItem(makeMenuItem("Hiện lại Dock Bar", action: #selector(menuShowDockBars)))
        menu.addItem(.separator())

        menu.addItem(makeMenuItem("Ngăn chứa tạm (Drop Shelf)", action: #selector(menuToggleDropShelf)))
        menu.addItem(makeMenuItem("Quét & Dọn dẹp SSD / Gỡ App", action: #selector(menuOpenStorage)))
        menu.addItem(makeMenuItem("Kho lệnh Terminal", action: #selector(menuOpenTerminal)))
        menu.addItem(makeMenuItem("QR Remote & Truyền file LAN", action: #selector(menuOpenRemote)))
        menu.addItem(makeMenuItem("Màn hình HiDPI & BlackOut", action: #selector(menuOpenDisplay)))
        menu.addItem(makeMenuItem("Quạt & Nhiệt độ AppleSMC", action: #selector(menuOpenFan)))

        let imeItem = makeMenuItem("Bộ gõ Tiếng Việt (Simple Telex)", action: #selector(menuToggleIME))
        imeItem.state = settings.imeVietnameseActive ? .on : .off
        menu.addItem(imeItem)

        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Cài đặt True Mac...", action: #selector(menuOpenSettings), keyEquivalent: ","))
        menu.addItem(makeMenuItem("Thông tin, Cập nhật & Donate", action: #selector(menuOpenAbout)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem("Thoát True Mac", action: #selector(menuQuitApp), keyEquivalent: "q"))
    }

    private func makeMenuItem(_ title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    private func openTabFromStatusBar(_ tab: TrueMacTab) {
        let screen = statusItem?.button?.window?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let menuBarAlwaysVisible: Bool = {
            guard let scr = screen else { return false }
            return (scr.frame.maxY - scr.visibleFrame.maxY) >= 16.0
        }()

        if menuBarAlwaysVisible, let btn = statusItem?.button, btn.window != nil {
            openPopoverAboveDock(tab: tab, anchorView: btn, preferredEdge: .minY)
        } else if let dockView = dockBarController?.primaryAnchorView {
            openPopoverAboveDock(tab: tab, anchorView: dockView, preferredEdge: dockBarController.preferredPopoverEdge)
        } else {
            navigation.selectedTab = tab
            openStandaloneWindow()
        }
    }

    @objc private func menuOpenDashboard() { openTabFromStatusBar(.overview) }
    @objc private func menuOpenStandalone() { openStandaloneWindow() }
    @objc private func menuSwapDocks() {
        settings.swapLeftAndRightDocks()
        dockBarController?.refreshLayout(animated: true)
    }
    @objc private func menuAlignDock() { dockBarController?.snapAndAlignToMacDock() }
    @objc private func menuTogglePositionLock() {
        dockBarController?.setPositionLocked(!settings.dockPositionLocked)
    }
    @objc private func menuShowDockBars() { dockBarController?.show() }
    @objc private func menuToggleDropShelf() { dockBarController?.onToggleDropShelf?() }
    @objc private func menuOpenStorage() { openTabFromStatusBar(.storage) }
    @objc private func menuOpenTerminal() { openTabFromStatusBar(.terminal) }
    @objc private func menuOpenRemote() { openTabFromStatusBar(.remote) }
    @objc private func menuOpenDisplay() { openTabFromStatusBar(.display) }
    @objc private func menuOpenFan() { openTabFromStatusBar(.fan) }
    @objc private func menuToggleIME() {
        settings.imeVietnameseActive.toggle()
        vietnameseInput.refreshPermissionAndState()
    }
    @objc private func menuOpenSettings() { openTabFromStatusBar(.settings) }
    @objc private func menuOpenAbout() { openTabFromStatusBar(.about) }
    @objc private func menuQuitApp() { NSApplication.shared.terminate(nil) }
}
