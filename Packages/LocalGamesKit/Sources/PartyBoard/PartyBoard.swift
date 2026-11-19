import Foundation
import GameCore
import RealtimeKit

// MARK: - Design: Placemat Party
//
// A party board game for 2–6 players on a kitchen table. Little vinyl characters race around a loop of 26
// spaces drawn on the tabletop (two placemats, a cutlery bridge across the middle, a sugar-bowl shortcut and a
// toaster that pops you across the table). Twelve rounds, about 15 minutes with four people.
//
// Scoring loop (our own):
// - **Crumbs** are pocket money. You earn them on Crumb spaces, from minigames (placement pays 10/6/4/3/2/1),
//   for passing the Napkin start (+3), from Fortune Cookies, duels and the Tip Jar.
// - **Golden Spoons** win the game. There are three ways to earn one, none of them "buy it at a spot":
//   1. **Recipe cards.** Everyone holds a secret recipe of three ingredients (Carrot, Herbs, Honey, Fish, Cheese,
//      Egg). Landing on an ingredient you need collects it for free; *passing* one you need picks it up
//      automatically for 4 crumbs if you can afford it. Finish the recipe: +1 spoon, +5 crumbs and a new card.
//      Landing on an ingredient you don't need sells it to the neighbours for +2 crumbs.
//   2. **Bake-offs** after rounds 4 and 8: a sealed-crumb auction. Everyone secretly bids; the highest bid wins
//      a spoon and pays (into the Tip Jar); nobody else pays. Ties go to the bidder with fewer spoons, then by
//      lot. After round 12 comes the **Grand Bake-off**, worth two spoons.
//   3. **Awards** at the end: three secret awards are drawn when the game starts (from Minigame Maestro, Crumb
//      Baron, Globetrotter, Fortune Hunter, Big Spender and Duelist) and revealed at the end, +1 spoon each to
//      the leaders (ties all get it).
//   Most spoons wins; crumbs break ties.
// - Board spaces: Napkin start, Crumb pile (+3), Spill (−3 into the Tip Jar), ingredients, Fortune Cookie (one
//   of five random events), Lazy Susan (swap places with a random player), Salt & Pepper Standoff (pick an
//   opponent; both roll; the higher roll takes 5 crumbs), Toaster (launches you across the table and you take
//   that space too), Tip Jar (take everything in it), plus the bridge's Sugar Cube (+5) and the Sugar Bowl (+2).
// - Forks: at the Cutlery Bridge fork you choose the long placemat lane (more ingredients) or the short
//   bridge; at the Sugar Bowl fork the shortcut costs a 3-crumb toll (offered only if you can pay).
//
// A round: each player in seat order rolls one die (tap), moves (choosing a path at forks), and the space
// resolves. Then everyone plays a minigame together; placement pays crumbs. Minigames are drawn at random
// without repeats until the pool of fifteen is used up (so a twelve-round match never repeats one), and never
// two of the same style back to back when the bag allows it.
//
// Idle players never stall the table: an unrolled die rolls itself after `rollTimeout`, forks and duels pick
// automatically, bids default to zero, and minigames simply end on their clock.
//
// Architecture: `tickRate` 20 Hz, reliable views. Three minigames are real-time (the host simulates; inputs are
// latest-state sticks with a sequence number, sent reliably) and every timer is measured on the host's tick
// clock (`State.clock`), which makes the whole game deterministic under test. The host encodes the views after
// every tick, but `HostSession` only *sends* a view when its bytes changed, so outside real-time minigames
// the board costs nothing on the wire between events: the countdown in the view is whole seconds, so at most
// one tiny update per second. During real-time minigames the public view is a compact snapshot (integer
// coordinates, one-letter keys) that changes every tick. Inputs ride the tick loop's coalescing in
// `HostSession` (a peer's plain input does not trigger its own broadcast). Timing minigames are measured on
// each phone (`Action.mark`/`.answer` carry the seconds since play went live on that screen) and the host
// clamps every reported time to what it saw itself, like Reflex's `Action.timed`.
//
// Files: rules in `PartyBoard+Rules.swift` (turns, movement, spaces), `PartyBoard+Minigames.swift` (minigame
// flow and the `Minigame` protocol), `PartyBoard+BakeOff.swift` (auctions, awards, result), the board in
// `PartyBoard+Board.swift`, views in `PartyBoard+Views.swift`, one file per minigame in `Minigames/`, the bot
// in `PartyBoardBot.swift`, SwiftUI in `Views/`.
public enum PartyBoard: GameDefinition {

    // MARK: - Tuning

