import Foundation
import AppKit
import SwiftUI
@preconcurrency import ApplicationServices

/// Custom NSPanel supporting:
/// 1. Short click (< 4pt) -> triggers SwiftUI widget button normally
/// 2. Drag anywhere on bar (>= 4pt) -> smoothly moves panel anywhere across all screens
/// 3. Drag right edge (last 18pt) -> smoothly scales panel size up/down (75% .. 160%)
private final class DraggableDockPanel: NSPanel, NSDraggingDestination {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var currentScaleProvider: (() -> Double)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?
    var onResizeBegan: (() -> Void)?
    var onResizeScaleChanged: ((Double) -> Void)?
    var onResizeEnded: (() -> Void)?
    var onDoubleClickAlign: (() -> Void)?
    var onRightClickMenu: ((NSEvent, NSView) -> Void)?
    var onFileDragHoverChanged: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    private enum InteractionMode {
        case none
        case potentialDrag
        case potentialResize
        case dragging
        case resizing
        case doubleClickSwallow
    }

    private var mode: InteractionMode = .none
    private var mouseDownScreenPoint: NSPoint = .zero
    private var mouseDownWindowOrigin: NSPoint = .zero
    private var resizeStartScale: Double = 1.0
    private var isCursorResizing: Bool = false
    private let dragThreshold: CGFloat = 4.0
    private let resizeEdgeWidth: CGFloat = 14.0

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved:
            let loc = event.locationInWindow
            let overResize = (loc.x >= self.frame.width - resizeEdgeWidth && loc.x <= self.frame.width)
            if overResize != isCursorResizing {
                isCursorResizing = overResize
                if overResize {
                    NSCursor.resizeLeftRight.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            super.sendEvent(event)

        case .leftMouseDown:
            if event.clickCount == 2 {
                mode = .doubleClickSwallow
                onDoubleClickAlign?()
                return // Swallow double-click so it cleanly aligns with macOS Dock
            }
            let locInWin = event.locationInWindow
            mouseDownScreenPoint = NSEvent.mouseLocation
            mouseDownWindowOrigin = self.frame.origin

            if locInWin.x >= self.frame.width - resizeEdgeWidth {
                mode = .potentialResize
                resizeStartScale = currentScaleProvider?() ?? 1.0
                NSCursor.resizeLeftRight.set()
                return // Consume so resize handle doesn't click adjacent widget
            } else {
                mode = .potentialDrag
                super.sendEvent(event)
            }

        case .leftMouseDragged:
            let currentPt = NSEvent.mouseLocation
            let dx = currentPt.x - mouseDownScreenPoint.x
            let dy = currentPt.y - mouseDownScreenPoint.y

            switch mode {
            case .doubleClickSwallow:
                return
            case .potentialResize:
                if abs(dx) >= 3.0 {
                    mode = .resizing
                    onResizeBegan?()
                    let rawScale = resizeStartScale + Double(dx) / 260.0
                    let clamped = min(2.40, max(0.35, (rawScale * 100).rounded() / 100.0))
                    onResizeScaleChanged?(clamped)
                    NSCursor.resizeLeftRight.set()
                }
                return
            case .resizing:
                let rawScale = resizeStartScale + Double(dx) / 260.0
                let clamped = min(2.40, max(0.35, (rawScale * 100).rounded() / 100.0))
                onResizeScaleChanged?(clamped)
                NSCursor.resizeLeftRight.set()
                return

            case .potentialDrag:
                if hypot(dx, dy) >= dragThreshold {
                    mode = .dragging
                    onDragBegan?()
                    NSCursor.closedHand.set()
                    applyDraggedOrigin(dx: dx, dy: dy, pointer: currentPt)
                    return
                }
                super.sendEvent(event)

            case .dragging:
                applyDraggedOrigin(dx: dx, dy: dy, pointer: currentPt)
                return

            case .none:
                super.sendEvent(event)
            }

        case .leftMouseUp:
            let prevMode = mode
            mode = .none
            isCursorResizing = false
            NSCursor.arrow.set()

            switch prevMode {
            case .doubleClickSwallow:
                return
            case .resizing:
                onResizeEnded?()
                return
            case .dragging:
                onDragEnded?(self.frame.origin)
                return // Swallow mouseUp so dragged widget button doesn't fire
            default:
                super.sendEvent(event)
            }

        case .rightMouseDown:
            if let view = self.contentView {
                onRightClickMenu?(event, view)
                return
            }
            super.sendEvent(event)

        default:
            super.sendEvent(event)
        }
    }

    private func applyDraggedOrigin(dx: CGFloat, dy: CGFloat, pointer: NSPoint) {
        var newOrigin = NSPoint(x: mouseDownWindowOrigin.x + dx, y: mouseDownWindowOrigin.y + dy)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            let minX = screen.frame.minX - 8
            let maxX = screen.frame.maxX - self.frame.width + 8
            let minY = screen.frame.minY - 8
            let maxY = screen.frame.maxY - self.frame.height + 8
            newOrigin.x = min(maxX, max(minX, newOrigin.x))
            newOrigin.y = min(maxY, max(minY, newOrigin.y))
        }
        self.setFrameOrigin(newOrigin)
        onDragMoved?(newOrigin)
    }

    // MARK: - Native File Drop Support (Drop files directly onto True Mac Dock Bar -> Ngăn chứa tạm!)

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            return []
        }
        onFileDragHoverChanged?(true)
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            return []
        }
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        onFileDragHoverChanged?(false)
    }

    func draggingEnded(_ sender: NSDraggingInfo) {
        onFileDragHoverChanged?(false)
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onFileDragHoverChanged?(false)
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            return false
        }
        onFilesDropped?(urls)
        return true
    }
}

