import Foundation

/// Pure, deterministic Vietnamese Simple Telex Engine with OpenKey-grade Auto-Restore.
///
/// Key guarantees:
/// 1. Simple Telex: standalone `w` / `W` NEVER becomes `ư` / `Ư` (outputs literal `w` / `W`).
///    `w` only modifies preceding vowels: `aw -> ă`, `ow -> ơ`, `uw -> ư`, `uow -> ươ`.
/// 2. Standard Telex pairs: `aa -> â`, `ee -> ê`, `oo -> ô`, `dd -> đ`, tones `s/f/r/x/j/z`.
/// 3. Repeat modifier/tone to undo (`aww -> aw`, `ddd -> dd`, `ass -> as`).
/// 4. Auto-Restore (`rawKeystrokes`): Tracks raw ASCII keys for the current word. If typing
///    continues into a non-Vietnamese/English/code word (e.g. `const`, `disabled`, `defined`,
///    `display`, `dashboard`, `export`, `download`), the engine automatically restores the exact
///    raw ASCII keystrokes so ZERO letters are ever lost in VS Code, Terminal, or any app!
struct SimpleTelexEngine: Sendable {
    enum Tone: Int, CaseIterable, Sendable {
        case none = 0
        case sac = 1    // s
        case huyen = 2  // f
        case hoi = 3    // r
        case nga = 4    // x
        case nang = 5   // j
    }

    enum BaseVowel: Character, Sendable {
        case a = "a", aBreve = "ă", aCircumflex = "â"
        case e = "e", eCircumflex = "ê"
        case i = "i"
        case o = "o", oCircumflex = "ô", oHorn = "ơ"
        case u = "u", uHorn = "ư"
        case y = "y"

        var isModifiedShape: Bool {
            switch self {
            case .aBreve, .aCircumflex, .eCircumflex, .oCircumflex, .oHorn, .uHorn:
                return true
            default:
                return false
            }
        }

        var plainASCII: Character {
            switch self {
            case .a, .aBreve, .aCircumflex: return "a"
            case .e, .eCircumflex: return "e"
            case .i: return "i"
            case .o, .oCircumflex, .oHorn: return "o"
            case .u, .uHorn: return "u"
            case .y: return "y"
            }
        }
    }

    struct CharUnit: Equatable, Sendable {
        var rawChar: Character
        var vowel: BaseVowel?
        var tone: Tone = .none
        var isUpper: Bool = false

        var rendered: Character {
            if let v = vowel {
                return SimpleTelexEngine.renderVowel(v, tone: tone, upper: isUpper)
            }
            return rawChar
        }

        static func consonant(_ c: Character) -> CharUnit {
            CharUnit(rawChar: c, vowel: nil, tone: .none, isUpper: c.isUppercase)
        }

        static func vowel(_ v: BaseVowel, tone: Tone = .none, upper: Bool) -> CharUnit {
            CharUnit(rawChar: " ", vowel: v, tone: tone, isUpper: upper)
        }
    }

    struct ProcessResult: Equatable, Sendable {
        let backspaceCount: Int
        let replacement: String
        let consumed: Bool
    }

    private(set) var buffer: [CharUnit] = []
    /// Raw ASCII characters typed in the current word (used for zero-loss Auto-Restore!)
    private var rawKeystrokes: [Character] = []
    /// True once this word was auto-restored as a non-Vietnamese/English/code token
    private var wordLockedAsRaw: Bool = false
    private var undoneDoubleKeys: Set<Character> = []
    private var undoneToneKey: Character? = nil

    var currentWord: String {
        String(buffer.map(\.rendered))
    }

    mutating func reset() {
        buffer.removeAll(keepingCapacity: true)
        rawKeystrokes.removeAll(keepingCapacity: true)
        wordLockedAsRaw = false
        undoneDoubleKeys.removeAll(keepingCapacity: true)
        undoneToneKey = nil
    }

