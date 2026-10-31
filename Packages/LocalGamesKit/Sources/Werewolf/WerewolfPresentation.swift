import Foundation
import GameCore

// Platform-neutral text and art decisions for the Werewolf screens, kept out of SwiftUI so they are tested on Linux.

public extension Werewolf.Role {
    /// The night prompt this role sees.
    var nightPrompt: String {
        switch self {
        case .werewolf: return "Choose tonight's victim"
        case .seer: return "Whose true nature will you see?"
        case .doctor: return "Who will you protect tonight?"
        case .villager: return "Who do you suspect?"
        }
    }

    /// A line under the night prompt.
    var nightHint: String {
        switch self {
        case .werewolf: return "Agree with your pack — the most votes wins. You can change your vote until the night ends."
        case .seer: return "You'll learn at once whether they are a werewolf."
        case .doctor: return "If the werewolves attack them, they survive. Never the same person two nights running."
        case .villager: return "Just a hunch. It changes nothing — but it keeps every phone busy, so nobody can tell who's who."
        }
    }

    /// What the role does, for the role card.
    var blurb: String {
        switch self {
        case .werewolf: return "Each night, choose someone to eat with your pack. By day, blend in and point fingers."
        case .seer: return "Each night, look into one player's soul and learn whether they are a werewolf."
        case .doctor: return "Each night, protect one player from the werewolves — even yourself."
        case .villager: return "No powers, just your wits. Find the werewolves and vote them out."
        }
    }

    /// How this role wins.
    var goal: String {
        team == .village ? "You win when every werewolf is gone."
                         : "You win when the werewolves equal or outnumber everyone else."
    }

    /// SF Symbol for the role art.
    var symbolName: String {
        switch self {
        case .werewolf: return "pawprint.fill"
        case .seer: return "eye.fill"
        case .doctor: return "cross.case.fill"
        case .villager: return "house.fill"
        }
    }

    /// Player-palette index used to tint the role card.
    var paletteIndex: Int {
        switch self {
        case .werewolf: return 0   // red
        case .seer: return 4       // purple
        case .doctor: return 6     // teal
        case .villager: return 5   // orange
        }
    }

    /// What this role's night choice does ("Attack", "Reveal"…). Deliberately *not* shown on the shared confirm
    /// button (see `Werewolf.confirmTitle`), so a glance at someone's phone can't tell the roles apart.
    var nightVerb: String {
        switch self {
        case .werewolf: return "Attack"
        case .seer: return "Reveal"
        case .doctor: return "Protect"
        case .villager: return "Suspect"
        }
    }
}

public extension Werewolf.Team {
    var symbolName: String { self == .village ? "house.fill" : "pawprint.fill" }
    var title: String { self == .village ? "Team Village" : "Team Werewolves" }
    /// "The village wins!" / "The werewolves win!"
    var victoryLine: String { self == .village ? "The village wins!" : "The werewolves win!" }
}

public extension Werewolf.Phase {
    /// SF Symbol for the phase banner.
    var symbolName: String {
        switch self {
        case .roleReveal: return "theatermasks.fill"
        case .night: return "moon.stars.fill"
        case .dawn: return "sunrise.fill"
        case .discussion: return "bubble.left.and.bubble.right.fill"
        case .voting: return "hand.raised.fill"
        case .verdict: return "person.crop.circle.badge.xmark"
        case .gameOver: return "flag.checkered"
        }
    }

    /// True for phases drawn with the dark night sky.
    var usesNightTheme: Bool { self == .night }

    /// True for phases with a small countdown in the top bar (the discussion shows a big one on the table).
    var showsClock: Bool { self == .roleReveal || self == .night || self == .voting }

    /// Player-palette index for this phase's accents (banner, buttons, selection). It depends only on the phase,
    /// never on the role, so every phone looks the same from across the table: role colours appear only on the
    /// role card itself, which is face down unless its owner is peeking.
    var accentIndex: Int {
        switch self {
        case .roleReveal, .night, .dawn, .gameOver: return 1   // blue (moonlight)
        case .discussion, .voting, .verdict: return 5          // orange (daylight)
        }
    }
}

