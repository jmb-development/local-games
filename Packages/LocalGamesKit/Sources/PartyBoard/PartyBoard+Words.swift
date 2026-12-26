import Foundation
import GameCore

/// The words the board's HUD shows.
extension PartyBoard.PublicView {
    /// The last note is what the table is looking at.
    public var showsNote: Bool { phase == .event || phase == .rush }

    /// What is happening, for `viewer`: a line, and maybe a smaller one under it.
    public func happening(for viewer: PlayerID?, name: (PlayerID) -> String?) -> (title: String, detail: String?) {
        func say(_ yours: String, _ theirs: String) -> String {
            guard let turn else { return theirs }
            return turn == viewer ? yours : PartyBoard.phrase(theirs, actor: turn, other: nil, viewer: nil, name: name)
        }
        switch phase {
        case .opening: return (BoardMap.named(map).name, "Most golden spoons after \(totalRounds) rounds wins")
        case .roll: return (say("Your turn", "{A} is up"), spoonLine(viewer))
        case .rolling: return (say("You roll...", "{A} rolls..."), nil)
        case .moving:
            let hops = path.count - 1 + stepsLeft
            return (say("Off you go", "{A} is on the move"), hops > 0 ? "\(hops) \(hops == 1 ? "hop" : "hops")" : nil)
        case .ask:
            switch ask?.kind {
            case .fork: return (say("Which way?", "{A} is picking a way"), "\(stepsLeft) \(stepsLeft == 1 ? "hop" : "hops") left")
            case .spoon: return (say("Buy the golden spoon?", "{A} reached the golden spoon"), nil)
            case .shop: return (say("Welcome to \(words.shop)", "{A} is shopping"), nil)
            case .thief: return (say("Who should the \(words.thief) rob?", "{A} is talking to the \(words.thief)"), nil)
            case .duel: return (say("Pick someone to duel", "{A} is picking a rival"), nil)
            case nil: return ("", nil)
            }
        case .duel:
            guard let duel else { return ("", nil) }
            if let viewer, duel.has(viewer) {
                return duel.done.contains(viewer) ? ("Tapped!", nil) : duel.isLive ? ("Tap!", nil) : ("Wait for it...", "Tap too soon and you lose")
            }
            return (PartyBoard.phrase("{A} and {b} are duelling", actor: duel.challenger, other: duel.rival, viewer: nil, name: name), nil)
        case .event, .rush:
            guard let note else { return ("", nil) }
            let words = note.phrased(for: viewer, name: name)
            return (words.title, words.lines.isEmpty ? nil : words.lines.joined(separator: ". "))
        case .miniIntro, .miniPlay, .miniResults: return (mini?.kind.title ?? "", nil)
        case .finale:
            let best = seats.map { $0.spoons * 10_000 + $0.crumbs }.max() ?? 0
            let winners = seats.filter { $0.spoons * 10_000 + $0.crumbs == best }
            guard winners.count == 1, let w = winners.first else { return ("It's a tie", nil) }
            return (PartyBoard.phrase("{A} won!", actor: w.id, other: nil, viewer: viewer, name: name),
                    "\(w.spoons) golden \(w.spoons == 1 ? "spoon" : "spoons")")
        case .finished: return ("Game over", nil)
        }
    }

    /// How far the spoon is for whoever is up, and what they are short of.
    private func spoonLine(_ viewer: PlayerID?) -> String? {
        guard let turn, let seat = seat(turn), let hops = hopsToSpoon(from: seat.space) else { return nil }
        let short = PartyBoard.spoonPrice - seat.crumbs
        let way = "\(isSearching ? "Nearest flowerpot" : "Golden spoon") in \(hops) \(hops == 1 ? "hop" : "hops")"
        return short > 0 ? "\(way), \(short) \(short == 1 ? "crumb" : "crumbs") short" : way
    }

    /// What is down a way at a fork: its name on this map, a symbol, and how far the golden spoon is going that way.
    public func way(to next: Int) -> (title: String, symbol: String, hops: Int) {
        let map = BoardMap.named(self.map)
        let from = turn.flatMap { seat($0)?.space } ?? 0
        let exit = map.exit(from: from, to: next)
        let sign = map.signs[next] ?? .init(title: "This way", symbol: "arrow.up")
        return (sign.title, sign.symbol, hopsToSpoon(from: from, by: exit) ?? 0)
    }
}

extension String {
    /// "the pantry" at the start of a line.
    var capitalisedFirst: String { prefix(1).uppercased() + dropFirst() }
}
