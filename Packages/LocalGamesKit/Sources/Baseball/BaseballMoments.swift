import Foundation
import GameCore
import RealtimeKit

/// Spoon Ball's big moments: three short cards that make a match feel like a game on television, kept light for
/// six to eight year olds. Pure and platform-free, so which card shows when is tested; `SpoonBallMomentsOverlay`
/// (BaseballView) only draws what this says.
///
/// - **Now batting** (`Card.nowBatting`): when a new batter steps up, at the start of the at-bat (the first aim
///   view of it, count 0 and 0), a one-row card at the top names them with their team and, once they have one,
///   their hits so far ("1 hit today"). It is gone the moment the pitch is thrown.
/// - **Home run** (`Card.homeRun`): just after a home run comes down beyond the wall, a cream card with
///   "Home run!" in serif, the batter and the runs, while the runners jog home (`Baseball.homeRunTrot`).
/// - **Inning change** (`Card.inningChange`): between half-innings, a big card with the half ("Top 2"), the score
///   and the team batting now with its first batter.
///
/// **Only in dead time.** Each card belongs to one phase where nobody is timing anything: the aim phase before
/// the pitch is live (the pitcher's controls stay usable, as the card never takes touches and sits at the top,
/// clear of the strike zone, the pitcher and every control), a settled home run (no fielding chance or throw
/// choice opens on one), and the switch of sides. A card ends at its own time or the moment a view arrives that
/// it doesn't belong to, whichever is first, so a card is never stuck.
///
/// **The same moment on every phone.** Everything is timed from when the view that starts it arrived on this
/// phone, like the pitch and the play (`BaseballClient`): the inning and now-batting cards from their view's
/// arrival, the home run card from the play's clock (`BaseballClient.playArrival`) at the moment the ball lands.
/// So phones agree to within the call's lag. Each card has an identity (the half-inning, the at-bat, the pitch)
/// and shows at most once: a view that comes again, or a later view of the same at-bat, never restarts it, and a
/// phone that missed the view a card starts with simply skips that card.
public struct SpoonBallMoments: Sendable, Equatable {
    /// What a card says. Player names are looked up by the view (`CardText`).
    public enum Card: Sendable, Hashable {
        /// `hits`: the batter's hits so far this match (nil when the view doesn't carry them).
        case nowBatting(batter: PlayerID, team: Int, hits: Int?)
        /// `runs`: runs that score on the home run (the batter included).
        case homeRun(batter: PlayerID?, team: Int, runs: Int)
        /// The half that is starting, the score, and who bats first in it.
        case inningChange(inning: Int, half: Int, runs: [Int], batter: PlayerID?)

        public var kind: Kind {
            switch self {
            case .nowBatting: return .nowBatting
            case .homeRun: return .homeRun
            case .inningChange: return .inningChange
            }
        }

        /// The team the card is about: the batter's, or the one batting in the new half.
        public var team: Int {
            switch self {
            case let .nowBatting(_, team, _), let .homeRun(_, team, _): return team
            case let .inningChange(_, half, _, _): return half
            }
        }
    }

    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case nowBatting, homeRun, inningChange

