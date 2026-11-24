import Foundation

/// The computer's teammates: a team's other players, generated from a seed (a team's name and who is on it) so
/// every phone builds the same people with nothing sent, and spread across the team on purpose so no two of them
/// (or one of them and a player's own character) look nearly the same.
///
/// Spread, not luck: each part is dealt from its own shuffled deck (every skin tone once before any repeats,
/// every build and height pairing once, the hair styles, cuts and colours each round the deck), so a nine-a-side
/// team shows all eight skin tones, all nine build and height pairings and six or seven hair styles. After the
/// deal a look still too close to one already made is nudged (skin, then hair colour, then hair) until it is not.
///
/// A team also has a little of its own: one pair of socks for the whole generated side (a kit, and a different
/// one for the other team), and the match mixes into the seed (`match`), so the same friends meet new teammates
/// each match while every phone in it still builds the same people.
extension AvatarLook {
    /// The match being played (its seed, the same on every phone: the host sends it to start the match), mixed
    /// into every lineup's seed so each match brings new teammates. Set by the session when a match starts
    /// (`ClientSession`); nil outside a match (and in tests), which makes the lineups of before.
    public static var currentMatch: UInt64? {
        get { matchLock.withLock { matchStore } }
        set { matchLock.withLock { matchStore = newValue } }
    }
    private static let matchLock = NSLock()
    nonisolated(unsafe) private static var matchStore: UInt64?

    /// How many of the parts a teammate is told apart by (`lineupParts`) two generated looks differ in, at least.
    public static let lineupDifference = 4

    /// The parts that show on a player in a team's kit (the shirt does not: the team colour covers it).
    public static let lineupParts: [Part] = [.skin, .hair, .hairColor, .head, .build, .height, .eyes, .mouth,
                                             .extra, .brows, .facialHair]

    /// `count` looks from `seed`, the same on every device: diverse by construction, each at least
    /// `lineupDifference` parts from every other and from every look in `avoiding` (the team's own players).
    /// `match` (by default the match being played, `currentMatch`) changes the people from match to match.
    public static func lineup(seed: String, count: Int, avoiding: [AvatarLook] = [],
                              match: UInt64? = AvatarLook.currentMatch) -> [AvatarLook] {
        guard count > 0 else { return [] }
        var rng = SeededAvatarRNG(seed: "lineup:" + seed + (match.map { "#\($0)" } ?? ""))
        var decks = LineupDecks()
        // The team's socks, the same on every generated player (a kit; mostly plain or white).
        decks.teamSocks = [0, 0, 1, 1, 2, 3, 4, 5][Int(rng.next() % 8)]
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
        // The hands, from a stream of their own (so every teammate above keeps the look it always had): dealt
        // from decks, so a team always has its lefties, three batters in ten and one thrower in four.
        var hands = SeededAvatarRNG(seed: "hands:" + seed + (match.map { "#\($0)" } ?? ""))
        var handDecks = LineupDecks()
        for i in made.indices {
            made[i][.bats] = handDecks.next(.bats, Array(repeating: 0, count: 10 - leftBatters)
                                                + Array(repeating: 1, count: leftBatters), &hands)
            made[i][.throwing] = handDecks.next(.throwing, Array(repeating: 0, count: 4 - leftThrowers)
                                                    + Array(repeating: 1, count: leftThrowers), &hands)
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
    /// Hair colours: mostly the natural ones (black and brown twice, and the four added shades), one of the two
    /// bright dyes now and then.
    static let natural = [0, 0, 1, 1, 2, 3, 4, 5, 8, 9, 10, 11]

    /// The socks every generated player on the team wears (`lineup` picks it).
    var teamSocks = 0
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
        // A good third with an extra (glasses, freckles, blush, headphones, a headband, earrings, a plaster; never
        // a crown).
        look[.extra] = next(.extra, [0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 1, 4, 6, 7, 8], &rng)
        look[.brows] = next(.brows, [0, 0, 0, 1, 1, 2, 3], &rng)
        look[.facialHair] = next(.facialHair, [0, 0, 0, 0, 0, 0, 1, 2, 3, 4], &rng)
        look[.shirt] = Int(rng.next() % UInt64(AvatarLook.shirtColorCount))
        // The kit and the cut, after everything above (so those keep their deal).
        look[.cut] = next(.cut, [0, 0, 1, 2, 3], &rng)
        look[.undershirt] = next(.undershirt, [0, 0, 0, 0, 1, 2, 3, 4, 5], &rng)
        look[.shoes] = next(.shoes, Array(0..<AvatarLook.shoesNames.count), &rng)
        look[.shape] = next(.shape, [0, 0, 0, 0, 1, 2], &rng)
        look[.socks] = teamSocks
        return look
    }

    /// The next card of `part`'s deck, shuffling a fresh one from `all` when it runs out.
    mutating func next<R: RandomNumberGenerator>(_ part: AvatarLook.Part, _ all: [Int], _ rng: inout R) -> Int {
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