    /// Rounds per match.
    public static let totalRounds = 12
    /// Bake-offs happen after these rounds; the last one is the Grand Bake-off.
    public static let bakeOffRounds: Set<Int> = [4, 8, 12]
    /// Spoons at stake in a normal / the grand bake-off.
    public static let bakeOffStake = 1
    public static let grandBakeOffStake = 2
    public static let startingCrumbs = 10
    public static let startingJar = 5
    /// Crumbs for passing or landing on the Napkin start.
    public static let startBonus = 3
    public static let crumbPile = 3
    public static let spillLoss = 3
    public static let sugarCubeBonus = 5
    public static let sugarBowlBonus = 2
    /// Price of a needed ingredient you pass over (picked up automatically when you can pay).
    public static let passBuyPrice = 4
    /// Landing on an ingredient you don't need.
    public static let sellBonus = 2
    public static let recipeSize = 3
    public static let recipeBonusCrumbs = 5
    public static let duelStake = 5
    /// Crumbs for 1st…6th place in a minigame.
    public static let minigamePayout = [10, 6, 4, 3, 2, 1]
    /// Awards drawn per match.
    public static let awardCount = 3

    // Timers (seconds of host tick clock).
    public static let rollTimeout: TimeInterval = 12
    public static let forkTimeout: TimeInterval = 8
    public static let duelTimeout: TimeInterval = 8
    public static let bidTimeout: TimeInterval = 15
    /// The die tumbles this long before the piece moves.
    public static let rollShow: TimeInterval = 0.8
    /// Each hop of a piece.
    public static let stepTime: TimeInterval = 0.22
    public static let eventShow: TimeInterval = 1.8
    /// Long enough to read a new game's how-to before the 3-2-1.
    public static let miniIntroSeconds: TimeInterval = 5.5
    /// Long enough to find yourself in the placings while the table chats about it.
    public static let miniResultsSeconds: TimeInterval = 6.5
    public static let bakeResultsSeconds: TimeInterval = 4.5
    public static let awardsSeconds: TimeInterval = 8
    /// Extra host time after a non-real-time minigame's visible clock runs out, so the phones' last taps arrive
    /// (a phone's final batch leaves at its own buzzer, then rides one-way latency over a real call). Reported
    /// times are clamped, so the grace can't buy anyone extra play time.
    public static let lateInputGrace: TimeInterval = 1.0
    /// A reported time may exceed what the host measured by this much (actions land between ticks).
    public static let reportSlack: TimeInterval = 0.1

    // MARK: - Metadata

    public static let info = GameInfo(
        id: "party-board",
        title: "Placemat Party",
        tagline: "Race around the kitchen table, cook up recipes and win the minigames.",
        rules: """
        Placemat Party is a board game on a kitchen table for 2 to 6 players. Twelve rounds; the most Golden Spoons wins (crumbs break ties).

        Your turn: tap the die and hop that many spaces. At a fork you pick the way: the long placemat lane or the short Cutlery Bridge, and later the Sugar Bowl shortcut (a 3-crumb toll).

        Crumbs are your pocket money. Crumb piles give 3, spills cost 3 (they go into the Tip Jar, and whoever lands on the Tip Jar takes it all). Passing the napkin start pays 3.

        Recipe cards: you secretly hold a recipe of three ingredients. Land on an ingredient you need to collect it for free; pass over one you need and you pick it up for 4 crumbs if you can pay. Finish your recipe for a Golden Spoon, 5 crumbs and a new recipe.

        Fortune Cookies hide a surprise. The Lazy Susan swaps you with a random player. At a Salt & Pepper Standoff you pick a rival, both roll, and the higher roll takes 5 crumbs. The Toaster pops you across the table.

        After everyone has moved, all players play a minigame together: grab crumbs, shove rivals off a shrinking plate, dodge rolling peas, flip pancakes, stop a hidden egg timer, slide an ice cube, count sprinkles, remember a shopping list, whisk like mad, blow the biggest bubble, win a team noodle tug, flick cookies onto a plate, trace icing on a cake, tap popping popcorn or repeat the spice jars. First place earns 10 crumbs, then 6, 4, 3, 2, 1.

        Bake-offs after rounds 4 and 8: everyone secretly bids crumbs and the highest bid wins a Golden Spoon (only the winner pays). After round 12 the Grand Bake-off is worth two spoons.

        At the end three secret awards are revealed, each worth a spoon: Minigame Maestro, Crumb Baron, Globetrotter, Fortune Hunter, Big Spender or Duelist.

        Don't worry about slow players: dice roll themselves after a few seconds.
        """,
        quickStart: [
            QuickStep(symbol: "fork.knife", text: "Hop round the table and collect Golden Spoons"),
            QuickStep(symbol: "dice.fill", text: "Tap Roll the die, then play a minigame each round"),
            QuickStep(symbol: "trophy.fill", text: "Most Golden Spoons after 12 rounds wins"),
        ],
        symbol: "fork.knife.circle.fill",
        categories: [.party, .kids],
        minPlayers: 2, maxPlayers: 6, minimumAge: 6, estimatedMinutes: 15,
        tickRate: 20)