    /// Checks directly on `buffer` whether any Vietnamese diacritic, modified vowel, or `đ` is currently active.
    private var hasVietnameseModificationInBuffer: Bool {
        for u in buffer {
            if u.tone != .none { return true }
            if u.vowel?.isModifiedShape == true { return true }
            if u.rawChar == "đ" || u.rawChar == "Đ" { return true }
        }
        return false
    }

    /// Keeps `rawKeystrokes` aligned with the visible buffer after an explicit Telex undo
    /// (e.g. `ama`+`a` -> `ama`, `goo`+`o` -> `goo`, `pass`+`s` -> `pass`, `dd`+`d` -> `dd`)
    /// so subsequent non-Vietnamese letters (like `z` in `amazon` or `g` in `google`)
    /// never trigger `autoRestoreToRaw` with the extra undo keystroke (`amaazon`, `gooogle`).
    private mutating func syncRawKeystrokesAfterUndo() {
        if !hasVietnameseModificationInBuffer {
            rawKeystrokes = buffer.map(\.rendered)
        } else if !rawKeystrokes.isEmpty {
            rawKeystrokes.removeLast()
        }
    }

    mutating func handleBackspace() {
        if !buffer.isEmpty {
            buffer.removeLast()
        }
        rawKeystrokes = buffer.map(\.rendered)
        wordLockedAsRaw = false
        undoneDoubleKeys.removeAll(keepingCapacity: true)
        undoneToneKey = nil
        if buffer.isEmpty {
            reset()
        }
    }

    /// Processes a single ASCII letter key press. Returns transformation delta (backspaces + text).
    mutating func processKey(_ ch: Character) -> ProcessResult {
        guard ch.isASCII && ch.isLetter else {
            reset()
            return ProcessResult(backspaceCount: 0, replacement: "", consumed: false)
        }

        // If this word was already identified as English/code and restored, let all remaining letters pass through untouched!
        if wordLockedAsRaw {
            rawKeystrokes.append(ch)
            buffer.append(.consonant(ch))
            return ProcessResult(backspaceCount: 0, replacement: "", consumed: false)
        }

        let before = currentWord
        let hadTransformationBefore = hasVietnameseModificationInBuffer || (before != String(rawKeystrokes))
        rawKeystrokes.append(ch)

        // Very long token -> auto-restore if transformed and lock as raw
        if rawKeystrokes.count > 14 {
            if hadTransformationBefore {
                return autoRestoreToRaw(before: before)
            }
            wordLockedAsRaw = true
            buffer.append(.consonant(ch))
            return ProcessResult(backspaceCount: 0, replacement: "", consumed: false)
        }

        let lower = Character(ch.lowercased())
        let isUpper = ch.isUppercase

        // 1. Handle 'd' -> 'đ' (and 'đ' + 'd' -> 'dd' undo)
        if lower == "d" {
            if let idx = findLeadingDForDD() {
                if buffer[idx].rawChar == "d" || buffer[idx].rawChar == "D" {
                    if !undoneDoubleKeys.contains("d") {
                        buffer[idx].rawChar = buffer[idx].isUpper ? "Đ" : "đ"
                        return diff(before: before, after: currentWord)
                    }
                } else if buffer[idx].rawChar == "đ" || buffer[idx].rawChar == "Đ" {
                    buffer[idx].rawChar = buffer[idx].isUpper ? "D" : "d"
                    buffer.append(.consonant(ch))
                    undoneDoubleKeys.insert("d")
                    syncRawKeystrokesAfterUndo()
                    return diff(before: before, after: currentWord)
                }
            }
            buffer.append(.consonant(ch))
            return finalizePlainAppend(before: before, appendedChar: ch, hadTransformationBefore: hadTransformationBefore)
        }

        // 2. Handle Simple Telex 'w' (ONLY modifies preceding a/o/u; NEVER turns standalone 'w' into 'ư'!)
        if lower == "w" {
            if let result = tryApplySimpleTelexW(rawChar: ch, before: before) {
                return result
            }
            buffer.append(.consonant(ch))
            return finalizePlainAppend(before: before, appendedChar: ch, hadTransformationBefore: hadTransformationBefore)
        }

        // 3. Handle double-vowel circumflex: aa -> â, ee -> ê, oo -> ô (and undo)
        if lower == "a" || lower == "e" || lower == "o" {
            if let result = tryApplyCircumflex(lower: lower, rawChar: ch, before: before) {
                return result
            }
        }

        // 4. Handle tone marks: s, f, r, x, j, z
        if let targetTone = toneForKey(lower), !buffer.isEmpty, hasAnyVowel() {
            if let result = tryApplyTone(targetTone, keyLower: lower, rawChar: ch, before: before) {
                return result
            }
        }

        // 5. Normal vowel or consonant append
        if let baseV = baseVowelForASCII(lower) {
            buffer.append(.vowel(baseV, tone: .none, upper: isUpper))
        } else {
            buffer.append(.consonant(ch))
        }

        // Auto-upgrade "ưo" + coda/vowel (e.g. "đưo" + "c" -> "đươc", "trưo" + "n" -> "trươn", "tưo" + "i" -> "tươi")
        let upgradedUO = autoUpgradeUHornOIfNeeded()

        if upgradedUO {
            if hadTransformationBefore && !isValidVietnamesePrefixOrSyllable() {
                return autoRestoreToRaw(before: before)
            }
            rebalanceToneIfNeeded()
            return diff(before: before, after: currentWord)
        }

        return finalizePlainAppend(before: before, appendedChar: ch, hadTransformationBefore: hadTransformationBefore)
    }