public extension Werewolf {
    /// "Your role", "Night 2", "Dawn", "Day 2 · Discussion", "Day 2 · Vote", "Day 2 · Verdict", "Game over".
    static func phaseTitle(_ view: PublicView) -> String {
        switch view.phase {
        case .roleReveal: return "Your role"
        case .night: return "Night \(view.round)"
        case .dawn: return "Dawn \(view.round)"
        case .discussion: return "Day \(view.round) · Discussion"
        case .voting: return "Day \(view.round) · Vote"
        case .verdict: return "Day \(view.round) · Verdict"
        case .gameOver: return "Game over"
        }
    }

    /// True when this player has something to do right now.
    static func needsAction(_ view: PublicView, _ me: PrivateView) -> Bool {
        guard !me.isDead, me.role != nil, !me.hasActed else { return false }
        return view.phase == .roleReveal || view.phase == .night || view.phase == .voting
    }

    /// True when this player may (still) choose a player this phase (werewolves may change their night vote).
    static func canChoose(_ view: PublicView, _ me: PrivateView) -> Bool {
        guard !me.isDead, me.role != nil else { return false }
        switch view.phase {
        case .night: return !me.hasActed || me.role == .werewolf
        case .voting: return !me.hasActed
        default: return false
        }
    }

    /// True when `me` may end the discussion early: the host, even if dead (the host keeps the pace of the game
    /// like a narrator; a dead host could otherwise never call the vote, as no one else may).
    static func canCallVote(_ view: PublicView, me: PlayerID) -> Bool {
        view.phase == .discussion && view.winner == nil && view.hostID == me
    }

    /// The confirm button's title: identical for every role at night ("Choose Ben"), so the big button gives
    /// nothing away to a neighbour.
    static func confirmTitle(phase: Phase, targetName: String?) -> String {
        guard let targetName else { return phase == .voting ? "Pick someone to vote out" : "Pick a player" }
        return phase == .voting ? "Vote out \(targetName)" : "Choose \(targetName)"
    }

    /// A werewolf's line for one packmate's vote tonight.
    static func packVoteLine(_ vote: WolfVote?, living: [PlayerID], name: (PlayerID) -> String) -> String {
        guard let vote else { return "still deciding…" }
        guard let target = vote.target else { return "no attack" }
        return living.contains(target) ? name(target) : "\(name(target)) (gone — vote again)"
    }

    /// The one-line status for the banner: what's happening and what I can do now.
    /// `quiet` is true when everyone else at the table is a computer player (nobody to talk to).
    static func statusLine(_ view: PublicView, _ me: PrivateView, quiet: Bool = false) -> String {
        if view.phase == .gameOver, let winner = view.winner { return winner.victoryLine }
        if me.isDead { return "You're dead — enjoy the show" }
        switch view.phase {
        case .roleReveal:
            return me.hasActed ? "Waiting for \(view.pending) more…" : "Tap your card, then tap Got it"
        case .night:
            guard let role = me.role else { return "The village sleeps…" }
            if !me.hasActed { return role.nightPrompt }
            if role == .werewolf {
                if let target = me.myChoice, !view.living.contains(target) { return "Your target is gone — choose again" }
                return "Vote cast — you can still change it"
            }
            return "Submitted — waiting for the village…"
        case .dawn:
            return view.nightVictim == nil ? "Everyone survived the night!" : "The village wakes to bad news…"
        case .discussion:
            return quiet ? "Study the clues" : "Talk it over — who's the werewolf?"
        case .voting:
            return me.hasActed ? "Vote locked in — waiting for the others" : "Vote someone out, or skip"
        case .verdict:
            return "The village has spoken"
        case .gameOver:
            return "Game over"
        }
    }

    /// "3 of 6 ready" / "2 of 5 have chosen" / "4 of 5 voted"; nil when nothing is being collected.
    static func progressText(_ view: PublicView) -> String? {
        guard view.expected > 0 else { return nil }
        let done = view.expected - view.pending
        switch view.phase {
        case .roleReveal: return "\(done) of \(view.expected) ready"
        case .night: return "\(done) of \(view.expected) have chosen"
        case .voting: return "\(done) of \(view.expected) voted"
        default: return nil
        }
    }

