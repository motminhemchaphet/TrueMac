import AppKit
import Carbon
import CoreGraphics
import Foundation

final class RemoteInputExecutor: @unchecked Sendable {
    private let lock = NSLock()
    private var remX: Double = 0
    private var remY: Double = 0
    private var isLeftDown: Bool = false

    func moveMouse(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        let safeDX = max(-10_000.0, min(10_000.0, dx))
        let safeDY = max(-10_000.0, min(10_000.0, dy))

        lock.lock()
        defer { lock.unlock() }

        let current = CGEvent(source: nil)?.location ?? currentQuartzCursorLocation()
        remX += safeDX
        remY += safeDY
        let moveX = remX.rounded(.towardZero)
        let moveY = remY.rounded(.towardZero)
        remX -= moveX
        remY -= moveY
        guard moveX != 0 || moveY != 0 else { return }

        let rawTarget = CGPoint(x: current.x + moveX, y: current.y + moveY)
        let clamped = clampToDisplays(rawTarget)
        let type: CGEventType = isLeftDown ? .leftMouseDragged : .mouseMoved

        guard let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: clamped, mouseButton: .left) else { return }
        ev.setIntegerValueField(.mouseEventDeltaX, value: Int64(moveX))
        ev.setIntegerValueField(.mouseEventDeltaY, value: Int64(moveY))
        ev.post(tap: .cghidEventTap)
    }

    func mouseClick(button: String, action: String) {
        lock.lock()
        let current = CGEvent(source: nil)?.location ?? currentQuartzCursorLocation()
        let clamped = clampToDisplays(current)

        let cgButton: CGMouseButton
        let downType: CGEventType
        let upType: CGEventType
        switch button {
        case "right":
            cgButton = .right
            downType = .rightMouseDown
            upType = .rightMouseUp
        case "middle":
            cgButton = .center
            downType = .otherMouseDown
            upType = .otherMouseUp
        default:
            cgButton = .left
            downType = .leftMouseDown
            upType = .leftMouseUp
        }

        switch action {
        case "down":
            if cgButton == .left { isLeftDown = true }
            lock.unlock()
            postMouse(type: downType, button: cgButton, at: clamped, clickState: 1)
        case "up":
            if cgButton == .left { isLeftDown = false }
            lock.unlock()
            postMouse(type: upType, button: cgButton, at: clamped, clickState: 1)
        case "double":
            if cgButton == .left { isLeftDown = false }
            lock.unlock()
            postMouse(type: downType, button: cgButton, at: clamped, clickState: 1)
            postMouse(type: upType, button: cgButton, at: clamped, clickState: 1)
            usleep(20_000)
            postMouse(type: downType, button: cgButton, at: clamped, clickState: 2)
            postMouse(type: upType, button: cgButton, at: clamped, clickState: 2)
        default: // "click"
            if cgButton == .left { isLeftDown = false }
            lock.unlock()
            postMouse(type: downType, button: cgButton, at: clamped, clickState: 1)
            usleep(12_000)
            postMouse(type: upType, button: cgButton, at: clamped, clickState: 1)
        }
    }

    func scroll(dx: Double, dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        let clampedDX = max(-10_000.0, min(10_000.0, dx))
        let clampedDY = max(-10_000.0, min(10_000.0, dy))
        let pxY = Int32(clampedDY.rounded())
        let pxX = Int32(clampedDX.rounded())
        guard pxX != 0 || pxY != 0 else { return }
        guard let ev = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: pxY,
            wheel2: pxX,
            wheel3: 0
        ) else { return }
        ev.post(tap: .cghidEventTap)
    }

    func typeUnicodeText(_ text: String) {
        guard !text.isEmpty else { return }
        let src = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        var idx = 0
        let chunkSize = 16
        while idx < units.count {
            var end = min(units.count, idx + chunkSize)
            if end < units.count && UTF16.isLeadSurrogate(units[end - 1]) && end > idx + 1 {
                end -= 1
            }
            var slice = Array(units[idx..<end])
            if let down = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) {
                down.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                up.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            idx = end
            if idx < units.count {
                usleep(4_000)
            }
        }
    }

    func pressKey(_ key: String, modifiers: [String]) {
        let normalized = key.lowercased()

        // Special macOS system actions
        if normalized == "mission_control" {
            // Standard Control + Up Arrow fallback if Mission Control shortcut isn't invoked directly
            postKeyCode(CGKeyCode(kVK_UpArrow), flags: .maskControl)
            return
        }
        if normalized == "lock_screen" {
            postKeyCode(CGKeyCode(kVK_ANSI_Q), flags: [.maskControl, .maskCommand])
            return
        }
        if normalized == "screenshot" {
            postKeyCode(CGKeyCode(kVK_ANSI_4), flags: [.maskCommand, .maskShift])
            return
        }

        guard let keyCode = virtualKeyCode(for: normalized) else { return }
        var flags: CGEventFlags = []
        for mod in modifiers {
            switch mod.lowercased() {
            case "cmd", "command", "meta": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "opt", "alt", "option": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            default: break
            }
        }
        postKeyCode(keyCode, flags: flags)
    }

    func pressMediaKey(_ action: String) {
        let nxKey: Int
        switch action.lowercased() {
        case "volup", "vol_up": nxKey = 0        // NX_KEYTYPE_SOUND_UP
        case "voldown", "vol_down": nxKey = 1    // NX_KEYTYPE_SOUND_DOWN
        case "brightup", "bright_up": nxKey = 2  // NX_KEYTYPE_BRIGHTNESS_UP
        case "brightdown", "bright_down": nxKey = 3 // NX_KEYTYPE_BRIGHTNESS_DOWN
        case "mute": nxKey = 7                   // NX_KEYTYPE_MUTE
        case "play", "playpause": nxKey = 16     // NX_KEYTYPE_PLAY
        case "next": nxKey = 17                  // NX_KEYTYPE_NEXT
        case "prev", "previous": nxKey = 18      // NX_KEYTYPE_PREVIOUS
        default: return
        }
        postHIDMediaKey(nxKey, down: true)
        usleep(12_000)
        postHIDMediaKey(nxKey, down: false)
    }

    // MARK: - Private Helpers

    private func postMouse(type: CGEventType, button: CGMouseButton, at point: CGPoint, clickState: Int64) {
        guard let ev = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        ev.setIntegerValueField(.mouseEventClickState, value: clickState)
        ev.post(tap: .cghidEventTap)
    }

    private func postKeyCode(_ code: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        usleep(8_000)
        up.post(tap: .cghidEventTap)
    }

    private func postHIDMediaKey(_ key: Int, down: Bool) {
        let sendBlock: @Sendable () -> Void = {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = (key << 16) | ((down ? 0xa : 0xb) << 8)
            let ev = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )
            ev?.cgEvent?.post(tap: .cgSessionEventTap)
        }
        if Thread.isMainThread {
            sendBlock()
        } else {
            DispatchQueue.main.async(execute: sendBlock)
        }
    }

    private func currentQuartzCursorLocation() -> CGPoint {
        if let loc = CGEvent(source: nil)?.location {
            return loc
        }
        let b = CGDisplayBounds(CGMainDisplayID())
        return CGPoint(x: b.midX, y: b.midY)
    }

    private func clampToDisplays(_ pt: CGPoint) -> CGPoint {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displays, &displayCount)

        guard !displays.isEmpty else { return pt }
        var closestPoint = pt
        var bestDist = Double.greatestFiniteMagnitude
        for d in displays {
            let bounds = CGDisplayBounds(d)
            if bounds.contains(pt) {
                return pt
            }
            let cx = min(max(pt.x, bounds.minX), bounds.maxX - 1)
            let cy = min(max(pt.y, bounds.minY), bounds.maxY - 1)
            let dist = hypot(pt.x - cx, pt.y - cy)
            if dist < bestDist {
                bestDist = dist
                closestPoint = CGPoint(x: cx, y: cy)
            }
        }
        return closestPoint
    }

    private func virtualKeyCode(for name: String) -> CGKeyCode? {
        let map: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
            "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H,
            "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
            "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P,
            "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
            "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
            "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
            "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "enter": kVK_Return, "return": kVK_Return,
            "backspace": kVK_Delete, "delete": kVK_ForwardDelete,
            "tab": kVK_Tab, "space": kVK_Space, "escape": kVK_Escape, "esc": kVK_Escape,
            "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "down": kVK_DownArrow, "up": kVK_UpArrow,
            "home": kVK_Home, "end": kVK_End,
            "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4,
            "f5": kVK_F5, "f6": kVK_F6, "f7": kVK_F7, "f8": kVK_F8,
            "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12
        ]
        guard let raw = map[name] else { return nil }
        return CGKeyCode(raw)
    }
}