    /// Automatically upgrades `ưo` -> `ươ` when a valid continuation (`c/m/n/ng/p/t/i/u`) or tone arrives,
    /// supporting both `dduwocj` (`ư` then `o`) and `dduwowcj` (`uw` then `ow`) cleanly!
    private mutating func autoUpgradeUHornOIfNeeded() -> Bool {
        guard buffer.count >= 3 else { return false }
        for i in 0..<(buffer.count - 2) {
            if buffer[i].vowel == .uHorn && buffer[i + 1].vowel == .o {
                // Verify not after 'q'
                if i > 0 && (buffer[i - 1].rawChar == "q" || buffer[i - 1].rawChar == "Q") {
                    continue
                }
                buffer[i + 1].vowel = .oHorn
                return true
            }
        }
        return false
    }

    /// After appending a plain character, checks whether the syllable is still valid Vietnamese.
    /// If the word previously had a Vietnamese transformation (e.g. `cons` -> `cón`) and the new letter (`t`)
    /// breaks Vietnamese phonotactics (`cónt` -> invalid coda `nt`), automatically restores raw ASCII (`const`)!
    private mutating func finalizePlainAppend(before: String, appendedChar: Character, hadTransformationBefore: Bool) -> ProcessResult {
        if hadTransformationBefore {
            if !isValidVietnamesePrefixOrSyllable() {
                return autoRestoreToRaw(before: before)
            }
            // Still valid Vietnamese -> re-balance tone placement if needed (e.g. "hòa" + "n" -> "hoàn")
            if let existingTone = extractAndClearTone() {
                placeTone(existingTone)
                let after = currentWord
                if after != before + String(appendedChar) {
                    return diff(before: before, after: after)
                }
            }
        }
        return ProcessResult(backspaceCount: 0, replacement: "", consumed: false)
    }

    private mutating func autoRestoreToRaw(before: String) -> ProcessResult {
        let rawWord = String(rawKeystrokes)
        wordLockedAsRaw = true
        buffer = rawKeystrokes.map { ch in
            if let v = baseVowelForASCII(Character(ch.lowercased())) {
                return .vowel(v, tone: .none, upper: ch.isUppercase)
            }
            return .consonant(ch)
        }
        return diff(before: before, after: rawWord)
    }

