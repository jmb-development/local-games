import Foundation
import GameCore

/// What the screen shows of a turn's second card while it is still turning over. The host's view says at once
/// whether the pair matched; showing that before the picture has landed gives it away. So the screen draws `shown`,
/// where the outcome (the finder's band, the pair counts, the line under the banner, a miss sitting askew, the
/// cleared board) waits for `land()`, one flip later.
///
/// Only the drawing waits. Whether a card may be tapped comes from the live view, so the next turn starts as soon as
/// it always did.
public struct MemoryOutcomeHold: Equatable, Sendable {
    /// The newest view from the host.
    public private(set) var live: MemoryMatch.PublicView
    /// The last view whose outcome has been shown.
    private var settled: MemoryMatch.PublicView
    /// The outcome of the second card still turning over. Kept from the view that brought it, because a player leaving
    /// meanwhile puts their own event in the next one.
    private var held: Landed?
    /// A second card is still turning over.
    public var isHolding: Bool { held != nil }
    /// Goes up with every second card, so each one gets its own wait.
    public private(set) var flips = 0
    /// The last outcome shown (a pair or a miss), for the haptic that goes with it.
    public private(set) var landed: Landed?

    /// An outcome that has just been shown.
    public struct Landed: Equatable, Sendable {
        public var event: MemoryMatch.Event
        /// It was the last pair.
        public var clearedBoard: Bool
    }

    /// Starts from what is on the table: nothing is turning over.
    public init(_ view: MemoryMatch.PublicView) {
        live = view
        settled = view
    }

    /// A new view from the host. An outcome in it waits for `land()`; one that was still waiting is shown now.
    public mutating func receive(_ view: MemoryMatch.PublicView) {
        guard view.lastEvent != nil else {
            // Nothing has happened yet in this match, so nothing can be waiting.
            live = view
            settled = view
            held = nil
            return
        }
        if view.lastEvent?.serial != live.lastEvent?.serial, let event = view.lastEvent, event.kind != .left {
            land()
            live = view
            held = Landed(event: event, clearedBoard: view.isComplete)
            flips += 1
        } else {
            live = view
            if !isHolding { settled = view }
        }
    }

    /// The second card lies face up: its outcome may show.
    public mutating func land() {
        guard let outcome = held else { return }
        held = nil
        landed = outcome
        settled = live
    }

    /// The view to draw: the live one, less an outcome that is still waiting.
    public var shown: MemoryMatch.PublicView {
        guard isHolding else { return live }
        var view = live
        for i in view.cells.indices where view.cells[i].matchedBy != nil {
            guard settled.cells.indices.contains(i), settled.cells[i].matchedBy == nil else { continue }
            view.cells[i].matchedBy = nil
            view.cells[i].faceUp = true
        }
        for i in view.scores.indices {
            let player = view.scores[i].player
            view.scores[i].pairs = settled.pairs(of: player)
        }
        if view.isComplete { view.currentPlayer = settled.currentPlayer }
        view.pendingFlipBack = false
        view.moves = settled.moves
        view.lastEvent = settled.lastEvent
        view.isComplete = settled.isComplete
        return view
    }
}
