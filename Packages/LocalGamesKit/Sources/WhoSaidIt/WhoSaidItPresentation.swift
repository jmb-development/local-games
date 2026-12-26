import Foundation
import GameCore
import AppUI

/// Display logic for the SwiftUI screens, kept free of SwiftUI so it is tested on Linux.
public extension WhoSaidIt {
    /// True when the writing stage folds to its compact form (a smaller prompt, the answer and the "done" row
    /// hidden): only while the answer box has the keyboard, and only in a space smaller than an iPad's (`width ×
    /// height` measured as if the keyboard were down). On a phone that is every time the keyboard is up, as it
    /// always was; on an iPad there is room for the prompt at its normal size above the keyboard. (The top bar's
    /// player strip still folds away while typing everywhere, which is what leaves the prompt that room.)
    static func compactsWhileTyping(typing: Bool, width: Double, height: Double) -> Bool {
        typing && !ScreenLayout.isBig(width: width, height: height)
    }

    /// True while the first-time hint has to wait for the keyboard to go: on a small phone, an iPad mini held sideways
    /// or a phone with large text, the prompt is all that fits between the clock and the answer box.
    static func hintWaitsWhileTyping(typing: Bool, height: Double, largeText: Bool) -> Bool {
        typing && height < (largeText ? 900 : 700)
    }

    /// Small caps title above the banner.
    static func phaseTitle(_ view: PublicView) -> String {
        switch view.phase {
        case .packVote: return "Pick a prompt pack"
        case .writing, .roundEnd: return "Round \(view.round) of \(view.roundCount)"
        case .guessing: return "Round \(view.round) · Who wrote what?"
        case .reveal: return "Round \(view.round) · Answer \(view.answerNumber) of \(view.answerCount)"
        case .gameOver: return "Game over"
        }
    }

    /// True when this phone has something to do right now.
    static func needsAction(_ view: PublicView, _ me: PrivateView) -> Bool {
        guard me.isPlaying else { return false }
        switch view.phase {
        case .packVote: return me.packVote == nil
        case .writing: return me.myAnswer == nil && !me.passed
        case .guessing: return guessesLeft(view, me) > 0
        case .reveal, .roundEnd: return !me.isReady
        case .gameOver: return false
        }
    }

    /// The banner line: what to do now, or what everyone is waiting for. With `name`, the people still to go are
    /// named ("Waiting for Ben and Cleo…").
    static func statusLine(_ view: PublicView, _ me: PrivateView, name: ((PlayerID) -> String)? = nil) -> String {
        guard me.isPlaying else { return view.phase == .gameOver ? "Game over" : "You left this game" }
        let waitingText = waitingLine(view.active.filter { !view.done.contains($0) }, name: name)
        switch view.phase {
        case .packVote:
            return me.packVote == nil ? "Vote for a pack" : waitingText
        case .writing:
            if me.passed { return "Skipped. \(waitingText)" }
            return me.myAnswer == nil ? "Write your answer" : "Answer in. \(waitingText)"
        case .guessing:
            let left = guessesLeft(view, me)
            if left == 0 { return "Guesses in. \(waitingText)" }
            let total = view.cards.count - me.myCards.count
            if left == total { return "Tap who you think wrote each answer" }
            return left == 1 ? "1 answer left to guess" : "\(left) answers left to guess"
        case .reveal:
            return me.isReady ? waitingText : "Talk about it, then tap Next"
        case .roundEnd:
            return me.isReady ? waitingText : "Scores so far"
        case .gameOver:
            return "Game over"
        }
    }

    /// Answers I still have to pick a writer for (my own cards don't count).
    static func guessesLeft(_ view: PublicView, _ me: PrivateView) -> Int {
        let picked = Set(me.myPicks.map(\.answer))
        return view.cards.filter { !me.myCards.contains($0.id) && !picked.contains($0.id) }.count
    }

    /// "Waiting for Ben…", "Waiting for Ben and Cleo…", or a count for three or more (or without names).
    static func waitingLine(_ waiting: [PlayerID], name: ((PlayerID) -> String)?) -> String {
        if let name, waiting.count == 1 { return "Waiting for \(name(waiting[0]))\u{2026}" }
        if let name, waiting.count == 2 { return "Waiting for \(name(waiting[0])) and \(name(waiting[1]))\u{2026}" }
        return waiting.count == 1 ? "Waiting for 1 player\u{2026}" : "Waiting for \(waiting.count) players\u{2026}"
    }

    /// How many players go side by side in a reveal, nil for as many as fit. Up to four do on a phone, so who wrote it
    /// and the talking point fit above Next. More players mean more picks on a tile, and large text longer names:
    /// both need the width.
    static func tallyColumns(players: Int, largeText: Bool) -> Int? { players <= 4 && !largeText ? players : nil }

    /// The SF Symbol for the banner in each phase.
    static func phaseSymbol(_ phase: Phase) -> String {
        switch phase {
        case .packVote: return "square.stack.fill"
        case .writing: return "pencil.line"
        case .guessing: return "questionmark.bubble.fill"
        case .reveal: return "person.fill.questionmark"
        case .roundEnd: return "list.number"
        case .gameOver: return "flag.checkered"
        }
    }

    /// Palette index tinting each phase.
    static func phaseAccent(_ phase: Phase) -> Int {
        switch phase {
        case .packVote: return 4
        case .writing: return 1
        case .guessing: return 5
        case .reveal: return 7
        case .roundEnd, .gameOver: return 2
        }
    }

