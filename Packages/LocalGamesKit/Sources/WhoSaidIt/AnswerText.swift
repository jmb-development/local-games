import Foundation

/// Cleans up a typed answer before it is stored or shown to anyone: one line, no control or direction-override
/// characters, single spaces, trimmed, at most `WhoSaidIt.maxAnswerLength` characters and a bounded byte size.
/// The host runs it on every submission (a modified client can send anything); the text field runs `limit`
/// while typing so the counter matches what will be kept.
public enum AnswerText {
    /// Upper bound on the UTF-8 size of a kept answer. 80 characters of ordinary text in any script fit; a
    /// "character" stacked with hundreds of combining marks does not, so one answer can't bloat every view.
    public static let maxBytes = 1_000
    /// Input beyond this many Unicode scalars is ignored before any other work.
    static let maxScalarsRead = 2_000

    /// The stored form of `raw`. Empty when nothing printable is left.
    public static func sanitize(_ raw: String, limit: Int = WhoSaidIt.maxAnswerLength) -> String {
        var scalars = String.UnicodeScalarView()
        var pendingSpace = false
        for scalar in raw.unicodeScalars.prefix(maxScalarsRead) {
            if isDropped(scalar) { continue }
            if isSpace(scalar) {
                pendingSpace = !scalars.isEmpty
                continue
            }
            if pendingSpace {
                scalars.append(" ")
                pendingSpace = false
            }
            scalars.append(scalar)
        }
        var text = String(String(scalars).prefix(max(0, limit)))
        while text.utf8.count > maxBytes { text.removeLast() }
        while let last = text.last, last.isWhitespace { text.removeLast() }
        return text
    }

    /// What a text field should hold while typing: line breaks become spaces and the length is capped, but
    /// spaces are not trimmed yet (the player may be about to type the next word).
    public static func limit(_ typing: String, to limit: Int = WhoSaidIt.maxAnswerLength) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in typing.unicodeScalars.prefix(maxScalarsRead) {
            if isDropped(scalar) { continue }
            scalars.append(isSpace(scalar) ? " " : scalar)
        }
        return String(String(scalars).prefix(max(0, limit)))
    }

    /// Two answers with the same key count as the same answer (a jinx): case, accents, punctuation and spacing
    /// are ignored. Empty when the answer has no letters or digits.
    public static func matchKey(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var words: [String] = []
        var current = ""
        for ch in folded.lowercased() {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else if ch != "'" && ch != "\u{2019}" && !current.isEmpty {
                words.append(current)
                current = ""
            }
        }
        if !current.isEmpty { words.append(current) }
        return words.joined(separator: " ")
    }

    /// Whitespace of any kind, including line and paragraph separators and control characters such as tab
    /// and newline: all become a single space.
    static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || scalar.properties.generalCategory == .control
    }

    /// Invisible formatting that could hide or reorder text: bidirectional overrides and isolates, the byte
    /// order mark, and private-use or unassigned code points. Joiners and variation selectors stay (emoji
    /// sequences from the keyboard need them).
    static func isDropped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069, 0xFEFF, 0xFFF9...0xFFFB, 0x061C:
            return true
        default:
            break
        }
        switch scalar.properties.generalCategory {
        case .privateUse, .unassigned, .surrogate: return true
        default: return false
        }
    }
}
