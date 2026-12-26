import Foundation
import GameCore
import RealtimeKit

// MARK: - Design: Placemat Party
//
// A board game match of about fifteen minutes in a giant kitchen, for 2 to 6 players, played as the character each
// person made. Turns, a die from 1 to 8, forks, and golden spoons to save up for.
//
// - **Crumbs** are money. Cookies on the board, minigames, duels and passing the start pay them.
// - **Golden spoons** win. One stands on the board and costs `spoonPrice` crumbs to whoever reaches it, then moves
//   to another of the map's places. Leftover crumbs break ties.
// - **Items** (`Item`) are held in the open, three at most: from the pantry (a shop you walk past), lunch bags and
//   fortune cookies. One may be used before rolling; Butterfingers can be played on a rival at any time.
// - **The thief** (on the counter, the Mouse) steals crumbs for a small fee, or a whole spoon for a lot.
// - **The map** (`BoardMap`) is data: its spaces, forks, where things stand, and a trick of its own that is always
//   told a turn ahead. The rules here know nothing about any one map.
// - **Minigames**: one after everyone has moved. The colour of the space each player landed on sets the teams: two
//   red and two blue play two against two, anything else is everyone for themselves.
// - **The rush**: in the last rounds two spoons are out, cookies and spills count double and whoever is last gets a
//   hand. Free items are also better for the players behind.
//
// Nobody can stall the table: every choice has a timer and a sensible answer when it runs out, and a player who has
// let two run out in a row gets short ones.
//
// The host runs `State` on its own clock (`State.clock`, 20 ticks a second), one Codable value so another phone can
// take over mid-turn. Each thing that happens is shown for a moment (`Phase.event` with a `Note`) before play goes
// on; `State.next` says how. Views carry the whole board, so a phone that joins late or missed one draws the truth.
//
// Files: `PartyBoard+Turns.swift` (turns, walking, choices), `PartyBoard+Spaces.swift` (what spaces and the map do),
// `PartyBoard+Items.swift`, `PartyBoard+Minigames.swift`, `PartyBoard+Result.swift`, `PartyBoard+Views.swift`, maps
// in `Maps/`, one file per minigame in `Minigames/`, the computer player in `PartyBoardBot.swift`.
public enum PartyBoard: GameDefinition {

    // MARK: - Tuning

    public static let fullRounds = 10
    public static let shortRounds = 6
    public static let startingCrumbs = 10
    /// Crumbs for passing or landing on the start.
    public static let startBonus = 5
    public static let spoonPrice = 20
    public static let dieSides = 8
    /// What buttered fingers can roll at best.
    public static let butterSides = 3
    public static let maxItems = 3
    public static let cookieCrumbs = 3
    public static let spillCrumbs = 3
    /// What a jam trap takes from the first rival to step on it, for the player who laid it.
    public static let trapCrumbs = 6
    /// What the thief charges, and takes, for crumbs.
    public static let theftFee = 5
    public static let theftTake = 8...14
    /// What the thief charges for a spoon.
    public static let spoonTheftFee = 30
    public static let duelStake = 10
    /// A lunch bag with full hands.
    public static let fullHandsCrumbs = 3
    /// The rush's gift to whoever is last (with a measuring cup).
    public static let rushGift = 10
    /// Crumbs for 1st to 6th in a minigame played everyone for themselves.
    public static let minigamePayout = [10, 6, 4, 2, 2, 2]
    /// Crumbs each for the winning team, the losing team and both teams on a draw.
    public static let teamPayout = (win: 10, lose: 3, draw: 6)

    // Timers (seconds of host clock).
    public static let openingSeconds: TimeInterval = 4.5
    public static let rollTimeout: TimeInterval = 12
    public static let askTimeout: TimeInterval = 12
    /// The timers of a player who has let two in a row run out.
    public static let awayTimeout: TimeInterval = 2.5
    /// The die tumbles this long before the piece moves.
    public static let rollShow: TimeInterval = 0.9
    /// Standing still after a move, before what happens there.
    public static let settleTime: TimeInterval = 0.15
    /// How long an ordinary thing shows, and a big one.
    public static let eventShow: TimeInterval = 1.6
    public static let momentShow: TimeInterval = 3.2
    public static let spoonShow: TimeInterval = 4
    public static let rushShow: TimeInterval = 4.5
    /// The card before a minigame the first time it comes up, and after that.
    public static let miniIntroSeconds: TimeInterval = 5
    public static let miniIntroAgainSeconds: TimeInterval = 3
    public static let miniResultsSeconds: TimeInterval = 4.5
    public static let finaleSeconds: TimeInterval = 6
    public static let bonusShow: TimeInterval = 4
    /// How many bonus spoons go out at the end.
    public static let bonusSpoons = 2
    /// Extra host time after a tapping minigame's visible clock runs out, so the phones' last taps arrive.
    public static let lateInputGrace: TimeInterval = 1.0

