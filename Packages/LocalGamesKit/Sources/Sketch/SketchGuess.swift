import Foundation

/// How a typed guess compares with the secret word.
public enum GuessMatch: String, Codable, Sendable, Hashable {
    case correct
    /// One or two letters off ("So close!").
    case close
    case wrong
}

/// Typed-guess matching: case, accents, punctuation and spacing don't matter.
public enum GuessMatcher {
    /// Lowercased, accents folded, letters and digits only, single spaces, trimmed.
    public static func normalise(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
        var out = ""
        var pendingSpace = false
        for ch in folded.unicodeScalars {
            let isWordChar = (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9")
            if isWordChar {
                if pendingSpace && !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.unicodeScalars.append(ch)
            } else if ch == "'" || ch == "\u{2019}" {
                continue   // "dragon's" -> "dragons"
            } else {
                pendingSpace = true
            }
        }
        return out
    }

    /// Typed guess against the word. Leading articles ("a", "an", "the") and a plural "s"/"es" are
    /// ignored, so "the sun" and "suns" count for "sun". A wrong guess that still contains the word,
    /// or is a letter or two off, comes back `.close` so its text never reaches the public feed.
    public static func match(_ guess: String, word: String) -> GuessMatch {
        let g = normalise(guess), w = normalise(word)
        guard !g.isEmpty, !w.isEmpty else { return .wrong }
        let gTight = g.replacingOccurrences(of: " ", with: "")
        let wTight = w.replacingOccurrences(of: " ", with: "")
        if g == w || gTight == wTight { return .correct }
        let gCore = core(g), wCore = core(w)
        if !gCore.isEmpty, !wCore.isEmpty, !stems(gCore).isDisjoint(with: stems(wCore)) { return .correct }
        // Anything that spells the word out inside it ("my sun hat", "sunny") would leak it.
        if gTight.contains(wTight) || (!wCore.isEmpty && gTight.contains(wCore)) { return .close }
        let allowance = wTight.count >= 8 ? 2 : (wTight.count >= 4 ? 1 : 0)
        guard allowance > 0 else { return .wrong }
        for candidate in [gTight, gCore] where !candidate.isEmpty && abs(candidate.count - wTight.count) <= allowance {
            if editDistance(candidate, wTight, limit: allowance) <= allowance { return .close }
        }
        return .wrong
    }

    private static let articles: Set<String> = ["a", "an", "the"]

    /// Normalised text with leading articles dropped and spaces removed.
    static func core(_ normalised: String) -> String {
        var tokens = normalised.split(separator: " ").map(String.init)
        while tokens.count > 1, let first = tokens.first, articles.contains(first) { tokens.removeFirst() }
        return tokens.joined()
    }

    /// The text plus its forms with a trailing plural "s" / "es" removed.
    static func stems(_ text: String) -> Set<String> {
        var out: Set<String> = [text]
        if text.count > 3, text.hasSuffix("s") { out.insert(String(text.dropLast())) }
        if text.count > 4, text.hasSuffix("es") { out.insert(String(text.dropLast(2))) }
        return out
    }

    /// Levenshtein distance, stopping early once every path exceeds `limit` (returns `limit + 1` then).
    static func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowMin = current[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowMin = min(rowMin, current[j])
            }
            if rowMin > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The word with letters hidden as "_" except at `revealed` (letter indices); spaces and hyphens show.
    public static func pattern(for word: String, revealed: Set<Int>) -> String {
        var out = ""
        for (i, ch) in word.enumerated() {
            if ch.isLetter || ch.isNumber {
                out.append(revealed.contains(i) ? ch : "_")
            } else {
                out.append(ch)
            }
        }
        return out
    }

    /// Indices of the letters in `word` (candidates for hints).
    public static func letterIndices(_ word: String) -> [Int] {
        word.enumerated().compactMap { $0.element.isLetter || $0.element.isNumber ? $0.offset : nil }
    }
}
