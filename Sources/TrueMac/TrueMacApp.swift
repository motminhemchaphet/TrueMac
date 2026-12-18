import SwiftUI
import AppKit
import Combine
@preconcurrency import ApplicationServices
import IOKit.hid

@main
struct TrueMacEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // Pure Floating Dock Bar Utility (no Menu Bar clutter)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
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
        dropShelfController.startDragAutoRevealMonitor { [weak self] in
            self?.dockBarController?.panelFrame
        }
        setupAutoDismissMonitors()
        bindUpdates()
        restartTimers()

        // Always show the Dock Bar at the bottom by default (no Menu Bar item)
        dockBarController.show()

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
                self?.showPermissionOnboardingWindow()
            }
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
                DispatchQueue.main.async {
                    self?.dockBarController?.refreshLayout(animated: true)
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

    private func openPopoverAboveDock(tab: TrueMacTab, anchorView: NSView) {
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
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: dockBarController.preferredPopoverEdge)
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
}
