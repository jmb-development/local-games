#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import Cards

/// The middle of the Cheat screen. Top to bottom: whose turn / what's happening, the face-down pile next to the
/// rank being played, the last play and what just happened, with the challenge (countdown + CHEAT! button)
/// pinned below. During a showdown the revealed cards flip over on top of it all.
struct CheatTableView: View {
    let context: GameViewContext<Cheat>
    let names: [PlayerID: String]
    /// True while my last move is on its way to the host: CHEAT! and "I believe you" ignore further taps.
    var isWaiting = false
    /// Sends a move through `CheatView`, which drops double taps.
    let send: (Cheat.Action) -> Void
    @State private var cheatTaps = 0
    @State private var passTaps = 0

    private var view: Cheat.PublicView { context.publicView }
    private var mine: Cheat.PrivateView { context.privateView }
    private var myColor: Color? { context.player(context.me).map { Color(player: $0) } }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
        // Outside the scroll view: a scroll view holds back a touch ~150 ms before a button inside it sees it,
        // so CHEAT! would only look pressed on a long press. A safe-area bar (not a plain inset) so that at large
        // text sizes the table scrolls under it behind the system edge effect instead of showing through the text.
        .safeAreaBar(edge: .bottom, spacing: 0) {
            challengeRow
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
        }
        .overlay {
            if let showdown = view.phase.showdown {
                ShowdownOverlay(showdown: showdown,
                                claimed: view.lastPlay?.rank ?? view.currentRank,
                                player: view.lastPlay?.player,
                                me: context.me,
                                names: names)
                    .id(view.lastPlay?.number ?? 0)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: view.phase)
    }

    private var content: some View {
        VStack(spacing: 16) {
            TurnBanner(text: CheatText.banner(view: view, me: context.me, names: names),
                       isMyTurn: mine.isMyPlay,
                       tint: myColor,
                       systemImage: bannerSymbol)

            HStack(alignment: .center, spacing: 28) {
                CardPileView(count: view.pileCount, size: .medium)
                    .accessibilityLabel(Text(pileLabel))
                NowPlayingLabel(rank: view.currentRank)
            }

            if let last = view.lastPlay {
                LastPlayBubble(text: CheatText.lastPlay(last, me: context.me, names: names),
                               player: context.player(last.player),
                               wasCalled: last.wasCalled)
                    .id(last.number)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }

            if let outcome = view.lastOutcome {
                Text(outcome)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
                    .id(outcome)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: view.lastPlay)
        .animation(.snappy, value: view.lastOutcome)
    }

    private var pileLabel: String { "Pile, " + CheatText.cards(view.pileCount) }

    private var bannerSymbol: String {
        switch view.phase {
        case .playing: return mine.isMyPlay ? "hand.point.down.fill" : "hourglass"
        case .challengeWindow: return "questionmark.bubble.fill"
        case .showdown: return "eye.fill"
        case .finished: return "trophy.fill"
        }
    }

    /// Countdown while the window is open, and the CHEAT! button (plus "I believe you") for everyone but the
    /// player being judged, who sees how many believe them instead. Outside the window the buttons are gone but
    /// their space is kept (so the table doesn't jump); on my turn that space tells me what to do.
    private var challengeRow: some View {
        let seconds = view.phase.challengeSeconds
        let isMyPlayBeingJudged = seconds != nil && view.lastPlay?.player == context.me
        let showsChallenge = seconds != nil && !isMyPlayBeingJudged
        return VStack(spacing: 10) {
            HStack(spacing: 14) {
                if let seconds, let last = view.lastPlay {
                    ChallengeCountdown(seconds: seconds)
                        .id(last.number)
                        .transition(.scale.combined(with: .opacity))
                }
                if isMyPlayBeingJudged {
                    judgedLabel
                } else {
                    // A ZStack, so the slot keeps the button's size and still grows for a long instruction at
                    // large text sizes.
                    ZStack {
                        cheatButton
                            .opacity(showsChallenge ? 1 : 0)
                            .accessibilityHidden(!showsChallenge)
                            .allowsHitTesting(showsChallenge)
                        if mine.isMyPlay && !showsChallenge {
                            playInstruction
                        }
                    }
                }
            }
            if showsChallenge {
                believeRow
            }
        }
        .frame(maxWidth: 420)
        .animation(.snappy, value: mine.canPass)
        .animation(.snappy, value: showsChallenge)
    }

    /// "You have 2 Fours — play them, or bluff with others", in the CHEAT! button's spot on my turn.
    private var playInstruction: some View {
        let text = CheatText.playInstruction(hand: mine.hand, rank: view.currentRank)
        return Text(text)
            .font(.title3.weight(.bold))
            .fontDesign(.rounded)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .id(text)
            .transition(.opacity)
    }

    /// What the player being judged sees instead of the CHEAT! button.
    private var judgedLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Will anyone call Cheat?")
                .font(.title3.weight(.bold))
            if let believers = CheatText.believers(view: view) {
                Text(believers)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .fontDesign(.rounded)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "I believe you" while I may still pass; afterwards a reminder that I can change my mind.
    @ViewBuilder
    private var believeRow: some View {
        if mine.canPass {
            Button {
                passTaps += 1
                send(.pass)
            } label: {
                Label("I believe you", systemImage: "hand.thumbsup.fill")
                    .font(.headline)
                    .fontDesign(.rounded)
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.glass)
            .allowsHitTesting(!isWaiting)
            .sensoryFeedback(.impact(weight: .light), trigger: passTaps)
            .transition(.scale.combined(with: .opacity))
        } else if mine.canCall {
            Text(CheatText.believed(view.lastPlay, me: context.me, names: names))
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .transition(.opacity)
        }
    }

    private var cheatHint: String {
        mine.canCall ? "Challenge the last play" : "You can call Cheat right after someone else plays"
    }

    private var cheatButton: some View {
        Button {
            cheatTaps += 1
            send(.callCheat)
        } label: {
            Label("CHEAT!", systemImage: "hand.raised.fill")
                .font(.system(size: 30, weight: .black, design: .rounded))
                .padding(.vertical, 6)
        }
        .buttonStyle(.bigPrimary(tint: Color(paletteIndex: 0)))
        .disabled(!mine.canCall)
        .allowsHitTesting(!isWaiting)
        .scaleEffect(mine.canCall ? 1 : 0.94)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: mine.canCall)
        .sensoryFeedback(.impact(weight: .heavy), trigger: cheatTaps)
        .accessibilityHint(Text(cheatHint))
    }
}

/// "NOW PLAYING  7  Sevens" — the rank everyone has to claim this turn.
struct NowPlayingLabel: View {
    let rank: Rank