    // MARK: - Transformation Rules

    private func findLeadingDForDD() -> Int? {
        guard !buffer.isEmpty else { return nil }
        let c = buffer[0].rawChar
        guard c == "d" || c == "D" || c == "đ" || c == "Đ" else { return nil }

        // Direct "dd" -> "đ" at word start
        if buffer.count == 1 {
            return 0
        }
        // Late "d" -> "đ" (e.g. "duoc" + "d" -> "đuoc", "duocj" + "d" -> "được") only if valid VN syllable
        if isLikelyVietnameseSyllable() {
            return 0
        }
        return nil
    }

    private mutating func tryApplySimpleTelexW(rawChar: Character, before: String) -> ProcessResult? {
        guard !buffer.isEmpty, isLikelyVietnameseSyllable() else { return nil }

        // Case A: "uo" -> "ươ", "ưo" -> "ươ", or undo "ươ" + "w" -> "uow"
        if let uoIdx = findAdjacentUOPair() {
            let uUnit = buffer[uoIdx]
            let oUnit = buffer[uoIdx + 1]
            if (uUnit.vowel == .u && oUnit.vowel == .o) && !undoneDoubleKeys.contains("w") {
                if uoIdx > 0 && (buffer[uoIdx - 1].rawChar == "q" || buffer[uoIdx - 1].rawChar == "Q") {
                    buffer[uoIdx + 1].vowel = .oHorn
                } else {
                    buffer[uoIdx].vowel = .uHorn
                    buffer[uoIdx + 1].vowel = .oHorn
                }
                rebalanceToneIfNeeded()
                return diff(before: before, after: currentWord)
            } else if uUnit.vowel == .uHorn && oUnit.vowel == .o && !undoneDoubleKeys.contains("w") {
                // Supports `dduwowcj` (`uw` -> `ư`, then `o`, then `w` -> `ươ`)!
                buffer[uoIdx + 1].vowel = .oHorn
                rebalanceToneIfNeeded()
                return diff(before: before, after: currentWord)
            } else if uUnit.vowel == .uHorn && oUnit.vowel == .oHorn {
                buffer[uoIdx].vowel = .u
                buffer[uoIdx + 1].vowel = .o
                buffer.append(.consonant(rawChar))
                undoneDoubleKeys.insert("w")
                rebalanceToneIfNeeded()
                syncRawKeystrokesAfterUndo()
                return diff(before: before, after: currentWord)
            }
        }

        // Case B: Single vowel a -> ă, o -> ơ, u -> ư
        // Special Vietnamese rule 1: for "ua" NOT preceded by 'q' (e.g. "mưa", "giữa", "sữa", "lửa", "cửa"),
        // 'w' modifies 'u' -> 'ư' (creating "ưa"), NEVER 'a' -> 'ă' ("uă" only occurs after 'q' like "quăn").
        for i in 0..<(buffer.count - 1) {
            if buffer[i].vowel == .u && buffer[i + 1].vowel == .a {
                let afterQ = (i > 0 && (buffer[i - 1].rawChar == "q" || buffer[i - 1].rawChar == "Q"))
                if !afterQ && !undoneDoubleKeys.contains("w") {
                    buffer[i].vowel = .uHorn
                    rebalanceToneIfNeeded()
                    return diff(before: before, after: currentWord)
                }
            } else if buffer[i].vowel == .uHorn && buffer[i + 1].vowel == .a {
                buffer[i].vowel = .u
                buffer.append(.consonant(rawChar))
                undoneDoubleKeys.insert("w")
                rebalanceToneIfNeeded()
                syncRawKeystrokesAfterUndo()
                return diff(before: before, after: currentWord)
            }
        }

        // Special Vietnamese rule 2: for "uu" (e.g. "lưu", "cứu", "hưu", "sưu", "bưu", "hữu", "cửu", "tựu", "mưu"),
        // 'w' modifies the FIRST 'u' -> 'ư' (creating "ưu", NEVER "uư")!
        for i in 0..<(buffer.count - 1) {
            if buffer[i].vowel == .u && buffer[i + 1].vowel == .u {
                let afterQ = (i > 0 && (buffer[i - 1].rawChar == "q" || buffer[i - 1].rawChar == "Q"))
                if !afterQ && !undoneDoubleKeys.contains("w") {
                    buffer[i].vowel = .uHorn
                    rebalanceToneIfNeeded()
                    return diff(before: before, after: currentWord)
                }
            } else if buffer[i].vowel == .uHorn && buffer[i + 1].vowel == .u {
                buffer[i].vowel = .u
                buffer.append(.consonant(rawChar))
                undoneDoubleKeys.insert("w")
                rebalanceToneIfNeeded()
                syncRawKeystrokesAfterUndo()
                return diff(before: before, after: currentWord)
            }
        }

        for i in stride(from: buffer.count - 1, through: 0, by: -1) {
            guard let v = buffer[i].vowel else { continue }
            if (v == .u || v == .uHorn) && i > 0 && (buffer[i - 1].rawChar == "q" || buffer[i - 1].rawChar == "Q") {
                continue
            }

            switch v {
            case .a:
                if undoneDoubleKeys.contains("w") { return nil }
                buffer[i].vowel = .aBreve
                rebalanceToneIfNeeded()
                return diff(before: before, after: currentWord)
            case .o:
                if undoneDoubleKeys.contains("w") { return nil }
                buffer[i].vowel = .oHorn
                rebalanceToneIfNeeded()
                return diff(before: before, after: currentWord)
            case .u:
                if undoneDoubleKeys.contains("w") { return nil }
                buffer[i].vowel = .uHorn
                rebalanceToneIfNeeded()
                return diff(before: before, after: currentWord)
            case .aBreve:
                buffer[i].vowel = .a
                buffer.append(.consonant(rawChar))
                undoneDoubleKeys.insert("w")
                rebalanceToneIfNeeded()
                syncRawKeystrokesAfterUndo()
                return diff(before: before, after: currentWord)
            case .oHorn:
                buffer[i].vowel = .o
                buffer.append(.consonant(rawChar))
                undoneDoubleKeys.insert("w")
                rebalanceToneIfNeeded()
                syncRawKeystrokesAfterUndo()
                return diff(before: before, after: currentWord)
            case .uHorn:
                buffer[i].vowel = .u
                buffer.append(.consonant(rawChar))
                undoneDoubleKeys.insert("w")
                rebalanceToneIfNeeded()
                syncRawKeystrokesAfterUndo()
                return diff(before: before, after: currentWord)
            default:
                continue
            }
        }
        return nil
    }

