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

    private let navigation = DashboardNavigation()
    private let settings = AppSettings.shared
    private let systemMonitor = SystemMonitorService()
    private let processMonitor = ProcessMonitorService()
    private let thermalFan = ThermalFanService()
    private let displayManager = DisplayManagerService()
    private let dockService = DockMinimizeService()
    private let vietnameseInput = VietnameseInputService()

    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupPopover()
        setupDockBar()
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
        systemMonitor.stop()
        thermalFan.stop()
        processMonitor.stopMonitoring()
        dockBarController?.hide()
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
        popover.contentSize = NSSize(width: 560, height: 620)
        popover.behavior = .semitransient
        popover.contentViewController = hosting
    }

    private func setupDockBar() {
        dockBarController = DockBarPanelController(
            settings: settings,
            systemMonitor: systemMonitor,
            thermalFan: thermalFan,
            displayManager: displayManager,
            vietnameseInput: vietnameseInput,
            onSelectTab: { [weak self] tab, anchorView in
                self?.openPopoverAboveDock(tab: tab, anchorView: anchorView)
            },
            onOpenProcesses: { [weak self] kind, anchorView in
                self?.openProcessesAboveDock(kind: kind, anchorView: anchorView)
            }
        )
    }

    private func bindUpdates() {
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
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY)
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
        popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .maxY)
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
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 640),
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