@MainActor
final class DockBarPanelController: NSObject {
    private var panel: DraggableDockPanel?
    private var hostingController: NSHostingController<DockBarView>?
    nonisolated(unsafe) private var trackingTimer: Timer?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var activeSpaceObserver: NSObjectProtocol?
    nonisolated(unsafe) private var activeAppObserver: NSObjectProtocol?
    private var isUserInteracting: Bool = false
    private var isHiddenForFullScreen: Bool = false
    private var lastSyncedMacDockHeight: Double = 0
    private var lastStableDockRect: CGRect?
    private static let referenceDockBarHeight: Double = 52.0

    var onAutoHideForFullScreen: (() -> Void)?
    var onFullScreenVisibilityChanged: ((Bool) -> Void)?
    var onToggleDropShelf: (() -> Void)?
    var onFilesDroppedOnDockBar: (([URL]) -> Void)?

    var panelFrame: NSRect? {
        panel?.frame
    }

    private let settings: AppSettings
    private let systemMonitor: SystemMonitorService
    private let thermalFan: ThermalFanService
    private let displayManager: DisplayManagerService
    private let vietnameseInput: VietnameseInputService
    private let dropShelf: DropShelfService
    private let terminalCommands: TerminalCommandService
    private let remoteService: LANRemoteService
    private let onSelectTab: (TrueMacTab, NSView) -> Void
    private let onOpenProcesses: (ResourceProcessKind, NSView) -> Void

