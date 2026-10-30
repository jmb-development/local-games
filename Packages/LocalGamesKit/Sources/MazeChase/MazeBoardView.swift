#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// The maze, scaled to fit: a static wall layer, a sprite layer redrawn every display frame from the snapshot
/// buffer (interpolated ~100 ms behind the host), the arcade banners, and the pause card.
struct MazeBoardView: View {
    /// The newest snapshot (phase, pause and banners never lag).
    let view: MazeChase.PublicView
    let buffer: SnapshotBuffer<MazeChase.PublicView>
    let clock: SystemClock
    let onResume: () -> Void

    private let maze = MazeChase.Maze.classic

    var body: some View {
        GeometryReader { geo in
            let tile = CGFloat(MazeChase.tileSize(fittingWidth: Double(geo.size.width),
                                                  height: Double(geo.size.height)))
            board(tile: tile)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .overlay {
            if view.paused {
                pauseCard
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: view.paused)
        .accessibilityElement(children: .contain)
    }

    private func board(tile: CGFloat) -> some View {
        let width = tile * CGFloat(maze.width)
        let height = tile * CGFloat(maze.height)
        return ZStack {
            MazeWallsLayer(tile: tile, flashing: view.phase == .levelClear)
            TimelineView(.animation(minimumInterval: nil, paused: view.paused)) { timeline in
                MazeSpritesLayer(snapshot: currentSnapshot(), tile: tile,
                                 time: timeline.date.timeIntervalSinceReferenceDate)
            }
            banner(tile: tile)
        }
        .frame(width: width, height: height)
        .clipShape(.rect)   // things in the tunnel slide out of sight at the edges
        .padding(tile * 0.35)
        .background(MazePalette.board, in: .rect(cornerRadius: tile * 0.8))
        .padding(6)
        .glassEffect(.regular, in: .rect(cornerRadius: tile * 0.8 + 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilitySummary))
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// What to draw now: the buffered snapshots interpolated ~100 ms in the past, or the newest one.
    /// (Not named `frame()`, which would overload `View.frame()`.)
    private func currentSnapshot() -> MazeChase.PublicView {
        buffer.sample(renderTime: clock.now(), interpolate: MazeChase.interpolate) ?? view
    }

    @ViewBuilder
    private func banner(tile: CGFloat) -> some View {
        ZStack {
            switch view.phase {
            case .ready:
                MazeBanner(text: "READY!", color: MazePalette.pac, size: tile * 0.95)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            case .levelClear:
                MazeBanner(text: "CLEARED!", color: .white, size: tile * 0.95)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            case .gameOver:
                MazeBanner(text: "GAME OVER", color: MazePalette.danger, size: tile * 0.95)
                    .transition(.scale(scale: 1.6).combined(with: .opacity))
            case .playing, .dying:
                EmptyView()
            }
        }
        // The corridor just below the ghost house, where the arcade printed its messages.
        .position(x: tile * (CGFloat(maze.penCenter.col) + 0.5), y: tile * (CGFloat(maze.penCenter.row) + 2.5))
        .animation(.spring(response: 0.4, dampingFraction: 0.65), value: view.phase)
    }

    private var pauseCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 48))
                .foregroundStyle(MazePalette.pac)
                .symbolEffect(.pulse)
            Text("Paused")
                .font(.title.weight(.heavy))
                .fontDesign(.rounded)
            Text("\(MazeChase.formatted(view.score)) points · Level \(view.level)")
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button("Resume", systemImage: "play.fill", action: onResume)
                .buttonStyle(.bigPrimary)
        }
        .padding(24)
        .frame(maxWidth: 300)
        .glassEffect(.regular, in: .rect(cornerRadius: 32))
        .padding(24)
    }

    private var accessibilitySummary: String {
        let lives = view.lives == 1 ? "1 life" : "\(view.lives) lives"
        return "Maze. Score \(view.score), level \(view.level), \(lives), \(MazeChase.dotsLeft(view)) dots left."
    }
}

/// Big arcade-style banner text with a soft glow.
struct MazeBanner: View {
    let text: String
    let color: Color
    let size: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: max(size, 12), weight: .black, design: .rounded))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.75), radius: size * 0.35)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The walls and the ghost-house door. Drawn once per size; flashes white while a level is being cleared.
struct MazeWallsLayer: View {
    let tile: CGFloat
    let flashing: Bool

    var body: some View {
        if flashing {
            TimelineView(.periodic(from: .now, by: 0.2)) { timeline in
                let lit = Int(timeline.date.timeIntervalSinceReferenceDate * 5) % 2 == 0
                canvas(color: lit ? MazePalette.wallFlash : MazePalette.wall)
            }
        } else {
            canvas(color: MazePalette.wall)
        }
    }

    private func canvas(color: Color) -> some View {
        Canvas { context, _ in
            MazeDrawing.walls(in: &context, tile: tile, color: color)
        }
        .accessibilityHidden(true)
    }
}

/// Dots, the player, the ghosts and the points popup for one (interpolated) snapshot.
struct MazeSpritesLayer: View {
    let snapshot: MazeChase.PublicView
    let tile: CGFloat
    /// Seconds on any steady clock, for purely cosmetic wobble (power-pellet pulse, ghost skirts).
    let time: Double

    var body: some View {
        Canvas { context, _ in
            let t = time.truncatingRemainder(dividingBy: 3600)
            MazeDrawing.dots(in: &context, snapshot: snapshot, tile: tile, time: t)
            MazeDrawing.player(in: &context, snapshot: snapshot, tile: tile)
            MazeDrawing.ghosts(in: &context, snapshot: snapshot, tile: tile, time: t)
            MazeDrawing.popup(in: &context, snapshot: snapshot, tile: tile)
        }
        .accessibilityHidden(true)
    }
}
#endif
