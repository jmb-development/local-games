import Foundation
import GameCore
import RealtimeKit

/// Spoon Ball's big moments: three short cards that make a match feel like a game on television, kept light for
/// six to eight year olds. Pure and platform-free, so which card shows when is tested; `SpoonBallMomentsOverlay`
/// (BaseballView) only draws what this says.
///
/// - **Now batting** (`Card.nowBatting`): when a new batter steps up, at the start of the at-bat (the first aim
///   view of it, count 0 and 0), a small card names them with their team and, once they have one, their hits so
///   far ("1 hit today"). It is gone the moment the pitch is thrown. The half-inning's first batter, already
///   named by the inning card just before, gets no card of their own.
/// - **Home run** (`Card.homeRun`): just after a home run comes down beyond the wall, a compact cream banner along
///   the top edge with "Home run!" in serif, the batter and the runs that counted, while the runners jog home
///   (`Baseball.homeRunTrot`); the call slot leaves its own "Home run" out meanwhile (`takesOverCall`).
/// - **Inning change** (`Card.inningChange`): between half-innings, a big card with the half ("Top 2"), the score
///   and the team batting now with its first batter.
///
/// **Out of the way.** No card ever shows over timed input (the pitch on its way, a fielding chance, a throw
/// choice: `input(in:)`). The home run and inning cards belong to phases where nobody is doing anything (a
/// settled home run opens no chance or throw choice; the switch of sides). The now-batting card shows while the
/// pitch is being aimed, so it never takes a touch and sits where it covers nothing the pitcher or the batter
/// uses on their own phone's shot (`SpoonBallMomentLayout.nowBattingPlace`). A card ends at its own time or the
/// moment a view arrives that it doesn't belong to, whichever is first, so a card is never stuck.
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
    /// The score in the last view this phone saw, and the score just before the play now showing (the last view
    /// before its first view of that play), so a play's runs are the score's change across it: the runs that
    /// counted, after the run limit and the third-out rule (`runsCounted`).
    private var lastScore: Score?
    private var playBaseline: (pitch: Int, score: Score)?
    /// The half-inning and batter the last inning card named ("2-0-p3"): that batter's first at-bat then needs no
    /// now-batting card of its own straight after.
    private var introduced: String?

    private struct Score: Sendable, Equatable {
        var inning: Int
        var half: Int
        var pitch: Int
        var play: Bool
        var runs: [Int]
    }

    public init() {}

    public static func == (a: SpoonBallMoments, b: SpoonBallMoments) -> Bool {
        a.current == b.current && a.scheduled == b.scheduled && a.lastScore == b.lastScore
            && a.playBaseline?.pitch == b.playBaseline?.pitch && a.playBaseline?.score == b.playBaseline?.score
            && a.introduced == b.introduced
    }

    /// A view arrived at `now` (local seconds). `playStart`: the current play's start on this phone's clock
    /// (`BaseballClient.playArrival`), used for the home run card.
    public mutating func receive(_ view: Baseball.PublicView, at now: Double, playStart: Double) {
        if let m = current, m.id != Self.identity(of: view) { current = nil }
        let score = Score(inning: view.inning, half: view.half, pitch: view.pitchNumber, play: view.phase == .play,
                          runs: view.runs)
        if score.play, playBaseline?.pitch != score.pitch || playBaseline?.score.half != score.half
            || playBaseline?.score.inning != score.inning {
            if let last = lastScore, !(last.play && last.pitch == score.pitch) {
                playBaseline = (pitch: score.pitch, score: last)
            } else {
                playBaseline = nil
            }
        }
        lastScore = score
        guard var next = Self.moment(for: view, at: now, playStart: playStart), !scheduled.contains(next.id) else {
            return
        }
        scheduled.insert(next.id)
        switch next.card {
        case let .homeRun(batter, team, _):
            next.card = .homeRun(batter: batter, team: team, runs: max(runsCounted(on: view) ?? 1, 1))
        case let .nowBatting(batter, _, _):
            // The inning card just named this batter as up first: one card, not the same name twice in a row.
            if Self.isFirstAtBatOfHalf(view), introduced == "\(view.inning)-\(view.half)-\(batter.rawValue)" {
                return
            }
        case let .inningChange(inning, half, _, batter):
            introduced = batter.map { "\(inning)-\(half)-\($0.rawValue)" }
        }
        current = next
    }

    /// The card showing at `now`, if any.
    public func shown(at now: Double) -> Shown? {
        guard let m = current, now >= m.start, now < m.end else { return nil }
        return Shown(moment: m, age: now - m.start)
    }

    /// Whether a card is set up and not yet over at `now`.
    public func isPending(at now: Double) -> Bool {
        guard let m = current else { return false }
        return now < m.end
    }

    /// The next time after `now` that what is drawn changes on its own (a card set up for later starts, or the
    /// one showing ends), or nil when nothing will until another view arrives. The overlay redraws only while a
    /// card shows and sleeps until this in between, so it isn't drawing 30 times a second for nothing.
    public func nextChange(after now: Double) -> Double? {
        guard let m = current else { return nil }
        if now < m.start { return m.start }
        if now < m.end { return m.end }
        return nil
    }

    /// The home run whose confetti is falling at `now`: from the moment its card comes up for as long as its play
    /// is still the view here (the pieces outlive the card; the next phase's view sweeps them away), or nil.
    public func confetti(at now: Double) -> String? {
        guard let m = current, m.card.kind == .homeRun, now >= m.start else { return nil }
        return m.id
    }

    /// Whether the home run card speaks for `view`'s play, so the call slot leaves its own "Home run" out: one
    /// card for the moment, never two saying it at once.
    public func takesOverCall(for view: Baseball.PublicView) -> Bool {
        guard let m = current, m.card.kind == .homeRun else { return false }
        return m.id == Self.identity(of: view)
    }

    // MARK: Runs

    /// The runs that counted on `view`'s play (nil: no settled play): the batting team's score change across it,
    /// from the last view this phone saw before the play. It is what the scoreboard adds: the run limit cuts a
    /// grand slam short (`Baseball.runLimit`), and runs on a play that makes the third out don't count. A phone
    /// that saw nothing of this half-inning before the play works it out from the view alone
    /// (`runsCounted(_:in:)`).
    public func runsCounted(on view: Baseball.PublicView) -> Int? {
        guard view.phase == .play, let hit = view.hit else { return nil }
        let team = view.battingTeam
        if let base = playBaseline, base.pitch == view.pitchNumber, base.score.inning == view.inning,
           base.score.half == view.half, base.score.runs.indices.contains(team), view.runs.indices.contains(team) {
            return min(max(view.runs[team] - base.score.runs[team], 0), hit.runs)
        }
        return Self.runsCounted(hit, in: view)
    }

    /// The runs that counted on `hit` from `view` alone: none on the third out; all of them while the half's runs
    /// are under the limit (the limit didn't cut any); otherwise no more than the half has.
    public static func runsCounted(_ hit: Baseball.HitRecord, in view: Baseball.PublicView) -> Int {
        guard view.outs < Baseball.outsPerHalf else { return 0 }
        let half = halfRuns(view)
        return half < Baseball.runLimit ? hit.runs : min(hit.runs, half)
    }

    /// The batting team's runs this half-inning: its score less its closed halves on the line score.
    public static func halfRuns(_ view: Baseball.PublicView) -> Int {
        let team = view.battingTeam
        guard view.runs.indices.contains(team) else { return 0 }
        let index = 2 * (view.inning - 1) + view.half
        let earlier = view.line.prefix(max(index, 0)).enumerated()
            .reduce(0) { $0 + ($1.offset % 2 == team ? $1.element : 0) }
        return max(view.runs[team] - earlier, 0)
    }

    /// The half-inning's first at-bat: nobody out, nobody on, no runs yet.
    static func isFirstAtBatOfHalf(_ view: Baseball.PublicView) -> Bool {
        view.outs == 0 && view.bases == 0 && halfRuns(view) == 0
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

    /// What players may be doing in `view`, for the cards to keep out of the way.
    public enum Input: Sendable, Hashable {
        /// Nobody has anything to do: a card may go anywhere.
        case none
        /// The aim phase: the pitcher picks a pitch, a spot and winds up (the chips, the pad and the gauge, with
        /// the zone and the pitcher to look at) and the batter moves the spoon ring on their pad, both in their own
        /// time. A card may show only where it covers none of that on that phone's shot
        /// (`SpoonBallMomentLayout.nowBattingPlace`), and it never takes a touch.
        case aiming
        /// Timing that a card must not cover at all: the pitch on its way (the swing), an open fielding chance (the
        /// tap) or a throw choice (the rings).
        case timed
    }

    public static func input(in view: Baseball.PublicView) -> Input {
        guard !view.finished else { return .none }
        switch view.phase {
        case .aim: return view.pitcher != nil || view.batter != nil ? .aiming : .none
        case .pitch: return .timed
        case .play: return view.chance != nil || view.throwChoice != nil ? .timed : .none
        case .switchSides, .over: return .none
        }
    }

    /// Whether anyone has live input in `view` (`input(in:)` is not `.none`).
    public static func isInputLive(_ view: Baseball.PublicView) -> Bool { input(in: view) != .none }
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

/// Where the cards go on a landscape screen, in points (like `SpoonBallLayout`).
///
/// - **The batting shot** (everyone but the pitcher while a pitch is aimed): the now-batting card hangs from a band
///   at the top, under the top row (the scoreboard ends `SpoonBallLayout.topMargin` + 42 = 46 pt down), centred, one
///   row at most `nowBattingSize` (40 tall, so it ends at y 90). On the 667 x 375 phone the zone's frame starts at
///   y 182 and the pitcher's cap at about y 99 (`SpoonBallFraming.batting`): clear of the zone, the pitcher, the
///   batter's pad, the Swing disc and the call slot.
/// - **The pitching shot** (the pitcher's own phone, with their chips, pad and gauge live): there the top of the
///   screen is the infield (second base and the shortstop at y 25 to 65, the pitcher's cap at about 84), so the card
///   is a small stacked one in the top-left corner instead, `pitcherCornerSize`, under the app's Leave and menu
///   circles and left of third base and its fielder, above the pitch chips.
/// - **The home run** (the camera pulls back to the diamond for the trot): a compact banner along the top edge,
///   `homeRunSize`, in the top row between the app's circles and the scoreboard, so it ends 43 pt down, above
///   the whole diamond, the runners and the infielders in the field and infield shots.
/// - The inning card is the one centred card: nothing is in play while the sides switch.
public enum SpoonBallMomentLayout {
    /// Where the now-batting card goes on a phone.
    public enum Place: Sendable, Hashable {
        /// One row centred in the top band (the batting shot).
        case band
        /// Stacked in the top-left corner (the pitcher's own pitching shot).
        case pitcherCorner
    }

    /// The top of the card band (from the top of the safe area).
    public static let bandTop: CGFloat = 50
    /// The now-batting card's largest size in the band (one row; a long name drops the hits, then shrinks).
    public static let nowBattingSize = CGSize(width: 340, height: 40)
    /// The pitcher's corner card: its top (from the top of the safe area) and its largest size.
    public static let pitcherCornerTop: CGFloat = 54
    public static let pitcherCornerSize = CGSize(width: 128, height: 110)
    /// The home run banner's largest size, its top (level with the scoreboard's middle) and how far it keeps from
    /// the safe area's sides: the app's Leave and menu circles and 8 pt on the leading side, the scoreboard, its
    /// margin and 8 pt on the trailing side. It is centred in what is left.
    public static let homeRunSize = CGSize(width: 300, height: 36)
    public static let homeRunTop: CGFloat = SpoonBallLayout.topMargin + 3
    public static let homeRunLeading: CGFloat = SpoonBallLayout.chromeSize.width + 8
    public static let homeRunTrailing: CGFloat = SpoonBallLayout.sideMargin + SpoonBallLayout.scoreboardSize.width + 8

    /// Where the now-batting card goes on `me`'s phone for `view`: the pitcher's corner while I pitch (my phone is
    /// in the pitching shot), the band for everyone else (the batting shot), as `SpoonBallFraming.shotKind` picks.
    public static func nowBattingPlace(_ view: Baseball.PublicView, me: PlayerID?) -> Place {
        view.pitcher != nil && view.pitcher == me ? .pitcherCorner : .band
    }

    /// The now-batting card's rectangle on `layout`'s screen at `place` (its largest).
    public static func nowBatting(in layout: SpoonBallLayout, place: Place = .band) -> CGRect {
        switch place {
        case .band:
            let mid = layout.leading + (layout.size.width - layout.leading - layout.trailing) / 2
            return CGRect(x: mid - nowBattingSize.width / 2, y: bandTop, width: nowBattingSize.width,
                          height: nowBattingSize.height)
        case .pitcherCorner:
            return CGRect(x: layout.leading + SpoonBallLayout.sideMargin, y: pitcherCornerTop,
                          width: pitcherCornerSize.width, height: pitcherCornerSize.height)
        }
    }

    /// The home run banner's rectangle on `layout`'s screen (its largest).
    public static func homeRun(in layout: SpoonBallLayout) -> CGRect {
        let left = layout.leading + homeRunLeading
        let right = layout.size.width - layout.trailing - homeRunTrailing
        let width = min(homeRunSize.width, right - left)
        return CGRect(x: (left + right - width) / 2, y: homeRunTop, width: width, height: homeRunSize.height)
    }
}
