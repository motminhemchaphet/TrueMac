import Foundation
import AppKit
import QuartzCore
import SwiftUI
@preconcurrency import ApplicationServices

/// Custom borderless non-activating NSPanel supporting click, free-float drag, right-edge resize,
/// double-click snap-to-Dock, right-click context menu, and native file drag-and-drop.
private final class DraggableDockPanel: NSPanel, NSDraggingDestination {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var currentScaleProvider: (() -> Double)?
    var isVerticalProvider: (() -> Bool)?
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
            let isVert = isVerticalProvider?() ?? false
            let overResize = isVert
                ? (loc.y >= 0 && loc.y <= resizeEdgeWidth)
                : (loc.x >= self.frame.width - resizeEdgeWidth && loc.x <= self.frame.width)
            if overResize != isCursorResizing {
                isCursorResizing = overResize
                if overResize {
                    (isVert ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            super.sendEvent(event)

        case .leftMouseDown:
            if event.clickCount == 2 {
                mode = .doubleClickSwallow
                onDoubleClickAlign?()
                return
            }
            let locInWin = event.locationInWindow
            let isVert = isVerticalProvider?() ?? false
            mouseDownScreenPoint = NSEvent.mouseLocation
            mouseDownWindowOrigin = self.frame.origin

            let hitResize = isVert
                ? (locInWin.y >= 0 && locInWin.y <= resizeEdgeWidth)
                : (locInWin.x >= self.frame.width - resizeEdgeWidth)
            if hitResize {
                mode = .potentialResize
                resizeStartScale = currentScaleProvider?() ?? 1.0
                (isVert ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
                return
            } else {
                mode = .potentialDrag
                super.sendEvent(event)
            }

        case .leftMouseDragged:
            let currentPt = NSEvent.mouseLocation
            let dx = currentPt.x - mouseDownScreenPoint.x
            let dy = currentPt.y - mouseDownScreenPoint.y
            let isVert = isVerticalProvider?() ?? false
            let dragDelta = isVert ? -dy : dx

            switch mode {
            case .doubleClickSwallow:
                return
            case .potentialResize:
                if abs(dragDelta) >= 3.0 {
                    mode = .resizing
                    onResizeBegan?()
                    let rawScale = resizeStartScale + Double(dragDelta) / 260.0
                    let clamped = min(2.40, max(0.35, (rawScale * 100).rounded() / 100.0))
                    onResizeScaleChanged?(clamped)
                    (isVert ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
                }
                return
            case .resizing:
                let rawScale = resizeStartScale + Double(dragDelta) / 260.0
                let clamped = min(2.40, max(0.35, (rawScale * 100).rounded() / 100.0))
                onResizeScaleChanged?(clamped)
                (isVert ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set()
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
            case .resizing, .potentialResize:
                onResizeEnded?()
                return
            case .dragging:
                onDragEnded?(self.frame.origin)
                return
            case .potentialDrag, .none:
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
        var newOrigin = CGPoint(x: mouseDownWindowOrigin.x + dx, y: mouseDownWindowOrigin.y + dy)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? self.screen ?? NSScreen.main {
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

    // MARK: - Native File Drop Support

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

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onFileDragHoverChanged?(false)
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: opts) as? [URL], !urls.isEmpty else {
            return false
        }
        onFilesDropped?(urls)
        return true
    }
}

private enum MacDockEdge {
    case bottom
    case left
    case right
    case top
}

/// Manages TWO synchronized Liquid Glass Dock Extension Bars (Left Dock & Right Dock),
/// supporting swap, per-item customization, auto-shrink to fit available space,
/// full-screen hiding, and all macOS Dock orientations (Bottom / Left / Right / Top).
@MainActor
final class DockBarPanelController: NSObject {
    private final class SlotPanelHolder {
        let slot: DockSlot
        var panel: DraggableDockPanel?
        var hostingController: NSHostingController<DockBarView>?
        var velocityX: Double = 0
        var velocityY: Double = 0
        var cached1xWidth: Double = 0
        var cached1xHeight: Double = 0
        var lastScaleSetAt: CFAbsoluteTime = 0

        init(slot: DockSlot) {
            self.slot = slot
        }
    }

    private let leftHolder = SlotPanelHolder(slot: .left)
    private let rightHolder = SlotPanelHolder(slot: .right)
    private let layoutState = DockBarLayoutState()
    private let axDockReader = AXDockReader()

    nonisolated(unsafe) private var trackingTimer: Timer?
    nonisolated(unsafe) private var hoverDisplayLink: CADisplayLink?
    nonisolated(unsafe) private var mouseMovedMonitor: Any?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var activeSpaceObserver: NSObjectProtocol?
    nonisolated(unsafe) private var activeAppObserver: NSObjectProtocol?

    private var isUserInteracting: Bool = false
    private var isHiddenForFullScreen: Bool = false
    private var lastSyncedMacDockThickness: Double = 0
    private var lastStableDockRect: CGRect?
    private var cachedDockEdge: MacDockEdge = .bottom
    private var cachedDockThickness: Double = 52.0
    private var cachedDockPID: pid_t = 0
    private var cachedAXDockList: AXUIElement?
    private var cachedFirstDockItem: AXUIElement?
    private var cachedLastDockItem: AXUIElement?
    private var hoverTrackDeadline: TimeInterval = 0
    private var lastDisplayLinkTime: CFTimeInterval = 0
    private static let referenceDockBarHeight: Double = 52.0

    var onAutoHideForFullScreen: (() -> Void)?
    var onFullScreenVisibilityChanged: ((Bool) -> Void)?
    var onToggleDropShelf: (() -> Void)?
    var onFilesDroppedOnDockBar: (([URL]) -> Void)?

    /// Returns the panel frame that currently hosts the Drop Shelf (for anchored Drop Shelf popup).
    var panelFrame: NSRect? {
        if settings.assignment(for: .shelf) == .right, let rf = rightHolder.panel?.frame, rightHolder.panel?.isVisible == true {
            return rf
        }
        if let lf = leftHolder.panel?.frame, leftHolder.panel?.isVisible == true {
            return lf
        }
        return rightHolder.panel?.frame
    }

    var preferredPopoverEdge: NSRectEdge {
        if layoutState.isVertical {
            return cachedDockEdge == .right ? .minX : .maxX
        }
        if settings.dockPairPlacement == .topCorners || cachedDockEdge == .top {
            return .minY
        }
        return .maxY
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
                self.cachedAXDockList = nil
                self.cachedFirstDockItem = nil
                self.cachedLastDockItem = nil
                self.axDockReader.invalidateCache()
                _ = self.syncSizeWithMacDockIfNeeded(force: false)
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    _ = self.syncSizeWithMacDockIfNeeded(force: false)
                    DispatchQueue.main.async { [weak self] in
                        self?.reposition(animated: true, forceSizeUpdate: true)
                    }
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
        hoverDisplayLink?.invalidate()
        axDockReader.stopPolling()
        if let mon = mouseMovedMonitor { NSEvent.removeMonitor(mon) }
        if let obs = screenObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = activeSpaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(obs) }
        if let obs = activeAppObserver { NSWorkspace.shared.notificationCenter.removeObserver(obs) }
    }

    private var allHolders: [SlotPanelHolder] {
        [leftHolder, rightHolder]
    }

    private func holder(for slot: DockSlot) -> SlotPanelHolder {
        slot == .left ? leftHolder : rightHolder
    }

    private func shouldShowSlot(_ slot: DockSlot) -> Bool {
        if slot == .left {
            // Left panel always displays if it has modules, OR as compact launcher when both slots are empty
            return true
        }
        return settings.dockDualModeEnabled && !settings.visibleModules(for: .right).isEmpty
    }

    func updateVisibility() {
        show()
    }

    func show() {
        for h in allHolders where h.panel == nil {
            createPanel(for: h)
        }

        _ = syncSizeWithMacDockIfNeeded(force: false)
        startTrackingTimer()

        if let screen = currentTargetScreen(), isFullScreenActive(on: screen) {
            isHiddenForFullScreen = true
            for h in allHolders {
                h.panel?.alphaValue = 0.0
                h.panel?.orderOut(nil)
            }
            return
        }

        isHiddenForFullScreen = false
        reposition(animated: false, forceSizeUpdate: true)
        for h in allHolders {
            if shouldShowSlot(h.slot) {
                h.panel?.alphaValue = 1.0
                h.panel?.orderFrontRegardless()
            } else {
                h.panel?.orderOut(nil)
            }
        }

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
        hoverDisplayLink?.invalidate()
        hoverDisplayLink = nil
        axDockReader.stopPolling()
        if let mon = mouseMovedMonitor {
            NSEvent.removeMonitor(mon)
            mouseMovedMonitor = nil
        }
        isHiddenForFullScreen = false
        for h in allHolders {
            h.panel?.alphaValue = 1.0
            h.panel?.orderOut(nil)
        }
    }

    func refreshLayout(animated: Bool = true) {
        guard !isUserInteracting, !isHiddenForFullScreen else { return }
        for h in allHolders {
            h.cached1xWidth = 0
            h.cached1xHeight = 0
            if shouldShowSlot(h.slot) {
                if h.panel == nil { createPanel(for: h) }
                if h.panel?.isVisible == false {
                    h.panel?.alphaValue = 1.0
                    h.panel?.orderFrontRegardless()
                }
            } else {
                h.panel?.orderOut(nil)
            }
        }

        _ = syncSizeWithMacDockIfNeeded(force: false)
        DispatchQueue.main.async { [weak self] in
            self?.reposition(animated: animated, forceSizeUpdate: true)
        }
    }

    private func createPanel(for holder: SlotPanelHolder) {
        let slot = holder.slot
        let rootView = DockBarView(
            slot: slot,
            layoutState: layoutState,
            settings: settings,
            systemMonitor: systemMonitor,
            thermalFan: thermalFan,
            displayManager: displayManager,
            vietnameseInput: vietnameseInput,
            dropShelf: dropShelf,
            remoteService: remoteService,
            onSelectTab: { [weak self] tab in
                guard let self = self, let view = self.holder(for: slot).panel?.contentView else { return }
                self.onSelectTab(tab, view)
            },
            onOpenProcesses: { [weak self] kind in
                guard let self = self, let view = self.holder(for: slot).panel?.contentView else { return }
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
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 62),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .statusBar
        // Omit `.fullScreenAuxiliary` so macOS hides panels in native Full-Screen Spaces like the Dock
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.acceptsMouseMovedEvents = true
        p.isMovableByWindowBackground = false
        p.contentViewController = hosting

        p.currentScaleProvider = { [weak self] in
            guard let self = self else { return 1.0 }
            return min(self.settings.dockBarScale, self.layoutState.maxScale(for: slot))
        }
        p.isVerticalProvider = { [weak self] in
            self?.layoutState.isVertical ?? false
        }

        p.onDragBegan = { [weak self] in
            guard let self = self else { return }
            self.isUserInteracting = true
            // Snapshot both current panel origins before switching to free-floating so the other dock stays put
            if self.settings.dockPairPlacement != .freeFloating {
                for otherSlot in DockSlot.allCases {
                    if let f = self.holder(for: otherSlot).panel?.frame {
                        self.settings.setFloatPoint(f.origin, for: otherSlot)
                    }
                }
                self.settings.dockPairPlacement = .freeFloating
            }
        }
        p.onDragMoved = { [weak self] pt in
            self?.settings.setFloatPoint(pt, for: slot)
        }
        p.onDragEnded = { [weak self] newOrigin in
            guard let self = self else { return }
            self.settings.setFloatPoint(newOrigin, for: slot)
            self.settings.dockPairPlacement = .freeFloating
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
            self.layoutState.setMaxScale(2.40, for: .left)
            self.layoutState.setMaxScale(2.40, for: .right)
            self.settings.dockBarScale = newScale
            self.resizePanelsInPlaceKeepingOrigin()
        }
        p.onResizeEnded = { [weak self] in
            guard let self = self else { return }
            self.resizePanelsInPlaceKeepingOrigin()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.isUserInteracting = false
                _ = self?.syncSizeWithMacDockIfNeeded(force: false)
                self?.reposition(animated: false, forceSizeUpdate: true)
            }
        }

        p.onDoubleClickAlign = { [weak self] in
            self?.snapAndAlignToMacDock()
        }

        p.onRightClickMenu = { [weak self] event, view in
            self?.presentNativeContextMenu(event: event, in: view, sourceSlot: slot)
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

        holder.hostingController = hosting
        holder.panel = p
    }

    // MARK: - Native AppKit NSMenu

    private func makeActionItem(_ title: String, checked: Bool = false, action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, handler: action)
        item.state = checked ? .on : .off
        return item
    }

    private func presentNativeContextMenu(event: NSEvent, in view: NSView, sourceSlot: DockSlot) {
        isUserInteracting = true
        defer {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.isUserInteracting = false
                self?.reposition(animated: true, forceSizeUpdate: true)
            }
        }

        let menu = NSMenu(title: "True Mac")
        menu.addItem(makeActionItem("⇄ Đổi chỗ 2 Dock (Trái ↔ Phải)") { [weak self] in
            self?.settings.swapLeftAndRightDocks()
        })
        menu.addItem(makeActionItem("Canh thẳng hàng với Dock macOS (Double-Click)") { [weak self] in
            self?.snapAndAlignToMacDock()
        })
        menu.addItem(.separator())

        menu.addItem(makeActionItem("Mở bảng điều khiển True Mac") { [weak self] in
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.overview, v)
        })
        menu.addItem(makeActionItem("Quét & Dọn dẹp SSD / Đo tốc độ ổ cứng") { [weak self] in
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.storage, v)
        })
        menu.addItem(makeActionItem("Ngăn chứa tạm (Kéo thả file)") { [weak self] in
            self?.onToggleDropShelf?()
        })
        menu.addItem(makeActionItem("QR Remote & Truyền file LAN") { [weak self] in
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.remote, v)
        })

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
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.terminal, v)
        })
        termParent.submenu = termMenu
        menu.addItem(termParent)

        menu.addItem(makeActionItem("Đổi độ phân giải / Flexible HiDPI / BlackOut") { [weak self] in
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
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
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.fan, v)
        })
        menu.addItem(makeActionItem("Bộ gõ Tiếng Việt (Simple Telex)") { [weak self] in
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.input, v)
        })
        menu.addItem(.separator())

        // Submenu: Customize Left / Right Dock items per module
        let customParent = NSMenuItem(title: "Tuỳ chỉnh mục Dock Trái / Phải", action: nil, keyEquivalent: "")
        let customMenu = NSMenu(title: "Tuỳ chỉnh mục Dock")
        customMenu.addItem(makeActionItem("Chia 2 Dock (Trái & Phải)", checked: settings.dockDualModeEnabled) { [weak self] in
            self?.settings.dockDualModeEnabled.toggle()
        })
        customMenu.addItem(makeActionItem("⇄ Đổi chỗ Trái ↔ Phải") { [weak self] in
            self?.settings.swapLeftAndRightDocks()
        })
        customMenu.addItem(.separator())
        for mod in DockModuleID.allCases {
            let curSide = settings.assignment(for: mod)
            let modItem = NSMenuItem(title: "\(mod.displayName)  [\(curSide.shortLabel)]", action: nil, keyEquivalent: "")
            let modSub = NSMenu(title: mod.displayName)
            for side in DockSideAssignment.allCases {
                modSub.addItem(makeActionItem(side.shortLabel, checked: curSide == side) { [weak self] in
                    self?.settings.setModule(mod, side: side)
                })
            }
            modItem.submenu = modSub
            customMenu.addItem(modItem)
        }
        customMenu.addItem(.separator())
        customMenu.addItem(makeActionItem("Khôi phục mặc định 2 Dock") { [weak self] in
            self?.settings.resetDockModulesToDefault()
        })
        customParent.submenu = customMenu
        menu.addItem(customParent)

        // Submenu: Scale presets + Auto-sync
        let scalePct = Int((settings.dockBarScale * 100).rounded())
        let scaleTitle = settings.autoSyncMacDockSize ? "Kích thước 2 Dock (Tự động \(scalePct)%)" : "Kích thước 2 Dock (\(scalePct)%)"
        let scaleParent = NSMenuItem(title: scaleTitle, action: nil, keyEquivalent: "")
        let scaleMenu = NSMenu(title: "Kích thước 2 Dock")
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

        // Submenu: Glass Themes
        let themeParent = NSMenuItem(title: "Giao diện Dock Bar", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Giao diện Dock Bar")
        for t in DockBarTheme.allCases {
            themeMenu.addItem(makeActionItem(t.displayName, checked: settings.dockBarTheme == t) { [weak self] in
                self?.settings.dockBarTheme = t
            })
        }
        themeParent.submenu = themeMenu
        menu.addItem(themeParent)

        // Submenu: Dual Dock Placement
        let posParent = NSMenuItem(title: "Vị trí đặt 2 Dock", action: nil, keyEquivalent: "")
        let posMenu = NSMenu(title: "Vị trí đặt 2 Dock")
        for p in DockPairPlacementMode.allCases {
            posMenu.addItem(makeActionItem(p.displayName, checked: settings.dockPairPlacement == p) { [weak self] in
                self?.settings.dockPairPlacement = p
            })
        }
        posParent.submenu = posMenu
        menu.addItem(posParent)

        menu.addItem(.separator())
        menu.addItem(makeActionItem("Cài đặt bố cục 2 Dock & True Mac...") { [weak self] in
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.settings, v)
        })
        menu.addItem(makeActionItem("Thông tin, Cập nhật & Donate") { [weak self] in
            guard let self = self, let v = self.holder(for: sourceSlot).panel?.contentView ?? view as NSView? else { return }
            self.onSelectTab(.about, v)
        })
        menu.addItem(.separator())
        menu.addItem(makeActionItem("Thoát True Mac") {
            NSApplication.shared.terminate(nil)
        })

        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    // MARK: - Orientation, Sizing & Auto-Shrink Fitting

    private func detectMacDockOrientation(on screen: NSScreen, dockRect: CGRect?) -> MacDockEdge {
        let vis = screen.visibleFrame
        let scr = screen.frame
        if vis.minX - scr.minX >= 24.0 { return .left }
        if scr.maxX - vis.maxX >= 24.0 { return .right }
        if vis.minY - scr.minY >= 24.0 { return .bottom }

        if let r = dockRect {
            if r.height > r.width * 1.35 {
                return r.midX < scr.midX ? .left : .right
            }
            if r.width > r.height * 1.35 {
                return r.midY > scr.midY ? .top : .bottom
            }
        }

        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        let ori = (CFPreferencesCopyAppValue("orientation" as CFString, "com.apple.dock" as CFString) as? String)?.lowercased()
        switch ori {
        case "left": return .left
        case "right": return .right
        case "top": return .top
        default: return .bottom
        }
    }

    /// Measures the visual thickness (height for bottom/top Dock, width for left/right Dock) of the native macOS Dock glass pill.
    private func measuredMacDockThickness(on screen: NSScreen, edge: MacDockEdge) -> Double {
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        let tile = (CFPreferencesCopyAppValue("tilesize" as CFString, "com.apple.dock" as CFString) as? NSNumber)?.doubleValue ?? 0

        let band: Double
        switch edge {
        case .bottom: band = Double(max(0, screen.visibleFrame.minY - screen.frame.minY))
        case .left: band = Double(max(0, screen.visibleFrame.minX - screen.frame.minX))
        case .right: band = Double(max(0, screen.frame.maxX - screen.visibleFrame.maxX))
        case .top: band = 0
        }

        let isVertEdge = (edge == .left || edge == .right)
        let innerTrim = isVertEdge ? 6.0 : 4.0
        let tilePad = isVertEdge ? 14.5 : 16.0

        if band >= 24.0 {
            if tile >= 14.0 {
                return min(132.0, max(30.0, min(band - innerTrim, tile + tilePad).rounded()))
            }
            return min(132.0, max(30.0, (band - innerTrim).rounded()))
        }
        if tile >= 14.0 {
            return min(132.0, max(30.0, (tile + tilePad).rounded()))
        }
        return Self.referenceDockBarHeight
    }

    private func stableDockRect(on screen: NSScreen) -> CGRect? {
        // Always track live Dock pill bounds so hover magnification smoothly pushes True Mac aside instead of getting covered
        if let rect = queryNativeDockPillRect(on: screen) {
            lastStableDockRect = rect
            return rect
        }
        if let cached = lastStableDockRect,
           screen.frame.insetBy(dx: -20, dy: -20).contains(CGPoint(x: cached.midX, y: cached.midY)) {
            return cached
        }
        return nil
    }

    private func measured1xGlassWidth(for slot: DockSlot) -> Double {
        let holder = self.holder(for: slot)
        if holder.cached1xWidth > 0 && (CFAbsoluteTimeGetCurrent() - holder.lastScaleSetAt) < 0.14 {
            return holder.cached1xWidth
        }
        let appliedScale = max(0.35, min(2.40, min(settings.dockBarScale, layoutState.maxScale(for: slot))))
        var currentGlassW: Double = 0
        if let hosting = holder.hostingController {
            hosting.view.layoutSubtreeIfNeeded()
            let fw = Double(hosting.view.fittingSize.width) - 16.0
            if fw >= 24.0 {
                currentGlassW = fw
            }
        }
        if currentGlassW < 24.0, let p = holder.panel, p.frame.width >= 40.0 {
            currentGlassW = Double(p.frame.width) - 16.0
        }
        guard currentGlassW >= 24.0 else { return holder.cached1xWidth }
        let w1x = currentGlassW / appliedScale
        holder.cached1xWidth = w1x
        return w1x
    }

    private func refreshSlowDockMetrics(on screen: NSScreen, dockRect: CGRect?) {
        let edge = detectMacDockOrientation(on: screen, dockRect: dockRect)
        let thickness = measuredMacDockThickness(on: screen, edge: edge)
        cachedDockEdge = edge
        cachedDockThickness = thickness

        // Refresh cached AX children pointers cleanly at 0.35s slow cadence
        if AXIsProcessTrusted(),
           let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first {
            if cachedDockPID != dockApp.processIdentifier || cachedAXDockList == nil {
                cachedDockPID = dockApp.processIdentifier
                cachedAXDockList = nil
                cachedFirstDockItem = nil
                cachedLastDockItem = nil
            }
            if let listEl = cachedAXDockList ?? findAXDockList(pid: cachedDockPID) {
                cachedAXDockList = listEl
                var subRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(listEl, kAXChildrenAttribute as CFString, &subRef) == .success,
                   let subs = subRef as? [AXUIElement], !subs.isEmpty {
                    cachedFirstDockItem = subs.first
                    cachedLastDockItem = subs.last
                } else {
                    cachedFirstDockItem = nil
                    cachedLastDockItem = nil
                }
                let primaryH = NSScreen.screens.first?.frame.height ?? screen.frame.height
                axDockReader.updateStructure(
                    list: listEl,
                    firstItem: cachedFirstDockItem,
                    lastItem: cachedLastDockItem,
                    primaryHeight: primaryH
                )
            }
        }
    }

    private func measured1xGlassHeight(for slot: DockSlot) -> Double {
        let holder = self.holder(for: slot)
        if holder.cached1xHeight > 0 && (CFAbsoluteTimeGetCurrent() - holder.lastScaleSetAt) < 0.14 {
            return holder.cached1xHeight
        }
        let appliedScale = max(0.35, min(2.40, min(settings.dockBarScale, layoutState.maxScale(for: slot))))
        var currentGlassH: Double = 0
        if let hosting = holder.hostingController {
            hosting.view.layoutSubtreeIfNeeded()
            let fh = Double(hosting.view.fittingSize.height) - 16.0
            if fh >= 32.0 {
                currentGlassH = fh
            }
        }
        if currentGlassH < 32.0, let p = holder.panel, p.frame.height >= 48.0 {
            currentGlassH = Double(p.frame.height) - 16.0
        }
        guard currentGlassH >= 32.0 else { return holder.cached1xHeight }
        let h1x = currentGlassH / appliedScale
        holder.cached1xHeight = h1x
        return h1x
    }

    @discardableResult
    private func syncSizeWithMacDockIfNeeded(force: Bool, useCachedPrefs: Bool = false) -> Bool {
        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return false }

        let dockRect = stableDockRect(on: screen)
        if !useCachedPrefs || cachedDockThickness <= 0 {
            refreshSlowDockMetrics(on: screen, dockRect: dockRect)
        }
        let dockEdge = cachedDockEdge
        let dockThickness = cachedDockThickness

        let effectiveMode = settings.dockPairPlacement
        let shouldBeVertical = (effectiveMode == .followMacDock) && (dockEdge == .left || dockEdge == .right)
        let orientationChanged = (layoutState.isVertical != shouldBeVertical)
        if orientationChanged {
            layoutState.isVertical = shouldBeVertical
            let now = CFAbsoluteTimeGetCurrent()
            for h in allHolders {
                h.cached1xWidth = 0
                h.cached1xHeight = 0
                h.lastScaleSetAt = now
            }
            layoutState.setMaxScale(2.40, for: .left)
            layoutState.setMaxScale(2.40, for: .right)
            if settings.autoSyncMacDockSize {
                let target = min(2.40, max(0.35, (dockThickness / Self.referenceDockBarHeight * 1000.0).rounded() / 1000.0))
                lastSyncedMacDockThickness = dockThickness
                settings.dockBarHeight = Self.referenceDockBarHeight
                settings.dockBarScale = target
            }
            return true
        }

        // Prevent cap recalculation while SwiftUI is settling from a very recent scale change
        let recentlyScaled = (CFAbsoluteTimeGetCurrent() - max(leftHolder.lastScaleSetAt, rightHolder.lastScaleSetAt)) < 0.14
        if recentlyScaled && !force {
            return false
        }

        var targetBaseScale = settings.dockBarScale
        var baseScaleChanged = false
        if force || settings.autoSyncMacDockSize {
            targetBaseScale = min(2.40, max(0.35, (dockThickness / Self.referenceDockBarHeight * 1000.0).rounded() / 1000.0))
            if force
                || abs(lastSyncedMacDockThickness - dockThickness) >= 0.5
                || abs(settings.dockBarHeight - Self.referenceDockBarHeight) > 0.5
                || abs(settings.dockBarScale - targetBaseScale) > 0.012 {
                lastSyncedMacDockThickness = dockThickness
                settings.dockBarHeight = Self.referenceDockBarHeight
                settings.dockBarScale = targetBaseScale
                baseScaleChanged = true
            }
        }

        // Compute independent auto-shrink caps per slot so neither Dock overlaps macOS Dock or screen edges
        let prevLeftCap = layoutState.leftMaxScale
        let prevRightCap = layoutState.rightMaxScale
        let hasRight = shouldShowSlot(.right)
        let scrFrame = screen.frame
        let visFrame = screen.visibleFrame

        var nextLeftCap = 2.40
        var nextRightCap = 2.40

        if shouldBeVertical {
            let leftH1x = measured1xGlassHeight(for: .left)
            let rightH1x = hasRight ? measured1xGlassHeight(for: .right) : 0
            let visTop = visFrame.maxY - 6.0
            let visBot = scrFrame.minY + 6.0

            if let dr = dockRect, dr.height > dr.width {
                let availTop = max(40.0, Double(visTop - (dr.maxY + 8.0)) - 6.0)
                let availBot = max(40.0, Double((dr.minY - 8.0) - visBot) - 6.0)
                if leftH1x >= 40.0 {
                    let raw = (availTop / leftH1x) * 0.985
                    nextLeftCap = min(2.40, max(0.35, (raw * 1000.0).rounded() / 1000.0))
                }
                if hasRight && rightH1x >= 40.0 {
                    let raw = (availBot / rightH1x) * 0.985
                    nextRightCap = min(2.40, max(0.35, (raw * 1000.0).rounded() / 1000.0))
                }
            } else {
                let gap = hasRight ? 18.0 : 0.0
                let sharedAvail = max(80.0, Double(visTop - visBot) - gap)
                let totalH1x = leftH1x + rightH1x
                if totalH1x >= 40.0 {
                    let raw = (sharedAvail / totalH1x) * 0.985
                    let sharedCap = min(2.40, max(0.35, (raw * 1000.0).rounded() / 1000.0))
                    nextLeftCap = sharedCap
                    nextRightCap = sharedCap
                }
            }
            // Keep both Top & Bottom vertical bars identical width!
            let uniformVertCap = min(nextLeftCap, nextRightCap)
            nextLeftCap = uniformVertCap
            nextRightCap = uniformVertCap
        } else {
            let leftW1x = measured1xGlassWidth(for: .left)
            let rightW1x = hasRight ? measured1xGlassWidth(for: .right) : 0
            let dockIsHorizontal = (dockEdge == .bottom || dockEdge == .top)
            let splitAroundHorizontalDock = (effectiveMode == .followMacDock || effectiveMode == .bottomCorners)
                && dockIsHorizontal
                && (dockRect != nil)
                && (dockRect!.width > dockRect!.height)
                && !(effectiveMode == .bottomCorners && dockEdge == .top)

            if splitAroundHorizontalDock, let dr = dockRect {
                let availLeft = max(40.0, Double(dr.minX - scrFrame.minX) - 14.0)
                let availRight = max(40.0, Double(scrFrame.maxX - dr.maxX) - 14.0)
                if leftW1x >= 40.0 {
                    let raw = (availLeft / leftW1x) * 0.985
                    nextLeftCap = min(2.40, max(0.35, (raw * 1000.0).rounded() / 1000.0))
                }
                if hasRight && rightW1x >= 40.0 {
                    let raw = (availRight / rightW1x) * 0.985
                    nextRightCap = min(2.40, max(0.35, (raw * 1000.0).rounded() / 1000.0))
                }
            } else if effectiveMode != .freeFloating {
                let edgeForClearance: MacDockEdge = (effectiveMode == .topCorners) ? .top : .bottom
                let (safeMinX, safeMaxX) = horizontalSafeBounds(on: screen, edge: edgeForClearance, dockEdge: dockEdge, dockRect: dockRect, barThickness: dockThickness)
                let gap = hasRight ? 18.0 : 0.0
                let sharedAvail = max(80.0, Double(safeMaxX - safeMinX) - gap)
                let totalW1x = leftW1x + rightW1x
                if totalW1x >= 40.0 {
                    let raw = (sharedAvail / totalW1x) * 0.985
                    let sharedCap = min(2.40, max(0.35, (raw * 1000.0).rounded() / 1000.0))
                    nextLeftCap = sharedCap
                    nextRightCap = sharedCap
                }
            }
        }

        layoutState.setMaxScale(nextLeftCap, for: .left)
        layoutState.setMaxScale(nextRightCap, for: .right)

        let capChanged = abs(prevLeftCap - nextLeftCap) > 0.012 || abs(prevRightCap - nextRightCap) > 0.012
        if baseScaleChanged || capChanged {
            let now = CFAbsoluteTimeGetCurrent()
            leftHolder.lastScaleSetAt = now
            rightHolder.lastScaleSetAt = now
        }
        return baseScaleChanged || capChanged
    }

    /// Auto-aligns both Docks neatly alongside the native macOS Dock (and re-enables auto-sync).
    func snapAndAlignToMacDock() {
        isUserInteracting = false
        settings.autoSyncMacDockSize = true
        if settings.dockPairPlacement == .freeFloating {
            settings.dockPairPlacement = .followMacDock
        }
        _ = syncSizeWithMacDockIfNeeded(force: true)

        DispatchQueue.main.async { [weak self] in
            self?.reposition(animated: true, forceSizeUpdate: true)
        }
    }

    private func resizePanelsInPlaceKeepingOrigin() {
        for holder in allHolders {
            guard let panel = holder.panel, panel.isVisible, let hosting = holder.hostingController else { continue }
            hosting.view.layoutSubtreeIfNeeded()
            let fitting = hosting.view.fittingSize
            let newW = max(32, ceil(fitting.width))
            let newH = max(28, ceil(fitting.height))
            var frame = panel.frame
            frame.size = NSSize(width: newW, height: newH)
            panel.setFrame(frame, display: true)
        }
    }

    private func startTrackingTimer() {
        trackingTimer?.invalidate()
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, !self.isUserInteracting else { return }
                self.updateFullScreenVisibility()
                guard !self.isHiddenForFullScreen else { return }
                if self.isCursorNearDockZone() {
                    self.activateHoverBurstTracking()
                }
                let sizeChanged = self.syncSizeWithMacDockIfNeeded(force: false, useCachedPrefs: false)
                if sizeChanged {
                    self.reposition(animated: false, forceSizeUpdate: false)
                    DispatchQueue.main.async { [weak self] in
                        self?.reposition(animated: true, forceSizeUpdate: true)
                    }
                    return
                }
                if self.settings.dockPairPlacement != .freeFloating && self.hoverDisplayLink == nil {
                    self.reposition(animated: true, forceSizeUpdate: false)
                }
            }
        }
        RunLoop.main.add(trackingTimer!, forMode: .common)

        if mouseMovedMonitor == nil {
            mouseMovedMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self, !self.isUserInteracting, !self.isHiddenForFullScreen else { return }
                    if self.isCursorNearDockZone() {
                        self.activateHoverBurstTracking()
                    }
                }
            }
        }
    }

    private func isCursorNearDockZone() -> Bool {
        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return false }
        let mouse = NSEvent.mouseLocation
        let scr = screen.frame
        if let dr = lastStableDockRect, dr.insetBy(dx: -110, dy: -90).contains(mouse) {
            return true
        }
        if mouse.y <= scr.minY + 140 || mouse.x <= scr.minX + 140 || mouse.x >= scr.maxX - 140 {
            return scr.contains(mouse)
        }
        return false
    }

    private func activateHoverBurstTracking() {
        hoverTrackDeadline = Date().timeIntervalSinceReferenceDate + 0.70
        guard hoverDisplayLink == nil else { return }

        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return }
        if cachedAXDockList == nil {
            refreshSlowDockMetrics(on: screen, dockRect: lastStableDockRect)
        }
        let primaryH = NSScreen.screens.first?.frame.height ?? screen.frame.height
        axDockReader.startPolling(primaryHeight: primaryH)

        lastDisplayLinkTime = CFAbsoluteTimeGetCurrent()
        let link = screen.displayLink(target: self, selector: #selector(onDisplayLinkTick(_:)))
        link.add(to: .main, forMode: .common)
        hoverDisplayLink = link
    }

    @objc private func onDisplayLinkTick(_ link: CADisplayLink) {
        let now = CFAbsoluteTimeGetCurrent()
        let rawDT = link.targetTimestamp - link.timestamp
        let dt = min(0.035, max(0.002, (rawDT > 0.001 && rawDT < 0.1) ? rawDT : (now - lastDisplayLinkTime)))
        lastDisplayLinkTime = now
        performHoverTrackTick(dt: dt)
    }

    private func stopHoverDisplayLink() {
        hoverDisplayLink?.invalidate()
        hoverDisplayLink = nil
        axDockReader.stopPolling()
        leftHolder.velocityX = 0
        leftHolder.velocityY = 0
        rightHolder.velocityX = 0
        rightHolder.velocityY = 0
    }

    private func performHoverTrackTick(dt: Double) {
        guard !isUserInteracting, !isHiddenForFullScreen else { return }
        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return }

        let near = isCursorNearDockZone()
        if near {
            hoverTrackDeadline = Date().timeIntervalSinceReferenceDate + 0.55
        }

        guard settings.dockPairPlacement != .freeFloating else {
            if Date().timeIntervalSinceReferenceDate > hoverTrackDeadline {
                stopHoverDisplayLink()
            }
            return
        }

        // Read off-main-thread cached AX Dock pill rect (zero IPC stalls on VSync thread!)
        let dockRect = axDockReader.latestRect() ?? stableDockRect(on: screen)
        if let dr = dockRect {
            lastStableDockRect = dr
        }
        let dockEdge = cachedDockEdge

        // Re-evaluate auto-shrink scale ONLY when Dock expansion squeezes panels against screen edges
        if let dr = dockRect {
            let wasShrunk = layoutState.leftMaxScale < settings.dockBarScale - 0.02 || layoutState.rightMaxScale < settings.dockBarScale - 0.02
            if layoutState.isVertical && dr.height > dr.width {
                let leftH = leftHolder.panel?.frame.height ?? 0
                let rightH = shouldShowSlot(.right) ? (rightHolder.panel?.frame.height ?? 0) : 0
                let topCrowded = leftH > 40 && (screen.visibleFrame.maxY - 6.0 - (dr.maxY + 8.0)) < (leftH - 12.0)
                let botCrowded = rightH > 40 && ((dr.minY - 8.0) - (screen.frame.minY + 6.0)) < (rightH - 12.0)
                if topCrowded || botCrowded || wasShrunk {
                    if syncSizeWithMacDockIfNeeded(force: false, useCachedPrefs: true) {
                        reposition(animated: false, forceSizeUpdate: true, smoothHoverDockRect: dockRect, smoothHover: true, springDT: dt)
                        return
                    }
                }
            } else if !layoutState.isVertical && (dockEdge == .bottom || dockEdge == .top) && dr.width > dr.height {
                let leftW = leftHolder.panel?.frame.width ?? 0
                let rightW = shouldShowSlot(.right) ? (rightHolder.panel?.frame.width ?? 0) : 0
                let leftCrowded = leftW > 40 && (dr.minX - screen.frame.minX - 14.0) < (leftW - 14.0)
                let rightCrowded = rightW > 40 && (screen.frame.maxX - dr.maxX - 14.0) < (rightW - 14.0)
                if leftCrowded || rightCrowded || wasShrunk {
                    if syncSizeWithMacDockIfNeeded(force: false, useCachedPrefs: true) {
                        reposition(animated: false, forceSizeUpdate: true, smoothHoverDockRect: dockRect, smoothHover: true, springDT: dt)
                        return
                    }
                }
            }
        }

        reposition(animated: false, forceSizeUpdate: false, smoothHoverDockRect: dockRect, smoothHover: true, springDT: dt)

        let settled = abs(leftHolder.velocityX) < 1.0 && abs(rightHolder.velocityX) < 1.0
        if !near && settled && Date().timeIntervalSinceReferenceDate > hoverTrackDeadline {
            stopHoverDisplayLink()
        }
    }

    // MARK: - Full-Screen Auto-Hide

    private func currentTargetScreen() -> NSScreen? {
        if settings.dockPairPlacement == .freeFloating,
           let panel = leftHolder.panel,
           let s = panel.screen {
            return s
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func updateFullScreenVisibility() {
        guard leftHolder.panel != nil, let screen = currentTargetScreen() else { return }
        let shouldHide = isFullScreenActive(on: screen)

        if shouldHide && !isHiddenForFullScreen {
            isHiddenForFullScreen = true
            onAutoHideForFullScreen?()
            onFullScreenVisibilityChanged?(true)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                for h in allHolders {
                    h.panel?.animator().alphaValue = 0.0
                }
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self = self, self.isHiddenForFullScreen else { return }
                    for h in self.allHolders {
                        h.panel?.orderOut(nil)
                    }
                }
            })
        } else if !shouldHide && isHiddenForFullScreen {
            isHiddenForFullScreen = false
            _ = syncSizeWithMacDockIfNeeded(force: false)
            reposition(animated: false, forceSizeUpdate: true)
            for h in allHolders where shouldShowSlot(h.slot) {
                h.panel?.alphaValue = 0.0
                h.panel?.orderFrontRegardless()
            }
            onFullScreenVisibilityChanged?(false)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                for h in allHolders where shouldShowSlot(h.slot) {
                    h.panel?.animator().alphaValue = 1.0
                }
            }
        }
    }

    private func isFullScreenActive(on targetScreen: NSScreen) -> Bool {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
        let myPID = ProcessInfo.processInfo.processIdentifier

        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != Bundle.main.bundleIdentifier else {
            return false
        }
        guard frontApp.activationPolicy == .regular else { return false }

        let frontPID = frontApp.processIdentifier
        let isFinderFrontmost = (frontApp.bundleIdentifier == "com.apple.finder")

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

        if isFinderFrontmost { return false }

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
            if layer < 0 || layer >= 1000 { continue }

            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let cgBounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else {
                continue
            }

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

            if layer > 0 || desktopReservesBars || !axConfirmsStandardNonFullScreen {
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

    // MARK: - Live Positioning (Both Docks + All 4 Edges)

    private func horizontalSafeBounds(
        on screen: NSScreen,
        edge: MacDockEdge,
        dockEdge: MacDockEdge,
        dockRect: CGRect?,
        barThickness: Double
    ) -> (CGFloat, CGFloat) {
        let scr = screen.frame
        let vis = screen.visibleFrame
        var minX = scr.minX + 10.0
        var maxX = scr.maxX - 10.0

        let bandTop = (edge == .top) ? scr.maxY - 4.0 : scr.minY + 4.0 + CGFloat(barThickness)
        let bandBottom = (edge == .top) ? scr.maxY - 4.0 - CGFloat(barThickness) : scr.minY + 4.0

        if dockEdge == .left {
            let overlapsVertically: Bool
            if let dr = dockRect {
                overlapsVertically = (dr.minY <= bandTop + 10.0) && (dr.maxY >= bandBottom - 10.0)
            } else {
                overlapsVertically = true
            }
            if overlapsVertically {
                let leftWall = max(vis.minX, dockRect?.maxX ?? vis.minX)
                minX = max(minX, leftWall + 8.0)
            }
        } else if dockEdge == .right {
            let overlapsVertically: Bool
            if let dr = dockRect {
                overlapsVertically = (dr.minY <= bandTop + 10.0) && (dr.maxY >= bandBottom - 10.0)
            } else {
                overlapsVertically = true
            }
            if overlapsVertically {
                let rightWall = min(vis.maxX, dockRect?.minX ?? vis.maxX)
                maxX = min(maxX, rightWall - 8.0)
            }
        }
        return (minX, maxX)
    }

    private func reposition(
        animated: Bool,
        forceSizeUpdate: Bool,
        smoothHoverDockRect: CGRect? = nil,
        smoothHover: Bool = false,
        springDT: Double = 1.0 / 60.0
    ) {
        guard !isUserInteracting, !isHiddenForFullScreen else { return }
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }

        let dockRect = smoothHover ? (smoothHoverDockRect ?? stableDockRect(on: screen)) : stableDockRect(on: screen)
        if !smoothHover {
            refreshSlowDockMetrics(on: screen, dockRect: dockRect)
        }
        let dockEdge = cachedDockEdge
        let dockThickness = cachedDockThickness

        let shadowInset: CGFloat = 8.0
        let scrFrame = screen.frame
        let visFrame = screen.visibleFrame

        let leftSize: NSSize
        let rightVisible = shouldShowSlot(.right)
        let rightSize: NSSize
        if !forceSizeUpdate, smoothHover,
           let lf = leftHolder.panel?.frame.size, lf.width >= 60,
           (!rightVisible || (rightHolder.panel?.frame.size.width ?? 0) >= 60) {
            // Fast 60fps path: skip SwiftUI layout pass when size didn't change
            leftSize = lf
            rightSize = rightVisible ? (rightHolder.panel?.frame.size ?? .zero) : .zero
        } else {
            leftSize = measurePanelSize(holder: leftHolder, forceSizeUpdate: forceSizeUpdate)
            rightSize = rightVisible ? measurePanelSize(holder: rightHolder, forceSizeUpdate: forceSizeUpdate) : .zero
        }

        // Compute vertical baseline matching macOS Dock pill center
        func baselineY(for panelH: CGFloat, verticalEdge: MacDockEdge) -> CGFloat {
            let visualGlassH = Double(panelH - shadowInset * 2.0)
            if verticalEdge == .top {
                let menuBarSpace = Double(max(0, scrFrame.maxY - visFrame.maxY))
                let topAnchor = menuBarSpace >= 16.0 ? visFrame.maxY - 6.0 : scrFrame.maxY - 6.0
                return topAnchor - CGFloat(visualGlassH) - shadowInset
            }
            let bottomBand = Double(max(0, visFrame.minY - scrFrame.minY))
            let dockPillBottomMargin: CGFloat = bottomBand >= 24.0
                ? CGFloat(max(4.0, min(5.5, bottomBand - dockThickness)))
                : 4.5
            let dockCenterY = scrFrame.minY + dockPillBottomMargin + CGFloat(dockThickness) / 2.0
            return dockCenterY - CGFloat(visualGlassH) / 2.0 - shadowInset
        }

        let leftOrigin: CGPoint
        var rightOrigin: CGPoint = .zero

        switch settings.dockPairPlacement {
        case .freeFloating:
            leftOrigin = clampedFreeFloatOrigin(for: .left, size: leftSize, defaultOrigin: CGPoint(x: scrFrame.minX + 12 - shadowInset, y: baselineY(for: leftSize.height, verticalEdge: .bottom)), screen: screen, shadowInset: shadowInset)
            if rightVisible {
                rightOrigin = clampedFreeFloatOrigin(for: .right, size: rightSize, defaultOrigin: CGPoint(x: scrFrame.maxX - rightSize.width - 12 + shadowInset, y: baselineY(for: rightSize.height, verticalEdge: .bottom)), screen: screen, shadowInset: shadowInset)
            }

        case .topCorners:
            let yL = baselineY(for: leftSize.height, verticalEdge: .top)
            let yR = baselineY(for: rightSize.height, verticalEdge: .top)
            let (safeMinX, safeMaxX) = horizontalSafeBounds(on: screen, edge: .top, dockEdge: dockEdge, dockRect: dockRect, barThickness: dockThickness)
            if dockEdge == .top, let dr = dockRect, dr.width > dr.height {
                leftOrigin = CGPoint(x: max(safeMinX - shadowInset, dr.minX - leftSize.width - 8.0 + shadowInset), y: yL)
                rightOrigin = CGPoint(x: min(safeMaxX - rightSize.width + shadowInset, dr.maxX + 8.0 - shadowInset), y: yR)
            } else {
                leftOrigin = CGPoint(x: safeMinX - shadowInset, y: yL)
                rightOrigin = CGPoint(x: safeMaxX - rightSize.width + shadowInset, y: yR)
            }

        case .bottomCorners:
            let yL = baselineY(for: leftSize.height, verticalEdge: .bottom)
            let yR = baselineY(for: rightSize.height, verticalEdge: .bottom)
            let (safeMinX, safeMaxX) = horizontalSafeBounds(on: screen, edge: .bottom, dockEdge: dockEdge, dockRect: dockRect, barThickness: dockThickness)
            if dockEdge == .bottom, let dr = dockRect, dr.width > dr.height {
                let lMaxX = dr.minX - leftSize.width - 8.0 + shadowInset
                leftOrigin = CGPoint(x: max(scrFrame.minX + 6.0 - shadowInset, min(safeMinX - shadowInset, lMaxX)), y: yL)
                let rMinX = dr.maxX + 8.0 - shadowInset
                rightOrigin = CGPoint(x: min(scrFrame.maxX - rightSize.width - 6.0 + shadowInset, max(safeMaxX - rightSize.width + shadowInset, rMinX)), y: yR)
            } else {
                leftOrigin = CGPoint(x: safeMinX - shadowInset, y: yL)
                rightOrigin = CGPoint(x: safeMaxX - rightSize.width + shadowInset, y: yR)
            }

        case .followMacDock:
            if (dockEdge == .left || dockEdge == .right) && layoutState.isVertical {
                // Vertical Dock mode: stack True Mac 1-column pills directly ABOVE & BELOW the vertical macOS Dock!
                func verticalBaselineX(for panelW: CGFloat) -> CGFloat {
                    let visualGlassW = Double(panelW - shadowInset * 2.0)
                    if dockEdge == .left {
                        let leftBand = Double(max(0, visFrame.minX - scrFrame.minX))
                        let margin = leftBand >= 24.0 ? CGFloat(max(4.0, min(6.0, (leftBand - dockThickness) * 0.85))) : 4.5
                        let centerX = scrFrame.minX + margin + CGFloat(dockThickness) / 2.0
                        return centerX - CGFloat(visualGlassW) / 2.0 - shadowInset
                    } else {
                        let rightBand = Double(max(0, scrFrame.maxX - visFrame.maxX))
                        let margin = rightBand >= 24.0 ? CGFloat(max(4.0, min(6.0, (rightBand - dockThickness) * 0.85))) : 4.5
                        let centerX = scrFrame.maxX - margin - CGFloat(dockThickness) / 2.0
                        return centerX - CGFloat(visualGlassW) / 2.0 - shadowInset
                    }
                }

                let xL = verticalBaselineX(for: leftSize.width)
                let xR = verticalBaselineX(for: rightSize.width)
                let safeTopMaxY = visFrame.maxY - leftSize.height - 6.0 + shadowInset
                let safeBotMinY = scrFrame.minY + 6.0 - shadowInset

                if let dr = dockRect, dr.height > dr.width {
                    // Left slot sits ABOVE macOS Dock; Right slot sits BELOW macOS Dock
                    let desiredTopY = dr.maxY + 8.0 - shadowInset
                    leftOrigin = CGPoint(x: xL, y: min(desiredTopY, safeTopMaxY))

                    let desiredBotY = dr.minY - rightSize.height - 8.0 + shadowInset
                    rightOrigin = CGPoint(x: xR, y: max(desiredBotY, safeBotMinY))
                } else {
                    leftOrigin = CGPoint(x: xL, y: safeTopMaxY - 4.0)
                    rightOrigin = CGPoint(x: xR, y: safeBotMinY + 4.0)
                }
            } else {
                let verticalEdge: MacDockEdge = (dockEdge == .top) ? .top : .bottom
                let yL = baselineY(for: leftSize.height, verticalEdge: verticalEdge)
                let yR = baselineY(for: rightSize.height, verticalEdge: verticalEdge)

                if (dockEdge == .bottom || dockEdge == .top), let dr = dockRect, dr.width > dr.height {
                    // Attach cleanly on the Left & Right flanks of the horizontal macOS Dock
                    let desiredLeftX = dr.minX - leftSize.width - 8.0 + shadowInset
                    let minAllowedLeftX = scrFrame.minX + 6.0 - shadowInset
                    leftOrigin = CGPoint(x: max(desiredLeftX, minAllowedLeftX), y: yL)

                    let desiredRightX = dr.maxX + 8.0 - shadowInset
                    let maxAllowedRightX = scrFrame.maxX - rightSize.width - 6.0 + shadowInset
                    rightOrigin = CGPoint(x: min(desiredRightX, maxAllowedRightX), y: yR)
                } else {
                    // Auto-hidden Dock -> clean Left & Right corners
                    let (safeMinX, safeMaxX) = horizontalSafeBounds(on: screen, edge: verticalEdge, dockEdge: dockEdge, dockRect: dockRect, barThickness: dockThickness)
                    leftOrigin = CGPoint(x: safeMinX - shadowInset, y: yL)
                    rightOrigin = CGPoint(x: safeMaxX - rightSize.width + shadowInset, y: yR)
                }
            }
        }

        let isVert = layoutState.isVertical
        applyFrame(
            holder: leftHolder,
            targetFrame: NSRect(origin: leftOrigin, size: leftSize),
            animated: animated,
            smoothHover: smoothHover,
            springDT: springDT,
            isVertical: isVert,
            hardMaxX: (!isVert && dockEdge == .bottom && dockRect != nil) ? (dockRect!.minX - leftSize.width - 4.0 + shadowInset) : nil,
            hardMinX: nil,
            hardMinY: (isVert && dockRect != nil) ? (dockRect!.maxY + 4.0 - shadowInset) : nil,
            hardMaxY: nil
        )
        if rightVisible {
            applyFrame(
                holder: rightHolder,
                targetFrame: NSRect(origin: rightOrigin, size: rightSize),
                animated: animated,
                smoothHover: smoothHover,
                springDT: springDT,
                isVertical: isVert,
                hardMaxX: nil,
                hardMinX: (!isVert && dockEdge == .bottom && dockRect != nil) ? (dockRect!.maxX + 4.0 - shadowInset) : nil,
                hardMinY: nil,
                hardMaxY: (isVert && dockRect != nil) ? (dockRect!.minY - rightSize.height - 4.0 + shadowInset) : nil
            )
        } else {
            rightHolder.panel?.orderOut(nil)
        }
    }

    private func measurePanelSize(holder: SlotPanelHolder, forceSizeUpdate: Bool) -> NSSize {
        guard let panel = holder.panel, let hosting = holder.hostingController else {
            return NSSize(width: 240, height: 60)
        }
        hosting.view.layoutSubtreeIfNeeded()
        let fitting = hosting.view.fittingSize
        let measuredW = max(32, ceil(fitting.width))
        let measuredH = max(28, ceil(fitting.height))
        let panelW = (forceSizeUpdate || abs(panel.frame.width - measuredW) > 2.0) ? measuredW : panel.frame.width
        let panelH = (forceSizeUpdate || abs(panel.frame.height - measuredH) > 2.0) ? measuredH : panel.frame.height
        return NSSize(width: panelW, height: panelH)
    }

    private func clampedFreeFloatOrigin(
        for slot: DockSlot,
        size: NSSize,
        defaultOrigin: CGPoint,
        screen: NSScreen,
        shadowInset: CGFloat
    ) -> CGPoint {
        let desired = settings.floatPoint(for: slot)
        guard desired.x >= -2000 && desired.y >= -2000 && (desired.x != -1 || desired.y != -1) else {
            return defaultOrigin
        }
        let targetScreen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -40, dy: -40).contains(desired) }) ?? screen
        let fx = min(targetScreen.frame.maxX - size.width + shadowInset, max(targetScreen.frame.minX - shadowInset, desired.x))
        let fy = min(targetScreen.frame.maxY - size.height + shadowInset, max(targetScreen.frame.minY - shadowInset, desired.y))
        return CGPoint(x: fx, y: fy)
    }

    private func smoothDamp(current: Double, target: Double, velocity: inout Double, omega: Double, dt: Double) -> Double {
        let diff = current - target
        if abs(diff) <= 0.12 && abs(velocity) < 1.2 {
            velocity = 0
            return target
        }
        let factor = 1.0 / (1.0 + omega * dt + 0.48 * omega * omega * dt * dt)
        let temp = (velocity + omega * diff) * dt
        velocity = (velocity - omega * temp) * factor
        let output = target + (diff + temp) * factor
        if (target - current > 0) == (output > target) {
            velocity = 0
            return target
        }
        return output
    }

    private func applyFrame(
        holder: SlotPanelHolder,
        targetFrame: NSRect,
        animated: Bool,
        smoothHover: Bool = false,
        springDT: Double = 1.0 / 60.0,
        isVertical: Bool = false,
        hardMaxX: CGFloat? = nil,
        hardMinX: CGFloat? = nil,
        hardMinY: CGFloat? = nil,
        hardMaxY: CGFloat? = nil
    ) {
        guard let panel = holder.panel else { return }
        if !panel.isVisible && !isHiddenForFullScreen {
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
        }

        if smoothHover && abs(panel.frame.width - targetFrame.width) <= 1.0 && abs(panel.frame.height - targetFrame.height) <= 1.0 {
            let curOrigin = panel.frame.origin
            let dx = Double(targetFrame.origin.x - curOrigin.x)
            let dy = Double(targetFrame.origin.y - curOrigin.y)
            if abs(dx) <= 0.12 && abs(dy) <= 0.12 && abs(holder.velocityX) < 1.0 && abs(holder.velocityY) < 1.0 {
                holder.velocityX = 0
                holder.velocityY = 0
                return
            }

            // VSync Critically-Damped Spring: C1-continuous velocity eliminates staircase AX jitter!
            let movingOutward: Bool
            if isVertical {
                movingOutward = (holder.slot == .left) ? (dy > 0) : (dy < 0)
            } else {
                movingOutward = (holder.slot == .left) ? (dx < 0) : (dx > 0)
            }
            let omegaX = (!isVertical && movingOutward) ? 44.0 : 26.0
            let omegaY = (isVertical && movingOutward) ? 44.0 : 26.0
            var nextX = smoothDamp(
                current: Double(curOrigin.x),
                target: Double(targetFrame.origin.x),
                velocity: &holder.velocityX,
                omega: omegaX,
                dt: springDT
            )
            var nextY = smoothDamp(
                current: Double(curOrigin.y),
                target: Double(targetFrame.origin.y),
                velocity: &holder.velocityY,
                omega: omegaY,
                dt: springDT
            )

            // Guard clearance so macOS Dock icons never clip behind True Mac during outward burst
            if movingOutward {
                if let maxX = hardMaxX { nextX = min(nextX, Double(maxX)) }
                if let minX = hardMinX { nextX = max(nextX, Double(minX)) }
                if let minY = hardMinY { nextY = max(nextY, Double(minY)) }
                if let maxY = hardMaxY { nextY = min(nextY, Double(maxY)) }
            }

            hoverTrackDeadline = max(hoverTrackDeadline, Date().timeIntervalSinceReferenceDate + 0.18)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrameOrigin(CGPoint(x: nextX, y: nextY))
            CATransaction.commit()
            return
        }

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

    private func findAXDockList(pid: pid_t) -> AXUIElement? {
        let axDock = AXUIElementCreateApplication(pid)
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axDock, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }
        for child in children {
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &roleRef)
            if (roleRef as? String) == kAXListRole as String {
                return child
            }
        }
        return nil
    }

    private func queryNativeDockPillRect(on screen: NSScreen) -> CGRect? {
        guard AXIsProcessTrusted() else { return nil }

        let listElement: AXUIElement
        if let cached = cachedAXDockList {
            listElement = cached
        } else if let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
                  let found = findAXDockList(pid: dockApp.processIdentifier) {
            cachedDockPID = dockApp.processIdentifier
            cachedAXDockList = found
            listElement = found
        } else {
            return nil
        }

        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(listElement, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(listElement, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            cachedAXDockList = nil
            cachedFirstDockItem = nil
            cachedLastDockItem = nil
            return nil
        }

        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &axPos)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &axSize)
        guard axSize.width > 20 && axSize.height > 20 else { return nil }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let appKitY = primaryHeight - axPos.y - axSize.height
        var minX = axPos.x
        var maxX = axPos.x + axSize.width
        var minY = appKitY
        var maxY = appKitY + axSize.height

        for item in [cachedFirstDockItem, cachedLastDockItem].compactMap({ $0 }) {
            var ipRef: CFTypeRef?; var isRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &ipRef) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &isRef) == .success,
                  let ip = ipRef, let isz = isRef else { continue }
            var ipt = CGPoint.zero; var isize = CGSize.zero
            AXValueGetValue(ip as! AXValue, .cgPoint, &ipt)
            AXValueGetValue(isz as! AXValue, .cgSize, &isize)
            guard isize.width > 12 && isize.height > 12 else { continue }
            let iy = primaryHeight - ipt.y - isize.height
            minX = min(minX, ipt.x - 8.0)
            maxX = max(maxX, ipt.x + isize.width + 8.0)
            minY = min(minY, iy - 4.0)
            maxY = max(maxY, iy + isize.height + 4.0)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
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

