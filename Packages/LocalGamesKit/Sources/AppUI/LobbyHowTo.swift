#if os(iOS)
import SwiftUI
import GameCore

/// The lobby's "How to play" for the chosen game, seen by everyone while they wait. Open, it shows the game's
/// quick-start steps one after another (numbered, each setting down in turn) and the full rules behind "All the
/// rules"; closed, it is one line with Show. It starts open for a game this phone hasn't played and closed for one
/// it has (`LobbyHowTo.startsExpanded`), so it never makes the lobby longer for people who know the game.
/// Give it `.id(game.id)` so a new game starts from its own rule.
struct LobbyHowToCard: View {
    let game: GameInfo
    @State private var expanded: Bool
    @State private var showsAllRules = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(game: GameInfo, startsExpanded: Bool) {
        self.game = game
        _expanded = State(initialValue: startsExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            header
            if expanded {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                    if game.quickStart.isEmpty {
                        RulesParagraphs(info: game)
                    } else {
                        SteppedQuickStart(steps: game.quickStart, tint: AppTheme.color(for: game))
                        DisclosureGroup(isExpanded: $showsAllRules) {
                            RulesParagraphs(info: game)
                                .padding(.top, AppTheme.Spacing.xs)
                        } label: {
                            Text("All the rules")
                                .font(.ktg(.subheadline, weight: .semibold))
                                .foregroundStyle(AppTheme.Ink.primary)
                        }
                        .tint(AppTheme.Ink.secondary)
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: expanded)
    }

    /// The whole line is the button: eyebrow, the step count, Show / Hide and a turning chevron. 44 pt tall.
    private var header: some View {
        Button {
            expanded.toggle()
        } label: {
            HStack(spacing: AppTheme.Spacing.xs) {
                Text("How to play").textRole(.cardTitle).foregroundStyle(AppTheme.Ink.primary)
                Spacer(minLength: AppTheme.Spacing.xs)
                Text(expanded ? "Hide" : "Show")
                    .font(.ktg(.subheadline, weight: .semibold))
                    .foregroundStyle(AppTheme.Accent.boxRed)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.down")
                    .font(.ktg(.footnote, weight: .bold))
                    .foregroundStyle(AppTheme.Accent.boxRed)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("How to play \(game.title)"))
        .accessibilityValue(Text(expanded ? "Shown" : "Hidden"))
        .accessibilityHint(Text(expanded ? "Hides the steps" : "Shows the steps"))
        .sensoryFeedback(.selection, trigger: expanded)
    }
}

/// The quick-start steps, numbered like a rule leaflet (the number on an ink square), revealed one at a time (about
/// half a second apart) when they first show. Space for every step is kept from the start, so nothing below
/// moves. Under Reduce Motion they are all there at once.
private struct SteppedQuickStart: View {
    let steps: [QuickStep]
    let tint: Color
    @State private var revealed = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .callout) private var badge: CGFloat = 26

    /// Time between two steps landing.
    private static let stepGap: Duration = .milliseconds(450)

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let shown = index < revealed || reduceMotion
                HStack(alignment: .center, spacing: AppTheme.Spacing.s) {
                    // A rule leaflet's numbered step: the number printed on an ink square.
                    Text("\(index + 1)")
                        .font(.ktgDisplay(.callout))
                        .foregroundStyle(AppTheme.Stamp.label)
                        .frame(width: badge, height: badge)
                        .background(AppTheme.Stamp.fill, in: .rect(cornerRadius: AppTheme.Radius.tiny, style: .continuous))
                        .accessibilityHidden(true)
                    Text(step.text)
                        .font(.ktg(.callout, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .opacity(shown ? 1 : 0)
                .offset(y: shown ? 0 : AppTheme.Motion.entranceRise)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text("Step \(index + 1): \(step.text)"))
            }
        }
        .task {
            guard !reduceMotion else { revealed = steps.count; return }
            while revealed < steps.count {
                try? await Task.sleep(for: revealed == 0 ? .milliseconds(150) : Self.stepGap)
                if Task.isCancelled { return }
                withAnimation(AppTheme.Motion.setDown) { revealed += 1 }
            }
        }
    }
}

#Preview("How to play") {
    ScrollView {
        VStack(spacing: AppTheme.Spacing.m) {
            LobbyHowToCard(game: GameInfo(id: "preview", title: "Memory Match", tagline: "Find the pairs.",
                                          rules: "Take turns flipping two cards.\n\nA pair is yours; go again.",
                                          quickStart: [
                                              QuickStep(symbol: "hand.tap.fill", text: "Tap two cards to flip them over"),
                                              QuickStep(symbol: "equal.square.fill", text: "A pair is yours, and you go again"),
                                              QuickStep(symbol: "trophy.fill", text: "Most pairs at the end wins"),
                                          ],
                                          symbol: "square.grid.3x3.fill", categories: [.kids],
                                          minPlayers: 1, maxPlayers: 4),
                           startsExpanded: true)
        }
        .padding()
    }
    .background { AppBackground() }
}
#endif