    static var ticksPerSecond: Double { Double(info.tickRate ?? 20) }

    // MARK: - Metadata

    public static let info = GameInfo(
        id: "party-board",
        title: "Placemat Party",
        tagline: "Hop round a giant board, save up for golden spoons and win the minigames.",
        rules: """
        Placemat Party is a board game for 2 to 6 players. Whoever has the most golden spoons at the end wins, and leftover crumbs break a tie.

        On your turn you can use one item, then you roll a die from 1 to 8 and hop that many spaces. At a fork you pick the way.

        The golden spoon costs 20 crumbs. Reach it with enough and you can buy it. Then it moves somewhere else.

        Cookies give 3 crumbs and jam spills take 3. A lunch bag holds an item. A fortune cookie could hold anything. Salt and pepper start a duel: wait for the word, then tap. The faster tap takes up to 10 crumbs, and a tap too soon loses. Passing the start pays 5.

        You can carry three items. Buy them as you walk past the shop (the pantry, the lemonade stand or the farm stand), or find them on the board.
        Double dice: roll two dice.
        Measuring cup: pick the exact number you move.
        Jam trap: leave it where you stand. The first rival to step on it loses 6 crumbs to you.
        Swap: trade places with anyone.
        Oven mitt: blocks one theft or trap by itself.
        Butterfingers: play it on a rival at any time, and their next roll is 3 at most.

        The Mouse (the Raccoon at the cookout, the Magpie in the garden) steals crumbs from someone for 5 crumbs, or a golden spoon for 30.

        On the counter, landing on a tap space makes the sink gurgle. After the next player's turn it floods and washes everyone off the spoon bridge.

        At the cookout, the grill lid opens and shuts every two rounds, and while it is shut the way over the grill is closed. Landing on a flame space makes the coals glow. After the next player's turn they flare and throw everyone on the grill to the front of the table.

        In the garden, the golden spoon hides under a flowerpot. Walk past a pot to lift it, and everyone sees what is there. Landing on a drop space shakes the hose, and after the next player's turn it sweeps everyone off the carrot plank.

        After everyone has moved, you all play a minigame for crumbs. If two of you landed on red spaces and two on blue, it's two against two. If just one of you landed on a colour, it can be one against everyone.

        In the last rounds there are two golden spoons, cookies and spills count double, and whoever is last gets a hand.

        After the last round everyone races up a giant cake. Run round the cherries or hop over them. The first one up wins a golden spoon, and then two bonus spoons go out for things like winning the most minigames or using the most items.

        Nobody can hold up the table: every choice has a timer.
        """,
        quickStart: [
            QuickStep(symbol: "dice.fill", text: "Roll, hop and pick your way round the map"),
            QuickStep(symbol: "fork.knife", text: "Save 20 crumbs and reach the golden spoon to buy it"),
            QuickStep(symbol: "trophy.fill", text: "Most golden spoons at the end wins"),
        ],
        symbol: "fork.knife.circle.fill",
        categories: [.party, .kids],
        minPlayers: 2, maxPlayers: 6, minimumAge: 6, estimatedMinutes: 15,
        tickRate: 20, wireVersion: 2)

    public static let lengthSetting = GameSetting(
        id: "length", title: "Length",
        choices: [
            .init(id: "short", title: "Short", detail: "Six rounds, about 10 minutes."),
            .init(id: "full", title: "Full", detail: "Ten rounds, about 15 to 20 minutes."),
        ], defaultChoice: "full")

