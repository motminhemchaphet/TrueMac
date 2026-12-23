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
    var isPositionLockedProvider: (() -> Bool)?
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
                if isPositionLockedProvider?() ?? false {
                    super.sendEvent(event)
                    return
                }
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
                if isPositionLockedProvider?() ?? false {
                    super.sendEvent(event)
                    return
                }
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

@inline(__always)
private func safeAXElement(_ ref: CFTypeRef?) -> AXUIElement? {
    guard let ref = ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
    return unsafeDowncast(ref, to: AXUIElement.self)
}

@inline(__always)
private func safeAXValue(_ ref: CFTypeRef?) -> AXValue? {
    guard let ref = ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
    return unsafeDowncast(ref, to: AXValue.self)
}

/// Manages TWO synchronized Liquid Glass Dock Extension Bars (Left Dock & Right Dock),
/// supporting swap, per-item customization, 4-tier responsive space adaptation,
/// full-screen hiding, and all macOS Dock orientations (Bottom / Left / Right / Top).
@MainActor
final class DockBarPanelController: NSObject {
    private struct TierMeasureKey: Hashable {
        let slot: DockSlot
        let tier: DockSpaceTier
        let isVertical: Bool
        let scaleBucket: Int
        let heightBucket: Int
        let modules: [DockModuleID]
        let displaySignature: String
        let flags: Int
    }

    private final class SlotPanelHolder {
        let slot: DockSlot
        var panel: DraggableDockPanel?
        var hostingController: NSHostingController<DockBarView>?
        var isHiddenForDockOverlap: Bool = false
        var restingTargetFrame: NSRect = .zero
        var isOutOfSpace: Bool = false

        init(slot: DockSlot) {
            self.slot = slot
        }
    }

    private let leftHolder = SlotPanelHolder(slot: .left)
    private let rightHolder = SlotPanelHolder(slot: .right)
    private let layoutState = DockBarLayoutState()
    private let axDockReader = AXDockReader()
    private var overflowPopover: NSPopover?
    private var tierSizeCache: [TierMeasureKey: NSSize] = [:]
    private var tierSyncScheduled: Bool = false

    nonisolated(unsafe) private var trackingTimer: Timer?
    nonisolated(unsafe) private var hoverDisplayLink: CADisplayLink?
    nonisolated(unsafe) private var mouseMovedMonitor: Any?
    nonisolated(unsafe) private var screenObserver: NSObjectProtocol?
    nonisolated(unsafe) private var activeSpaceObserver: NSObjectProtocol?
    nonisolated(unsafe) private var activeAppObserver: NSObjectProtocol?

    private var isUserInteracting: Bool = false
    private var isHiddenForFullScreen: Bool = false
    private var lastObservedPositionLocked: Bool = false
    private var lastSyncedMacDockThickness: Double = 0
    private var lastStableDockRect: CGRect?
    private var lastSlowMetricsTime: CFAbsoluteTime = 0
    private var lastSlowVisibleFrame: CGRect = .zero
    private var cachedDockEdge: MacDockEdge = .bottom
    private var cachedDockThickness: Double = 52.0
    private var cachedDockPID: pid_t = 0
    private var cachedAXDockList: AXUIElement?
    private var cachedFirstDockItem: AXUIElement?
    private var cachedLastDockItem: AXUIElement?
    private var hoverTrackDeadline: TimeInterval = 0
    private static let referenceDockBarHeight: Double = 52.0

    var onAutoHideForFullScreen: (() -> Void)?
    var onFullScreenVisibilityChanged: ((Bool) -> Void)?
    var onToggleDropShelf: (() -> Void)?
    var onFilesDroppedOnDockBar: (([URL]) -> Void)?

    /// Returns a currently visible True Mac Dock Bar NSView suitable for anchoring popovers.
    var primaryAnchorView: NSView? {
        if let lp = leftHolder.panel, lp.isVisible, let cv = lp.contentView {
            return cv
        }
        if let rp = rightHolder.panel, rp.isVisible, let cv = rp.contentView {
            return cv
        }
        return nil
    }

    /// Returns the panel frame that currently hosts the Drop Shelf (for anchored Drop Shelf popup).
    var panelFrame: NSRect? {
        if settings.dockDualModeEnabled && settings.assignment(for: .shelf) == .right,
           let rf = rightHolder.panel?.frame, rightHolder.panel?.isVisible == true {
            return rf
        }
        if let lf = leftHolder.panel?.frame, leftHolder.panel?.isVisible == true {
            return lf
        }
        return rightHolder.panel?.frame
    }

