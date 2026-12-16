import AppKit
import Carbon.HIToolbox

/// End-to-end Vietnamese IME self-test (launched with `--ime-selftest`).
/// Opens a private NSTextView window, posts simulated *physical* HID key events (with and without
/// realistic key rollover) through the real CGEventTap pipeline, then records what actually landed.
@MainActor
final class IMESelfTest {
    private static var retained: IMESelfTest?

    private let service: VietnameseInputService
    private let window: NSWindow
    private let textView: NSTextView
    private let hidSource = CGEventSource(stateID: .hidSystemState)
    private var report: [String] = []

    private static let keyMap: [Character: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
        "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
        "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
        "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
        "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
        "z": kVK_ANSI_Z, " ": kVK_Space
    ]

    static func startIfRequested(service: VietnameseInputService) {
        guard CommandLine.arguments.contains("--ime-selftest") else { return }
        let test = IMESelfTest(service: service)
        retained = test
        Task { @MainActor in await test.run() }
    }

    private init(service: VietnameseInputService) {
        self.service = service
        window = NSWindow(contentRect: NSRect(x: 200, y: 300, width: 520, height: 160),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "True Mac — IME Self-Test"
        textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 160))
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.font = .systemFont(ofSize: 18)
        window.contentView = textView
    }

    private func post(_ key: Character, down: Bool) {
        guard let code = Self.keyMap[key],
              let ev = CGEvent(keyboardEventSource: hidSource, virtualKey: CGKeyCode(code), keyDown: down) else { return }
        ev.flags = []
        ev.post(tap: .cghidEventTap)
    }

    private func sleepMs(_ ms: UInt64) async {
        try? await Task.sleep(nanoseconds: ms * 1_000_000)
    }

    private func type(_ keys: String, rollover: Bool) async {
        let chars = Array(keys)
        if rollover {
            // Fast typist: next key goes down BEFORE previous key comes up
            var prev: Character? = nil
            for c in chars {
                post(c, down: true)
                await sleepMs(18)
                if let p = prev { post(p, down: false) }
                prev = c
                await sleepMs(40)
            }
            if let p = prev { post(p, down: false) }
        } else {
            for c in chars {
                post(c, down: true)
                await sleepMs(25)
                post(c, down: false)
                await sleepMs(70)
            }
        }
        await sleepMs(350)
    }

    private func run() async {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        await sleepMs(1500)

        report.append("tapRunning=\(service.isTapRunning) ax=\(AXIsProcessTrusted()) pressAndHold=\(UserDefaults.standard.object(forKey: "ApplePressAndHoldEnabled") ?? "default")")

        let cases: [(String, String)] = [
            ("cuar ", "của "), ("tieengs ", "tiếng "), ("looix ", "lỗi "),
            ("ddeer ", "để "), ("dduowcj ", "được ")
        ]

        let variants: [(String, Int, Bool)] = [
            ("atomic vk=0", 0, false), ("atomic vk=66", 66, false),
            ("atomic vk=255", 255, false), ("stepByStep vk=66", 66, true)
        ]

        for (name, vk, step) in variants {
            service.debugOverrideUnicodeVK = vk
            service.debugOverrideStepByStep = step
            for rollover in [false, true] {
                var pass = 0
                var fails: [String] = []
                for (input, expected) in cases {
                    window.makeKeyAndOrderFront(nil)
                    window.makeFirstResponder(textView)
                    textView.string = ""
                    await sleepMs(120)
                    await type(input, rollover: rollover)
                    let got = textView.string
                    if got == expected { pass += 1 } else { fails.append("'\(input)'→'\(got)'") }
                }
                report.append("[\(name) rollover=\(rollover)] \(pass)/\(cases.count) \(fails.joined(separator: " "))")
            }
        }

        service.debugOverrideUnicodeVK = nil
        service.debugOverrideStepByStep = nil
        let out = report.joined(separator: "\n") + "\n"
        try? out.write(toFile: "/tmp/truemac-ime-selftest.txt", atomically: true, encoding: .utf8)
        await sleepMs(200)
        NSApp.terminate(nil)
    }
}