    private func findAdjacentUOPair() -> Int? {
        guard buffer.count >= 2 else { return nil }
        for i in 0..<(buffer.count - 1) {
            let v1 = buffer[i].vowel
            let v2 = buffer[i + 1].vowel
            if (v1 == .u && v2 == .o) || (v1 == .uHorn && v2 == .oHorn) || (v1 == .uHorn && v2 == .o) {
                return i
            }
        }
        return nil
    }

    private mutating func tryApplyCircumflex(lower: Character, rawChar: Character, before: String) -> ProcessResult? {
        guard isLikelyVietnameseSyllable() else { return nil }
        let plain: BaseVowel
        let circumflex: BaseVowel
        switch lower {
        case "a": plain = .a; circumflex = .aCircumflex
        case "e": plain = .e; circumflex = .eCircumflex
        case "o": plain = .o; circumflex = .oCircumflex
        default: return nil
        }

        for i in stride(from: buffer.count - 1, through: 0, by: -1) {
            guard let v = buffer[i].vowel else { continue }
            if v == plain {
                // Gliding 'o' before 'a'/'e' (oa, oe -> oao "ngoao", oeo "ngoéo", "khoèo") is an âm đệm
                // and can NEVER become circumflex 'ô'!
                if lower == "o", i + 1 < buffer.count,
                   let nextV = buffer[i + 1].vowel, (nextV == .a || nextV == .e) {
                    continue
                }
                if undoneDoubleKeys.contains(lower) { return nil }
                buffer[i].vowel = circumflex
                rebalanceToneIfNeeded()
                return diff(before: before, after: currentWord)
            } else if v == circumflex {
                buffer[i].vowel = plain
                buffer.append(.vowel(plain, tone: .none, upper: rawChar.isUppercase))
                undoneDoubleKeys.insert(lower)
                rebalanceToneIfNeeded()
                syncRawKeystrokesAfterUndo()
                return diff(before: before, after: currentWord)
            }
        }
        return nil
    }

