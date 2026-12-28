import Foundation

/// One shortcut and the text it turns into.
struct Replacement: Codable, Identifiable, Equatable {
    var id = UUID()
    var trigger: String
    var text: String

    /// A row that is still being filled in does nothing.
    var isComplete: Bool { !trigger.isEmpty && !text.isEmpty }
}

/// Watches what is typed and says when a shortcut is complete. Knows nothing about
/// events or apps, so it can be tested on its own.
///
/// A shortcut that starts with a symbol (";am") fires on its last character, anywhere.
/// Two kinds wait for a space, punctuation, Return or Tab instead: one that starts with
/// a letter or digit, which would otherwise go off inside ordinary words, and one that
/// is the beginning of a longer shortcut (";a" next to ";am").
struct ReplacementMatcher {
    struct Match: Equatable {
        /// Characters already in the document that have to go.
        let backspaces: Int
        let text: String
        /// The key that completed the shortcut is part of it and must not be typed.
        let swallowsKey: Bool
    }

    private var immediate: [(trigger: String, text: String)] = []
    private var delayed: [(trigger: String, text: String)] = []
    private var longest = 0
    private var typed = ""

    init(_ replacements: [Replacement] = []) {
        var seen = Set<String>()
        // On a duplicate the first one counts; the window marks the other.
        let active = replacements.filter { $0.isComplete && seen.insert($0.trigger).inserted }
        for item in active {
            let startsLikeAWord = item.trigger.first.map(Self.isWordCharacter) ?? false
            let isStartOfAnother = active.contains { $0.trigger != item.trigger && $0.trigger.hasPrefix(item.trigger) }
            if startsLikeAWord || isStartOfAnother {
                delayed.append((item.trigger, item.text))
            } else {
                immediate.append((item.trigger, item.text))
            }
        }
        // Longest first: with ";am" and "x;am" the more specific one wins.
        immediate.sort { $0.trigger.count > $1.trigger.count }
        delayed.sort { $0.trigger.count > $1.trigger.count }
        longest = active.map(\.trigger.count).max() ?? 0
    }

    mutating func type(_ character: Character) -> Match? {
        if Self.isDelimiter(character), let match = completedWord() {
            typed = ""
            return match
        }
        typed.append(character)
        if let hit = immediate.first(where: { typed.hasSuffix($0.trigger) }) {
            typed = ""
            return Match(backspaces: hit.trigger.count - 1, text: hit.text, swallowsKey: true)
        }
        // One extra, to see what stands in front of a shortcut.
        typed = String(typed.suffix(longest + 1))
        return nil
    }

    mutating func backspace() { _ = typed.popLast() }

    /// The cursor may be somewhere else now: what was typed no longer stands before it.
    mutating func reset() { typed = "" }

    private func completedWord() -> Match? {
        for item in delayed where typed.hasSuffix(item.trigger) {
            let before = typed.dropLast(item.trigger.count).last
            if let first = item.trigger.first, Self.isWordCharacter(first),
               let before, Self.isWordCharacter(before) { continue }
            return Match(backspaces: item.trigger.count, text: item.text, swallowsKey: false)
        }
        return nil
    }

    private static func isWordCharacter(_ c: Character) -> Bool { c.isLetter || c.isNumber }

    private static func isDelimiter(_ c: Character) -> Bool {
        c.isWhitespace || ".,;:!?)]}\"'".contains(c)
    }
}