    /// Which kitchen the match is in. "surprise" draws one.
    public static let mapSetting = GameSetting(
        id: "map", title: "Map",
        choices: [
            .init(id: "surprise", title: "Surprise", detail: "A different map every time, drawn when you start."),
            .init(id: BoardMap.counter.id, title: "Counter", detail: "The kitchen counter. Mind the sink: it floods."),
            .init(id: BoardMap.garden.id, title: "Garden", detail: "The golden spoon hides under a flowerpot. Mind the hose."),
            .init(id: BoardMap.cookout.id, title: "Cookout", detail: "The picnic table. The grill lid opens and shuts, and the coals flare."),
        ], defaultChoice: "surprise")

    public static var settings: [GameSetting] { [mapSetting, lengthSetting] }

    // MARK: - Phases

    public enum Phase: String, Codable, Sendable, Hashable {
        /// The map is shown before the first turn.
        case opening
        /// Waiting for `turn` to use an item or roll.
        case roll
        /// The die tumbles.
        case rolling
        /// The piece hops along `PublicView.path`.
        case moving
        /// `turn` has a choice to make (`PublicView.ask`).
        case ask
        /// Two players wait for the word (`PublicView.duel`).
        case duel
        /// Something happened (`PublicView.note`).
        case event
        case miniIntro
        case miniPlay
        case miniResults
        /// The last rounds are announced (`PublicView.note`).
        case rush
        /// The winner is shown.
        case finale
        case finished

        /// Whether the board is what the table is looking at.
        public var isBoard: Bool {
            switch self {
            case .opening, .roll, .rolling, .moving, .ask, .duel, .event, .rush, .finale: return true
            case .miniIntro, .miniPlay, .miniResults, .finished: return false
            }
        }
    }

    /// What follows an event.
    public enum Next: String, Codable, Sendable, Hashable {
        /// Back to waiting for the roll (an item was used).
        case roll
        /// On with the walk (something was met on the way).
        case walk
        case endTurn
        /// The next player, or the minigame.
        case nextTurn
        /// The next bonus spoon, or the end.
        case bonus
    }

    public enum EndReason: String, Codable, Sendable, Hashable {
        case completed, playersLeft, notEnoughPlayers
    }

    /// The colour of the space someone landed on; it sets the minigame's teams.
    public enum Side: String, Codable, Sendable, Hashable { case blue = "b", red = "r" }

    // MARK: - State

    /// One player on the board.
    public struct Racer: Codable, Sendable, Hashable {
        public var space = 0
        public var crumbs = PartyBoard.startingCrumbs
        public var spoons = 0
        public var items: [Item] = []
        /// Butterfingers played on them, until their next roll.
        public var buttered = false
        /// This round's landing colour.
        public var side: Side?
        /// Timers run out in a row.
        public var missed = 0
        // What the bonus spoons and the result look at.
        public var moved = 0
        public var minigameWins = 0
        public var spent = 0
        public var itemsUsed = 0
        public var badLandings = 0
        public var duelsWon = 0
        public var stolen = 0
    }

    public struct Trap: Codable, Sendable, Hashable {
        public var space: Int
        public var owner: PlayerID
        enum CodingKeys: String, CodingKey { case space = "s", owner = "o" }
    }