    /// "3 of 5 done".
    static func progressText(_ view: PublicView) -> String {
        "\(view.done.count) of \(view.active.count) done"
    }

    /// The big line over the revealed writer, chosen by how the guessing went.
    static func revealHeadline(_ reveal: Reveal) -> String {
        let guessed = reveal.guesses.count
        let right = reveal.correctGuessers.count
        if guessed == 0 { return "Nobody guessed in time" }
        if right == 0 { return guessed == 1 ? "Fooled them" : "Fooled everyone" }
        if right == guessed { return guessed == 1 ? "Spotted" : "Everyone knew it" }
        return right == 1 ? "Only 1 got it right" : "\(right) of \(guessed) got it right"
    }

    /// "Ava fooled 3 players (+3)", or how the writer did.
    static func authorLine(_ reveal: Reveal, name: (PlayerID) -> String) -> String {
        if !reveal.coAuthors.isEmpty {
            let names = reveal.authors.map(name)
            let both = names.count == 2 ? "\(names[0]) and \(names[1]) both" :
                names.dropLast().joined(separator: ", ") + " and \(names.last ?? "") all"
            let points = reveal.authorPoints > 0 ? " (+\(reveal.authorPoints) each)" : ""
            return "Jinx. \(both) wrote this\(points)"
        }
        let who = name(reveal.author)
        switch reveal.fooledCount {
        case 0: return "\(who) wrote it, and fooled nobody"
        case 1: return "\(who) wrote it, and fooled 1 player (+\(reveal.authorPoints))"
        default: return "\(who) wrote it, and fooled \(reveal.fooledCount) players (+\(reveal.authorPoints))"
        }
    }

    /// A small question to get people talking, picked by how the guessing went. Deterministic per answer text.
    static func talkingPoint(_ reveal: Reveal, name: (PlayerID) -> String) -> String {
        let who = name(reveal.author)
        if reveal.guesses.isEmpty { return "\(who), tell us the story behind it." }
        if reveal.correctGuessers.isEmpty { return "How did nobody see that coming? \(who), explain yourself." }
        if reveal.fooledCount == 0 { return "What gave it away?" }
        let options = ["\(who), what's the story?", "Who guessed wrong, and why them?", "\(who), is that really true?",
                       "Anyone else have the same answer in mind?"]
        let index = reveal.text.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % options.count
        return options[index]
    }

    /// Seat-order scores, highest first (ties keep seat order).
    static func leaderboard(_ view: PublicView) -> [ScoreLine] {
        view.scores.enumerated()
            .sorted { $0.element.score == $1.element.score ? $0.offset < $1.offset : $0.element.score > $1.element.score }
            .map(\.element)
    }

    /// `player`'s points as they may show now. The host scores a reveal as it starts, so until its writer is on
    /// screen (`writerShown`) the points it gave are left out: they would give the answer away.
    static func score(of player: PlayerID, in view: PublicView, writerShown: Bool) -> Int {
        let score = view.scores.first { $0.player == player }?.score ?? 0
        guard !writerShown, let reveal = view.reveal, view.active.contains(player) else { return score }
        let guessed = reveal.correctGuessers.contains(player) ? Points.correctGuess : 0
        let wrote = reveal.authors.contains(player) ? reveal.authorPoints : 0
        return score - guessed - wrote
    }

    /// What `me` feels as the writer is shown: a success for whoever scored (a right guess, or people fooled), a
    /// medium tap for everyone else.
    static func revealHaptic(_ reveal: Reveal, me: PlayerID) -> HapticKind {
        let scored = reveal.correctGuessers.contains(me) || (reveal.authorPoints > 0 && reveal.authors.contains(me))
        return scored ? .success : .medium
    }

    /// Strip badge: points, or "Done" while a phase waits on people. `writerShown` is false while a reveal hasn't
    /// got to its writer yet (`score(of:in:writerShown:)`).
    static func badge(for player: PlayerID, in view: PublicView, writerShown: Bool = true) -> String? {
        guard view.active.contains(player) else { return "Left" }
        let waits = view.phase != .gameOver
        if waits && view.done.contains(player) { return "Done" }
        let points = score(of: player, in: view, writerShown: writerShown)
        return points == 1 ? "1 pt" : "\(points) pts"
    }

    /// VoiceOver text for an anonymous answer card.
    static func answerAccessibilityLabel(_ view: PublicView) -> String {
        guard let text = view.answerText else { return "No answer" }
        var parts = ["Answer \(view.answerNumber) of \(view.answerCount)"]
        if let prompt = view.prompt { parts.append(prompt) }
        parts.append(text)
        return parts.joined(separator: ". ")
    }

    /// Who picked whom at a reveal: every candidate (in the order given, normally seat order) with the guessers
    /// who picked them, in seat order. Picks of someone not in `candidates` are left out.
    static func picks(_ reveal: Reveal, candidates: [PlayerID]) -> [(player: PlayerID, pickedBy: [PlayerID])] {
        candidates.map { candidate in
            (player: candidate, pickedBy: reveal.guesses.filter { $0.picked == candidate }.map(\.guesser))
        }
    }

    /// The short label over a guess-tile pick count, e.g. "2 picks" (nil for none).
    static func pickCount(_ count: Int) -> String? {
        switch count {
        case 0: return nil
        case 1: return "1 pick"
        default: return "\(count) picks"
        }
    }
}