/// Polls `com.apple.dock` Accessibility bounds at ~100Hz on a dedicated background queue
/// so the MainThread VSync `CADisplayLink` never blocks on IPC during hover magnification.
private final class AXDockReader: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.truemac.axdock.poller", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private var cachedList: AXUIElement?
    private var cachedFirst: AXUIElement?
    private var cachedLast: AXUIElement?
    private var primaryHeight: CGFloat = 1080.0
    private var cachedRect: CGRect?

    func invalidateCache() {
        lock.lock()
        cachedList = nil
        cachedFirst = nil
        cachedLast = nil
        cachedRect = nil
        lock.unlock()
    }

    func updateStructure(list: AXUIElement, firstItem: AXUIElement?, lastItem: AXUIElement?, primaryHeight: CGFloat) {
        lock.lock()
        self.cachedList = list
        self.cachedFirst = firstItem
        self.cachedLast = lastItem
        self.primaryHeight = primaryHeight
        lock.unlock()
    }

    func latestRect() -> CGRect? {
        lock.lock()
        defer { lock.unlock() }
        return cachedRect
    }

    func startPolling(primaryHeight: CGFloat) {
        lock.lock()
        self.primaryHeight = primaryHeight
        let alreadyRunning = (timer != nil)
        lock.unlock()
        guard !alreadyRunning else { return }

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in
            self?.sampleOnce()
        }
        lock.lock()
        timer = t
        lock.unlock()
        t.resume()
    }

    func stopPolling() {
        lock.lock()
        let t = timer
        timer = nil
        lock.unlock()
        t?.cancel()
    }

    private func sampleOnce() {
        lock.lock()
        let list = cachedList
        let first = cachedFirst
        let last = cachedLast
        let pHeight = primaryHeight
        lock.unlock()

        guard let listEl = list else { return }
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(listEl, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(listEl, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef else {
            return
        }

        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &axPos)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &axSize)
        guard axSize.width > 20 && axSize.height > 20 else { return }

        let appKitY = pHeight - axPos.y - axSize.height
        var minX = axPos.x
        var maxX = axPos.x + axSize.width
        var minY = appKitY
        var maxY = appKitY + axSize.height

        for item in [first, last].compactMap({ $0 }) {
            var ipRef: CFTypeRef?; var isRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &ipRef) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &isRef) == .success,
                  let ip = ipRef, let isz = isRef else { continue }
            var ipt = CGPoint.zero; var isize = CGSize.zero
            AXValueGetValue(ip as! AXValue, .cgPoint, &ipt)
            AXValueGetValue(isz as! AXValue, .cgSize, &isize)
            guard isize.width > 12 && isize.height > 12 else { continue }
            let iy = pHeight - ipt.y - isize.height
            minX = min(minX, ipt.x - 8.0)
            maxX = max(maxX, ipt.x + isize.width + 8.0)
            minY = min(minY, iy - 4.0)
            maxY = max(maxY, iy + isize.height + 4.0)
        }

        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        lock.lock()
        cachedRect = rect
        lock.unlock()
    }
}
