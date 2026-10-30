import GameCore
import AppUI
import RealtimeKit

extension MazeChase: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<MazeChase>) -> some View {
        MazeChaseView(context: context)
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The Maze Chase screen: the HUD on top, the maze in the middle (redrawn every display frame from interpolated
/// snapshots) and an optional arrow pad at the bottom. Swipe anywhere to steer.
///
/// Toasts (rejected moves, "Level cleared", "Bonus life") and the game's haptics are shown globally by the app
/// shell (`SessionContainerView`), so this view never shows `context.lastError` itself.
struct MazeChaseView: View {
    let context: GameViewContext<MazeChase>
    /// Client-only snapshot interpolation buffer: filled from `context.updateCount`, sampled every frame inside the
    /// board's `TimelineView` with the same clock. Tick numbers are `FixedStep` ticks, so the interval is one step.
    @State private var buffer = SnapshotBuffer<MazeChase.PublicView>(capacity: 32, delay: 0.1,
                                                                     tickInterval: MazeChase.stepInterval)
    @State private var swipe = MazeChase.SwipeTracker(threshold: 22)
    @State private var steerCount = 0
    @AppStorage("mazeChase.showsPad") private var showsPad = true
    @Environment(\.scenePhase) private var scenePhase
    private let clock = SystemClock()

    var body: some View {
        let view = context.publicView
        GameScaffold {
            MazeHUD(view: view, player: context.player(context.me), tint: tint, showsPad: $showsPad) {
                pause()
            }
        } table: {
            MazeBoardView(view: view, buffer: buffer, clock: clock) {
                context.send(.resume)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        } hand: {
            MazeControls(showsPad: showsPad, current: view.pac.dir, tint: tint, isEnabled: canSteer(view)) { dir in
                steer(dir)
            }
        }
        .contentShape(.rect)
        .gesture(swipeGesture)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            let latest = context.publicView
            buffer.insert(latest, tick: latest.tick, receivedAt: clock.now())
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app (or pulling down Control Center) pauses the game.
            if phase != .active { pause() }
        }
        .sensoryFeedback(.selection, trigger: steerCount)
        .animation(.snappy, value: showsPad)
    }

    /// The player's lobby colour, used for the pad and banner accents.
    private var tint: Color {
        context.player(context.me).map { Color(player: $0) } ?? AppTheme.accent
    }

    private func canSteer(_ view: MazeChase.PublicView) -> Bool {
        !view.paused && view.phase != .gameOver
    }

    private func steer(_ dir: MazeChase.Direction) {
        guard canSteer(context.publicView) else { return }
        context.send(.turn(dir))
        steerCount += 1
    }

    private func pause() {
        let view = context.publicView
        guard !view.paused, view.phase != .gameOver else { return }
        context.send(.pause)
    }

    /// Swipes anywhere on the screen steer; one drag can steer several times (draw an "L" to turn twice).
    /// Attached with `.gesture`, so the pad keys and HUD buttons keep their own touches.
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                if let dir = swipe.update(translation: Vec2(value.translation)) { steer(dir) }
            }
            .onEnded { _ in swipe.reset() }
    }
}
#endif