    // MARK: - Phases

    public enum Phase: String, Codable, Sendable, Hashable {
        /// Waiting for `turn` to roll.
        case roll
        /// The die tumbles and the piece hops along `PublicView.path`.
        case moving
        /// `turn` is at a fork and picks a path (`PublicView.forkOptions`).
        case fork
        /// `turn` landed on a Standoff and picks an opponent.
        case duel
        /// What happened on the space (`PublicView.note`).
        case event
        case miniIntro
        case miniPlay
        case miniResults
        /// Everyone bids crumbs secretly.
        case bakeOff
        case bakeResults
        /// End-of-game awards.
        case awards
        case finished
    }

    public enum EndReason: String, Codable, Sendable, Hashable {
        case completed, playersLeft, notEnoughPlayers
    }

    /// One player's board state (host only).
    public struct Racer: Codable, Sendable, Hashable {
        public var space: Int = 0
        public var crumbs: Int = PartyBoard.startingCrumbs
        public var spoons: Int = 0
        public var recipe: [Ingredient] = []
        public var collected: [Ingredient] = []
        // Award stats.
        public var moved = 0
        public var fortunes = 0
        public var minigameWins = 0
        public var spent = 0
        public var duelsWon = 0
        public var recipesDone = 0

        public var missing: [Ingredient] { recipe.filter { !collected.contains($0) } }
        public func needs(_ ingredient: Ingredient) -> Bool { recipe.contains(ingredient) && !collected.contains(ingredient) }
    }

    // MARK: - State

    /// Host-only state.
    public struct State: Codable, Sendable {
        public var rng: GameRNG
        public var seats: [PlayerID]
        public var names: [PlayerID: String]
        /// Players still in the match, in seat order.
        public var active: [PlayerID]
        public var racers: [PlayerID: Racer]
        public var round = 1
        public var phase: Phase = .roll
        /// Host clock: the sum of every tick's elapsed time.
        public var clock: TimeInterval = 0
        /// When the current phase ends (or its idle timeout fires).
        public var deadline: TimeInterval = 0
        /// Whose board turn it is.
        public var turn: PlayerID?
        /// Who already moved this round.
        public var movedThisRound: [PlayerID] = []
        public var die: Int?
        /// Bumped on every roll (views animate the die when it changes).
        public var rollSeq = 0
        /// The spaces hopped in the current move segment, starting with the departure space.
        public var path: [Int] = []
        /// Bumped whenever `path` is replaced.
        public var pathSeq = 0
        /// Steps still to walk after a fork choice.
        public var pendingSteps = 0
        /// The current turn's event lines (collected while walking and on landing).
        public var turnLines: [NoteLine] = []
        public var note: Note?
        public var noteSeq = 0
        public var jar: Int = PartyBoard.startingJar
        // Minigames.
        public var miniBag: [MinigameKind] = []
        /// Every minigame played so far this match, oldest first (`drawMinigame` steers away from recent ones).
        public var miniHistory: [MinigameKind] = []
        public var miniSeq = 0
        public var mini: MiniState?
        public var miniStart: TimeInterval = 0
        /// Seconds of play when the current minigame ended (its results show that moment).
        public var miniFrozen: TimeInterval = 0
        public var miniResults: [MiniResultLine] = []
        // Bake-off.
        public var bids: [PlayerID: Int] = [:]
        public var bakeResult: BakeResult?
        // Awards.
        public var awardPicks: [AwardKind] = []
        public var awards: [AwardLine] = []
        public var endReason: EndReason?

        public func racer(_ id: PlayerID) -> Racer { racers[id] ?? Racer() }
        public var isBakeOffRound: Bool { PartyBoard.bakeOffRounds.contains(round) }
        public var stake: Int { round >= PartyBoard.totalRounds ? PartyBoard.grandBakeOffStake : PartyBoard.bakeOffStake }
    }

    // MARK: - Actions

