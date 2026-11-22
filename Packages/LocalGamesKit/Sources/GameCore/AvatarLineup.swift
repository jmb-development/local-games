import Foundation

/// The computer's teammates: a team's other players, generated from a seed (a team's name and who is on it) so
/// every phone builds the same people with nothing sent, and spread across the team on purpose so no two of them
/// (or one of them and a player's own character) look nearly the same.
///
/// Spread, not luck: each part is dealt from its own shuffled deck (every skin tone once before any repeats,
/// every build and height pairing once, the hair styles and colours each round the deck), so a nine-a-side team
/// shows all eight skin tones, all nine build and height pairings and six or seven hair styles. After the deal a
/// look still too close to one already made is nudged (skin, then hair colour, then hair) until it is not.
extension AvatarLook {
    /// How many of the parts a teammate is told apart by (`lineupParts`) two generated looks differ in, at least.
    public static let lineupDifference = 4

    /// The parts that show on a player in a team's kit (the shirt does not: the team colour covers it).
    public static let lineupParts: [Part] = [.skin, .hair, .hairColor, .head, .build, .height, .eyes, .mouth,
                                             .extra, .brows, .facialHair]

    /// `count` looks from `seed`, the same on every device: diverse by construction, each at least
    /// `lineupDifference` parts from every other and from every look in `avoiding` (the team's own players).
    public static func lineup(seed: String, count: Int, avoiding: [AvatarLook] = []) -> [AvatarLook] {
        guard count > 0 else { return [] }
        var rng = SeededAvatarRNG(seed: "lineup:" + seed)
        var decks = LineupDecks()
        var made: [AvatarLook] = []
        for _ in 0..<count {
            var look = decks.deal(using: &rng)
            // A near-clone of someone already on the team: nudge it until it is not (a handful of tries at most;
            // the deal makes a clash rare, and each nudge changes a part everyone sees).
            var tries = 0
            while tries < 24, (made + avoiding).contains(where: { look.difference(from: $0) < lineupDifference }) {
                switch tries % 3 {
                case 0: look[.skin] += 3
                case 1: look[.hairColor] += 1
                default: look[.hair] = (look.hair + 1) % 7   // the next style, never a hat (7 and 8)
                }
                tries += 1
            }
            made.append(look)
        }
        return made
    }

    /// How many of `lineupParts` differ between two looks.
    public func difference(from other: AvatarLook) -> Int {
        Self.lineupParts.filter { self[$0] != other[$0] }.count
    }
}

/// One shuffled deck a part, dealt round: every card once before any comes again.
private struct LineupDecks {
    /// The hair a generated player wears: every style but the two hats (a hat would hide the hair that tells
    /// teammates apart, and the team cap covers it anyway). Short and long twice, as they are the commonest.
    static let hairStyles = [0, 1, 1, 2, 3, 3, 4, 5, 6]
    /// Hair colours: mostly the natural ones (black and brown twice), one of the two bright dyes now and then.
    static let natural = [0, 0, 1, 1, 2, 3, 4, 5]

    private var cards: [AvatarLook.Part: [Int]] = [:]

    mutating func deal<R: RandomNumberGenerator>(using rng: inout R) -> AvatarLook {
        var look = AvatarLook()
        look[.skin] = next(.skin, Array(0..<AvatarLook.skinCount), &rng)
        look[.hair] = next(.hair, Self.hairStyles, &rng)
        look[.hairColor] = next(.hairColor, Self.natural + [6 + Int(rng.next() % 2)], &rng)
        look[.head] = next(.head, Array(0..<AvatarLook.headNames.count), &rng)
        // Build and height dealt as one card, so every pairing comes once a deck.
        let body = next(.build, Array(0..<(AvatarLook.buildNames.count * AvatarLook.heightNames.count)), &rng)
        look[.build] = body % AvatarLook.buildNames.count
        look[.height] = body / AvatarLook.buildNames.count
        // No shades and no tongue out: they hide or cover the face that tells a player apart.
        look[.eyes] = next(.eyes, [0, 0, 1, 1, 2, 3, 4], &rng)
        look[.mouth] = next(.mouth, [0, 0, 1, 1, 2, 3, 4], &rng)
        // A third with an extra (glasses, freckles, blush, headphones; never a crown).
        look[.extra] = next(.extra, [0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 1, 4], &rng)
        look[.brows] = next(.brows, [0, 0, 0, 1, 1, 2, 3], &rng)
        look[.facialHair] = next(.facialHair, [0, 0, 0, 0, 0, 0, 1, 2, 3], &rng)
        look[.shirt] = Int(rng.next() % UInt64(AvatarLook.shirtColorCount))
        return look
    }

    /// The next card of `part`'s deck, shuffling a fresh one from `all` when it runs out.
    private mutating func next<R: RandomNumberGenerator>(_ part: AvatarLook.Part, _ all: [Int], _ rng: inout R) -> Int {
        if cards[part, default: []].isEmpty {
            var deck = all
            // Fisher-Yates with the seeded generator (`shuffle(using:)` is not promised stable across releases).
            if deck.count > 1 {
                for i in stride(from: deck.count - 1, to: 0, by: -1) {
                    let j = Int(rng.next() % UInt64(i + 1))
                    deck.swapAt(i, j)
                }
            }
            cards[part] = deck
        }
        return cards[part]!.removeLast()
    }
}