        /// The only phase this kind of card ever shows in.
        public var phase: Baseball.Phase {
            switch self {
            case .nowBatting: return .aim
            case .homeRun: return .play
            case .inningChange: return .switchSides
            }
        }
    }

    /// A card on this phone's clock: it shows from `start` until `end` (local seconds).
    public struct Moment: Sendable, Hashable {
        public var card: Card
        /// Its identity: the at-bat, the pitch or the half-inning.
        public var id: String
        public var start: Double
        public var end: Double
        public var duration: Double { end - start }
    }

    /// The card showing now, and how far through it is.
    public struct Shown: Sendable, Hashable {
        public var moment: Moment
        /// Seconds since it began.
        public var age: Double

        public var id: String { moment.id }
        public var card: Card { moment.card }
        /// 0 at the start ... 1 at the end.
        public var progress: Double { min(max(age / max(moment.duration, 0.01), 0), 1) }
        /// A fade in at the start and out at the end (`fadeIn`, `fadeOut`).
        public var opacity: Double {
            let fadeIn = min(1, age / SpoonBallMoments.fadeIn)
            let fadeOut = min(1, (moment.duration - age) / SpoonBallMoments.fadeOut)
            return min(max(min(fadeIn, fadeOut), 0), 1)
        }
        /// The entrance (0 just appeared ... 1 set down), for the 12 pt rise; Reduce Motion skips it.
        public var entrance: Double { min(max(age / SpoonBallMoments.riseSeconds, 0), 1) }
        /// Points the card still sits below its place as it rises in (12 at the start, 0 once set down).
        public var rise: Double { SpoonBallMoments.risePoints * (1 - Easing.easeOut(entrance)) }
    }

    // MARK: Timing

    /// How long each card shows (seconds). The inning card is also cut to fit the switch of sides.
    public static let nowBattingSeconds = 1.8
    public static let homeRunSeconds = 1.7
    public static let inningSeconds = 2.0
    /// The home run card waits this long after the ball comes down beyond the wall, so the ring where it lands
    /// and the wall's hop read first.
    public static let homeRunDelay = 0.3
    /// The home run card never shows for less than this.
    public static let homeRunShortest = 1.2
    /// Every card is gone at least this long before its phase is due to end, so the next phase's view, arriving a
    /// little early on a jittery call, never cuts one off mid-fade.
    public static let endMargin = 0.2
    public static let fadeIn = 0.18
    public static let fadeOut = 0.25
    public static let riseSeconds = 0.3
    public static let risePoints = 12.0

    /// The card set up by the views so far (nil: none, or it was cut short by a view it doesn't belong to).
    public private(set) var current: Moment?
    /// Every card already set up (each shows at most once).
    private var scheduled: Set<String> = []
    /// The score before the play now showing (from the last view outside a play), so a home run card counts the
    /// runs that actually scored when the run limit cut some off.
    private var runsBefore: [Int]?

    public init() {}

    /// A view arrived at `now` (local seconds). `playStart`: the current play's start on this phone's clock
    /// (`BaseballClient.playArrival`), used for the home run card.
    public mutating func receive(_ view: Baseball.PublicView, at now: Double, playStart: Double) {
        if let m = current, m.id != Self.identity(of: view) { current = nil }
        if view.phase != .play { runsBefore = view.runs }
        guard var next = Self.moment(for: view, at: now, playStart: playStart), !scheduled.contains(next.id) else {
            return
        }
        if case let .homeRun(batter, team, runs) = next.card, let before = runsBefore, before.indices.contains(team),
           view.runs.indices.contains(team) {
            let counted = view.runs[team] - before[team]
            next.card = .homeRun(batter: batter, team: team, runs: min(max(counted, 1), runs))
        }
        scheduled.insert(next.id)
        current = next
    }

    /// The card showing at `now`, if any.
    public func shown(at now: Double) -> Shown? {
        guard let m = current, now >= m.start, now < m.end else { return nil }
        return Shown(moment: m, age: now - m.start)
    }

    /// Whether a card is set up and not yet over at `now` (so the overlay keeps redrawing).
    public func isPending(at now: Double) -> Bool {
        guard let m = current else { return false }
        return now < m.end
    }

    // MARK: Which card

    /// The identity of the card `view` belongs to, if it belongs to one: the at-bat in an aim phase, the
    /// half-inning while switching sides, the pitch on a home run. Any other view ends the card showing.
    public static func identity(of view: Baseball.PublicView) -> String? {
        guard !view.finished else { return nil }
        switch view.phase {
        case .aim:
            guard let batter = view.batter else { return nil }
            return "bat-\(atBatKey(view, batter: batter))"
        case .switchSides:
            return "inning-\(view.inning)-\(view.half)"
        case .play:
            guard let hit = view.hit, hit.kind == .homeRun, view.chance == nil, view.throwChoice == nil else { return nil }
            return "homer-\(view.pitchNumber)"
        case .pitch, .over:
            return nil
        }
    }

    /// One at-bat, told apart without counting at-bats on the wire: within a half-inning every at-bat ends with an
    /// out, a run or one more runner on base (a walk or a hit with nobody out or scoring adds a runner), so the
    /// outs, the runs and the bases (with the batter, for a teammate stepping in when the batter leaves) are
    /// different for every at-bat and the same through all its pitches.
    static func atBatKey(_ view: Baseball.PublicView, batter: PlayerID) -> String {
        "\(view.inning)-\(view.half)-\(view.outs)-\(view.runs[0])-\(view.runs[1])-\(view.bases)-\(batter.rawValue)"
    }

    /// The card `view` starts, arriving at `now`, or nil.
    static func moment(for view: Baseball.PublicView, at now: Double, playStart: Double) -> Moment? {
        guard let id = identity(of: view) else { return nil }
        switch view.phase {
        case .aim:
            // Only the at-bat's first pitch: a phone that missed it (or joined mid at-bat) skips the card.
            guard let batter = view.batter, view.balls == 0, view.strikes == 0 else { return nil }
            return Moment(card: .nowBatting(batter: batter, team: view.battingTeam, hits: view.batterHits), id: id,
                          start: now, end: now + nowBattingSeconds)
        case .switchSides:
            let end = now + min(inningSeconds, max(0.5, view.phaseSeconds - endMargin))
            return Moment(card: .inningChange(inning: view.inning, half: view.half, runs: view.runs,
                                              batter: view.batter),
                          id: id, start: now, end: end)
        case .play:
            guard let hit = view.hit else { return nil }
            // From just after the landing, but always at least `homeRunShortest` before the play is due to end (a
            // very high one shows a moment before it lands).
            let end = playStart + min(hit.hang + homeRunDelay + homeRunSeconds, hit.duration - endMargin)
            let start = min(playStart + hit.hang + homeRunDelay, end - homeRunShortest)
            return Moment(card: .homeRun(batter: view.batter, team: view.battingTeam, runs: hit.runs), id: id,
                          start: start, end: end)
        case .pitch, .over:
            return nil
        }
    }

    /// Whether a player may need to act in `view` with timing that a card must not cover: the pitch on its way
    /// (the swing) and an open fielding chance or throw choice (the tap, the rings). The aim phase isn't: the
    /// pitcher takes their time, and the now-batting card stays clear of their controls and takes no touches.
    public static func isInputLive(_ view: Baseball.PublicView) -> Bool {
        guard !view.finished else { return false }
        switch view.phase {
        case .pitch: return true
        case .play: return view.chance != nil || view.throwChoice != nil
        case .aim, .switchSides, .over: return false
        }
    }
}