    public enum Action: Codable, Sendable, Hashable {
        /// Tap the die on your turn.
        case roll
        /// At a fork: the index into `PublicView.forkOptions`.
        case path(Int)
        /// At a Standoff: the rival.
        case duel(PlayerID)
        /// Bake-off: crumbs bid (0 = pass).
        case bid(Int)
        /// Real-time minigames: the stick (each axis −1…1, length clamped to 1). Latest state wins; `seq`
        /// increases with every send (0 = unnumbered) so a late, reordered input is ignored.
        case stick(x: Double, y: Double, seq: Int)
        /// Plate Shove: a short burst in the stick's direction.
        case dash
        /// Timing minigames: mark `index` (pancake pan, throw…) at `t` seconds since play went live on this
        /// phone. The host clamps `t` to what it measured itself.
        case mark(Int, t: Double)
        /// Choice minigames: option/cell `index`, `t` seconds after play went live on this phone.
        case answer(Int, t: Double)
        /// Whisk Race, Noodle Tug: my total taps so far (batched).
        case taps(Int)
        /// Cookie Flick: throw cookie `index` with this flick (x across, y away from me; length 0…1).
        case fling(Int, x: Double, y: Double)
        /// Icing Trace: one finger stroke, flattened `[x0, y0, x1, y1, …]` in hundredths of the cake (0…100).
        case trace([Int])
    }

    // MARK: - Views

    /// One player on the board strip.
    public struct SeatView: Codable, Sendable, Equatable, Identifiable {
        public var id: PlayerID
        public var space: Int
        public var crumbs: Int
        public var spoons: Int
        /// Ingredients collected on the current recipe (the recipe itself is private).
        public var recipe: Int
        enum CodingKeys: String, CodingKey { case id = "i", space = "s", crumbs = "c", spoons = "g", recipe = "r" }
    }

    public enum Tone: String, Codable, Sendable, Hashable { case good, bad, neutral, spoon }

    /// One line of a toast. Every phone shows the same event, so the text is a template phrased per viewer:
    /// `{A}`/`{a}` stand for the note's player and `{B}`/`{b}` for `other`; a phone reads "You"/"you" for itself
    /// and the player's name for everyone else (uppercase token: capitalised, for the start of a sentence).
    public struct NoteLine: Codable, Sendable, Equatable {
        public var text: String
        public var other: PlayerID?
        /// The note player's own wording when the line holds a secret (which ingredient of their recipe). It is
        /// stripped from the public view and only reaches that player's phone through `PrivateView.note`.
        public var secret: String?
        enum CodingKeys: String, CodingKey { case text = "t", other = "b", secret = "s" }

        public init(_ text: String, other: PlayerID? = nil, secret: String? = nil) {
            self.text = text
            self.other = other
            self.secret = secret
        }
    }

    /// What just happened, as a toast. `title` and `lines` are templates (see `NoteLine`); show them with
    /// `phrased(for:name:)`.
    public struct Note: Codable, Sendable, Equatable {
        public var seq: Int
        public var player: PlayerID?
        /// Who `{b}` in the title names.
        public var other: PlayerID?
        public var title: String
        public var lines: [NoteLine]
        public var symbol: String
        public var tone: Tone
        enum CodingKeys: String, CodingKey {
            case seq = "q", player = "p", other = "b", title = "t", lines = "l", symbol = "y", tone = "o"
        }

        /// True when some line carries a secret for the note's player.
        public var hasSecrets: Bool { lines.contains { $0.secret != nil } }

        /// The note as everyone may see it (secrets removed).
        public var publicVersion: Note {
            var n = self
            n.lines = lines.map { NoteLine($0.text, other: $0.other) }
            return n
        }

        /// Title and lines as `viewer` reads them ("You" for themselves, names for everyone else). A nil viewer
        /// (a spectator) reads names everywhere. Secrets are used only when `viewer` is the note's player.
        public func phrased(for viewer: PlayerID?, name: (PlayerID) -> String?) -> (title: String, lines: [String]) {
            let mine = viewer != nil && viewer == player
            let title = PartyBoard.phrase(self.title, actor: player, other: other, viewer: viewer, name: name)
            let lines = self.lines.map { line in
                PartyBoard.phrase(mine ? (line.secret ?? line.text) : line.text, actor: player, other: line.other,
                                  viewer: viewer, name: name)
            }
            return (title, lines)
        }
    }