    var body: some View {
        VStack(spacing: 0) {
            Text("NOW PLAYING")
                .font(.caption.weight(.heavy))
                .foregroundStyle(.secondary)
            Text(rank.short)
                .font(.system(size: 54, weight: .black, design: .rounded))
                .contentTransition(.numericText())
            Text(rank.pluralName)
                .font(.title3.weight(.bold))
                .contentTransition(.opacity)
        }
        .fontDesign(.rounded)
        .frame(minWidth: 112)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .animation(.snappy, value: rank)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spokenLabel))
    }

    private var spokenLabel: String { "Now playing " + rank.pluralName }
}

/// "Ben played 3 cards as Sevens", with Ben's avatar; marked once someone called Cheat on it.
struct LastPlayBubble: View {
    let text: String
    let player: PlayerInfo?
    let wasCalled: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let player {
                PlayerAvatarView(player: player, size: 30)
            }
            Text(text)
                .font(.headline)
                .fontDesign(.rounded)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if wasCalled {
                Image(systemName: "exclamationmark.bubble.fill")
                    .foregroundStyle(Color(paletteIndex: 0))
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular.tint(bubbleTint.opacity(0.22)), in: .capsule)
        .animation(.snappy, value: wasCalled)
        .accessibilityElement(children: .combine)
    }

    private var bubbleTint: Color { player.map { Color(player: $0) } ?? AppTheme.accent }
}

/// The challenge window's countdown. The host sends the window length once; the ring counts down locally
/// from when this view appeared (re-created per play via `.id`).
struct ChallengeCountdown: View {
    let seconds: Int
    @State private var start = Date()

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { timeline in
            CountdownRing(remaining: Double(seconds) - timeline.date.timeIntervalSince(start),
                          total: Double(seconds), size: 64, tint: AppTheme.accent)
        }
        .frame(width: 64, height: 64)
    }
}
#endif
