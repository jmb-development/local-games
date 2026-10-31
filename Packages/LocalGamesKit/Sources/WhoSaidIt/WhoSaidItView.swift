import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension WhoSaidIt: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<WhoSaidIt>) -> some View {
        WhoSaidItView(context: context)
    }
    #endif
}

#if os(iOS)
/// Root screen: the players and phase banner on top, the stage for the phase in the middle, and the one thing
/// this player can do now (answer box, Next button) pinned to the bottom, where it rides above the keyboard.
struct WhoSaidItView: View {
    let context: GameViewContext<WhoSaidIt>
    /// When this phase arrived, for the local countdown.
    @State private var phaseStart = Date()
    /// The action on its way to the host, keyed by this player's accepted-action count.
    @State private var pending = PendingAction<Int>()
    /// The guess tapped but not confirmed yet, so the tile lights at once.
    @State private var pendingGuess: PlayerID?
    @State private var draft = ""
    /// The player tapped "Change answer" (or "Answer after all") after sending.
    @State private var reopened = false
    @FocusState private var composerFocused: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        GameScaffold {
            WhoSaidItTopBar(context: context, phaseStart: phaseStart, compact: composerFocused)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } table: {
            // Always scrollable: at large text sizes the stage is taller than the space above the answer box,
            // and nothing may sit under the bottom bar. It only bounces when it actually overflows.
            ScrollView {
                paddedStage(view.phase)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.hard, for: .bottom)
        } hand: {
            actionBar(view: view, me: me)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        .background { AppBackground(subtle: true) }
        .animation(.smooth(duration: 0.4), value: view.phase)
        .animation(.snappy, value: composerFocused)
        .onChange(of: view.phaseSerial) { _, _ in
            phaseStart = .now
            pendingGuess = nil
            pending.clear()
            if view.phase != .writing {
                draft = ""
                reopened = false
                composerFocused = false
            }
        }
        .onChange(of: view.round) { _, _ in
            draft = ""
            reopened = false
        }
        .onChange(of: me.actionCount) { _, _ in pendingGuess = nil }
        .onChange(of: context.lastError) { _, error in if error != nil { pendingGuess = nil } }
        .releasesPending($pending, error: context.lastError)
        .sensoryFeedback(.selection, trigger: pendingGuess)
    }

    private var isSending: Bool { pending.isPending(at: context.privateView.actionCount) }

    private func send(_ action: WhoSaidIt.Action) {
        guard pending.begin(at: context.privateView.actionCount) else { return }
        context.send(action)
    }

    private func paddedStage(_ phase: WhoSaidIt.Phase) -> some View {
        stage(phase)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func stage(_ phase: WhoSaidIt.Phase) -> some View {
        switch phase {
        case .packVote:
            PackVoteStage(context: context, isSending: isSending) { send(.votePack($0)) }
                .transition(.opacity)
        case .writing:
            WritingStage(context: context, compact: composerFocused)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        case .guessing:
            GuessingStage(context: context, pendingGuess: pendingGuess) { target in
                guard !isSending else { return }
                pendingGuess = target
                send(.guess(target))
            }
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        case .reveal:
            RevealStage(context: context)
                .transition(.opacity)
        case .roundEnd, .gameOver:
            ScoresStage(context: context)
                .transition(.opacity)
        }
    }

    // MARK: - Bottom zone

    @ViewBuilder
    private func actionBar(view: WhoSaidIt.PublicView, me: WhoSaidIt.PrivateView) -> some View {
        Group {
            if !me.isPlaying {
                EmptyView()
            } else {
                switch view.phase {
                case .writing:
                    writingControls(me: me)
                case .reveal, .roundEnd:
                    nextButton(view: view, me: me)
                case .packVote, .guessing, .gameOver:
                    EmptyView()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .animation(.snappy, value: me.myAnswer)
        .animation(.snappy, value: me.passed)
    }

    @ViewBuilder
    private func writingControls(me: WhoSaidIt.PrivateView) -> some View {
        let answered = me.myAnswer != nil || me.passed
        if answered && !reopened {
            Button {
                draft = me.myAnswer ?? ""
                reopened = true
                composerFocused = true
            } label: {
                Label(me.passed ? "Answer after all" : "Change my answer", systemImage: "pencil")
            }
            .buttonStyle(.bigSecondary)
            .disabled(isSending)
        } else {
            AnswerComposer(draft: $draft, focused: $composerFocused, suggestions: me.suggestions,
                           isSending: isSending,
                           onSend: {
                               let text = AnswerText.sanitize(draft)
                               guard !text.isEmpty else { return }
                               composerFocused = false
                               reopened = false
                               send(.submit(text))
                           },
                           onSkip: {
                               composerFocused = false
                               reopened = false
                               send(.pass)
                           })
        }
    }

    private func nextButton(view: WhoSaidIt.PublicView, me: WhoSaidIt.PrivateView) -> some View {
        let lastRound = view.phase == .roundEnd && view.round + 1 == view.roundCount
        let title = view.phase == .roundEnd ? (lastRound ? "Final round" : "Next round") : "Next"
        return Button {
            send(.ready)
        } label: {
            if me.isReady {
                Label { SwapText(WhoSaidIt.statusLine(view, me, name: context.name)) } icon: { Image(systemName: "checkmark") }
            } else if isSending {
                HStack(spacing: 8) { ProgressView(); Text(title) }
            } else {
                Label(title, systemImage: "arrow.right")
            }
        }
        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: WhoSaidIt.phaseAccent(view.phase))))
        .disabled(me.isReady || isSending)
    }
}

/// The answer box: a "Stuck?" button that opens quick-pick ideas, a one-line field with a character counter, and
/// Skip / Send. The ideas stay tucked away until asked for, so people write their own answer first (an unedited
/// quick pick says nothing about whoever picked it).
struct AnswerComposer: View {
    @Binding var draft: String
    var focused: FocusState<Bool>.Binding
    let suggestions: [String]
    let isSending: Bool
    let onSend: () -> Void
    let onSkip: () -> Void
    @State private var showsIdeas = false