    /// Fills a `NoteLine` template for one viewer. Unknown players read as "A player" (never a raw id).
    public static func phrase(_ text: String, actor: PlayerID?, other: PlayerID?, viewer: PlayerID?,
                              name: (PlayerID) -> String?) -> String {
        guard text.contains("{") else { return text }
        // (Capitalised, mid-sentence) forms for the actor and the other player.
        var forms: [(String, String)] = []
        for id in [actor, other] {
            if let id, id == viewer {
                forms.append(("You", "you"))
            } else if let id, let n = name(id) {
                forms.append((n, n))
            } else {
                forms.append(id == nil ? ("Someone", "someone") : ("A player", "a player"))
            }
        }
        return text
            .replacingOccurrences(of: "{A}", with: forms[0].0)
            .replacingOccurrences(of: "{a}", with: forms[0].1)
            .replacingOccurrences(of: "{B}", with: forms[1].0)
            .replacingOccurrences(of: "{b}", with: forms[1].1)
    }

    public struct MiniResultLine: Codable, Sendable, Equatable, Identifiable {
        public var player: PlayerID
        public var place: Int
        public var crumbs: Int
        public var detail: String
        public var id: PlayerID { player }
        enum CodingKeys: String, CodingKey { case player = "p", place = "r", crumbs = "c", detail = "d" }
    }

    /// The minigame panel in the public view.
    public struct MiniPanel: Codable, Sendable, Equatable {
        public var kind: MinigameKind
        /// Which minigame of the match (1-based); bots and views key per-game memory on it.
        public var seq: Int
        /// The live game state (during `.miniPlay`, and frozen during results).
        public var view: MiniView?
        public var results: [MiniResultLine]
        /// Seconds of play the players see (constant per game). With `PublicView.secs` a phone that joins
        /// mid-game works out how long play has been live (`liveElapsed(secs:)`).
        public var duration: Double?
        enum CodingKeys: String, CodingKey { case kind = "k", seq = "q", view = "v", results = "r", duration = "du" }

        /// Seconds since play went live, from the host's whole-second countdown: `secs` changes exactly when
        /// `duration - elapsed` crosses a whole second, so the result is exact at that moment and at most a
        /// second early in between.
        public func liveElapsed(secs: Int?) -> Double? {
            guard let duration, let secs else { return nil }
            return min(duration, max(0, duration - Double(secs)))
        }
    }

    public struct BidLine: Codable, Sendable, Equatable, Identifiable {
        public var player: PlayerID
        public var bid: Int
        public var id: PlayerID { player }
    }

    public struct BakeResult: Codable, Sendable, Equatable {
        public var bids: [BidLine]
        public var winner: PlayerID?
        public var stake: Int
    }

    public struct BakePanel: Codable, Sendable, Equatable {
        public var stake: Int
        public var isGrand: Bool
        /// Who has bid so far (not how much).
        public var bidders: [PlayerID]
        public var result: BakeResult?
    }

    public struct AwardLine: Codable, Sendable, Equatable, Identifiable {
        public var kind: AwardKind
        public var winners: [PlayerID]
        public var value: Int
        public var id: AwardKind { kind }
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var round: Int
        public var totalRounds: Int
        public var phase: Phase
        public var turn: PlayerID?
        /// Whole seconds left on the current timer (nil when nothing is timed).
        public var secs: Int?
        /// Players still in the match, in seat order.
        public var seats: [SeatView]
        public var die: Int?
        public var rollSeq: Int
        public var path: [Int]
        public var pathSeq: Int
        /// At a fork: the next space of each option.
        public var forkOptions: [Int]?
        public var note: Note?
        public var jar: Int
        public var mini: MiniPanel?
        public var bake: BakePanel?
        public var awards: [AwardLine]?
        enum CodingKeys: String, CodingKey {
            case round = "rd", totalRounds = "n", phase = "ph", turn = "tu", secs = "s", seats = "p", die = "d",
                 rollSeq = "rs", path = "mv", pathSeq = "ms", forkOptions = "fo", note = "ev", jar = "j",
                 mini = "mg", bake = "bk", awards = "aw"
        }

        public func seat(_ id: PlayerID) -> SeatView? { seats.first { $0.id == id } }
        public var isBakeOffNext: Bool { PartyBoard.bakeOffRounds.contains(round) }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        public var recipe: [Ingredient]
        public var collected: [Ingredient]
        public var crumbs: Int
        /// Bake-off: my sealed bid, once placed.
        public var myBid: Int?
        /// Minigame details only I see (my picks, my flips…).
        public var mini: MiniPrivate?
        /// The current toast with my secret lines (which ingredient I collected), when it is about me and holds
        /// any. Phones show it instead of `PublicView.note` when the `seq` matches.
        public var note: Note?
    }
}

/// Whole seconds left, for countdowns in views (changes once a second so it rarely re-sends a view).
func wholeSeconds(_ remaining: TimeInterval) -> Int { max(0, Int(remaining.rounded(.up))) }
