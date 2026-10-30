import Foundation

/// Maps card indices to group elements and back.
///
/// Card `i` (0-based) is encoded as `(i + 2)^2 mod p`, a quadratic residue. This matters because SRA
/// encryption with an odd exponent preserves the Legendre symbol: `(m^e | p) = (m | p)^e = (m | p)`. If cards
/// were encoded as plain integers, about half would be non-residues and anyone could compute the Legendre
/// symbol of an *encrypted* card and learn one bit about it (e.g. "this face-down card is in the residue
/// half of the deck"). With every card a residue, every ciphertext is a residue too, and the symbol says
/// nothing. The encoding is injective while `(cardCount + 1)^2 < p`, since x² ≡ y² forces x ≡ ±y.
public enum CardEncoding {
    /// Element for card `index`.
    public static func encode(_ index: Int, in group: MentalPokerGroup) -> BigUInt {
        precondition(index >= 0, "negative card index")
        let base = BigUInt(UInt64(index) + 2)
        return (base * base) % group.p
    }

    /// The unencrypted deck: element `i` encodes card `i`.
    public static func deck(cardCount: Int, in group: MentalPokerGroup) -> [BigUInt] {
        (0..<cardCount).map { encode($0, in: group) }
    }

    /// Inverse of `encode`: the card index for an element, or nil when it encodes no card in `0..<cardCount`.
    public static func decode(_ value: BigUInt, in group: MentalPokerGroup, cardCount: Int = 52) -> Int? {
        // Every supported group has (cardCount + 1)^2 < p, so a card's encoding is a small perfect square
        // (< 2^53, where Double square roots of perfect squares are exact).
        guard cardCount > 0, let v = value.uint64Value, v >= 4,
              v <= UInt64(cardCount + 1) * UInt64(cardCount + 1) else { return nil }
        let root = UInt64(Double(v).squareRoot().rounded())
        guard root * root == v else { return nil }
        let index = Int(root - 2)
        guard index < cardCount, encode(index, in: group) == value else { return nil }
        return index
    }
}