    var body: some View {
        let cleaned = AnswerText.sanitize(draft)
        composerBody(cleaned: cleaned)
            .onChange(of: suggestions) { showsIdeas = false }
    }

    private var skipButton: some View {
        Button("Skip", action: onSkip)
            .buttonStyle(.bigSecondary)
            .disabled(isSending)
            .accessibilityHint(Text("Sit this prompt out. You still guess."))
    }

    private var sendButton: some View {
        Button(action: onSend) {
            if isSending {
                HStack(spacing: AppTheme.Spacing.xs) { ProgressView(); Text("Send") }
            } else {
                Label("Send", systemImage: "paperplane.fill")
            }
        }
        .buttonStyle(.bigPrimary(tint: Color(buttonPaletteIndex: WhoSaidIt.phaseAccent(.writing))))
        .disabled(AnswerText.sanitize(draft).isEmpty || isSending)
    }

    @ViewBuilder
    private func composerBody(cleaned: String) -> some View {
        VStack(spacing: 8) {
            if !suggestions.isEmpty && !showsIdeas {
                Button {
                    withAnimation(.snappy) { showsIdeas = true }
                } label: {
                    Label("Stuck? Show some ideas", systemImage: "lightbulb")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHint(Text("Shows a few example answers you can edit"))
            }
            if !suggestions.isEmpty && showsIdeas {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tap one, then make it yours")
                        .font(.caption.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(suggestions, id: \.self) { suggestion in
                                Button(suggestion) {
                                    draft = AnswerText.limit(suggestion)
                                    focused.wrappedValue = true
                                }
                                .buttonStyle(.glass)
                                .font(.subheadline.weight(.semibold))
                                .accessibilityHint(Text("Puts this in your answer box"))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                TextField("Your answer", text: $draft)
                    .focused(focused)
                    .submitLabel(.send)
                    .onSubmit { if !cleaned.isEmpty { onSend() } }
                    .font(.body.weight(.medium))
                    .textInputAutocapitalization(.sentences)
                    .accessibilityLabel(Text("Your answer"))
                    .accessibilityHint(Text("Up to \(WhoSaidIt.maxAnswerLength) characters"))
                Text("\(draft.count)/\(WhoSaidIt.maxAnswerLength)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(draft.count >= WhoSaidIt.maxAnswerLength ? Color(paletteIndex: 0) : .secondary)
                    .accessibilityLabel(Text("\(draft.count) of \(WhoSaidIt.maxAnswerLength) characters"))
            }
            .padding(.horizontal, AppTheme.Spacing.l)
            .frame(minHeight: 56)
            .glassEffect(.regular, in: .capsule)
            GlassEffectContainer(spacing: AppTheme.Spacing.s) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AppTheme.Spacing.s) {
                        skipButton.frame(maxWidth: 120)
                        sendButton
                    }
                    VStack(spacing: AppTheme.Spacing.xs) {
                        sendButton
                        skipButton
                    }
                }
            }
        }
        .onChange(of: draft) { _, new in
            let limited = AnswerText.limit(new)
            if limited != new { draft = limited }
        }
    }
}

/// Top zone: players with points (or "Done"), the phase title, the banner and the countdown. While the
/// keyboard is up the player strip folds away so the prompt stays in view on small phones.
struct WhoSaidItTopBar: View {
    let context: GameViewContext<WhoSaidIt>
    let phaseStart: Date
    let compact: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 4) {
            if !compact {
                PlayerStrip(players: context.players, current: nil, badges: badges(view), me: context.me)
                    .transition(.move(edge: .top).combined(with: .opacity))
                SwapText(WhoSaidIt.phaseTitle(view).uppercased())
                    .font(.caption.weight(.heavy))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                TurnBanner(text: WhoSaidIt.statusLine(view, me, name: context.name), isMyTurn: WhoSaidIt.needsAction(view, me),
                           tint: Color(buttonPaletteIndex: WhoSaidIt.phaseAccent(view.phase)),
                           systemImage: WhoSaidIt.phaseSymbol(view.phase))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if view.phase != .gameOver && view.phaseDuration > 0 {
                    WhoSaidItClock(start: phaseStart, duration: view.phaseDuration,
                                   tint: Color(paletteIndex: WhoSaidIt.phaseAccent(view.phase)))
                        .id(view.phaseSerial)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
        }
        .padding(.top, compact ? AppTheme.Spacing.xs : 0)
        .padding(.bottom, AppTheme.Spacing.xs)
    }

    private func badges(_ view: WhoSaidIt.PublicView) -> [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for player in context.players {
            if let badge = WhoSaidIt.badge(for: player.id, in: view) { out[player.id] = badge }
        }
        return out
    }
}

/// A `CountdownRing` driven locally from when the phase arrived.
struct WhoSaidItClock: View {
    let start: Date
    let duration: Double
    var size: CGFloat = 46
    var tint: Color = AppTheme.accent

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { timeline in
            CountdownRing(remaining: duration - timeline.date.timeIntervalSince(start), total: duration,
                          size: size, tint: tint)
        }
    }
}
#endif