// MARK: - Words

extension SpoonBallMoments {
    /// A card's words: a title, a name (the batter), a detail line and, for the inning card, a line about me.
    /// `voiceOver` is the whole card as one sentence, spoken once when it appears.
    public struct CardText: Sendable, Hashable {
        public var title: String
        public var name: String?
        public var detail: String?
        public var note: String?
        public var voiceOver: String
    }

    /// "Top 2", "Bottom 3": the half in two words, big enough to read at a glance.
    public static func halfLabel(inning: Int, half: Int) -> String {
        "\(half == 0 ? "Top" : "Bottom") \(inning)"
    }

    /// The batter's hits so far, or nil before the first ("1 hit today", "2 hits today").
    public static func hitsLine(_ hits: Int?) -> String? {
        guard let hits, hits > 0 else { return nil }
        return hits == 1 ? "1 hit today" : "\(hits) hits today"
    }

    /// "1 run", "4 runs".
    public static func runsLine(_ runs: Int) -> String {
        runs == 1 ? "1 run" : "\(runs) runs"
    }

    /// The words on `card`, with `name` giving each player's name, `me` this phone's player and `myTeam` their
    /// team (nil for nobody playing).
    public static func text(for card: Card, me: PlayerID?, myTeam: Int?, name: (PlayerID) -> String) -> CardText {
        switch card {
        case let .nowBatting(batter, team, hits):
            let title = batter == me ? "Your turn to bat" : "Now batting"
            let who = name(batter)
            let line = hitsLine(hits)
            let spoken = [title, who, Baseball.teamNames[team], line].compactMap { $0 }.joined(separator: ", ")
            return CardText(title: title, name: who, detail: line, note: nil, voiceOver: spoken)
        case let .homeRun(batter, team, runs):
            let who = batter.map(name)
            let spoken = ["Home run", who, Baseball.teamNames[team], runsLine(runs)].compactMap { $0 }
                .joined(separator: ", ")
            return CardText(title: "Home run!", name: who, detail: runsLine(runs), note: nil, voiceOver: spoken)
        case let .inningChange(inning, half, runs, batter):
            let batting = "\(Baseball.teamNames[half]) bat"
            let who = batter.map(name)
            let note = myTeam.map { $0 == half ? "Your team bats" : "Your team fields" }
            var spoken = "\(half == 0 ? "Top" : "Bottom") of inning \(inning). "
                + "\(Baseball.teamNames[0]) \(runs[0]), \(Baseball.teamNames[1]) \(runs[1]). \(batting)"
            if let who { spoken += ", \(who) is up first" }
            spoken += "."
            if let note { spoken += " \(note)." }
            return CardText(title: halfLabel(inning: inning, half: half), name: who, detail: batting, note: note,
                            voiceOver: spoken)
        }
    }
}

// MARK: - Where the cards sit

/// Where the cards go on a landscape screen, in points (like `SpoonBallLayout`). The now-batting and home run
/// cards hang from a band at the top, under the scoreboard (which ends `SpoonBallLayout.topMargin` + 42 = 46 pt
/// down) and centred across the screen, so they are clear of the strike zone, the pitcher, the batter, the
/// controls along the bottom and the call slot. On the 667 x 375 phone in the batting shot the zone's frame
/// starts at y 182 and the pitcher's cap at about y 99 (`SpoonBallFraming`): the now-batting card, one row at most
/// `nowBattingSize.height` (40) tall from `bandTop`, ends at y 90. The inning card is the one centred card;
/// nothing is in play while the sides switch.
public enum SpoonBallMomentLayout {
    /// The top of the card band (from the top of the safe area).
    public static let bandTop: CGFloat = 50
    /// The now-batting card's largest size (one row; long names shrink to fit).
    public static let nowBattingSize = CGSize(width: 340, height: 40)
    /// The home run card's largest size (field shot only).
    public static let homeRunSize = CGSize(width: 320, height: 104)

    /// The now-batting card's rectangle on `layout`'s screen (its largest).
    public static func nowBatting(in layout: SpoonBallLayout) -> CGRect {
        let mid = layout.leading + (layout.size.width - layout.leading - layout.trailing) / 2
        return CGRect(x: mid - nowBattingSize.width / 2, y: bandTop, width: nowBattingSize.width,
                      height: nowBattingSize.height)
    }
}
