import Foundation
import AppKit
import SwiftUI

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
    private var wasVisibleBeforeFullScreen: Bool = false

    private let shelf: DropShelfService
    private let settings: AppSettings

    init(shelf: DropShelfService, settings: AppSettings) {
        self.shelf = shelf
        self.settings = settings
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle(anchoredAbove dockFrame: NSRect?) {
        if isVisible {
            hide()
        } else {
            show(anchoredAbove: dockFrame)
        }
    }

    func show(anchoredAbove dockFrame: NSRect?) {
        if panel == nil {
            createPanel()
        }
        guard let panel = panel else { return }
        shelf.pruneMissingFiles()
        resizeToFit(anchorDockFrame: hasUserRepositioned ? nil : dockFrame)
        panel.alphaValue = 0.0
        panel.orderFrontRegardless()
        shelf.isShelfVisible = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
        }
    }

    func hide() {
        guard let panel = panel else { return }
        shelf.isShelfVisible = false
        panel.orderOut(nil)
    }

    func refreshSizeIfVisible() {
        guard isVisible else { return }
        DispatchQueue.main.async { [weak self] in
            self?.resizeToFit(anchorDockFrame: nil)
        }
    }

    func setHiddenForFullScreen(_ hidden: Bool) {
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
                _ = self.shelf.addURLs(urls)
                self.refreshSizeIfVisible()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: p,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.isVisible == true {
                    self?.hasUserRepositioned = true
                }
            }
        }

        self.hostingController = hosting
        self.panel = p
    }

    private func resizeToFit(anchorDockFrame: NSRect?) {
        guard let panel = panel, let hosting = hostingController else { return }
        hosting.view.layoutSubtreeIfNeeded()
        let fitting = hosting.view.fittingSize
        let w = max(424, ceil(fitting.width))
        let h = max(180, min(520, ceil(fitting.height)))

        let screen = NSScreen.screens.first(where: {
            if let anchor = anchorDockFrame {
                return $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY))
            }
            return $0.frame.contains(CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        }) ?? NSScreen.main ?? NSScreen.screens.first

        var newOrigin = panel.frame.origin
        if let anchor = anchorDockFrame, let scr = screen {
            let desiredX = anchor.midX - w / 2.0
            let clampedX = min(scr.frame.maxX - w - 10, max(scr.frame.minX + 10, desiredX))
            let desiredY = anchor.maxY + 8.0
            let clampedY = min(scr.visibleFrame.maxY - h - 10, max(scr.frame.minY + 10, desiredY))
            newOrigin = CGPoint(x: clampedX, y: clampedY)
        } else if let scr = screen {
            // Keep bottom edge anchored cleanly when items are added/removed
            let clampedX = min(scr.frame.maxX - w - 8, max(scr.frame.minX + 8, newOrigin.x))
            let clampedY = min(scr.visibleFrame.maxY - h - 8, max(scr.frame.minY + 8, newOrigin.y))
            newOrigin = CGPoint(x: clampedX, y: clampedY)
        }

        panel.setFrame(NSRect(origin: newOrigin, size: NSSize(width: w, height: h)), display: true)
    }
}