    private mutating func tryApplyTone(_ tone: Tone, keyLower: Character, rawChar: Character, before: String) -> ProcessResult? {
        guard isLikelyVietnameseSyllable() else { return nil }

        // In Vietnamese, stop codas (c, ch, p, t) ONLY allow sắc (s) or nặng (j) tones — never huyền/hỏi/ngã!
        if tone == .huyen || tone == .hoi || tone == .nga {
            if let coda = currentCoda(), Self.stopCodas.contains(coda) {
                return nil
            }
        }

        let currentTone = existingTone()

        if tone == .none {
            guard currentTone != nil else { return nil }
            _ = extractAndClearTone()
            syncRawKeystrokesAfterUndo()
            return diff(before: before, after: currentWord)
        }

        if currentTone == tone {
            _ = extractAndClearTone()
            buffer.append(.consonant(rawChar))
            undoneToneKey = keyLower
            syncRawKeystrokesAfterUndo()
            return diff(before: before, after: currentWord)
        }

        if undoneToneKey == keyLower {
            return nil
        }

        _ = extractAndClearTone()
        // If user typed "ưo" then immediately applied a tone (e.g. "dduwoj"), upgrade to "ươ" before placing tone!
        for i in 0..<(buffer.count - 1) where buffer[i].vowel == .uHorn && buffer[i + 1].vowel == .o {
            buffer[i + 1].vowel = .oHorn
        }
        placeTone(tone)
        return diff(before: before, after: currentWord)
    }

    // MARK: - Vietnamese Phonotactics Validation (Onsets, Vowel Clusters, Codas, Tone Constraints)

    private static let validVietnameseOnsets: Set<String> = [
        "", "b", "c", "ch", "d", "đ", "g", "gh", "gi", "h",
        "k", "kh", "l", "m", "n", "ng", "ngh", "nh", "p", "ph",
        "q", "qu", "r", "s", "t", "th", "tr", "v", "x"
    ]

    private static let validVietnameseCodas: Set<String> = [
        "c", "ch", "m", "n", "ng", "nh", "p", "t"
    ]

    private static let stopCodas: Set<String> = ["c", "ch", "p", "t"]

    private static let validPlainVowelClusters: Set<String> = [
        // Single vowels
        "a", "e", "i", "o", "u", "y",
        // Valid diphthongs (including qu- / gi- glides)
        "ai", "ao", "au", "ay",
        "eo", "eu",
        "ia", "ie", "iu",
        "oa", "oe", "oi", "oo",
        "ua", "ue", "ui", "uo", "uu", "uy",
        "ya", "ye",
        // Valid triphthongs
        "ieu", "oai", "oao", "oay", "oeo", "uai", "uay", "ueo", "ueu", "uoi", "uou", "uya", "uye", "uyu", "yeu"
    ]

    private func currentCoda() -> String? {
        let vIndices = vowelIndices()
        guard let lastV = vIndices.last, lastV < buffer.count - 1 else { return nil }
        return String(buffer[(lastV + 1)...].map { Character($0.rawChar.lowercased()) })
    }

