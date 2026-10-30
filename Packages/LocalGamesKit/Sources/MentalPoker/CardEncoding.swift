import Foundation

/// Maps card indices to group elements and back.
///
/// Card `i` is encoded as `h_i² mod p`, where `h_i` is a SHA-256 expansion of a domain tag, the group modulus
/// and `i` (with a retry counter so every encoding is distinct and differs from 0, 1 and p − 1). Two leaks shape
/// this choice:
///
/// - **Legendre symbol.** SRA encryption with an odd exponent preserves it: `(m^e | p) = (m | p)`. If cards were
///   plain integers, about half would be non-residues and anyone could learn one bit about an *encrypted* card.
///   Squaring makes every card, and so every ciphertext, a quadratic residue, so the symbol says nothing.
/// - **Multiplicative relations.** SRA is a homomorphism: `E(a)·E(b) = E(a·b)`. With small structured
///   encodings such as `(i + 2)²` (where 4·9 = 36, i.e. card 0 × card 1 = card 4), anyone holding the shuffled
///   deck can multiply ciphertexts, see which products land back in the deck, and label most positions — no key
///   needed. Hash-derived elements have no known relations, so the shuffled deck reveals nothing.
///
/// Encodings are deterministic per group and cached; decoding is a table lookup.
public enum CardEncoding {
    /// Element for card `index`.
    public static func encode(_ index: Int, in group: MentalPokerGroup) -> BigUInt {
        precondition(index >= 0, "negative card index")
        return EncodingTable.shared.elements(count: index + 1, group: group)[index]
    }

    /// The unencrypted deck: element `i` encodes card `i`.
    public static func deck(cardCount: Int, in group: MentalPokerGroup) -> [BigUInt] {
        guard cardCount > 0 else { return [] }
        return Array(EncodingTable.shared.elements(count: cardCount, group: group).prefix(cardCount))
    }

    /// Inverse of `encode`: the card index for an element, or nil when it encodes no card in `0..<cardCount`.
    public static func decode(_ value: BigUInt, in group: MentalPokerGroup, cardCount: Int = 52) -> Int? {
        guard cardCount > 0, value > 1, value < group.p,
              let index = EncodingTable.shared.index(of: value, count: cardCount, group: group),
              index < cardCount else { return nil }
        return index
    }

    /// The hash-to-group step for card `index`, attempt `counter` (before squaring).
    static func candidate(_ index: Int, counter: UInt32, group: MentalPokerGroup, pDigest: [UInt8]) -> BigUInt {
        // Expand to 16 bytes more than p so the reduction mod p is close to uniform.
        let wanted = group.elementByteCount + 16
        var bytes: [UInt8] = []
        bytes.reserveCapacity(wanted + SHA256.byteCount)
        var block: UInt32 = 0
        while bytes.count < wanted {
            var h = SHA256()
            h.update(Array("LocalGames.MentalPoker.card.v2".utf8))
            h.update(pDigest)
            h.update(uint32: UInt32(truncatingIfNeeded: index))
            h.update(uint32: counter)
            h.update(uint32: block)
            bytes += h.finalize()
            block += 1
        }
        return BigUInt(bytes: bytes.prefix(wanted)) % group.p
    }
}

/// Thread-safe cache of card encodings per group modulus (encodings only ever grow by appending).
final class EncodingTable: @unchecked Sendable {
    static let shared = EncodingTable()

    private struct Entry {
        var elements: [BigUInt] = []
        var indexOf: [BigUInt: Int] = [:]
    }

    private let lock = NSLock()
    private var entries: [BigUInt: Entry] = [:]

    /// At least `count` encodings for `group` (the returned array may be longer).
    func elements(count: Int, group: MentalPokerGroup) -> [BigUInt] {
        lock.lock()
        defer { lock.unlock() }
        return extend(count: count, group: group).elements
    }

    func index(of value: BigUInt, count: Int, group: MentalPokerGroup) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return extend(count: count, group: group).indexOf[value]
    }

    /// Call with `lock` held.
    private func extend(count: Int, group: MentalPokerGroup) -> Entry {
        var entry = entries[group.p] ?? Entry()
        guard entry.elements.count < count else { return entry }
        let p = group.p, pMinusOne = p - 1
        let pDigest = SHA256.hash(p.toBytes())
        while entry.elements.count < count {
            let index = entry.elements.count
            var counter: UInt32 = 0
            while true {
                let h = CardEncoding.candidate(index, counter: counter, group: group, pDigest: pDigest)
                let element = (h * h) % p
                if element > 1, element < pMinusOne, entry.indexOf[element] == nil {
                    entry.indexOf[element] = index
                    entry.elements.append(element)
                    break
                }
                counter += 1
                precondition(counter < 1 << 16, "group too small for \(count) distinct card encodings")
            }
        }
        entries[p] = entry
        return entry
    }
}
