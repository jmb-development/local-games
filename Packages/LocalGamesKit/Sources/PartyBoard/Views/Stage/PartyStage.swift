#if os(iOS)
import GameCore
import Observation
import RealityKit
import RealtimeKit
import SwiftUI
import AppUI

/// Something the match's one 3D view shows: the board, or a minigame's arena.
@MainActor
protocol StageShow: AnyObject {
    var root: Entity { get }
    /// Everything for this frame. False while there is nothing to draw yet.
    func update(delta: Double) -> Bool
}

/// The match's one 3D view and what is on it. A 3D view's own drawing buffers are most of the memory this game uses (over
/// 400 MB on the largest iPad), so there is never a second one: the board and the arenas take turns in this one, changing
/// over behind a cover.
@Observable
@MainActor
final class PartyStage {
    /// What the cover says while there is a wait, and what the scene is to someone who can't see it.
    struct Title: Equatable {
        var name: String
        var symbol: String
        var spoken: String
    }

    private(set) var title = Title(name: "", symbol: "fork.knife", spoken: "")
    /// What was asked for last is on the stage and has been drawn a few times: the cover can go.
    private(set) var isUp = false

    @ObservationIgnored private var anchor: Entity?
    @ObservationIgnored private var updates: EventSubscription?
    /// What was asked for last, and what is hanging in the view.
    @ObservationIgnored private var wanted: (any StageShow)?
    @ObservationIgnored private var show: (any StageShow)?
    @ObservationIgnored private var drawn = 0

    /// How long the cover takes to come over whatever was showing.
    static let coverSeconds = 0.2

    /// Puts `new` on the stage in place of whatever is there. `build` makes its scene (or finds it made), once everyone's
    /// character has been built off the main thread. Call it from the task of the screen it belongs to: a screen that goes
    /// before its turn comes never gets on. Asking for what is already on changes nothing.
    func present(_ new: any StageShow, title: Title, players: [PlayerInfo], build: () -> Void) async {
        guard !Task.isCancelled, wanted !== new || show !== new else { return }
        wanted = new
        self.title = title
        isUp = false
        drawn = 0
        // Asked for again before the one after it got on.
        if show === new { return }
        if show != nil {
            // A little longer than the cover takes: the old scene goes, and building the next one can hold up a frame.
            try? await Task.sleep(for: .seconds(Self.coverSeconds + 0.1))
            guard isWanted(new) else { return }
            show?.root.removeFromParent()
            show = nil
        }
        await TinyPersonLook.prewarm(StagePerson.requests(players))
        guard isWanted(new) else { return }
        build()
        show = new
        drawn = 0
        anchor?.addChild(new.root)
    }

    private func isWanted(_ new: any StageShow) -> Bool { wanted === new && !Task.isCancelled }

    /// The view is there.
    func open(on anchor: Entity, updates: EventSubscription) {
        self.updates?.cancel()
        self.updates = updates
        self.anchor = anchor
        if let show { anchor.addChild(show.root) }
    }

    func update(delta: Double) {
        guard let show, show.update(delta: delta), !isUp, wanted === show else { return }
        drawn += 1
        if drawn > 3 { isUp = true }
    }
}

/// The RealityView the stage hangs in, and its cover.
struct PartyStageView: View {
    let stage: PartyStage

    var body: some View {
        let stage = self.stage
        RealityView { content in
            content.camera = .virtual
            let anchor = Entity()
            anchor.name = "stage"
            content.add(anchor)
            // Weak: the stage owns the subscription.
            stage.open(on: anchor, updates: content.subscribe(to: SceneEvents.Update.self) { [weak stage] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated { stage?.update(delta: delta) }
            })
        }
        .overlay { StageCover(title: stage.title.name, symbol: stage.title.symbol, isUp: stage.isUp) }
        .accessibilityElement()
        .accessibilityLabel(Text(stage.title.spoken))
    }
}
#endif