    /// True when every other player is a computer player: nobody at the table can talk.
    static func isQuiet(players: [PlayerInfo], me: PlayerID) -> Bool {
        let others = players.filter { $0.id != me }
        return !others.isEmpty && others.allSatisfy(\.isBot)
    }

    /// The day's one-line brief under "Day N".
    static func discussionHint(quiet: Bool) -> String {
        quiet ? "The computer players can't talk. Look at who was attacked and how everyone voted, then call the vote."
              : "Accuse, defend, bluff. Who's the werewolf?"
    }

    /// The reminder under "Submitted": nothing against the computer, a camera warning on a FaceTime call, and the
    /// table-side one otherwise.
    static func pokerFaceLine(quiet: Bool, onCall: Bool) -> String? {
        if quiet { return nil }
        return onCall ? "Keep a straight face — everyone can see you!" : "Keep your phone low and your face calm."
    }

    /// The player strip badge for a dead player: their revealed role, or "Left" for someone who left.
    static func deathBadge(_ death: Death) -> String {
        death.cause == .left ? "Left" : death.role.name
    }

    /// The revealed role of a dead player, from the public view.
    static func revealedRole(of player: PlayerID, in view: PublicView) -> Role? {
        view.dead.first { $0.player == player }?.role
    }

    /// One line per ballot choice, most votes first, for recalling a past vote:
    /// ["Ben ← Ava, Cleo", "Dev ← Eli", "Skipped: Fay"].
    static func ballotLines(_ tally: VoteTally, name: (PlayerID) -> String) -> [String] {
        var lines = tally.entries.map { entry in
            "\(name(entry.player)) ← " + (entry.voters.isEmpty ? "\(entry.votes)" : entry.voters.map(name).joined(separator: ", "))
        }
        if !tally.skipped.isEmpty { lines.append("Skipped: " + tally.skipped.map(name).joined(separator: ", ")) }
        return lines
    }

    /// The Seer's verdict line for one result, e.g. "Ben is a werewolf!".
    static func seerLine(_ result: SeerResult, name: String) -> String {
        result.isWerewolf ? "\(name) IS a werewolf!" : "\(name) is NOT a werewolf"
    }

    /// Why nobody was eliminated, or who was: for the verdict screen.
    static func verdictLine(_ tally: VoteTally, name: (PlayerID) -> String) -> String {
        if let out = tally.eliminated { return "\(name(out)) was voted out" }
        let top = tally.entries.first?.votes ?? 0
        if top == 0 && tally.skips == 0 { return "Nobody voted" }
        if tally.skips >= top { return "The village chose to skip" }
        return "It's a tie — nobody is eliminated"
    }

    /// An action this phone has sent but the host has not answered yet. While one is out, the action bar keeps
    /// the chosen tile highlighted, shows a spinner and ignores further taps (a re-tap would only be refused).
    struct Submission: Equatable, Sendable {
        public var phaseSerial: Int
        public var action: Action

        public init(phaseSerial: Int, action: Action) {
            self.phaseSerial = phaseSerial
            self.action = action
        }
    }

    /// True once the views show the host handled `submission`, or the phase moved on without it. A werewolf
    /// changing their night vote has already acted, so for picks the recorded choice must match too.
    static func isAnswered(_ submission: Submission, view: PublicView, me: PrivateView) -> Bool {
        if view.phaseSerial != submission.phaseSerial || me.isDead { return true }
        switch submission.action {
        case .ready, .vote: return me.hasActed
        case let .pick(target): return me.hasActed && me.myChoice == target
        case .endDiscussion, .startClock: return false   // answered by the phase change above
        }
    }
}

/// One star in the night sky (positions are fractions of the container).
public struct WerewolfStar: Hashable, Sendable {
    public let x: Double
    public let y: Double
    public let size: Double
    public let alpha: Double

    /// A deterministic star field; stars sit in the top 70% of the sky.
    public static func field(count: Int, seed: UInt64) -> [WerewolfStar] {
        var rng = GameRNG(seed: seed)
        func unit() -> Double { Double(rng.next() >> 11) / Double(UInt64(1) << 53) }
        return (0..<max(0, count)).map { _ in
            WerewolfStar(x: unit(), y: unit() * 0.7, size: 1 + unit() * 2.2, alpha: 0.35 + unit() * 0.6)
        }
    }
}
