import Foundation
import AppKit
import SwiftUI
import Combine

/// Non-activating floating panel that accepts Finder file drops anywhere on its surface
/// and stays visible while the user switches between Finder, Chrome, Mail, Zalo, etc.
private final class DropShelfPanel: NSPanel, NSDraggingDestination {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    var onDragHoverChanged: ((Bool) -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard Self.hasFileURLs(in: sender) else { return [] }
        onDragHoverChanged?(true)
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard Self.hasFileURLs(in: sender) else { return [] }
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        onDragHoverChanged?(false)
    }

    func draggingEnded(_ sender: NSDraggingInfo) {
        onDragHoverChanged?(false)
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragHoverChanged?(false)
        let urls = Self.extractFileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    static func hasFileURLs(in info: NSDraggingInfo) -> Bool {
        info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    static func extractFileURLs(from info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}

@MainActor
final class DropShelfPanelController: NSObject {
    private var panel: DropShelfPanel?
    private var hostingController: NSHostingController<DropShelfView>?
    private var hasUserRepositioned: Bool = false
    private var isProgrammaticFrameUpdate: Bool = false
    private var wasVisibleBeforeFullScreen: Bool = false
    private var isFullScreenHidden: Bool = false

    // Drag-to-auto-reveal state (Dropover / Yoink gesture & edge detection)
    nonisolated(unsafe) private var mouseDownMonitor: Any?
    nonisolated(unsafe) private var mouseUpMonitor: Any?
    nonisolated(unsafe) private var windowMoveObserver: NSObjectProtocol?
    nonisolated(unsafe) private var dragPollTimer: Timer?
    private var pendingAutoCollapseWork: DispatchWorkItem?
    private var dockFrameProvider: () -> NSRect? = { nil }
    private var isTrackingMouseDrag: Bool = false
    private var dragStartTime: CFAbsoluteTime = 0
    private var initialDragPBChangeCount: Int = 0
    private var lastSamplePoint: NSPoint = .zero
    private var lastDXSign: Int = 0
    private var lastDYSign: Int = 0
    private var shakeReversalTimes: [CFAbsoluteTime] = []
    private var autoOpenedForCurrentDrag: Bool = false
    private var itemsCountAtAutoOpen: Int = 0

    private let shelf: DropShelfService
    private let settings: AppSettings
    private var cancellables = Set<AnyCancellable>()

    init(shelf: DropShelfService, settings: AppSettings) {
        self.shelf = shelf
        self.settings = settings
        super.init()

        shelf.onExternalDragOutFinished = { [weak self] op in
            guard let self = self, op != [], self.settings.dropShelfAutoCollapseAfterDrag else { return }
            self.scheduleAutoCollapse(delay: self.shelf.items.isEmpty ? 0.35 : 1.1)
        }

        Publishers.CombineLatest(shelf.$items.map(\.count), shelf.$previewItemID)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _ in
                DispatchQueue.main.async { [weak self] in
                    self?.refreshSizeIfVisible()
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        dragPollTimer?.invalidate()
        if let m = mouseDownMonitor { NSEvent.removeMonitor(m) }
        if let m = mouseUpMonitor { NSEvent.removeMonitor(m) }
        if let obs = windowMoveObserver { NotificationCenter.default.removeObserver(obs) }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle(anchoredAbove dockFrame: NSRect?, preferredEdge: NSRectEdge = .maxY) {
        pendingAutoCollapseWork?.cancel()
        if isVisible {
            hide()
        } else {
            show(anchoredAbove: dockFrame, preferredEdge: preferredEdge)
        }
    }

    func show(anchoredAbove dockFrame: NSRect?, preferredEdge: NSRectEdge = .maxY) {
        guard !isFullScreenHidden else { return }
        pendingAutoCollapseWork?.cancel()
        autoOpenedForCurrentDrag = false
        if panel == nil {
            createPanel()
        }
        guard let panel = panel else { return }
        shelf.pruneMissingFiles()
        resizeToFit(anchorDockFrame: hasUserRepositioned ? nil : dockFrame, nearCursor: nil, preferredEdge: preferredEdge)
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        shelf.isShelfVisible = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }
    }

    func showNearCursorForDrag(_ cursorPoint: NSPoint) {
        guard !isFullScreenHidden else { return }
        pendingAutoCollapseWork?.cancel()
        if panel == nil {
            createPanel()
        }
        guard let panel = panel else { return }
        shelf.pruneMissingFiles()
        resizeToFit(anchorDockFrame: nil, nearCursor: cursorPoint)
        if !panel.isVisible {
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            shelf.isShelfVisible = true
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
            }
        }
    }

    func hide() {
        pendingAutoCollapseWork?.cancel()
        autoOpenedForCurrentDrag = false
        guard let panel = panel else { return }
        shelf.isShelfVisible = false
        panel.orderOut(nil)
    }

    func refreshSizeIfVisible() {
        guard isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            self?.resizeToFit(anchorDockFrame: nil, nearCursor: nil)
        }
    }

    func setHiddenForFullScreen(_ hidden: Bool) {
        isFullScreenHidden = hidden
        if hidden {
            wasVisibleBeforeFullScreen = isVisible
            if isVisible {
                panel?.orderOut(nil)
            }
        } else if wasVisibleBeforeFullScreen {
            wasVisibleBeforeFullScreen = false
            panel?.orderFrontRegardless()
        }
    }

    // MARK: - Dropover / Yoink Style Global File-Drag Auto-Reveal & Auto-Collapse

    func startDragAutoRevealMonitor(dockFrameProvider: @escaping () -> NSRect?) {
        self.dockFrameProvider = dockFrameProvider
        if let m = mouseDownMonitor { NSEvent.removeMonitor(m); mouseDownMonitor = nil }
        if let m = mouseUpMonitor { NSEvent.removeMonitor(m); mouseUpMonitor = nil }

        mouseDownMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.beginPotentialDragWatch()
            }
        }

        mouseUpMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finishDragWatch()
            }
        }
    }

    private func beginPotentialDragWatch() {
        guard settings.dropShelfAutoRevealOnDrag, !isFullScreenHidden, !shelf.isInternalDragOutActive else {
            return
        }
        dragPollTimer?.invalidate()
        isTrackingMouseDrag = true
        dragStartTime = CFAbsoluteTimeGetCurrent()
        initialDragPBChangeCount = NSPasteboard(name: .drag).changeCount
        lastSamplePoint = NSEvent.mouseLocation
        lastDXSign = 0
        lastDYSign = 0
        shakeReversalTimes.removeAll(keepingCapacity: true)
        autoOpenedForCurrentDrag = false
        itemsCountAtAutoOpen = shelf.items.count

        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollActiveDrag()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragPollTimer = timer
    }

    private func pollActiveDrag() {
        guard isTrackingMouseDrag else {
            dragPollTimer?.invalidate()
            dragPollTimer = nil
            return
        }

        // If mouse button is no longer held, end drag watch cleanly
        if (NSEvent.pressedMouseButtons & 1) == 0 {
            finishDragWatch()
            return
        }

        guard settings.dropShelfAutoRevealOnDrag, !isFullScreenHidden, !shelf.isInternalDragOutActive else {
            return
        }

        // If already visible (manually or auto-opened), stop searching until drop finishes
        if isVisible {
            return
        }

        let dragPB = NSPasteboard(name: .drag)
        let pbChanged = (dragPB.changeCount != initialDragPBChangeCount)
        guard pbChanged,
              dragPB.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else {
            // Update baseline point while waiting for Finder drag session to populate drag pasteboard
            lastSamplePoint = NSEvent.mouseLocation
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        let pt = NSEvent.mouseLocation
        let dx = pt.x - lastSamplePoint.x
        let dy = pt.y - lastSamplePoint.y

        // 1. Shake Gesture Detection (Dropover style): 3 rapid direction reversals within 0.65s
        var didTrigger = false
        if abs(dx) >= 12.0 {
            let sign = dx > 0 ? 1 : -1
            if lastDXSign != 0 && sign != lastDXSign {
                shakeReversalTimes.append(now)
            }
            lastDXSign = sign
            lastSamplePoint.x = pt.x
        }
        if abs(dy) >= 12.0 {
            let sign = dy > 0 ? 1 : -1
            if lastDYSign != 0 && sign != lastDYSign {
                shakeReversalTimes.append(now)
            }
            lastDYSign = sign
            lastSamplePoint.y = pt.y
        }
        shakeReversalTimes.removeAll { now - $0 > 0.65 }
        if shakeReversalTimes.count >= 3 {
            didTrigger = true
        }

        // 2. Screen Edge or Dock Proximity Detection (Yoink style): cursor near left/right edge or Dock Bar
        if !didTrigger && (now - dragStartTime) >= 0.16 {
            if let scr = NSScreen.screens.first(where: { $0.frame.contains(pt) }) ?? NSScreen.main {
                let nearLeftEdge = (pt.x <= scr.frame.minX + 12.0)
                let nearRightEdge = (pt.x >= scr.frame.maxX - 12.0)
                if nearLeftEdge || nearRightEdge {
                    didTrigger = true
                }
            }
            if !didTrigger, let dockRect = dockFrameProvider(), dockRect.insetBy(dx: -20, dy: -20).contains(pt) {
                didTrigger = true
            }
        }

        if didTrigger {
            autoOpenedForCurrentDrag = true
            itemsCountAtAutoOpen = shelf.items.count
            showNearCursorForDrag(pt)
        }
    }

    private func finishDragWatch() {
        dragPollTimer?.invalidate()
        dragPollTimer = nil
        guard isTrackingMouseDrag else { return }
        isTrackingMouseDrag = false

        guard autoOpenedForCurrentDrag else { return }

        // Slight delay so performDragOperation completes before we inspect item count
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self = self else { return }
            let droppedFiles = self.shelf.items.count > self.itemsCountAtAutoOpen
            if !droppedFiles && !self.shelf.isDragHoveringShelf {
                // User dragged away without dropping -> collapse right away
                self.scheduleAutoCollapse(delay: 0.20)
            } else if droppedFiles && self.settings.dropShelfAutoCollapseAfterDrag {
                // User dropped files -> show confirmation briefly, then tuck away cleanly if cursor left shelf
                self.scheduleAutoCollapse(delay: 1.45)
            }
        }
    }

    private func scheduleAutoCollapse(delay: TimeInterval) {
        pendingAutoCollapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, let panel = self.panel, panel.isVisible else { return }
            // Keep open if user is currently hovering/interacting inside the shelf panel
            if panel.frame.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) || self.shelf.isInternalDragOutActive {
                return
            }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.20
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.shelf.isShelfVisible = false
                    self.panel?.orderOut(nil)
                    self.panel?.alphaValue = 1.0
                    self.autoOpenedForCurrentDrag = false
                }
            })
        }
        pendingAutoCollapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func createPanel() {
        let rootView = DropShelfView(
            shelf: shelf,
            settings: settings,
            onClose: { [weak self] in
                self?.hide()
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        hosting.view.wantsLayer = true
        hosting.view.layer?.backgroundColor = NSColor.clear.cgColor

        let p = DropShelfPanel(
            contentRect: NSRect(x: 0, y: 0, width: 424, height: 280),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        // Omit `.fullScreenAuxiliary` so it stays hidden in Full-Screen Spaces just like the Dock
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.contentViewController = hosting
        p.registerForDraggedTypes([.fileURL])

        p.onDragHoverChanged = { [weak self] hovering in
            Task { @MainActor [weak self] in
                self?.shelf.isDragHoveringShelf = hovering
            }
        }
        p.onFilesDropped = { [weak self] urls in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let added = self.shelf.addURLs(urls)
                self.refreshSizeIfVisible()
                if added > 0 && self.autoOpenedForCurrentDrag && self.settings.dropShelfAutoCollapseAfterDrag {
                    self.scheduleAutoCollapse(delay: 1.45)
                }
            }
        }

        if let obs = windowMoveObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        windowMoveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: p,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.isVisible == true && self?.isProgrammaticFrameUpdate == false {
                    self?.hasUserRepositioned = true
                }
            }
        }

        self.hostingController = hosting
        self.panel = p
    }

    private func resizeToFit(anchorDockFrame: NSRect?, nearCursor cursorPoint: NSPoint?, preferredEdge: NSRectEdge = .maxY) {
        guard let panel = panel, let hosting = hostingController else { return }
        hosting.view.layoutSubtreeIfNeeded()
        let fitting = hosting.view.fittingSize
        let w = max(424, ceil(fitting.width))
        let h = max(180, min(560, ceil(fitting.height)))

        let screen = NSScreen.screens.first(where: {
            if let cursor = cursorPoint {
                return $0.frame.contains(cursor)
            }
            if let anchor = anchorDockFrame {
                return $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY))
            }
            return $0.frame.contains(CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        }) ?? NSScreen.main ?? NSScreen.screens.first

        var newOrigin = panel.frame.origin
        if let cursor = cursorPoint, let scr = screen {
            // Place shelf right beside/slightly above cursor so user drops in one effortless wrist motion
            let preferredX = (cursor.x >= scr.frame.midX) ? (cursor.x - w + 48) : (cursor.x - 48)
            let clampedX = min(scr.frame.maxX - w - 12, max(scr.frame.minX + 12, preferredX))
            let preferredY = cursor.y - h * 0.45
            let clampedY = min(scr.visibleFrame.maxY - h - 10, max(scr.visibleFrame.minY + 10, preferredY))
            newOrigin = CGPoint(x: clampedX, y: clampedY)
        } else if let anchor = anchorDockFrame, let scr = screen {
            let desiredX: CGFloat
            let desiredY: CGFloat
            switch preferredEdge {
            case .maxX:
                desiredX = anchor.maxX + 8.0
                desiredY = anchor.midY - h / 2.0
            case .minX:
                desiredX = anchor.minX - w - 8.0
                desiredY = anchor.midY - h / 2.0
            case .minY:
                desiredX = anchor.midX - w / 2.0
                desiredY = anchor.minY - h - 8.0
            default:
                desiredX = anchor.midX - w / 2.0
                desiredY = anchor.maxY + 8.0
            }
            let clampedX = min(scr.frame.maxX - w - 10, max(scr.frame.minX + 10, desiredX))
            let clampedY = min(scr.visibleFrame.maxY - h - 10, max(scr.frame.minY + 10, desiredY))
            newOrigin = CGPoint(x: clampedX, y: clampedY)
        } else if let scr = screen {
            let clampedX = min(scr.frame.maxX - w - 8, max(scr.frame.minX + 8, newOrigin.x))
            let clampedY = min(scr.visibleFrame.maxY - h - 8, max(scr.frame.minY + 8, newOrigin.y))
            newOrigin = CGPoint(x: clampedX, y: clampedY)
        }

        isProgrammaticFrameUpdate = true
        panel.setFrame(NSRect(origin: newOrigin, size: NSSize(width: w, height: h)), display: true)
        isProgrammaticFrameUpdate = false
    }
}