    /// Host-only state.
    public struct State: Codable, Sendable {
        public var rng: GameRNG
        /// Everyone who started, in turn order.
        public var seats: [PlayerID]
        public var names: [PlayerID: String]
        /// Players still in the match, in turn order.
        public var active: [PlayerID]
        public var racers: [PlayerID: Racer]
        public var mapID: String
        public var round = 1
        public var totalRounds: Int
        public var phase: Phase = .opening
        /// Host clock: the sum of every tick's elapsed time.
        public var clock: TimeInterval = 0
        /// When the current phase ends (or its timer runs out).
        public var deadline: TimeInterval = 0
        /// Whose board turn it is.
        public var turn: PlayerID?
        /// Who already moved this round.
        public var movedThisRound: [PlayerID] = []
        /// An item has been used this turn.
        public var usedItem = false
        /// How many dice the coming roll has.
        public var diceCount = 1
        public var dice: [Int] = []
        /// Bumped on every roll (views throw the dice when it changes).
        public var rollSeq = 0
        public var stepsLeft = 0
        /// The spaces hopped in the current stretch, starting with the one left.
        public var path: [Int] = []
        /// Bumped whenever `path` is replaced.
        public var pathSeq = 0
        /// The piece just stopped on its space: what stands there is still to be met.
        public var arrived = false
        /// What is still to be met on the space.
        public var meets: [Meet] = []
        public var ask: Ask?
        public var askSeq = 0
        public var duel: Duel?
        /// What follows the event showing.
        public var next: Next = .endTurn
        public var note: Note?
        public var noteSeq = 0
        /// The golden spoons out now, as indices into the map's `spoonStops`.
        public var spoons: [Int] = []
        /// Where the spoons hide (`BoardMap.hidesSpoons`): the pots lifted since they last hid.
        public var lifted: [Int] = []
        public var traps: [Trap] = []
        /// Turns until the map's trick goes off, once it is set going.
        public var trickIn: Int?
        // Minigames.
        /// Every minigame played so far, oldest first.
        public var miniHistory: [MinigameKind] = []
        public var miniSeq = 0
        public var mini: MiniState?
        /// The two teams, when this round's minigame has them.
        public var teams: [[PlayerID]]?
        public var miniStart: TimeInterval = 0
        /// Seconds of play when the current minigame ended (its results show that moment).
        public var miniFrozen: TimeInterval = 0
        public var miniResults: [MiniResultLine] = []
        public var endReason: EndReason?
        /// The bonus spoons still to give out at the end.
        public var bonuses: [Bonus] = []

        public func racer(_ id: PlayerID) -> Racer { racers[id] ?? Racer() }
        public var map: BoardMap { .named(mapID) }
        /// The map's gate is shut this round.
        public var isGateShut: Bool { map.isShut(round: round) }
        /// The spoons people can see, and the pots still down.
        public var spoonsInSight: [Int] { map.hidesSpoons ? spoons.filter(lifted.contains) : spoons }
        public var potsDown: [Int]? { map.hidesSpoons ? map.spoonStops.indices.filter { !lifted.contains($0) } : nil }
        public var isRush: Bool { PartyBoard.isRush(round: round, of: totalRounds) }
    }

    /// Something standing at a space.
    public enum Meet: String, Codable, Sendable, Hashable { case trap, start, pot, spoon, shop, thief }

    /// The last rounds: three of ten, two of six.
    public static func isRush(round: Int, of total: Int) -> Bool { round > total - min(3, total / 3) }

    // MARK: - Choices

    /// A choice `turn` has to make. Every kind is a list to pick from.
    public struct Ask: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable { case fork, spoon, shop, thief, duel }

        /// One thing to pick. What it holds goes with the ask's kind.
        public struct Option: Codable, Sendable, Equatable {
            /// A fork: the space that way.
            public var to: Int?
            public var item: Item?
            /// Whom to steal from or fight.
            public var player: PlayerID?
            /// The thief: a spoon rather than crumbs.
            public var spoon: Bool?
            /// What it costs.
            public var price: Int?
            enum CodingKeys: String, CodingKey { case to = "t", item = "i", player = "p", spoon = "g", price = "c" }

            public init(to: Int? = nil, item: Item? = nil, player: PlayerID? = nil, spoon: Bool? = nil, price: Int? = nil) {
                self.to = to
                self.item = item
                self.player = player
                self.spoon = spoon
                self.price = price
            }
        }

        public var seq: Int
        public var kind: Kind
        public var options: [Option]
        enum CodingKeys: String, CodingKey { case seq = "q", kind = "k", options = "o" }