    private func isLikelyVietnameseSyllable() -> Bool {
        guard !buffer.isEmpty && buffer.count <= 8 else { return false }
        var vIndices = vowelIndices()
        guard !vIndices.isEmpty else { return false }

        // Contiguous vowel sequence
        for i in 0..<(vIndices.count - 1) {
            if vIndices[i + 1] != vIndices[i] + 1 {
                return false
            }
        }

        // In Vietnamese phonology, "qu" + vowel (quá, quyền, quạo, quịu, quờ, quốc)
        // and "gi" + vowel (gió, giờ, giới, giải, giống, giọng, giữa, giường, giếng, giễu)
        // use 'u'/'i' as part of the initial consonant onset, NOT the vowel nucleus.
        var effectiveFirstV = vIndices[0]
        if vIndices.count >= 2 && effectiveFirstV == 1 {
            let lead = buffer[0].rawChar.lowercased()
            let firstV = buffer[1].vowel
            if (lead == "q" && firstV == .u) || (lead == "g" && firstV == .i) {
                vIndices.removeFirst()
                effectiveFirstV = vIndices[0]
            }
        }

        guard vIndices.count <= 3 else { return false }

        // Valid onset (including "qu" and "gi")
        if effectiveFirstV > 0 {
            let onset = String(buffer[0..<effectiveFirstV].map { u -> Character in
                if let v = u.vowel {
                    return v.plainASCII
                }
                return Character(u.rawChar.lowercased())
            })
            if !Self.validVietnameseOnsets.contains(onset) {
                return false
            }
        }

        // Valid vowel cluster (plain ASCII projection)
        let plainCluster = String(vIndices.compactMap { buffer[$0].vowel?.plainASCII })
        if !Self.validPlainVowelClusters.contains(plainCluster) {
            return false
        }

        // Valid coda
        if let coda = currentCoda() {
            if !Self.validVietnameseCodas.contains(coda) {
                return false
            }
        }
        return true
    }

    /// Checks whether the current transformed buffer is still a legal Vietnamese syllable
    /// (including stop-coda tone check: huyền/hỏi/ngã cannot appear with p/t/c/ch!).
    private func isValidVietnamesePrefixOrSyllable() -> Bool {
        guard isLikelyVietnameseSyllable() else { return false }

        if let coda = currentCoda(), Self.stopCodas.contains(coda) {
            if let t = existingTone(), (t == .huyen || t == .hoi || t == .nga) {
                return false
            }
        }
        return true
    }

    // MARK: - Tone Placement

    private func vowelIndices() -> [Int] {
        var indices: [Int] = []
        for (i, u) in buffer.enumerated() where u.vowel != nil {
            indices.append(i)
        }
        return indices
    }

    private func hasAnyVowel() -> Bool {
        buffer.contains { $0.vowel != nil }
    }

    private func existingTone() -> Tone? {
        for u in buffer where u.vowel != nil && u.tone != .none {
            return u.tone
        }
        return nil
    }

    private mutating func extractAndClearTone() -> Tone? {
        var found: Tone? = nil
        for i in 0..<buffer.count where buffer[i].vowel != nil && buffer[i].tone != .none {
            found = buffer[i].tone
            buffer[i].tone = .none
        }
        return found
    }

    private mutating func rebalanceToneIfNeeded() {
        if let t = extractAndClearTone() {
            placeTone(t)
        }
    }

