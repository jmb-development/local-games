import Foundation
import GameCore

// Platform-neutral text and art decisions for the Werewolf screens, kept out of SwiftUI so they are tested on Linux.
//
// Privacy rule for everything here: whatever is big, coloured or at the top of the screen must read the same for
// every role, so a neighbour glancing at a phone (or a face on a FaceTime call) learns nothing. Role-specific words
// live only in body-size text inside the stage and on the role card, which is face down unless its owner holds it.

public extension Werewolf.Role {
    /// The night prompt this role sees (body text in the stage; the big status line is the same for everyone).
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
        case .werewolf: return "Agree with your pack. The most votes wins, and you can change your vote until the night ends."
        case .seer: return "You will learn at once whether they are a werewolf."
        case .doctor: return "If the werewolves attack them, they survive. Never the same person two nights running."
        case .villager: return "Just a hunch. It changes nothing, but it keeps every phone busy, so nobody can tell who is who."
        }
    }

    /// What the role does, for the role card.
    var blurb: String {
        switch self {
        case .werewolf: return "Each night, choose someone for your pack to attack. By day, blend in and point fingers."
        case .seer: return "Each night, check one player and learn whether they are a werewolf."
        case .doctor: return "Each night, protect one player from the werewolves, yourself included."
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

    /// A distinct player-palette index per role. The screens no longer paint role cards in it (every role card is the
    /// same cream, so a peek from across the table shows no colour); kept for anything that needs to tell roles
    /// apart by colour in public, after a role is revealed.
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
    /// "The village wins" / "The werewolves win".
    var victoryLine: String { self == .village ? "The village wins" : "The werewolves win" }
}

/// The kitchen's mood for a phase: what the window shows and whether the lamp over the table is on.
public enum WerewolfMood: String, Sendable, Hashable, CaseIterable {
    /// The role reveal: dusk in the window, the lamp just switched on.
    case evening
    /// Night: a dark window with the moon, the lamp on, the room dim around its pool of light.
    case night
    /// Dawn: the sun coming up, the lamp off.
    case dawn
    /// Day: a bright window, the lamp off.
    case day

    /// The pendant lamp is lit.
    public var lampOn: Bool { self == .evening || self == .night }

    /// How far the table dims outside the lamp's pool of light (0 = not at all).
    public var tableDim: Double {
        switch self {
        case .night: return 0.62
        case .evening: return 0.2
        case .dawn, .day: return 0
        }
    }
}

public extension Werewolf.Phase {
    /// SF Symbol for the phase.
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

    /// True for phases drawn as the kitchen at night (the shell goes to its dark, lamp-lit colours).
    var usesNightTheme: Bool { self == .night }

    /// The kitchen's mood in this phase.
    var mood: WerewolfMood {
        switch self {
        case .roleReveal: return .evening
        case .night: return .night
        case .dawn: return .dawn
        case .discussion, .voting, .verdict, .gameOver: return .day
        }
    }

    /// True for phases with a small countdown in the top bar (the discussion shows a big one on the table).
    var showsClock: Bool { self == .roleReveal || self == .night || self == .voting }

    /// Player-palette index for this phase. It depends only on the phase, never on the role. The screens now use
    /// the app's terracotta for every action and selection (players own the saturated colours); this stays as the
    /// phase's identity for anything that needs one.
    var accentIndex: Int {
        switch self {
        case .roleReveal, .night, .dawn, .gameOver: return 1   // blue (moonlight)
        case .discussion, .voting, .verdict: return 5          // orange (daylight)
        }
    }
}

public extension Werewolf {
    /// "Your role", "Night 2", "Dawn 2", "Day 2 · Discussion", "Day 2 · Vote", "Day 2 · Verdict", "Game over".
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

    /// The line beside the kitchen window under the phase title: who has acted so far while something is being
    /// collected, otherwise a few words on what is happening. The same on every phone.
    static func sceneLine(_ view: PublicView) -> String? {
        if let progress = progressText(view) { return progress }
        switch view.phase {
        case .roleReveal, .night, .voting: return nil
        case .dawn: return "The village wakes up"
        case .discussion: return view.living.count == 1 ? "1 player left" : "\(view.living.count) players left"
        case .verdict: return "The votes are in"
        case .gameOver: return view.winner?.victoryLine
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
        guard let targetName else { return phase == .voting ? "Vote" : "Choose" }
        return phase == .voting ? "Vote out \(targetName)" : "Choose \(targetName)"
    }

    /// Why the confirm button is not ready yet (shown above it, never inside it), or nil when it is.
    static func confirmReason(phase: Phase, hasSelection: Bool) -> String? {
        guard !hasSelection else { return nil }
        return phase == .voting ? "Tap a player to vote them out, or skip." : "Tap a player above."
    }

    /// A werewolf's line for one packmate's vote tonight.
    static func packVoteLine(_ vote: WolfVote?, living: [PlayerID], name: (PlayerID) -> String) -> String {
        guard let vote else { return "still deciding" }
        guard let target = vote.target else { return "no attack" }
        return living.contains(target) ? name(target) : "\(name(target)) (gone, vote again)"
    }

    /// The one-line status at the top of the screen: what is happening and what I can do now.
    /// `quiet` is true when everyone else at the table is a computer player (nobody to talk to).
    ///
    /// At night it is the same for every role, before and after choosing (a werewolf who can still change their
    /// vote reads the same "waiting" line as everyone else).
    static func statusLine(_ view: PublicView, _ me: PrivateView, quiet: Bool = false) -> String {
        if view.phase == .gameOver, let winner = view.winner { return winner.victoryLine }
        if me.isDead { return "You're out. You can still watch." }
        switch view.phase {
        case .roleReveal:
            return me.hasActed ? "Ready. Waiting for \(view.pending) more." : "Hold your card to see your role"
        case .night:
            guard me.role != nil else { return "The village is asleep" }
            if !me.hasActed { return "Choose a player" }
            if let target = me.myChoice, !view.living.contains(target) { return "Your choice has left. Choose again." }
            return "Choice made. Waiting for the others."
        case .dawn:
            return view.nightVictim == nil ? "Everyone survived the night" : "Someone was attacked in the night"
        case .discussion:
            return quiet ? "Study the clues" : "Talk it over. Who is a werewolf?"
        case .voting:
            return me.hasActed ? "Vote in. Waiting for the others." : "Vote someone out, or skip"
        case .verdict:
            return "The village has decided"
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
              : "Accuse, defend, bluff. Who is the werewolf?"
    }

    /// The reminder under "Choice made": nothing against the computer, a camera warning on a FaceTime call, and
    /// the table-side one otherwise.
    static func pokerFaceLine(quiet: Bool, onCall: Bool) -> String? {
        if quiet { return nil }
        return onCall ? "Keep a straight face. Everyone on the call can see you." : "Keep your phone low and your face calm."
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

    /// The Seer's verdict line for one result, e.g. "Ben is a werewolf".
    static func seerLine(_ result: SeerResult, name: String) -> String {
        result.isWerewolf ? "\(name) is a werewolf" : "\(name) is not a werewolf"
    }

    /// Why nobody was eliminated, or who was: for the verdict screen.
    static func verdictLine(_ tally: VoteTally, name: (PlayerID) -> String) -> String {
        if let out = tally.eliminated { return "\(name(out)) was voted out" }
        let top = tally.entries.first?.votes ?? 0
        if top == 0 && tally.skips == 0 { return "Nobody voted" }
        if tally.skips >= top { return "The village chose to skip" }
        return "It's a tie, so nobody is out"
    }

    /// The private "Your notes" card. Every role gets one, the same size and title in the same place, so a glance
    /// at the layout of someone's night screen does not show which role they have: the pack's votes for a
    /// werewolf, the visions for the Seer, last night's patient for the Doctor, a reminder for a Villager.
    static func notes(view: PublicView, me: PrivateView, myID: PlayerID, name: (PlayerID) -> String) -> [String] {
        guard let role = me.role else { return [] }
        switch role {
        case .werewolf:
            let living = Set(view.living)
            let pack = me.fellowWolves.filter { living.contains($0) }
            if view.phase == .night && living.contains(myID) {
                return ([myID] + pack).map { wolf in
                    let vote = me.packVotes.first { $0.wolf == wolf }
                    return "\(wolf == myID ? "You" : name(wolf)): \(packVoteLine(vote, living: view.living, name: name))"
                }
            }
            if me.fellowWolves.isEmpty { return ["You are the only werewolf."] }
            if pack.isEmpty { return ["You are the last werewolf left."] }
            return ["Your pack: \(listed(pack.map(name)))."]
        case .seer:
            if me.seerResults.isEmpty { return ["Nothing seen yet."] }
            return me.seerResults.reversed().map { "Night \($0.night): \(seerLine($0, name: name($0.target)))." }
        case .doctor:
            guard let last = me.lastDoctorPick else { return ["Nobody was protected last night."] }
            return ["Last night you protected \(name(last)).", "You can't protect them two nights running."]
        case .villager:
            return ["No powers, so nothing to note. Watch how everyone votes."]
        }
    }

    /// "Ava", "Ava and Ben", "Ava, Ben and Cleo".
    static func listed(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        if names.count == 1 { return last }
        return names.dropLast().joined(separator: ", ") + " and " + last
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