        /// Whether picking nothing is allowed.
        public var canSkip: Bool { kind != .fork && kind != .duel }
    }

    // MARK: - Actions

    public enum Action: Codable, Sendable, Hashable {
        /// Roll on your turn.
        case roll
        /// Use an item: `on` is the rival (Swap, Butterfingers), `number` the steps (Measuring cup).
        case use(Item, on: PlayerID?, number: Int?)
        /// Answer the ask numbered `ask`: an index into its options, nil for "no thanks".
        case pick(Int?, ask: Int)
        /// Real-time minigames: the stick (each axis −1…1, length clamped to 1). Latest state wins; `seq` goes up
        /// with every send (0 = unnumbered) so a late, reordered input is ignored.
        case stick(x: Double, y: Double, seq: Int)
        /// Bumper Pan: a short burst in the stick's direction.
        case dash
        /// Noodle Tug: my total taps so far (batched).
        case taps(Int)
        /// A duel: tapped this many thousandths of a second after the word came on my phone, nil for before it did.
        case draw(Int?)
    }

    // MARK: - Views

    /// One player on the board.
    public struct SeatView: Codable, Sendable, Equatable, Identifiable {
        public var id: PlayerID
        public var space: Int
        public var crumbs: Int
        public var spoons: Int
        public var items: [Item]
        public var buttered: Bool
        public var side: Side?
        enum CodingKeys: String, CodingKey {
            case id = "i", space = "s", crumbs = "c", spoons = "g", items = "h", buttered = "b", side = "d"
        }
    }

    public enum Tone: String, Codable, Sendable, Hashable { case good, bad, neutral, spoon }

    /// What kind of thing a note is about; the stage picks its camera move and effect by it.
    public enum Moment: String, Codable, Sendable, Hashable, CaseIterable {
        case start, crumbs, spill, bag, fortune, trickSet, trick, trapSet, trap, blocked, swap, butter, bought, pot, spoon,
             theft, spoonTheft, duel, rush, gate, bonus
    }

    /// One line of a note. Every phone shows the same event, so the text is a template phrased per viewer:
    /// `{A}`/`{a}` stand for the note's player and `{B}`/`{b}` for `other`; a phone reads "You"/"you" for itself
    /// and the player's name for everyone else (uppercase token: capitalised, for the start of a sentence).
    /// `{a's}`/`{b's}` read "your" or "Ada's". Verbs are in the past tense, so they fit both.
    public struct NoteLine: Codable, Sendable, Equatable {
        public var text: String
        public var other: PlayerID?
        enum CodingKeys: String, CodingKey { case text = "t", other = "b" }

        public init(_ text: String, other: PlayerID? = nil) {
            self.text = text
            self.other = other
        }
    }

    /// What just happened. `title` and `lines` are templates (see `NoteLine`); show them with `phrased(for:name:)`.
    public struct Note: Codable, Sendable, Equatable {
        public var seq: Int
        public var moment: Moment
        public var player: PlayerID?
        /// Who `{b}` in the title names.
        public var other: PlayerID?
        public var title: String
        public var lines: [NoteLine]
        public var tone: Tone
        /// Crumbs `player` gained or lost.
        public var crumbs: Int?
        public var item: Item?
        /// The space it happened on, when that isn't where `player` now stands.
        public var space: Int?
        /// Everyone the map's trick or gate moved.
        public var swept: [PlayerID]?
        enum CodingKeys: String, CodingKey {
            case seq = "q", moment = "m", player = "p", other = "b", title = "t", lines = "l", tone = "o", crumbs = "c",
                 item = "i", space = "s", swept = "w"
        }

        /// Title and lines as `viewer` reads them ("You" for themselves, names for everyone else). A nil viewer
        /// (a spectator) reads names everywhere.
        public func phrased(for viewer: PlayerID?, name: (PlayerID) -> String?) -> (title: String, lines: [String]) {
            (PartyBoard.phrase(title, actor: player, other: other, viewer: viewer, name: name),
             lines.map { PartyBoard.phrase($0.text, actor: player, other: $0.other, viewer: viewer, name: name) })
        }
    }

    /// Fills a `NoteLine` template for one viewer. Unknown players read as "A player" (never a raw id).
    public static func phrase(_ text: String, actor: PlayerID?, other: PlayerID?, viewer: PlayerID?,
                              name: (PlayerID) -> String?) -> String {
        guard text.contains("{") else { return text }
        var out = text
        for (letter, id) in [("A", actor), ("B", other)] {
            // Capitalised, mid-sentence and "whose".
            let form: (String, String, String)
            if let id, id == viewer {
                form = ("You", "you", "your")
            } else if let id, let n = name(id) {
                form = (n, n, n + "'s")
            } else {
                form = id == nil ? ("Someone", "someone", "someone's") : ("A player", "a player", "a player's")
            }
            out = out.replacingOccurrences(of: "{\(letter)}", with: form.0)
                .replacingOccurrences(of: "{\(letter.lowercased())}", with: form.1)
                .replacingOccurrences(of: "{\(letter.lowercased())'s}", with: form.2)
        }
        return out
    }

    public struct MiniResultLine: Codable, Sendable, Equatable, Identifiable {
        public var player: PlayerID
        public var place: Int
        public var crumbs: Int
        public var detail: String
        /// They won a golden spoon too (the Cake Climb).
        public var spoon: Bool?
        public var id: PlayerID { player }
        enum CodingKeys: String, CodingKey { case player = "p", place = "r", crumbs = "c", detail = "d", spoon = "g" }
    }

    /// The minigame panel in the public view.
    public struct MiniPanel: Codable, Sendable, Equatable {
        public var kind: MinigameKind
        /// Which minigame of the match (1-based); bots and views key per-game memory on it.
        public var seq: Int
        /// The two teams, when it is played in teams.
        public var teams: [[PlayerID]]?
        /// The live game state (during `.miniPlay`, and frozen during results).
        public var view: MiniView?
        public var results: [MiniResultLine]
        /// Seconds of play the players see.
        public var duration: Double
        /// Ticks of play so far in a real-time game, so phones can put its snapshots on an even timeline.
        public var tick: Int?
        enum CodingKeys: String, CodingKey { case kind = "k", seq = "q", teams = "tm", view = "v", results = "r", duration = "du", tick = "t" }
    }

    public struct PublicView: Codable, Sendable, Equatable {
        public var map: String
        public var round: Int
        public var totalRounds: Int
        public var phase: Phase
        public var turn: PlayerID?
        /// Whole seconds left on the current timer (nil when nothing is timed).
        public var secs: Int?
        /// Players still in the match, in turn order.
        public var seats: [SeatView]
        /// How many dice the coming roll has, and what the last one showed.
        public var diceCount: Int
        public var dice: [Int]
        public var rollSeq: Int
        public var stepsLeft: Int
        /// `turn` has used an item this turn.
        public var usedItem: Bool
        public var path: [Int]
        public var pathSeq: Int
        public var ask: Ask?
        public var duel: DuelView?
        public var note: Note?
        /// Where golden spoons stand, as indices into the map's `spoonStops`: the ones people can see.
        public var spoons: [Int]
        /// Where they hide: the pots nobody has lifted yet.
        public var pots: [Int]?
        public var traps: [Trap]
        /// The map's trick is about to go off.
        public var trickSet: Bool
        public var mini: MiniPanel?
        enum CodingKeys: String, CodingKey {
            case map = "m", round = "rd", totalRounds = "n", phase = "ph", turn = "tu", secs = "s", seats = "p",
                 diceCount = "dc", dice = "d", rollSeq = "rs", stepsLeft = "sl", usedItem = "ui", path = "mv",
                 pathSeq = "ms", ask = "a", duel = "du", note = "ev", spoons = "g", pots = "po", traps = "tr", trickSet = "ts", mini = "mg"
        }

        public func seat(_ id: PlayerID) -> SeatView? { seats.first { $0.id == id } }
        /// What this match's map calls its things.
        public var words: BoardMap.Words { BoardMap.named(map).words }
        public var isRush: Bool { PartyBoard.isRush(round: round, of: totalRounds) }

        /// Where to make for: a golden spoon in sight, or any pot one could be under.
        public var goals: [Int] { spoons.isEmpty ? pots ?? [] : spoons }
        /// Nobody knows where the golden spoon is.
        public var isSearching: Bool { spoons.isEmpty && pots != nil }

        /// How many hops from `space` (going by `exit`, at a fork) to the nearest of them.
        public func hopsToSpoon(from space: Int, by exit: BoardMap.Exit? = nil) -> Int? {
            let map = BoardMap.named(self.map), shut = map.isShut(round: round)
            return goals.compactMap { index in
                let goal = map.spoonStops[index].space
                return exit.map { map.hops(from: space, by: $0, to: goal, shut: shut) } ?? map.hops(from: space, to: goal, shut: shut)
            }.min()
        }
    }

    public struct PrivateView: Codable, Sendable, Equatable {
        /// Minigame details only I see (that I'm out, my own tally).
        public var mini: MiniPrivate?
    }
}

/// Whole seconds left, for countdowns in views (changes once a second so it rarely re-sends a view).
func wholeSeconds(_ remaining: TimeInterval) -> Int { max(0, Int(remaining.rounded(.up))) }