    private mutating func placeTone(_ tone: Tone) {
        var vIdx = vowelIndices()
        guard !vIdx.isEmpty else { return }

        if vIdx.count >= 2 {
            let first = vIdx[0]
            if first > 0 {
                let prev = buffer[first - 1].rawChar.lowercased()
                if prev == "q" && buffer[first].vowel == .u {
                    vIdx.removeFirst()
                } else if prev == "g" && buffer[first].vowel == .i {
                    vIdx.removeFirst()
                }
            }
        }

        guard !vIdx.isEmpty else { return }

        let targetIdx: Int
        if vIdx.count == 1 {
            targetIdx = vIdx[0]
        } else {
            let modified = vIdx.filter { buffer[$0].vowel?.isModifiedShape == true }
            if let lastMod = modified.last {
                targetIdx = lastMod
            } else if vIdx.count == 2 {
                let hasFinalConsonant = (vIdx.last! < buffer.count - 1)
                let v0 = buffer[vIdx[0]].vowel!
                let v1 = buffer[vIdx[1]].vowel!
                if hasFinalConsonant {
                    targetIdx = vIdx[1]
                } else if (v0 == .o && (v1 == .a || v1 == .e)) || (v0 == .u && v1 == .y) {
                    targetIdx = vIdx[1]
                } else {
                    targetIdx = vIdx[0]
                }
            } else {
                // For "uye" + coda (e.g. "tuyệt", "duyệt", "quyết"), 'uy' is the glide and 'e' is the nucleus
                if vIdx.count == 3,
                   buffer[vIdx[0]].vowel == .u,
                   buffer[vIdx[1]].vowel == .y,
                   buffer[vIdx[2]].vowel == .e {
                    targetIdx = vIdx[2]
                } else {
                    targetIdx = vIdx[1]
                }
            }
        }

        buffer[targetIdx].tone = tone
    }

    // MARK: - Helpers & Unicode Vowel Table

    private func diff(before: String, after: String) -> ProcessResult {
        let beforeArr = Array(before)
        let afterArr = Array(after)
        var common = 0
        while common < beforeArr.count && common < afterArr.count && beforeArr[common] == afterArr[common] {
            common += 1
        }
        let backspaces = beforeArr.count - common
        let replacement = String(afterArr[common...])
        return ProcessResult(backspaceCount: backspaces, replacement: replacement, consumed: true)
    }

    private func toneForKey(_ lower: Character) -> Tone? {
        switch lower {
        case "s": return .sac
        case "f": return .huyen
        case "r": return .hoi
        case "x": return .nga
        case "j": return .nang
        case "z": return Tone.none
        default: return nil
        }
    }

    private func baseVowelForASCII(_ lower: Character) -> BaseVowel? {
        switch lower {
        case "a": return .a
        case "e": return .e
        case "i": return .i
        case "o": return .o
        case "u": return .u
        case "y": return .y
        default: return nil
        }
    }

    static func renderVowel(_ v: BaseVowel, tone: Tone, upper: Bool) -> Character {
        let table: [BaseVowel: [Character]] = [
            .a:          ["a", "á", "à", "ả", "ã", "ạ"],
            .aBreve:     ["ă", "ắ", "ằ", "ẳ", "ẵ", "ặ"],
            .aCircumflex:["â", "ấ", "ầ", "ẩ", "ẫ", "ậ"],
            .e:          ["e", "é", "è", "ẻ", "ẽ", "ẹ"],
            .eCircumflex:["ê", "ế", "ề", "ể", "ễ", "ệ"],
            .i:          ["i", "í", "ì", "ỉ", "ĩ", "ị"],
            .o:          ["o", "ó", "ò", "ỏ", "õ", "ọ"],
            .oCircumflex:["ô", "ố", "ồ", "ổ", "ỗ", "ộ"],
            .oHorn:      ["ơ", "ớ", "ờ", "ở", "ỡ", "ợ"],
            .u:          ["u", "ú", "ù", "ủ", "ũ", "ụ"],
            .uHorn:      ["ư", "ứ", "ừ", "ử", "ữ", "ự"],
            .y:          ["y", "ý", "ỳ", "ỷ", "ỹ", "ỵ"]
        ]
        let lowerChar = table[v]![tone.rawValue]
        return upper ? Character(lowerChar.uppercased()) : lowerChar
    }
}