    init(
        settings: AppSettings,
        systemMonitor: SystemMonitorService,
        thermalFan: ThermalFanService,
        displayManager: DisplayManagerService,
        vietnameseInput: VietnameseInputService,
        dropShelf: DropShelfService,
        terminalCommands: TerminalCommandService,
        remoteService: LANRemoteService,
        onSelectTab: @escaping (TrueMacTab, NSView) -> Void,
        onOpenProcesses: @escaping (ResourceProcessKind, NSView) -> Void
    ) {
        self.settings = settings
        self.systemMonitor = systemMonitor
        self.thermalFan = thermalFan
        self.displayManager = displayManager
        self.vietnameseInput = vietnameseInput
        self.dropShelf = dropShelf
        self.terminalCommands = terminalCommands
        self.remoteService = remoteService
        self.onSelectTab = onSelectTab
        self.onOpenProcesses = onOpenProcesses
        super.init()

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.updateFullScreenVisibility()
                guard !self.isHiddenForFullScreen else { return }
                let resized = self.syncSizeWithMacDockIfNeeded(force: false)
                if resized {
                    DispatchQueue.main.async { [weak self] in
                        self?.reposition(animated: true, forceSizeUpdate: true)
                    }
                } else {
                    self.reposition(animated: false, forceSizeUpdate: true)
                }
            }
        }

        activeSpaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateFullScreenVisibility()
            }
        }

        activeAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.updateFullScreenVisibility()
            }
        }
    }

    deinit {
        trackingTimer?.invalidate()
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        if let obs = activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
        if let obs = activeAppObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    func updateVisibility() {
        show()
    }

    func show() {
        if panel == nil {
            createPanel()
        }
        guard let panel = panel else { return }
        _ = syncSizeWithMacDockIfNeeded(force: false)
        startTrackingTimer()

        if let screen = currentTargetScreen(), isFullScreenActive(on: screen) {
            isHiddenForFullScreen = true
            panel.alphaValue = 0.0
            panel.orderOut(nil)
            return
        }

        isHiddenForFullScreen = false
        reposition(animated: false, forceSizeUpdate: true)
        panel.alphaValue = 1.0
        panel.orderFrontRegardless()

        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.isHiddenForFullScreen else { return }
            if self.syncSizeWithMacDockIfNeeded(force: false) {
                DispatchQueue.main.async { [weak self] in
                    self?.reposition(animated: false, forceSizeUpdate: true)
                }
            } else {
                self.reposition(animated: false, forceSizeUpdate: true)
            }
        }
    }

    func hide() {
        trackingTimer?.invalidate()
        trackingTimer = nil
        isHiddenForFullScreen = false
        panel?.alphaValue = 1.0
        panel?.orderOut(nil)
    }

    func refreshLayout(animated: Bool = true) {
        guard let panel = panel, panel.isVisible, !isUserInteracting, !isHiddenForFullScreen else { return }
        _ = syncSizeWithMacDockIfNeeded(force: false)
        DispatchQueue.main.async { [weak self] in
            self?.reposition(animated: animated, forceSizeUpdate: true)
        }
    }

    private func createPanel() {
        let rootView = DockBarView(
            settings: settings,
            systemMonitor: systemMonitor,
            thermalFan: thermalFan,
            displayManager: displayManager,
            vietnameseInput: vietnameseInput,
            dropShelf: dropShelf,
            remoteService: remoteService,
            onSelectTab: { [weak self] tab in
                guard let self = self, let view = self.panel?.contentView else { return }
                self.onSelectTab(tab, view)
            },
            onOpenProcesses: { [weak self] kind in
                guard let self = self, let view = self.panel?.contentView else { return }
                self.onOpenProcesses(kind, view)
            },
            onToggleDropShelf: { [weak self] in
                self?.onToggleDropShelf?()
            }
        )

        let hosting = NSHostingController(rootView: rootView)
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor

        let p = DraggableDockPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 62),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        // Omit `.fullScreenAuxiliary` so macOS automatically hides True Mac in native Full-Screen Spaces just like the Dock
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.isMovableByWindowBackground = false
        p.contentViewController = hosting

        p.currentScaleProvider = { [weak self] in
            self?.settings.dockBarScale ?? 1.0
        }

        p.onDragBegan = { [weak self] in
            guard let self = self else { return }
            self.isUserInteracting = true
            if self.settings.dockBarPlacement != .freeFloating {
                self.settings.dockBarPlacement = .freeFloating
            }
        }
        p.onDragMoved = { [weak self] pt in
            guard let self = self else { return }
            self.settings.dockBarFloatX = Double(pt.x)
            self.settings.dockBarFloatY = Double(pt.y)
        }
        p.onDragEnded = { [weak self] newOrigin in
            guard let self = self else { return }
            self.settings.dockBarFloatX = Double(newOrigin.x)
            self.settings.dockBarFloatY = Double(newOrigin.y)
            self.settings.dockBarPlacement = .freeFloating
            // Brief cooldown before re-enabling layout refreshes
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.isUserInteracting = false
            }
        }

        p.onResizeBegan = { [weak self] in
            self?.isUserInteracting = true
        }
        p.onResizeScaleChanged = { [weak self] newScale in
            guard let self = self else { return }
            self.settings.autoSyncMacDockSize = false
            self.settings.dockBarScale = newScale
            self.resizePanelInPlaceKeepingOrigin()
        }
        p.onResizeEnded = { [weak self] in
            guard let self = self else { return }
            self.resizePanelInPlaceKeepingOrigin()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.isUserInteracting = false
                self?.reposition(animated: false, forceSizeUpdate: true)
            }
        }

        p.onDoubleClickAlign = { [weak self] in
            self?.snapAndAlignToMacDock()
        }

        p.onRightClickMenu = { [weak self] event, view in
            self?.presentNativeContextMenu(event: event, in: view)
        }

        p.registerForDraggedTypes([.fileURL])
        p.onFileDragHoverChanged = { [weak self] hovering in
            Task { @MainActor [weak self] in
                self?.dropShelf.isDragHoveringDockBar = hovering
            }
        }
        p.onFilesDropped = { [weak self] urls in
            Task { @MainActor [weak self] in
                self?.onFilesDroppedOnDockBar?(urls)
            }
        }

        self.hostingController = hosting
        self.panel = p
    }

    // MARK: - Rock-Solid Native AppKit NSMenu (Never Closes on SwiftUI Telemetry Redraws!)

    private func makeActionItem(_ title: String, checked: Bool = false, action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, handler: action)
        item.state = checked ? .on : .off
        return item
    }

    private func presentNativeContextMenu(event: NSEvent, in view: NSView) {
        isUserInteracting = true
        defer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.isUserInteracting = false
                self?.reposition(animated: true, forceSizeUpdate: true)
            }
        }

        let menu = NSMenu(title: "True Mac")
        menu.autoenablesItems = false

        menu.addItem(makeActionItem("Canh thẳng hàng với Dock macOS (Double-Click)") { [weak self] in
            self?.snapAndAlignToMacDock()
        })
        menu.addItem(.separator())

        menu.addItem(makeActionItem("Mở bảng điều khiển True Mac") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.overview, v)
        })
        menu.addItem(makeActionItem("Quét & Dọn dẹp SSD / Đo tốc độ ổ cứng") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.storage, v)
        })
        menu.addItem(makeActionItem("Ngăn chứa tạm (Kéo thả file)") { [weak self] in
            self?.onToggleDropShelf?()
        })
        menu.addItem(makeActionItem("QR Remote & Truyền file LAN") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.remote, v)
        })

        // Quick-Run Terminal Commands Submenu (1-click run any saved command!)
        let termParent = NSMenuItem(title: "Chạy nhanh lệnh Terminal", action: nil, keyEquivalent: "")
        let termMenu = NSMenu(title: "Chạy nhanh lệnh Terminal")
        let savedCmds = terminalCommands.sortedCommands
        if savedCmds.isEmpty {
            let emptyItem = NSMenuItem(title: "(Chưa có lệnh nào được lưu)", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            termMenu.addItem(emptyItem)
        } else {
            for cmd in savedCmds {
                let prefix = cmd.isPinned ? "★ " : "▶ "
                termMenu.addItem(makeActionItem("\(prefix)\(cmd.name)") { [weak self] in
                    self?.terminalCommands.runCommand(cmd)
                })
            }
        }
        termMenu.addItem(.separator())
        termMenu.addItem(makeActionItem("Quản lý danh sách lệnh Terminal...") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.terminal, v)
        })
        termParent.submenu = termMenu
        menu.addItem(termParent)
        menu.addItem(makeActionItem("Đổi độ phân giải / Flexible HiDPI / BlackOut") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.display, v)
        })
        if displayManager.displays.count > 1 || !displayManager.blackedOutDisplays.isEmpty {
            let boParent = NSMenuItem(title: "Tắt / Bật màn hình (BlackOut)", action: nil, keyEquivalent: "")
            let boMenu = NSMenu(title: "BlackOut")
            for d in displayManager.displays {
                let item = makeActionItem("Tắt tín hiệu: \(d.name)\(d.isMain ? " (Main)" : "")") { [weak self] in
                    self?.displayManager.blackOutDisplay(d)
                }
                item.isEnabled = displayManager.displays.count > 1
                boMenu.addItem(item)
            }
            if !displayManager.blackedOutDisplays.isEmpty {
                boMenu.addItem(.separator())
                for off in displayManager.blackedOutDisplays {
                    boMenu.addItem(makeActionItem("Bật lại: \(off.name)") { [weak self] in
                        self?.displayManager.restoreBlackedOutDisplay(off)
                    })
                }
            }
            boMenu.addItem(.separator())
            boMenu.addItem(makeActionItem("Bật lại tất cả màn hình (⌃⌥⌘0)") { [weak self] in
                self?.displayManager.turnAllDisplaysOn()
            })
            boParent.submenu = boMenu
            menu.addItem(boParent)
        }
        menu.addItem(makeActionItem("Điều khiển Quạt & Nhiệt độ") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.fan, v)
        })
        menu.addItem(makeActionItem("Bộ gõ Tiếng Việt (Simple Telex)") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.input, v)
        })
        menu.addItem(.separator())

        // Submenu 1: Granular per-metric toggles
        let metricsParent = NSMenuItem(title: "Bật / Tắt từng thông số", action: nil, keyEquivalent: "")
        let metricsMenu = NSMenu(title: "Bật / Tắt từng thông số")
        metricsMenu.addItem(makeActionItem("%CPU (tổng các nhân)", checked: settings.showCPUInMenuBar) { [weak self] in self?.settings.showCPUInMenuBar.toggle() })
        metricsMenu.addItem(makeActionItem("%GPU (tổng các nhân)", checked: settings.showGPUInMenuBar) { [weak self] in self?.settings.showGPUInMenuBar.toggle() })
        metricsMenu.addItem(makeActionItem("%RAM", checked: settings.showRAMInMenuBar) { [weak self] in self?.settings.showRAMInMenuBar.toggle() })
        metricsMenu.addItem(makeActionItem("Ổ cứng trống (SSD)", checked: settings.showDiskInMenuBar) { [weak self] in self?.settings.showDiskInMenuBar.toggle() })
        metricsMenu.addItem(.separator())
        metricsMenu.addItem(makeActionItem("Nhiệt độ CPU/GPU (°C)", checked: settings.showTempInMenuBar) { [weak self] in self?.settings.showTempInMenuBar.toggle() })
        metricsMenu.addItem(makeActionItem("Tốc độ quạt (RPM)", checked: settings.showFanInMenuBar) { [weak self] in self?.settings.showFanInMenuBar.toggle() })
        metricsMenu.addItem(.separator())
        metricsMenu.addItem(makeActionItem("Độ phân giải & HiDPI", checked: settings.showDisplayRes) { [weak self] in self?.settings.showDisplayRes.toggle() })
        metricsMenu.addItem(makeActionItem("Tần số quét (Hz)", checked: settings.showDisplayRefresh) { [weak self] in self?.settings.showDisplayRefresh.toggle() })
        metricsMenu.addItem(makeActionItem("Mã hóa màu & Bit (RGB/YCbCr)", checked: settings.showDisplayColorBit) { [weak self] in self?.settings.showDisplayColorBit.toggle() })
        metricsMenu.addItem(makeActionItem("Color Profile (ICC)", checked: settings.showDisplayProfile) { [weak self] in self?.settings.showDisplayProfile.toggle() })
        metricsMenu.addItem(.separator())
        metricsMenu.addItem(makeActionItem("Nút bộ gõ VI / EN", checked: settings.showInputIndicator) { [weak self] in self?.settings.showInputIndicator.toggle() })
        metricsMenu.addItem(makeActionItem("Ngăn chứa tạm (Kéo thả file)", checked: settings.showShelfInDockBar) { [weak self] in self?.settings.showShelfInDockBar.toggle() })
        metricsMenu.addItem(makeActionItem("Nút Lệnh Terminal (>_)", checked: settings.showTerminalInDockBar) { [weak self] in self?.settings.showTerminalInDockBar.toggle() })
        metricsMenu.addItem(makeActionItem("Nút QR Remote & LAN", checked: settings.showRemoteInDockBar) { [weak self] in self?.settings.showRemoteInDockBar.toggle() })
        metricsMenu.addItem(makeActionItem("Đồng hồ", checked: settings.showClockInDockBar) { [weak self] in self?.settings.showClockInDockBar.toggle() })
        metricsMenu.addItem(makeActionItem("Ngày tháng", checked: settings.showClockDate) { [weak self] in self?.settings.showClockDate.toggle() })
        metricsMenu.addItem(makeActionItem("Hiển thị giây (:ss)", checked: settings.showClockSeconds) { [weak self] in self?.settings.showClockSeconds.toggle() })
        metricsParent.submenu = metricsMenu
        menu.addItem(metricsParent)

        // Submenu 2: Scale presets + Auto-sync with macOS Dock
        let scalePct = Int((settings.dockBarScale * 100).rounded())
        let scaleTitle = settings.autoSyncMacDockSize ? "Kích thước Dock Bar (Tự động \(scalePct)%)" : "Kích thước Dock Bar (\(scalePct)%)"
        let scaleParent = NSMenuItem(title: scaleTitle, action: nil, keyEquivalent: "")
        let scaleMenu = NSMenu(title: "Kích thước Dock Bar")
        scaleMenu.addItem(makeActionItem("Tự động scale theo kích thước Dock macOS", checked: settings.autoSyncMacDockSize) { [weak self] in
            guard let self = self else { return }
            self.settings.autoSyncMacDockSize.toggle()
            if self.settings.autoSyncMacDockSize {
                _ = self.syncSizeWithMacDockIfNeeded(force: true)
                DispatchQueue.main.async { [weak self] in
                    self?.reposition(animated: true, forceSizeUpdate: true)
                }
            }
        })
        scaleMenu.addItem(.separator())
        for val in [0.70, 0.85, 1.00, 1.15, 1.30, 1.50, 1.80] {
            let label = "\(Int((val * 100).rounded()))%\(val == 1.0 ? " (Mặc định)" : "")"
            scaleMenu.addItem(makeActionItem(label, checked: !settings.autoSyncMacDockSize && abs(settings.dockBarScale - val) < 0.03) { [weak self] in
                guard let self = self else { return }
                self.settings.autoSyncMacDockSize = false
                self.settings.dockBarHeight = Self.referenceDockBarHeight
                self.settings.dockBarScale = val
            })
        }
        scaleParent.submenu = scaleMenu
        menu.addItem(scaleParent)

        // Submenu 3: Glass Themes
        let themeParent = NSMenuItem(title: "Giao diện Dock Bar", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Giao diện Dock Bar")
        for t in DockBarTheme.allCases {
            themeMenu.addItem(makeActionItem(t.displayName, checked: settings.dockBarTheme == t) { [weak self] in
                self?.settings.dockBarTheme = t
            })
        }
        themeParent.submenu = themeMenu
        menu.addItem(themeParent)

        // Submenu 4: Placement
        let posParent = NSMenuItem(title: "Vị trí Dock Bar", action: nil, keyEquivalent: "")
        let posMenu = NSMenu(title: "Vị trí Dock Bar")
        for p in DockBarPlacement.allCases {
            posMenu.addItem(makeActionItem(p.displayName, checked: settings.dockBarPlacement == p) { [weak self] in
                self?.settings.dockBarPlacement = p
            })
        }
        posParent.submenu = posMenu
        menu.addItem(posParent)

        menu.addItem(.separator())
        menu.addItem(makeActionItem("Cài đặt True Mac...") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.settings, v)
        })
        menu.addItem(makeActionItem("Thông tin, Cập nhật & Donate") { [weak self] in
            guard let self = self, let v = self.panel?.contentView else { return }
            self.onSelectTab(.about, v)
        })
        menu.addItem(makeActionItem("Khởi động lại True Mac") { [weak self] in
            self?.vietnameseInput.relaunchApp()
        })
        menu.addItem(.separator())
        menu.addItem(makeActionItem("Thoát True Mac") {
            NSApplication.shared.terminate(nil)
        })

        // Keep menu active cleanly until user clicks an item or clicks outside
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    /// Measures the visual height of the native macOS Dock glass pill on `screen` (immune to magnification).
    /// Calibrated against live Sequoia/Tahoe Dock metrics: with `tilesize = 43` and a `63pt` Dock reserve band,
    /// the native Dock glass pill stands `59pt` tall floating `~4pt` above the bottom screen edge.
    private func measuredMacDockHeight(on screen: NSScreen) -> Double {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        let tile = (CFPreferencesCopyAppValue("tilesize" as CFString, "com.apple.dock" as CFString) as? NSNumber)?.doubleValue ?? 0

        let bottomBand = Double(max(0, screen.visibleFrame.minY - screen.frame.minY))
        if bottomBand >= 24.0 {
            if tile >= 14.0 {
                return min(132.0, max(30.0, min(bottomBand - 4.0, tile + 16.0).rounded()))
            }
            return min(132.0, max(30.0, (bottomBand - 4.0).rounded()))
        }
        // Fallback when macOS Dock is auto-hidden or on left/right edge
        if tile >= 14.0 {
            return min(132.0, max(30.0, (tile + 16.0).rounded()))
        }
        return Self.referenceDockBarHeight
    }

    private func stableDockRect(on screen: NSScreen) -> CGRect? {
        if let rect = queryNativeDockPillRect(on: screen), rect.width > rect.height {
            let magnificationEnabled = (CFPreferencesCopyAppValue("magnification" as CFString, "com.apple.dock" as CFString) as? Bool) ?? false
            if magnificationEnabled {
                let mouse = NSEvent.mouseLocation
                if rect.insetBy(dx: -32, dy: -36).contains(mouse),
                   let cached = lastStableDockRect,
                   screen.frame.insetBy(dx: -20, dy: -20).contains(CGPoint(x: cached.midX, y: cached.midY)) {
                    return cached
                }
            }
            lastStableDockRect = rect
            return rect
        }
        if let cached = lastStableDockRect,
           screen.frame.insetBy(dx: -20, dy: -20).contains(CGPoint(x: cached.midX, y: cached.midY)) {
            return cached
        }
        return nil
    }

    private func availableGlassWidth(on screen: NSScreen) -> Double {
        let scrFrame = screen.frame
        switch settings.dockBarPlacement {
        case .attachLeftOfDock:
            if let dockRect = stableDockRect(on: screen), dockRect.width > dockRect.height {
                return max(40.0, Double(dockRect.minX - scrFrame.minX) - 14.0)
            }
            return max(120.0, Double(scrFrame.width) - 24.0)
        case .attachRightOfDock:
            if let dockRect = stableDockRect(on: screen), dockRect.width > dockRect.height {
                return max(40.0, Double(scrFrame.maxX - dockRect.maxX) - 14.0)
            }
            return max(120.0, Double(scrFrame.width) - 24.0)
        case .bottomLeft, .bottomRight, .bottomCenter, .topRight, .freeFloating:
            return max(120.0, Double(scrFrame.width) - 24.0)
        }
    }

    /// Proportionally scales True Mac (`dockBarHeight = 52pt`, `dockBarScale = targetHeight / 52pt`)
    /// so both outer height and inner glyphs match the macOS Dock 1:1, and auto-shrinks cleanly
    /// if the macOS Dock expands and leaves less horizontal room beside it.
    @discardableResult
    private func syncSizeWithMacDockIfNeeded(force: Bool) -> Bool {
        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return false }

        let dockHeight = measuredMacDockHeight(on: screen)
        let desiredScale: Double
        if force || settings.autoSyncMacDockSize {
            desiredScale = min(2.40, max(0.35, (dockHeight / Self.referenceDockBarHeight * 1000.0).rounded() / 1000.0))
        } else {
            desiredScale = min(2.40, max(0.35, settings.dockBarScale))
        }

        // Check horizontal space left beside macOS Dock and auto-shrink if needed
        let currentScale = max(0.35, min(2.40, settings.dockBarScale))
        var currentGlassW: Double = 0
        if let hosting = hostingController {
            hosting.view.layoutSubtreeIfNeeded()
            let fw = Double(hosting.view.fittingSize.width) - 16.0
            if fw >= 60.0 {
                currentGlassW = fw
            }
        }
        if currentGlassW < 60.0, let p = panel, p.frame.width >= 80.0 {
            currentGlassW = Double(p.frame.width) - 16.0
        }

        var targetScale = desiredScale
        if currentGlassW >= 60.0 {
            let widthAt1x = currentGlassW / currentScale
            let availW = availableGlassWidth(on: screen)
            let fitScaleRaw = (availW / widthAt1x) * 0.985
            let fitScale = min(2.40, max(0.35, (fitScaleRaw * 1000.0).rounded() / 1000.0))
            if force || settings.autoSyncMacDockSize {
                targetScale = min(desiredScale, fitScale)
            } else if fitScale < currentScale - 0.015 {
                // Even in manual scale mode, avoid overlapping macOS Dock if it crowds the bar
                targetScale = fitScale
            }
        }

        guard force || settings.autoSyncMacDockSize || targetScale < currentScale - 0.015 else { return false }

        let needsUpdate = force
            || abs(lastSyncedMacDockHeight - dockHeight) >= 0.5
            || abs(settings.dockBarHeight - Self.referenceDockBarHeight) > 0.5
            || abs(settings.dockBarScale - targetScale) > 0.012

        guard needsUpdate else { return false }

        lastSyncedMacDockHeight = dockHeight
        settings.dockBarHeight = Self.referenceDockBarHeight
        settings.dockBarScale = targetScale
        return true
    }

    /// Auto-aligns height, proportional scale, and exact position neatly alongside the native macOS Dock,
    /// re-enabling automatic macOS Dock size sync and preserving whichever side (Left or Right) the bar is on!
    func snapAndAlignToMacDock() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        isUserInteracting = false

        let dockRect = stableDockRect(on: screen)

        // Preserve user's chosen side! Never jump from left to right when double-clicking.
        let currentPlacement = settings.dockBarPlacement
        let dockMidX = dockRect?.midX ?? screen.frame.midX
        let panelMidX = panel?.frame.midX ?? screen.frame.midX

        switch currentPlacement {
        case .bottomLeft:
            settings.dockBarPlacement = .bottomLeft
        case .bottomRight:
            settings.dockBarPlacement = .bottomRight
        case .attachLeftOfDock:
            settings.dockBarPlacement = .attachLeftOfDock
        case .attachRightOfDock:
            settings.dockBarPlacement = .attachRightOfDock
        case .bottomCenter, .topRight, .freeFloating:
            if panelMidX < dockMidX {
                settings.dockBarPlacement = .attachLeftOfDock
            } else {
                settings.dockBarPlacement = .attachRightOfDock
            }
        }

        // Re-enable live auto-sync and scale proportionally 1:1 with the current macOS Dock size & available space
        settings.autoSyncMacDockSize = true
        _ = syncSizeWithMacDockIfNeeded(force: true)

        // Allow SwiftUI 1 runloop tick to re-measure the newly scaled view before positioning
        DispatchQueue.main.async { [weak self] in
            self?.reposition(animated: true, forceSizeUpdate: true)
        }
    }

    private func resizePanelInPlaceKeepingOrigin() {
        guard let panel = panel, let hosting = hostingController else { return }
        hosting.view.layoutSubtreeIfNeeded()
        let fitting = hosting.view.fittingSize
        let newW = max(120, ceil(fitting.width))
        let newH = max(40, ceil(fitting.height))
        var frame = panel.frame
        frame.size = NSSize(width: newW, height: newH)
        panel.setFrame(frame, display: true)
    }

    private func startTrackingTimer() {
        trackingTimer?.invalidate()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isUserInteracting else { return }
                self.updateFullScreenVisibility()
                guard !self.isHiddenForFullScreen else { return }
                let sizeChanged = self.syncSizeWithMacDockIfNeeded(force: false)
                if sizeChanged {
                    DispatchQueue.main.async { [weak self] in
                        self?.reposition(animated: true, forceSizeUpdate: true)
                    }
                    return
                }
                let p = self.settings.dockBarPlacement
                if p == .attachRightOfDock || p == .attachLeftOfDock {
                    self.reposition(animated: true, forceSizeUpdate: false)
                }
            }
        }
        RunLoop.main.add(trackingTimer!, forMode: .common)
    }

    // MARK: - Automatic Full-Screen Hiding (Native Spaces + Borderless Video/Games)

    private func currentTargetScreen() -> NSScreen? {
        if settings.dockBarPlacement == .freeFloating,
           settings.dockBarFloatX >= -2000 && settings.dockBarFloatY >= -2000 && (settings.dockBarFloatX != -1 || settings.dockBarFloatY != -1) {
            let pt = CGPoint(x: CGFloat(settings.dockBarFloatX), y: CGFloat(settings.dockBarFloatY))
            if let matched = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -40, dy: -40).contains(pt) }) {
                return matched
            }
        }
        return panel?.screen ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func updateFullScreenVisibility() {
        guard let panel = panel, !isUserInteracting else { return }
        guard let screen = currentTargetScreen() else { return }

        let shouldHide = isFullScreenActive(on: screen)

        if shouldHide && !isHiddenForFullScreen {
            isHiddenForFullScreen = true
            onAutoHideForFullScreen?()
            onFullScreenVisibilityChanged?(true)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self = self, self.isHiddenForFullScreen else { return }
                    self.panel?.orderOut(nil)
                }
            })
        } else if !shouldHide && isHiddenForFullScreen {
            isHiddenForFullScreen = false
            _ = syncSizeWithMacDockIfNeeded(force: false)
            reposition(animated: false, forceSizeUpdate: true)
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            onFullScreenVisibilityChanged?(false)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = 1.0
            }
        }
    }

    /// Detects both native macOS Full-Screen Spaces (`AXFullScreen`) and borderless full-screen
    /// video/games on `targetScreen`, while ignoring Desktop clicks ("Click wallpaper to reveal desktop" /
    /// `WindowManager`), Finder Desktop, system overlays, and normal maximized desktop windows.
    private func isFullScreenActive(on targetScreen: NSScreen) -> Bool {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
        let myPID = ProcessInfo.processInfo.processIdentifier

        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return false
        }

        // Only regular user-facing apps can enter Full-Screen mode (never WindowManager, Dock, Wallpaper, Spotlight, etc.)
        guard frontApp.activationPolicy == .regular else {
            return false
        }

        let frontPID = frontApp.processIdentifier
        let isFinderFrontmost = (frontApp.bundleIdentifier == "com.apple.finder")

        // 1. Authoritative check: Accessibility `AXFullScreen` attribute on the frontmost app's focused/main window
        var axConfirmsStandardNonFullScreen = false
        if AXIsProcessTrusted() {
            let axApp = AXUIElementCreateApplication(frontPID)
            AXUIElementSetMessagingTimeout(axApp, 0.03)

            var focusedWinRef: CFTypeRef?
            var gotWin = AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &focusedWinRef) == .success
            if !gotWin {
                gotWin = AXUIElementCopyAttributeValue(axApp, kAXMainWindowAttribute as CFString, &focusedWinRef) == .success
            }

            if gotWin, let winRef = focusedWinRef {
                let axWin = winRef as! AXUIElement
                AXUIElementSetMessagingTimeout(axWin, 0.03)

                var subroleRef: CFTypeRef?
                let subrole = (AXUIElementCopyAttributeValue(axWin, kAXSubroleAttribute as CFString, &subroleRef) == .success)
                    ? (subroleRef as? String)
                    : nil

                var fsRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(axWin, "AXFullScreen" as CFString, &fsRef) == .success,
                   let isFS = fsRef as? Bool {
                    if isFS {
                        // For Finder, ensure it's a real Finder window, never the Desktop surface
                        if !isFinderFrontmost || subrole == (kAXStandardWindowSubrole as String) {
                            if isAXWindow(axWin, on: targetScreen, primaryHeight: primaryHeight) {
                                return true
                            }
                        }
                    } else if subrole == (kAXStandardWindowSubrole as String) {
                        axConfirmsStandardNonFullScreen = true
                    }
                }
            }
        }

        // Clicking the Desktop activates Finder — never treat Finder Desktop or WindowManager scrim as Full-Screen.
        // (Real Finder windows in native Full-Screen Space are already caught by `AXFullScreen == true` above.)
        if isFinderFrontmost {
            return false
        }

        // 2. CGWindow check (strictly scoped to the active frontmost regular app):
        // Catches borderless full-screen video players, Keynote presentations, and games,
        // while never false-triggering on WindowManager ("Click wallpaper to reveal desktop"), Dock, or Wallpaper.
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        let targetFrame = targetScreen.frame
        let desktopReservesBars = (targetFrame.height - targetScreen.visibleFrame.height) >= 20.0

        for info in windowList {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == frontPID,
                  ownerPID != myPID else { continue }

            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            if alpha <= 0.05 { continue }

            let layer = (info[kCGWindowLayer as String] as? Int) ?? 0
            // Ignore desktop wallpaper layers (negative) and very high transient overlays/cursors (>= 1000)
            if layer < 0 || layer >= 1000 { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgBounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }

            // Convert Quartz global coordinates (top-left origin) to AppKit coordinates (bottom-left origin)
            let appKitRect = CGRect(
                x: cgBounds.origin.x,
                y: primaryHeight - cgBounds.origin.y - cgBounds.height,
                width: cgBounds.width,
                height: cgBounds.height
            )

            let coversWidth = appKitRect.width >= targetFrame.width - 2.0
            let coversHeight = appKitRect.height >= targetFrame.height - 2.0
            let centerPoint = CGPoint(x: appKitRect.midX, y: appKitRect.midY)
            let onTargetScreen = targetFrame.insetBy(dx: -4, dy: -4).contains(centerPoint)

            guard coversWidth && coversHeight && onTargetScreen else { continue }

            // Elevated full-screen layer owned by the active regular app (games, video players, presentations)
            if layer > 0 {
                return true
            }

            // Layer 0 window of the active regular app covering 100% of display (including over Dock/Menu Bar)
            if desktopReservesBars {
                return true
            }

            // If user has BOTH Menu Bar Auto-Hide and Dock Auto-Hide enabled, `visibleFrame == frame`
            // even on a normal Desktop Space: don't hide for a standard non-fullscreen maximized window.
            if !axConfirmsStandardNonFullScreen {
                return true
            }
        }

        return false
    }

    private func isAXWindow(_ axWin: AXUIElement, on targetScreen: NSScreen, primaryHeight: CGFloat) -> Bool {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axWin, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(axWin, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            // If bounds cannot be queried, assume current screen on single-display setups
            return NSScreen.screens.count <= 1 || targetScreen == NSScreen.main
        }
        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &axPos)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &axSize)
        let appKitCenter = CGPoint(
            x: axPos.x + axSize.width / 2.0,
            y: primaryHeight - axPos.y - axSize.height / 2.0
        )
        return targetScreen.frame.insetBy(dx: -20, dy: -20).contains(appKitCenter)
    }

    // MARK: - Live Positioning & Sizing
    private func reposition(animated: Bool, forceSizeUpdate: Bool) {
        guard !isUserInteracting, !isHiddenForFullScreen, let panel = panel, let hosting = hostingController else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }

        hosting.view.layoutSubtreeIfNeeded()
        let fitting = hosting.view.fittingSize
        let measuredW = max(120, ceil(fitting.width))
        let measuredH = max(28, ceil(fitting.height))

        let panelW = (forceSizeUpdate || abs(panel.frame.width - measuredW) > 2.0) ? measuredW : panel.frame.width
        let panelH = (forceSizeUpdate || abs(panel.frame.height - measuredH) > 2.0) ? measuredH : panel.frame.height

        let shadowInset: CGFloat = 8.0
        let scrFrame = screen.frame
        let visFrame = screen.visibleFrame
        let bottomBand = Double(max(0, visFrame.minY - scrFrame.minY))
        let dockPillHeight = measuredMacDockHeight(on: screen)
        let visualGlassHeight = Double(panelH - shadowInset * 2.0)
        // Native macOS Dock glass floats ~4-4.5pt above the bottom display edge.
        // Center True Mac vertically on the macOS Dock pill so even auto-shrunken bars stay vertically aligned 1:1.
        let dockPillBottomMargin: CGFloat = bottomBand >= 24.0
            ? CGFloat(max(4.0, min(5.5, bottomBand - dockPillHeight)))
            : 4.5
        let dockCenterY: CGFloat = scrFrame.minY + dockPillBottomMargin + CGFloat(dockPillHeight) / 2.0
        let defaultBaselineY: CGFloat = dockCenterY - CGFloat(visualGlassHeight) / 2.0 - shadowInset

        var targetOrigin = CGPoint(x: scrFrame.maxX - panelW - 10 + shadowInset, y: defaultBaselineY)

        switch settings.dockBarPlacement {
        case .attachRightOfDock:
            if let dockRect = stableDockRect(on: screen), dockRect.width > dockRect.height {
                let desiredX = dockRect.maxX + 8.0 - shadowInset
                let maxAllowedX = scrFrame.maxX - panelW - 6.0 + shadowInset
                let finalX = min(desiredX, maxAllowedX)
                targetOrigin = CGPoint(x: finalX, y: defaultBaselineY)
            } else {
                targetOrigin = CGPoint(x: scrFrame.maxX - panelW - 12 + shadowInset, y: defaultBaselineY)
            }

        case .attachLeftOfDock:
            if let dockRect = stableDockRect(on: screen), dockRect.width > dockRect.height {
                let desiredX = dockRect.minX - panelW - 8.0 + shadowInset
                let minAllowedX = scrFrame.minX + 6.0 - shadowInset
                let finalX = max(desiredX, minAllowedX)
                targetOrigin = CGPoint(x: finalX, y: defaultBaselineY)
            } else {
                targetOrigin = CGPoint(x: scrFrame.minX + 12 - shadowInset, y: defaultBaselineY)
            }

        case .bottomCenter:
            targetOrigin = CGPoint(x: scrFrame.midX - panelW / 2.0, y: defaultBaselineY)

        case .bottomRight:
            targetOrigin = CGPoint(x: scrFrame.maxX - panelW - 12 + shadowInset, y: defaultBaselineY)

        case .bottomLeft:
            targetOrigin = CGPoint(x: scrFrame.minX + 12 - shadowInset, y: defaultBaselineY)

        case .topRight:
            let topY = visFrame.maxY - panelH - 6 + shadowInset
            targetOrigin = CGPoint(x: scrFrame.maxX - panelW - 12 + shadowInset, y: topY)

        case .freeFloating:
            if settings.dockBarFloatX >= -2000 && settings.dockBarFloatY >= -2000 && (settings.dockBarFloatX != -1 || settings.dockBarFloatY != -1) {
                let desired = CGPoint(x: CGFloat(settings.dockBarFloatX), y: CGFloat(settings.dockBarFloatY))
                // Clamp gently against the screen containing this point (multi-monitor safe!)
                let targetScreen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -40, dy: -40).contains(desired) }) ?? screen
                let fx = min(targetScreen.frame.maxX - panelW + shadowInset, max(targetScreen.frame.minX - shadowInset, desired.x))
                let fy = min(targetScreen.frame.maxY - panelH + shadowInset, max(targetScreen.frame.minY - shadowInset, desired.y))
                targetOrigin = CGPoint(x: fx, y: fy)
            } else {
                targetOrigin = CGPoint(x: scrFrame.maxX - panelW - 24, y: defaultBaselineY)
            }
        }

        let targetFrame = NSRect(origin: targetOrigin, size: NSSize(width: panelW, height: panelH))
        let delta = abs(panel.frame.origin.x - targetFrame.origin.x)
            + abs(panel.frame.origin.y - targetFrame.origin.y)
            + abs(panel.frame.width - targetFrame.width)
            + abs(panel.frame.height - targetFrame.height)

        guard delta > 1.5 else { return }

        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.setFrame(targetFrame, display: true)
        }
    }

    private func queryNativeDockPillRect(on screen: NSScreen) -> CGRect? {
        guard AXIsProcessTrusted(),
              let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return nil
        }

        let axDock = AXUIElementCreateApplication(dockApp.processIdentifier)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axDock, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }

        for child in children {
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef)
            guard (roleRef as? String) == kAXListRole as String else { continue }

            var posRef: CFTypeRef?
            var sizeRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(child, kAXPositionAttribute as CFString, &posRef) == .success,
                  AXUIElementCopyAttributeValue(child, kAXSizeAttribute as CFString, &sizeRef) == .success,
                  let posVal = posRef, let sizeVal = sizeRef else {
                continue
            }

            var axPos = CGPoint.zero
            var axSize = CGSize.zero
            AXValueGetValue(posVal as! AXValue, .cgPoint, &axPos)
            AXValueGetValue(sizeVal as! AXValue, .cgSize, &axSize)

            guard axSize.width > 40 && axSize.height > 20 else { continue }

            let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
            let appKitY = primaryHeight - axPos.y - axSize.height
            return CGRect(x: axPos.x, y: appKitY, width: axSize.width, height: axSize.height)
        }
        return nil
    }
}

@MainActor
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invokeHandler), keyEquivalent: "")
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invokeHandler() {
        handler()
    }
}
