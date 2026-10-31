#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The top zone: score (with the player's avatar), level and lives, the pad toggle and pause buttons, and one
/// banner that says what is happening and what to do now.
struct MazeHUD: View {
    let view: MazeChase.PublicView
    let player: PlayerInfo?
    let tint: Color
    /// The best score on this phone before this game (0 if none).
    let best: Int
    @Binding var showsPad: Bool
    let onPause: () -> Void
    /// Room for two lines of banner, so swapping its text never moves the maze.
    @ScaledMetric(relativeTo: .headline) private var bannerHeight: CGFloat = 76

    var body: some View {
        VStack(spacing: 8) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 8) {
                    scoreChip
                    Spacer(minLength: 0)
                    levelChip
                    Button {
                        showsPad.toggle()
                    } label: {
                        Image(systemName: showsPad ? "dpad.fill" : "dpad")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.glass)
                    .accessibilityLabel(Text(showsPad ? "Hide arrow pad" : "Show arrow pad"))
                    Button(action: onPause) {
                        Image(systemName: "pause.fill")
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.glass)
                    .disabled(view.paused || view.phase == .gameOver)
                    .accessibilityLabel(Text("Pause"))
                }
            }
            HStack(spacing: 12) {
                let text = MazeChase.statusText(view, best: best, showsPad: showsPad)
                ZStack {
                    TurnBanner(text: text,
                               isMyTurn: view.phase == .playing && !view.paused,
                               tint: isFrightened ? MazePalette.frightened : tint,
                               systemImage: MazeChase.statusSymbol(view))
                        .fixedSize(horizontal: false, vertical: true)
                        .id(text)
                        .transition(.opacity)
                }
                .frame(maxWidth: .infinity)
                .frame(height: bannerHeight)
                .animation(.snappy, value: text)
                if isFrightened {
                    CountdownRing(remaining: view.fright, total: MazeChase.Tuning.frightDuration(level: view.level),
                                  size: 40, tint: MazePalette.frightened)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.snappy, value: isFrightened)
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private var isFrightened: Bool { MazeChase.ghostsAreScared(view) }

    private var levelLabel: String {
        let lives = view.lives == 1 ? "1 life" : "\(view.lives) lives"
        return "Level \(view.level), \(lives) left"
    }

    private var scoreChip: some View {
        HStack(spacing: 8) {
            if let player {
                PlayerAvatarView(player: player, size: 30)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("SCORE")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.secondary)
                Text(MazeChase.formatted(view.score))
                    .font(.title3.weight(.black))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)   // 375-point phones with a 6-digit score
                    .contentTransition(.numericText(value: Double(view.score)))
            }
            .fontDesign(.rounded)
        }
        .padding(.leading, player == nil ? 14 : 6)
        .padding(.trailing, 14)
        .padding(.vertical, 5)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy, value: view.score)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Score \(view.score)"))
    }

    private var levelChip: some View {
        HStack(spacing: 8) {
            Text("LV \(view.level)")
                .font(.subheadline.weight(.heavy))
                .fontDesign(.rounded)
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(view.level)))
            LivesView(count: view.lives)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy, value: view.level)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: view.lives)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: levelLabel))
    }
}

/// Little chompers, one per life left (up to three, then "+n" so the HUD fits narrow phones).
struct LivesView: View {
    let count: Int

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<min(max(count, 0), 3), id: \.self) { _ in
                PacIcon()
                    .fill(MazePalette.pac)
                    .frame(width: 15, height: 15)
                    .transition(.scale.combined(with: .opacity))
            }
            if count > 3 {
                Text("+\(count - 3)")
                    .font(.caption.weight(.heavy))
                    .fontDesign(.rounded)
                    .monospacedDigit()
            }
        }
    }
}
#endif
