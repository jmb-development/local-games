import GameCore
import AppUI
import RealtimeKit

extension MazeChase: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<MazeChase>) -> some View {
        // One view (and one snapshot buffer, whose tick numbers must only grow) per match.
        MazeChaseView(context: context)
            .id(ObjectIdentifier(context))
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
    @State private var buffer = SnapshotBuffer<MazeChase.PublicView>(capacity: 32, delay: MazeChase.renderDelay,
                                                                     tickInterval: MazeChase.stepInterval)
    @State private var swipe = MazeChase.SwipeTracker()
    @State private var steerCount = 0
    /// The best score on this phone before this game, the target shown in the HUD.
    @State private var bestBefore: Int? = nil
    @AppStorage("mazeChase.showsPad") private var showsPad = true
    @AppStorage("mazeChase.bestScore") private var bestScore = 0
    @Environment(\.scenePhase) private var scenePhase
    private let clock = SystemClock()

    var body: some View {
        let view = context.publicView
        GameScaffold {
            MazeHUD(view: view, player: context.player(context.me), tint: tint, best: bestBefore ?? bestScore,
                    showsPad: $showsPad) {
                pause()
            }
        } table: {
            MazeBoardView(view: view, buffer: buffer, clock: clock) {
                context.send(.resume)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        } hand: {
            // Nothing lit during READY: the chomper is not going anywhere yet.
            MazeControls(showsPad: showsPad, current: view.phase == .ready ? nil : view.pac.dir,
                         tint: Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 1),
                         onTint: Color.readableLabel(onButtonPaletteIndex: context.player(context.me)?.colorIndex ?? 1),
                         isEnabled: !view.paused && view.phase != .gameOver) { dir in
                steer(dir, swipe: false)   // the pad's key stays down while the player waits for the opening
            }
        }
        .contentShape(.rect)
        .gesture(swipeGesture)
        .onAppear {
            if bestBefore == nil { bestBefore = bestScore }
        }
        .onChange(of: context.updateCount, initial: true) { _, _ in
            let latest = context.publicView
            buffer.insert(latest, tick: latest.tick, receivedAt: clock.now())
        }
        .onChange(of: view.phase) { _, phase in
            if phase == .gameOver && context.publicView.score > bestScore { bestScore = context.publicView.score }
        }
        .onChange(of: scenePhase) { old, new in
            // Leaving the app (or pulling down Control Center) pauses the game, once per trip away.
            if new != .active && (old == .active || new == .background) { pause() }
        }
        .sensoryFeedback(.selection, trigger: steerCount)
        .animation(.snappy, value: showsPad)
    }

    /// The player's lobby colour, used for the pad and banner accents.
    private var tint: Color {
        context.player(context.me).map { Color(player: $0) } ?? AppTheme.accent
    }

    /// Sends a turn when it can matter: during READY (it is queued for the start) and while playing. It names the
    /// square the chomper is drawn on right now, so the host turns where the player saw it (the drawing trails
    /// the host by most of a square at full speed).
    private func steer(_ dir: MazeChase.Direction, swipe: Bool) {
        let view = context.publicView
        guard !view.paused, view.phase == .ready || view.phase == .playing else { return }
        let drawn = buffer.sample(renderTime: clock.now(), interpolate: MazeChase.interpolate) ?? view
        let cell = MazeChase.Maze.classic.cell(x: drawn.pac.x, y: drawn.pac.y)
        context.send(.turn(dir, at: cell, swipe: swipe))
        steerCount += 1
    }

    private func pause() {
        let view = context.publicView
        guard !view.paused, view.phase != .gameOver else { return }
        context.send(.pause)
    }

    /// Swipes anywhere on the screen steer; one drag can steer several times (draw an "L" to turn twice).
    /// Attached with `.gesture`, so the pad and the HUD buttons keep their own touches.
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if let dir = swipe.update(translation: Vec2(value.translation)) { steer(dir, swipe: true) }
            }
            .onEnded { _ in swipe.reset() }
    }
}
#endif