    var preferredPopoverEdge: NSRectEdge {
        let activeFrame = panelFrame
        let screen = activeFrame.flatMap { f in
            NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: f.midX, y: f.midY)) })
        } ?? currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first

        if layoutState.isVertical {
            if settings.dockPairPlacement == .freeFloating, let f = activeFrame, let scr = screen {
                return f.midX > scr.frame.midX ? .minX : .maxX
            }
            return cachedDockEdge == .right ? .minX : .maxX
        }
        if settings.dockPairPlacement == .topCorners || (settings.dockPairPlacement == .followMacDock && cachedDockEdge == .top) {
            return .minY
        }
        if settings.dockPairPlacement == .freeFloating, let f = activeFrame, let scr = screen {
            return f.midY > scr.frame.midY ? .minY : .maxY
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
        self.lastObservedPositionLocked = settings.dockPositionLocked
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
                self.lastStableDockRect = nil
                self.tierSizeCache.removeAll()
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

        // Auto-heal legacy stuck `.freeFloating` state (from older lock bug) where all active panels sit right on top of macOS Dock and start completely hidden.
        if !settings.dockPositionLocked && settings.dockPairPlacement == .freeFloating {
            let activeHolders = allHolders.filter { shouldShowSlot($0.slot) }
            if !activeHolders.isEmpty && activeHolders.allSatisfy({ $0.isHiddenForDockOverlap }) {
                settings.dockPairPlacement = .followMacDock
                for h in activeHolders {
                    h.isHiddenForDockOverlap = false
                    h.isOutOfSpace = false
                }
                lastStableDockRect = nil
                tierSizeCache.removeAll()
                _ = syncSizeWithMacDockIfNeeded(force: false)
                reposition(animated: false, forceSizeUpdate: true)
            }
        }

        for h in allHolders {
            if shouldShowSlot(h.slot) && !h.isHiddenForDockOverlap && !h.isOutOfSpace {
                h.panel?.ignoresMouseEvents = false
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
            h.isHiddenForDockOverlap = false
            h.panel?.ignoresMouseEvents = false
            h.panel?.alphaValue = 1.0
            h.panel?.orderOut(nil)
        }
    }

    func refreshLayout(animated: Bool = true) {
        guard !isUserInteracting, !isHiddenForFullScreen else { return }
        tierSizeCache.removeAll()
        if settings.dockPositionLocked != lastObservedPositionLocked {
            setPositionLocked(settings.dockPositionLocked)
            return
        }
        for h in allHolders {
            if shouldShowSlot(h.slot) {
                if h.panel == nil { createPanel(for: h) }
                if h.panel?.isVisible == false && !h.isHiddenForDockOverlap && !h.isOutOfSpace {
                    h.panel?.ignoresMouseEvents = false
                    h.panel?.alphaValue = 1.0
                    h.panel?.orderFrontRegardless()
                }
            } else {
                h.isHiddenForDockOverlap = false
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
                self.overflowPopover?.performClose(nil)
                self.onSelectTab(tab, view)
            },
            onOpenProcesses: { [weak self] kind in
                guard let self = self, let view = self.holder(for: slot).panel?.contentView else { return }
                self.overflowPopover?.performClose(nil)
                self.onOpenProcesses(kind, view)
            },
            onToggleDropShelf: { [weak self] in
                self?.overflowPopover?.performClose(nil)
                self?.onToggleDropShelf?()
            },
            onOpenOverflow: { [weak self] _ in
                self?.presentOverflowBarPopover(for: slot)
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
        p.isPositionLockedProvider = { [weak self] in
            self?.settings.dockPositionLocked ?? false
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

    private func presentOverflowBarPopover(for slot: DockSlot) {
        guard let anchorPanel = holder(for: slot).panel,
              let anchorView = anchorPanel.contentView else { return }

        if let existing = overflowPopover, existing.isShown {
            existing.performClose(nil)
            overflowPopover = nil
            return
        }

        let fullView = DockBarView(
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
                guard let self = self, let v = self.holder(for: slot).panel?.contentView else { return }
                self.overflowPopover?.performClose(nil)
                self.onSelectTab(tab, v)
            },
            onOpenProcesses: { [weak self] kind in
                guard let self = self, let v = self.holder(for: slot).panel?.contentView else { return }
                self.overflowPopover?.performClose(nil)
                self.onOpenProcesses(kind, v)
            },
            onToggleDropShelf: { [weak self] in
                self?.overflowPopover?.performClose(nil)
                self?.onToggleDropShelf?()
            },
            forcedTier: .full,
            forcedIsVertical: false,
            isPopupPreview: true
        )

        let hc = NSHostingController(rootView: fullView.padding(4))
        hc.view.layoutSubtreeIfNeeded()
        let fit = hc.view.fittingSize

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.contentSize = NSSize(width: max(120, ceil(fit.width)), height: max(56, ceil(fit.height)))
        pop.contentViewController = hc

        let edge: NSRectEdge = preferredPopoverEdge
        overflowPopover = pop
        pop.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: edge)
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
        menu.addItem(makeActionItem("Giữ cố định Dock tại vị trí hiện tại", checked: settings.dockPositionLocked) { [weak self] in
            guard let self = self else { return }
            self.setPositionLocked(!self.settings.dockPositionLocked)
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
                guard let self = self else { return }
                if p != .freeFloating {
                    self.settings.dockPositionLocked = false
                    self.lastObservedPositionLocked = false
                }
                self.settings.dockPairPlacement = p
            })
        }
        posParent.submenu = posMenu
        menu.addItem(posParent)

        // Submenu: Dock Orientation (Auto / Vertical / Horizontal)
        let oriParent = NSMenuItem(title: "Hướng hiển thị Dock App", action: nil, keyEquivalent: "")
        let oriMenu = NSMenu(title: "Hướng hiển thị Dock App")
        for mode in DockOrientationMode.allCases {
            oriMenu.addItem(makeActionItem(mode.displayName, checked: settings.dockOrientationMode == mode) { [weak self] in
                guard let self = self else { return }
                self.settings.dockOrientationMode = mode
                _ = self.syncSizeWithMacDockIfNeeded(force: false)
                DispatchQueue.main.async { [weak self] in
                    self?.reposition(animated: true, forceSizeUpdate: true)
                }
            })
        }
        oriParent.submenu = oriMenu
        menu.addItem(oriParent)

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

    private func restingDockRect(on screen: NSScreen) -> CGRect? {
        if let live = queryNativeDockPillRect(on: screen) {
            // While cursor is hovering near macOS Dock, freeze the resting anchor so panels stay still
            // and simply fade out / fade in instead of shifting or shrinking — unless Dock orientation flipped!
            if isCursorNearDockZone(), let cached = lastStableDockRect,
               (cached.width > cached.height) == (live.width > live.height),
               screen.frame.insetBy(dx: -20, dy: -20).contains(CGPoint(x: cached.midX, y: cached.midY)) {
                return cached
            }
            lastStableDockRect = live
            return live
        }
        if let cached = lastStableDockRect,
           screen.frame.insetBy(dx: -20, dy: -20).contains(CGPoint(x: cached.midX, y: cached.midY)) {
            return cached
        }
        return nil
    }

    private func liveDockRect(on screen: NSScreen) -> CGRect? {
        if hoverDisplayLink != nil, let polled = axDockReader.latestRect() {
            return polled
        }
        return queryNativeDockPillRect(on: screen)
    }

    private func refreshSlowDockMetrics(on screen: NSScreen, dockRect: CGRect?, force: Bool = false) {
        let now = CFAbsoluteTimeGetCurrent()
        let visChanged = (screen.visibleFrame != lastSlowVisibleFrame)
        if !force && !visChanged && cachedAXDockList != nil && (now - lastSlowMetricsTime) < 2.5 {
            return
        }
        lastSlowMetricsTime = now
        lastSlowVisibleFrame = screen.visibleFrame

        let edge = detectMacDockOrientation(on: screen, dockRect: dockRect)
        let thickness = measuredMacDockThickness(on: screen, edge: edge)
        if visChanged || edge != cachedDockEdge || abs(thickness - cachedDockThickness) >= 0.5 {
            lastStableDockRect = nil
        }
        cachedDockEdge = edge
        cachedDockThickness = thickness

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

    @discardableResult
    private func syncSizeWithMacDockIfNeeded(force: Bool, useCachedPrefs: Bool = false) -> Bool {
        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return false }

        let dockRect = restingDockRect(on: screen)
        if force || !useCachedPrefs || cachedDockThickness <= 0 {
            refreshSlowDockMetrics(on: screen, dockRect: dockRect, force: force)
        }
        let dockEdge = cachedDockEdge
        let dockThickness = cachedDockThickness

        let effectiveMode = settings.dockPairPlacement
        let shouldBeVertical: Bool
        switch settings.dockOrientationMode {
        case .vertical:
            shouldBeVertical = true
        case .horizontal:
            shouldBeVertical = false
        case .auto:
            // Preserve vertical orientation both when anchored alongside a vertical macOS Dock
            // and when the user drags it to a custom floating position.
            if effectiveMode == .followMacDock || effectiveMode == .freeFloating {
                shouldBeVertical = (dockEdge == .left || dockEdge == .right)
            } else {
                shouldBeVertical = false
            }
        }
        let orientationChanged = (layoutState.isVertical != shouldBeVertical)
        if orientationChanged {
            layoutState.isVertical = shouldBeVertical
        }

        // Always keep 1:1 macOS Dock scale without shrinking when Dock grows; overlapped bars fade out instead!
        layoutState.setMaxScale(2.40, for: .left)
        layoutState.setMaxScale(2.40, for: .right)

        var baseScaleChanged = false
        if force || settings.autoSyncMacDockSize {
            let targetBaseScale = min(2.40, max(0.35, (dockThickness / Self.referenceDockBarHeight * 1000.0).rounded() / 1000.0))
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

        return orientationChanged || baseScaleChanged
    }

    /// Locks or unlocks the True Mac Dock bars at their current screen coordinates without overwriting placement mode.
    func setPositionLocked(_ locked: Bool) {
        lastObservedPositionLocked = locked
        if locked {
            for slot in DockSlot.allCases {
                let h = holder(for: slot)
                if let p = h.panel, p.frame.width > 20 && p.frame.height > 20 {
                    settings.setFloatPoint(p.frame.origin, for: slot)
                } else if h.restingTargetFrame.width > 20 {
                    settings.setFloatPoint(h.restingTargetFrame.origin, for: slot)
                }
            }
            settings.dockPositionLocked = true
            isHiddenForFullScreen = false
            for h in allHolders where shouldShowSlot(h.slot) {
                h.isHiddenForDockOverlap = false
                h.isOutOfSpace = false
                if let p = h.panel {
                    p.ignoresMouseEvents = false
                    p.alphaValue = 1.0
                    p.orderFrontRegardless()
                }
            }
        } else {
            settings.dockPositionLocked = false
            isHiddenForFullScreen = false
            lastStableDockRect = nil
            tierSizeCache.removeAll()

            // If stuck in `.freeFloating` right on top of the macOS Dock (e.g. from older lock behavior),
            // restore `.followMacDock` so unlocking cleanly re-aligns instead of immediately fading out.
            if settings.dockPairPlacement == .freeFloating,
               let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first,
               let dr = liveDockRect(on: screen) {
                let overlapsDock = allHolders.filter { shouldShowSlot($0.slot) }.contains { h in
                    let f = h.panel?.frame ?? h.restingTargetFrame
                    guard f.width > 20 && f.height > 20 else { return false }
                    return dr.insetBy(dx: -8.0, dy: -8.0).intersects(f.insetBy(dx: 8.0, dy: 8.0))
                }
                if overlapsDock {
                    settings.dockPairPlacement = .followMacDock
                }
            }

            for h in allHolders where shouldShowSlot(h.slot) {
                h.isHiddenForDockOverlap = false
                h.isOutOfSpace = false
                if let p = h.panel {
                    p.ignoresMouseEvents = false
                    p.alphaValue = 1.0
                    p.orderFrontRegardless()
                }
            }

            _ = syncSizeWithMacDockIfNeeded(force: false)
            if !isUserInteracting {
                reposition(animated: true, forceSizeUpdate: true)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.isUserInteracting else { return }
                self.reposition(animated: true, forceSizeUpdate: true)
            }
        }
    }

    /// Auto-aligns both Docks neatly alongside the native macOS Dock (and re-enables auto-sync).
    func snapAndAlignToMacDock() {
        isUserInteracting = false
        settings.dockPositionLocked = false
        lastObservedPositionLocked = false
        settings.autoSyncMacDockSize = true
        lastStableDockRect = nil
        tierSizeCache.removeAll()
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
            holder.restingTargetFrame = frame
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
                if self.hoverDisplayLink == nil && !self.settings.dockPositionLocked {
                    if self.settings.dockPairPlacement != .freeFloating {
                        self.reposition(animated: true, forceSizeUpdate: false)
                    } else if self.allHolders.contains(where: { $0.isHiddenForDockOverlap }),
                              let scr = self.currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first {
                        self.updateDockOverlapVisibility(liveDockRect: self.liveDockRect(on: scr), on: scr)
                    }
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

        let link = screen.displayLink(target: self, selector: #selector(onDisplayLinkTick(_:)))
        link.add(to: .main, forMode: .common)
        hoverDisplayLink = link
    }

    @objc private func onDisplayLinkTick(_ link: CADisplayLink) {
        performHoverTrackTick()
    }

    private func stopHoverDisplayLink() {
        hoverDisplayLink?.invalidate()
        hoverDisplayLink = nil
        axDockReader.stopPolling()
    }

    private func performHoverTrackTick() {
        guard !isUserInteracting, !isHiddenForFullScreen else { return }
        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return }

        let near = isCursorNearDockZone()
        if near {
            hoverTrackDeadline = Date().timeIntervalSinceReferenceDate + 0.55
        }

        let liveRect = liveDockRect(on: screen)
        updateDockOverlapVisibility(liveDockRect: liveRect, on: screen)

        if !near && Date().timeIntervalSinceReferenceDate > hoverTrackDeadline {
            stopHoverDisplayLink()
        }
    }

    private func updateDockOverlapVisibility(liveDockRect: CGRect?, on screen: NSScreen) {
        guard !isHiddenForFullScreen else { return }

        // When user explicitly locks Dock position, keep panels always visible at their locked spot.
        if settings.dockPositionLocked {
            for holder in allHolders where shouldShowSlot(holder.slot) {
                if holder.isHiddenForDockOverlap {
                    holder.isHiddenForDockOverlap = false
                }
                if let panel = holder.panel, !panel.isVisible || panel.alphaValue < 0.99 {
                    panel.ignoresMouseEvents = false
                    panel.alphaValue = 1.0
                    panel.orderFrontRegardless()
                }
            }
            return
        }

        for holder in allHolders {
            let slotActive = shouldShowSlot(holder.slot)
            guard slotActive, let panel = holder.panel else { continue }
            let target = holder.restingTargetFrame
            guard target.width > 20 && target.height > 20 else { continue }

            let glass = target.insetBy(dx: 8.0, dy: 8.0)
            let outOfBounds: Bool
            if settings.dockPairPlacement == .freeFloating {
                outOfBounds = false
            } else {
                let topLimit = (settings.dockPairPlacement == .topCorners)
                    ? max(screen.frame.maxY - 2.0, screen.visibleFrame.maxY - 2.0)
                    : (screen.visibleFrame.maxY - 2.0)
                outOfBounds = glass.minX < screen.frame.minX + 2.0
                    || glass.maxX > screen.frame.maxX - 2.0
                    || glass.minY < screen.frame.minY + 2.0
                    || glass.maxY > topLimit
            }

            let pad: CGFloat = holder.isHiddenForDockOverlap ? 7.0 : 3.0
            let dockEncroached = liveDockRect?.insetBy(dx: -pad, dy: -pad).intersects(glass) ?? false
            let shouldFadeOut = holder.isOutOfSpace || outOfBounds || dockEncroached

            if shouldFadeOut && !holder.isHiddenForDockOverlap {
                let slot = holder.slot
                holder.isHiddenForDockOverlap = true
                panel.ignoresMouseEvents = true
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.16
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 0.0
                }, completionHandler: { [weak self] in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        let targetHolder = self.holder(for: slot)
                        if targetHolder.isHiddenForDockOverlap && !self.isHiddenForFullScreen {
                            targetHolder.panel?.orderOut(nil)
                        }
                    }
                })
            } else if !shouldFadeOut && holder.isHiddenForDockOverlap {
                holder.isHiddenForDockOverlap = false
                panel.ignoresMouseEvents = false
                panel.setFrame(target, display: true)
                if !panel.isVisible {
                    panel.alphaValue = 0.0
                    panel.orderFrontRegardless()
                }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.22
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    panel.animator().alphaValue = 1.0
                }
            }
        }
    }

    // MARK: - Full-Screen Auto-Hide

    private func currentTargetScreen() -> NSScreen? {
        if (settings.dockPairPlacement == .freeFloating || settings.dockPositionLocked),
           let panel = leftHolder.panel,
           let s = panel.screen {
            return s
        }
        // Multi-monitor fix: locate the screen that actually hosts the macOS Dock
        // (rather than `NSScreen.main`, which changes whenever a window on a 2nd display gets focus!).
        let screens = NSScreen.screens
        if screens.count > 1 {
            if let dr = lastStableDockRect,
               let match = screens.first(where: { $0.frame.insetBy(dx: -16, dy: -16).contains(CGPoint(x: dr.midX, y: dr.midY)) }) {
                return match
            }
            if let dockReserveScreen = screens.first(where: { scr in
                let f = scr.frame
                let v = scr.visibleFrame
                return (v.minY - f.minY) >= 24.0 || (v.minX - f.minX) >= 24.0 || (f.maxX - v.maxX) >= 24.0
            }) {
                return dockReserveScreen
            }
        }
        return screens.first ?? NSScreen.main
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
            for h in allHolders where shouldShowSlot(h.slot) && !h.isHiddenForDockOverlap {
                h.panel?.ignoresMouseEvents = false
                h.panel?.alphaValue = 0.0
                h.panel?.orderFrontRegardless()
            }
            onFullScreenVisibilityChanged?(false)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                for h in allHolders where shouldShowSlot(h.slot) && !h.isHiddenForDockOverlap {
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

            if gotWin, let axWin = safeAXElement(focusedWinRef) {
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

            if layer > 0 || desktopReservesBars || (AXIsProcessTrusted() && !axConfirmsStandardNonFullScreen) {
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
              let posVal = safeAXValue(posRef), let sizeVal = safeAXValue(sizeRef) else {
            return NSScreen.screens.count <= 1 || targetScreen == NSScreen.main
        }
        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        AXValueGetValue(posVal, .cgPoint, &axPos)
        AXValueGetValue(sizeVal, .cgSize, &axSize)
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

    private func reposition(animated: Bool, forceSizeUpdate: Bool) {
        guard !isUserInteracting, !isHiddenForFullScreen else { return }
        guard let screen = currentTargetScreen() ?? NSScreen.main ?? NSScreen.screens.first else { return }

        let dockRect = restingDockRect(on: screen)
        refreshSlowDockMetrics(on: screen, dockRect: dockRect)
        let dockEdge = cachedDockEdge
        let dockThickness = cachedDockThickness

        let shadowInset: CGFloat = 8.0
        let scrFrame = screen.frame
        let visFrame = screen.visibleFrame

        let rightVisible = shouldShowSlot(.right)

        // When locked at current position: keep each panel pinned at its locked coordinates & current tier without jumping or hiding.
        if settings.dockPositionLocked {
            leftHolder.isOutOfSpace = false
            leftHolder.isHiddenForDockOverlap = false
            let leftTier = layoutState.tier(for: .left)
            let lockedLeftSize = measureTierSize(for: .left, tier: leftTier, isVertical: layoutState.isVertical)
            let lockedLeftOrigin = clampedFreeFloatOrigin(
                for: .left,
                size: lockedLeftSize,
                defaultOrigin: leftHolder.panel?.frame.origin ?? CGPoint(x: scrFrame.minX + 12 - shadowInset, y: scrFrame.minY + 12 - shadowInset),
                screen: screen,
                shadowInset: shadowInset
            )
            let lockedLeftFrame = NSRect(origin: lockedLeftOrigin, size: lockedLeftSize)
            leftHolder.restingTargetFrame = lockedLeftFrame
            applyFrame(holder: leftHolder, targetFrame: lockedLeftFrame, animated: animated)

            if rightVisible {
                rightHolder.isOutOfSpace = false
                rightHolder.isHiddenForDockOverlap = false
                let rightTier = layoutState.tier(for: .right)
                let lockedRightSize = measureTierSize(for: .right, tier: rightTier, isVertical: layoutState.isVertical)
                let lockedRightOrigin = clampedFreeFloatOrigin(
                    for: .right,
                    size: lockedRightSize,
                    defaultOrigin: rightHolder.panel?.frame.origin ?? CGPoint(x: scrFrame.maxX - lockedRightSize.width - 12 + shadowInset, y: scrFrame.minY + 12 - shadowInset),
                    screen: screen,
                    shadowInset: shadowInset
                )
                let lockedRightFrame = NSRect(origin: lockedRightOrigin, size: lockedRightSize)
                rightHolder.restingTargetFrame = lockedRightFrame
                applyFrame(holder: rightHolder, targetFrame: lockedRightFrame, animated: animated)
            } else {
                rightHolder.isHiddenForDockOverlap = false
                rightHolder.panel?.orderOut(nil)
            }
            return
        }

        let isHorizontalDockFlanking: Bool = {
            guard !layoutState.isVertical else { return false }
            guard settings.dockPairPlacement == .followMacDock || settings.dockPairPlacement == .bottomCorners else { return false }
            guard (dockEdge == .bottom || dockEdge == .top), let dr = dockRect, dr.width > dr.height else { return false }
            return true
        }()
        let isVerticalDockFlanking: Bool = {
            guard layoutState.isVertical else { return false }
            guard settings.dockPairPlacement == .followMacDock else { return false }
            guard (dockEdge == .left || dockEdge == .right), let dr = dockRect, dr.height > dr.width else { return false }
            return true
        }()

        var leftSize: NSSize
        var rightSize: NSSize = .zero
        var anyTierOrRelocationChanged = false

        if isHorizontalDockFlanking, let dr = dockRect {
            let availLeft = max(0, (dr.minX - 8.0) - (scrFrame.minX + 6.0))
            let availRight = max(0, (scrFrame.maxX - 6.0) - (dr.maxX + 8.0))

            let leftFit = fitSlotToAvailableSpace(holder: leftHolder, availableLength: availLeft, isVerticalAxis: false, shadowInset: shadowInset)
            leftSize = leftFit.size
            leftHolder.isOutOfSpace = leftFit.outOfSpace
            if leftFit.changedLayout { anyTierOrRelocationChanged = true }

            if rightVisible {
                let rightFit = fitSlotToAvailableSpace(holder: rightHolder, availableLength: availRight, isVerticalAxis: false, shadowInset: shadowInset)
                rightSize = rightFit.size
                rightHolder.isOutOfSpace = rightFit.outOfSpace
                if rightFit.changedLayout { anyTierOrRelocationChanged = true }
            } else {
                rightHolder.isOutOfSpace = false
            }
        } else if isVerticalDockFlanking, let dr = dockRect {
            // Left slot sits ABOVE vertical macOS Dock; Right slot sits BELOW vertical macOS Dock.
            let availTop = max(0, (visFrame.maxY - 6.0) - (dr.maxY + 8.0))
            let availBottom = max(0, (dr.minY - 8.0) - (scrFrame.minY + 6.0))

            let leftFit = fitSlotToAvailableSpace(holder: leftHolder, availableLength: availTop, isVerticalAxis: true, shadowInset: shadowInset)
            leftSize = leftFit.size
            leftHolder.isOutOfSpace = leftFit.outOfSpace
            if leftFit.changedLayout { anyTierOrRelocationChanged = true }

            if rightVisible {
                let rightFit = fitSlotToAvailableSpace(holder: rightHolder, availableLength: availBottom, isVerticalAxis: true, shadowInset: shadowInset)
                rightSize = rightFit.size
                rightHolder.isOutOfSpace = rightFit.outOfSpace
                if rightFit.changedLayout { anyTierOrRelocationChanged = true }
            } else {
                rightHolder.isOutOfSpace = false
            }
        } else {
            leftHolder.isOutOfSpace = false
            rightHolder.isOutOfSpace = false
            let prevLT = layoutState.tier(for: .left)
            let prevRT = layoutState.tier(for: .right)
            layoutState.setTier(.full, for: .left)
            layoutState.setTier(.full, for: .right)
            if prevLT != .full || prevRT != .full {
                anyTierOrRelocationChanged = true
            }
            leftSize = measureTierSize(for: .left, tier: .full, isVertical: layoutState.isVertical)
            if rightVisible {
                rightSize = measureTierSize(for: .right, tier: .full, isVertical: layoutState.isVertical)
            }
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
                    let rawX: CGFloat
                    if dockEdge == .left {
                        let leftBand = Double(max(0, visFrame.minX - scrFrame.minX))
                        let margin = leftBand >= 24.0 ? CGFloat(max(4.0, min(6.0, (leftBand - dockThickness) * 0.85))) : 4.5
                        let centerX = scrFrame.minX + margin + CGFloat(dockThickness) / 2.0
                        rawX = centerX - CGFloat(visualGlassW) / 2.0 - shadowInset
                        // Guarantee visual glass stays inside screen left edge (>= minX + 3pt)
                        return max(scrFrame.minX + 3.0 - shadowInset, rawX)
                    } else {
                        let rightBand = Double(max(0, scrFrame.maxX - visFrame.maxX))
                        let margin = rightBand >= 24.0 ? CGFloat(max(4.0, min(6.0, (rightBand - dockThickness) * 0.85))) : 4.5
                        let centerX = scrFrame.maxX - margin - CGFloat(dockThickness) / 2.0
                        rawX = centerX - CGFloat(visualGlassW) / 2.0 - shadowInset
                        // Guarantee visual glass stays inside screen right edge (<= maxX - 3pt)
                        return min(scrFrame.maxX - CGFloat(visualGlassW) - 3.0 - shadowInset, rawX)
                    }
                }

                let xL = verticalBaselineX(for: leftSize.width)
                let xR = verticalBaselineX(for: rightSize.width)
                let safeTopMaxY = visFrame.maxY - leftSize.height - 6.0 + shadowInset
                let safeBotMinY = scrFrame.minY + 6.0 - shadowInset

                if let dr = dockRect, dr.height > dr.width {
                    // Left slot sits ABOVE macOS Dock; Right slot sits BELOW macOS Dock.
                    // Never flip to horizontal — if not even Mini-Capsule fits, fade out cleanly!
                    let desiredTopY = dr.maxY + 8.0 - shadowInset
                    leftOrigin = CGPoint(x: xL, y: desiredTopY)

                    let desiredBotY = dr.minY - rightSize.height - 8.0 + shadowInset
                    rightOrigin = CGPoint(x: xR, y: desiredBotY)
                } else {
                    leftOrigin = CGPoint(x: xL, y: safeTopMaxY - 4.0)
                    rightOrigin = CGPoint(x: xR, y: safeBotMinY + 4.0)
                }
            } else {
                let verticalEdge: MacDockEdge = (dockEdge == .top) ? .top : .bottom
                let yL = baselineY(for: leftSize.height, verticalEdge: verticalEdge)
                let yR = baselineY(for: rightSize.height, verticalEdge: verticalEdge)

                if (dockEdge == .bottom || dockEdge == .top), let dr = dockRect, dr.width > dr.height {
                    // Attach cleanly on the Left & Right flanks of the horizontal macOS Dock.
                    // If not even Mini-Capsule fits, fade out cleanly instead of jumping corners!
                    let desiredLeftX = dr.minX - leftSize.width - 8.0 + shadowInset
                    leftOrigin = CGPoint(x: desiredLeftX, y: yL)

                    let desiredRightX = dr.maxX + 8.0 - shadowInset
                    rightOrigin = CGPoint(x: desiredRightX, y: yR)
                } else {
                    // Auto-hidden Dock -> clean Left & Right corners
                    let (safeMinX, safeMaxX) = horizontalSafeBounds(on: screen, edge: verticalEdge, dockEdge: dockEdge, dockRect: dockRect, barThickness: dockThickness)
                    leftOrigin = CGPoint(x: safeMinX - shadowInset, y: yL)
                    rightOrigin = CGPoint(x: safeMaxX - rightSize.width + shadowInset, y: yR)
                }
            }
        }

        let leftFrame = NSRect(origin: leftOrigin, size: leftSize)
        leftHolder.restingTargetFrame = leftFrame
        applyFrame(holder: leftHolder, targetFrame: leftFrame, animated: animated)

        if rightVisible {
            let rightFrame = NSRect(origin: rightOrigin, size: rightSize)
            rightHolder.restingTargetFrame = rightFrame
            applyFrame(holder: rightHolder, targetFrame: rightFrame, animated: animated)
        } else {
            rightHolder.isHiddenForDockOverlap = false
            rightHolder.panel?.orderOut(nil)
        }

        updateDockOverlapVisibility(liveDockRect: liveDockRect(on: screen), on: screen)

        if anyTierOrRelocationChanged && !tierSyncScheduled {
            tierSyncScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.tierSyncScheduled = false
                self.reposition(animated: false, forceSizeUpdate: true)
            }
        }
    }

    /// Evaluates our 4-Tier Responsive Adaptive Dock hierarchy against `availableLength`
    /// (Full → Compact → Priority+Overflow(K) → Mini-Capsule → Clean Fade-Out Hide when out of space)
    /// for BOTH Horizontal (width along bottom/top Dock) AND Vertical (height along left/right Dock) modes.
    /// Never flips vertical panels to horizontal or jumps to another corner.
    private func activeModulesForSlot(_ slot: DockSlot) -> [DockModuleID] {
        settings.visibleModules(for: slot).filter { mod in
            if mod == .display {
                guard displayManager.primaryDisplay != nil else { return false }
                return settings.showDisplayRes || settings.showDisplayRefresh || settings.showDisplayColorBit || settings.showDisplayProfile
            }
            if mod == .thermal {
                return settings.showTempInMenuBar || settings.showFanInMenuBar
            }
            return true
        }
    }

    private func fitSlotToAvailableSpace(
        holder: SlotPanelHolder,
        availableLength: CGFloat,
        isVerticalAxis: Bool,
        shadowInset: CGFloat
    ) -> (size: NSSize, outOfSpace: Bool, changedLayout: Bool) {
        let slot = holder.slot
        let previousTier = layoutState.tier(for: slot)
        let modCount = activeModulesForSlot(slot).count

        var candidates: [DockSpaceTier] = [.full, .compact]
        if modCount >= 2 {
            for keep in stride(from: modCount - 1, through: 1, by: -1) {
                candidates.append(.priorityOverflow(visibleCount: keep))
            }
        }
        candidates.append(.miniCapsule)

        for cand in candidates {
            let sz = measureTierSize(for: slot, tier: cand, isVertical: isVerticalAxis)
            let visualSpan = isVerticalAxis
                ? max(24, sz.height - shadowInset * 2.0)
                : max(24, sz.width - shadowInset * 2.0)
            // Hysteresis keeps current tier stable on boundary jitter without ever crossing screen bounds
            let hysteresis: CGFloat = (cand == previousTier && !holder.isOutOfSpace) ? 2.5 : 0.0
            if visualSpan <= availableLength + hysteresis {
                let changed = (previousTier != cand)
                layoutState.setTier(cand, for: slot)
                return (sz, false, changed)
            }
        }

        // Out of space: even Mini-Capsule does not fit along the Dock axis -> fade out cleanly!
        let miniSize = measureTierSize(for: slot, tier: .miniCapsule, isVertical: isVerticalAxis)
        let changed = (previousTier != .miniCapsule)
        layoutState.setTier(.miniCapsule, for: slot)
        return (miniSize, true, changed)
    }

    /// Synchronously measures the exact pixel size of `DockBarView` for a specific `(slot, tier, isVertical)`
    /// without mutating live `@Published` state, caching the result for O(1) subsequent lookups.
    private func measureTierSize(for slot: DockSlot, tier: DockSpaceTier, isVertical: Bool) -> NSSize {
        let fittedScale = min(2.40, max(0.35, min(settings.dockBarScale, layoutState.maxScale(for: slot))))
        let activeModules = activeModulesForSlot(slot)
        let dispSig: String
        if let d = displayManager.primaryDisplay, activeModules.contains(.display) {
            dispSig = "\(d.currentWidth)x\(d.currentHeight)_\(d.isCurrentHiDPI ? 1 : 0)_\(Int(d.currentRefreshRate.rounded()))_\(d.activePixelEncoding)_\(d.activeBitDepth)_\(d.activeICCProfileName)"
        } else {
            dispSig = ""
        }
        let flags = (settings.showDisplayRes ? 1 : 0)
            | (settings.showDisplayRefresh ? 2 : 0)
            | (settings.showDisplayColorBit ? 4 : 0)
            | (settings.showDisplayProfile ? 8 : 0)
            | (settings.showTempInMenuBar ? 16 : 0)
            | (settings.showFanInMenuBar ? 32 : 0)
            | (settings.showClockDate ? 64 : 0)
            | (settings.showClockSeconds ? 128 : 0)

        let key = TierMeasureKey(
            slot: slot,
            tier: tier,
            isVertical: isVertical,
            scaleBucket: Int((fittedScale * 100.0).rounded()),
            heightBucket: Int(settings.dockBarHeight.rounded()),
            modules: activeModules,
            displaySignature: dispSig,
            flags: flags
        )

        if let cached = tierSizeCache[key] {
            return cached
        }

        let probeView = DockBarView(
            slot: slot,
            layoutState: layoutState,
            settings: settings,
            systemMonitor: systemMonitor,
            thermalFan: thermalFan,
            displayManager: displayManager,
            vietnameseInput: vietnameseInput,
            dropShelf: dropShelf,
            remoteService: remoteService,
            onSelectTab: { _ in },
            onOpenProcesses: { _ in },
            onToggleDropShelf: {},
            onOpenOverflow: nil,
            forcedTier: tier,
            forcedIsVertical: isVertical,
            isPopupPreview: false
        )
        let probeHost = NSHostingView(rootView: probeView)
        probeHost.sizingOptions = .intrinsicContentSize
        probeHost.layoutSubtreeIfNeeded()
        let fit = probeHost.fittingSize
        // +2pt horizontal safety margin prevents subpixel rounding from ever squeezing or wrapping labels
        let extraW: CGFloat = isVertical ? 0.0 : 2.0
        let extraH: CGFloat = isVertical ? 2.0 : 0.0
        let measured = NSSize(width: max(32, ceil(fit.width) + extraW), height: max(28, ceil(fit.height) + extraH))

        if tierSizeCache.count >= 256 {
            tierSizeCache.removeAll(keepingCapacity: true)
        }
        tierSizeCache[key] = measured
        return measured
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

    private func applyFrame(holder: SlotPanelHolder, targetFrame: NSRect, animated: Bool) {
        guard let panel = holder.panel else { return }
        if holder.isHiddenForDockOverlap || holder.isOutOfSpace {
            // Keep hidden frame synced silently while faded out / out of space
            panel.setFrame(targetFrame, display: false)
            return
        }
        if !panel.isVisible && !isHiddenForFullScreen {
            panel.ignoresMouseEvents = false
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()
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
              let posVal = safeAXValue(posRef), let sizeVal = safeAXValue(sizeRef) else {
            cachedAXDockList = nil
            cachedFirstDockItem = nil
            cachedLastDockItem = nil
            return nil
        }

        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        AXValueGetValue(posVal, .cgPoint, &axPos)
        AXValueGetValue(sizeVal, .cgSize, &axSize)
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
                  let ip = safeAXValue(ipRef), let isz = safeAXValue(isRef) else { continue }
            var ipt = CGPoint.zero; var isize = CGSize.zero
            AXValueGetValue(ip, .cgPoint, &ipt)
            AXValueGetValue(isz, .cgSize, &isize)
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
        cachedRect = nil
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
              let posVal = safeAXValue(posRef), let sizeVal = safeAXValue(sizeRef) else {
            return
        }

        var axPos = CGPoint.zero
        var axSize = CGSize.zero
        AXValueGetValue(posVal, .cgPoint, &axPos)
        AXValueGetValue(sizeVal, .cgSize, &axSize)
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
                  let ip = safeAXValue(ipRef), let isz = safeAXValue(isRef) else { continue }
            var ipt = CGPoint.zero; var isize = CGSize.zero
            AXValueGetValue(ip, .cgPoint, &ipt)
            AXValueGetValue(isz, .cgSize, &isize)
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
