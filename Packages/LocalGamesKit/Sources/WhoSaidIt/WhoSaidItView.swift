import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension WhoSaidIt: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<WhoSaidIt>) -> some View {
        // Portrait (the default) said out loud so that on an iPad the game gets its column (`gameOrientation`).
        WhoSaidItView(context: context)
            .gameOrientation(.portrait)
    }
    #endif
}

#if os(iOS)
/// Root screen: the players and what to do now on top, index cards on a kitchen table in the middle, and the one
/// thing this player can do (the answer box, Next) pinned to the bottom, where it rides above the keyboard.
struct WhoSaidItView: View {
    let context: GameViewContext<WhoSaidIt>
    /// When this phase arrived, for the local countdown.
    @State private var phaseStart = Date()
    /// The action on its way to the host, keyed by this player's accepted-action count.
    @State private var pending = PendingAction<Int>()
    /// Guesses tapped but not confirmed yet, by answer id, so each chip lights at once.
    @State private var pendingPicks: [Int: PlayerID] = [:]
    @State private var draft = ""
    /// The player tapped "Change answer" (or "Answer after all") after sending.
    @State private var reopened = false
    @FocusState private var composerFocused: Bool
    /// `phaseSerial` of the last reveal whose writer has been shown on this phone: its points wait for that.
    @State private var writerShownAt: Int?
    /// The game's whole space, measured as if the keyboard were down: iPad-sized, the prompt keeps its normal size
    /// while typing (`compactsWhileTyping`).
    @State private var space: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// First-time hints (answers are anonymous), on this phone's first match only.
    @Environment(\.gameHints) private var hints
    @Environment(\.dynamicTypeSize) private var textSize

    private static let stageID = "stage"

    /// No room for the first-time hint above the keyboard. Never holds up Learn's coach card, which has its own round.
    private var hintWaits: Bool {
        hints?.lesson == nil && WhoSaidIt.hintWaitsWhileTyping(typing: composerFocused, height: Double(space.height),
                                                               largeText: textSize.isAccessibilitySize)
    }

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        GameScaffold {
            WhoSaidItTopBar(context: context, phaseStart: phaseStart, compact: composerFocused,
                            writerShown: view.phase != .reveal || writerShownAt == view.phaseSerial)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } table: {
            // Always scrollable: at large text sizes the stage is taller than the space above the answer box,
            // and nothing may sit under the bottom bar. It only bounces when it actually overflows.
            ScrollViewReader { scroll in
                ScrollView {
                    paddedStage(view.phase, scroll: scroll)
                        .id(Self.stageID)
                }
                // Each phase and each reveal starts at its top, wherever the last one was left.
                .onChange(of: view.phaseSerial) { _, _ in scroll.scrollTo(Self.stageID, anchor: .top) }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .background { WhoTableBackground() }
            }
        } hand: {
            actionBar(view: view, me: me)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
        // The whole game's size without the keyboard (the reader reaches down under it), so a keyboard coming up
        // never changes whether the space counts as an iPad's.
        .background {
            GeometryReader { geo in
                Color.clear
                    .onChange(of: geo.size, initial: true) { _, size in space = size }
            }
            .ignoresSafeArea(.keyboard)
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: view.phase)
        .animation(AppTheme.Motion.state, value: composerFocused)
        .onChange(of: view.phaseSerial) { _, _ in
            phaseStart = .now
            pendingPicks = [:]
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
        // A pick the host has confirmed no longer needs its pending copy.
        .onChange(of: me.myPicks) { _, picks in
            for pick in picks where pendingPicks[pick.answer] == pick.writer { pendingPicks[pick.answer] = nil }
        }
        .onChange(of: context.lastError) { _, error in if error != nil { pendingPicks = [:] } }
        // The first-time hint, while I write my first answer.
        .onChange(of: view.phase == .writing && me.isPlaying && me.myAnswer == nil && !me.passed, initial: true) { _, writing in
            hints?.cue(GameHintCatalog.ID.answer, writing)
        }
        .onChange(of: me.myAnswer != nil) { _, sent in hints?.complete(GameHintCatalog.ID.answer, when: sent) }
        .releasesPending($pending, error: context.lastError)
        .sensoryFeedback(.selection, trigger: pendingPicks)
        .sensoryFeedback(.impact(weight: .medium), trigger: me.myAnswer) { old, new in old == nil && new != nil }
        // A new prompt: once its card has landed, open the keyboard so people can start typing straight away.
        .task(id: view.phaseSerial) {
            guard context.publicView.phase == .writing, WhoSaidIt.needsAction(context.publicView, context.privateView)
            else { return }
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled, context.publicView.phase == .writing,
                  context.privateView.myAnswer == nil, !context.privateView.passed else { return }
            composerFocused = true
        }
    }

    private var isSending: Bool { pending.isPending(at: context.privateView.actionCount) }

    private func send(_ action: WhoSaidIt.Action) {
        guard pending.begin(at: context.privateView.actionCount) else { return }
        context.send(action)
    }

    private func paddedStage(_ phase: WhoSaidIt.Phase, scroll: ScrollViewProxy) -> some View {
        stage(phase, scroll: scroll)
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.m)
            // The cards and the player tiles keep to a card's width on an iPad (phones are narrower).
            .frame(maxWidth: CGFloat(ScreenLayout.sheetWidth))
            .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func stage(_ phase: WhoSaidIt.Phase, scroll: ScrollViewProxy) -> some View {
        switch phase {
        case .packVote:
            PackVoteStage(context: context, isSending: isSending) { send(.votePack($0)) }
                .transition(.opacity)
        case .writing:
            WritingStage(context: context,
                         compact: WhoSaidIt.compactsWhileTyping(typing: composerFocused, width: Double(space.width),
                                                                height: Double(space.height)))
                .transition(.opacity.combined(with: .offset(y: AppTheme.Motion.entranceRise)))
        case .guessing:
            GuessingStage(context: context, pendingPicks: pendingPicks) { answer, writer in
                // Picks on different answers go straight out (each one only sets that answer's pick), so quick taps
                // down the list are never swallowed while an earlier one is on its way.
                pendingPicks[answer] = writer
                context.send(.guess(answer: answer, writer: writer))
            }
            .transition(.opacity)
        case .reveal:
            reveals(scroll: scroll)
                .transition(.opacity)
        case .roundEnd, .gameOver:
            ScoresStage(context: context)
                .transition(.opacity)
        }
    }

    /// The reveals, each a card of its own: the next one is set down as the last one goes, instead of its words
    /// changing in place. In a stack so the two overlap while they swap.
    private func reveals(scroll: ScrollViewProxy) -> some View {
        let view = context.publicView
        let serial = view.phaseSerial
        return ZStack(alignment: .top) {
            RevealStage(context: context, view: view, scroll: scroll) { writerShownAt = serial }
                .id(serial)
                .transition(reduceMotion ? AnyTransition.opacity
                                         : AnyTransition.asymmetric(insertion: .offset(y: 40).combined(with: .opacity),
                                                                    removal: .offset(y: -AppTheme.Motion.entranceRise)
                                                                        .combined(with: .opacity)))
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: serial)
    }

    // MARK: - Bottom zone

    @ViewBuilder
    private func actionBar(view: WhoSaidIt.PublicView, me: WhoSaidIt.PrivateView) -> some View {
        Group {
            if !me.isPlaying {
                EmptyView()
            } else {
                switch view.phase {
                // On an iPad the answer box and Next keep to the cards' column (560 pt, like the stage above them)
                // instead of stretching across the screen; a phone is narrower, so nothing changes there.
                case .writing:
                    writingControls(me: me)
                        .readableColumn(maxWidth: ScreenLayout.sheetWidth)
                        // The first-time hint and Learn's coach card stand on the answer box, clear of the prompt,
                        // the clock and the players.
                        .gameHintSlot(.above, busy: hintWaits)
                case .reveal, .roundEnd:
                    nextButton(view: view, me: me)
                        .padding(.horizontal, AppTheme.Spacing.gutter)
                        .readableColumn(maxWidth: ScreenLayout.sheetWidth)
                case .packVote, .guessing, .gameOver:
                    EmptyView()
                }
            }
        }
        .padding(.top, AppTheme.Spacing.xs)
        .padding(.bottom, AppTheme.Spacing.xxs)
        // The stage scrolls under Next: solid, so a card that is longer than the screen ends at it.
        .background {
            if view.phase == .reveal || view.phase == .roundEnd { AppBackground() }
        }
        .animation(AppTheme.Motion.state, value: me.myAnswer)
        .animation(AppTheme.Motion.state, value: me.passed)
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
            .padding(.horizontal, AppTheme.Spacing.gutter)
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
                HStack(spacing: AppTheme.Spacing.xs) { ProgressView(); Text(title) }
            } else {
                Label(title, systemImage: "arrow.right")
            }
        }
        .buttonStyle(.bigPrimary)
        .disabled(me.isReady || isSending)
    }
}

/// The answer box on a cream tray above the keyboard: a roomy field that wraps onto up to four lines (Return
/// sends), a character count that only speaks up near the limit, ideas tucked behind "Stuck?" (an unedited quick
/// pick says nothing about whoever picked it), and Skip / Send.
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
        let count = draft.count
        VStack(spacing: AppTheme.Spacing.s) {
            if !suggestions.isEmpty && showsIdeas {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    Text("Tap one, then make it yours")
                        .textRole(.eyebrow)
                    ScrollView(.horizontal) {
                        HStack(spacing: AppTheme.Spacing.xs) {
                            ForEach(suggestions, id: \.self) { suggestion in
                                Button {
                                    draft = AnswerText.limit(suggestion)
                                    focused.wrappedValue = true
                                } label: {
                                    Text(suggestion)
                                        .textRole(.chip)
                                        .foregroundStyle(AppTheme.Ink.primary)
                                        .lineLimit(1)
                                        .padding(.horizontal, AppTheme.Spacing.s)
                                        .frame(minHeight: 36)
                                        .background(AppTheme.Surface.oat, in: .capsule)
                                        .padding(.vertical, AppTheme.Spacing.xxs)
                                        .contentShape(.capsule)
                                }
                                .buttonStyle(.pressable)
                                .accessibilityHint(Text("Puts this in your answer box"))
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollClipDisabled()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
            TextField("Write your answer", text: $draft, axis: .vertical)
                .focused(focused)
                .lineLimit(1...4)
                .submitLabel(.send)
                .textInputAutocapitalization(.sentences)
                .font(.title3.weight(.medium))
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.m)
                .padding(.vertical, AppTheme.Spacing.s)
                .frame(minHeight: 52)
                .background(AppTheme.Surface.raised, in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
                        .strokeBorder(focused.wrappedValue ? AppTheme.Accent.boxRed : AppTheme.Line.hairline,
                                      lineWidth: focused.wrappedValue ? AppTheme.Stroke.selected : AppTheme.Stroke.hairline)
                }
                .overlay(alignment: .bottomTrailing) {
                    if count >= WhoSaidIt.maxAnswerLength - 20 {
                        Text("\(WhoSaidIt.maxAnswerLength - count)")
                            .textRole(.badge)
                            .foregroundStyle(count >= WhoSaidIt.maxAnswerLength ? AppTheme.Accent.tomato : AppTheme.Ink.secondary)
                            .contentTransition(.numericText(countsDown: true))
                            .padding(AppTheme.Spacing.xs)
                            .accessibilityLabel(Text("\(WhoSaidIt.maxAnswerLength - count) characters left"))
                            .transition(.opacity)
                    }
                }
                .onSubmit { if !cleaned.isEmpty { onSend() } }
                .accessibilityLabel(Text("Your answer"))
                .accessibilityHint(Text("Up to \(WhoSaidIt.maxAnswerLength) characters"))
            HStack(spacing: AppTheme.Spacing.xs) {
                if !suggestions.isEmpty && !showsIdeas {
                    Button {
                        withAnimation(AppTheme.Motion.setDown) { showsIdeas = true }
                    } label: {
                        Label("Stuck?", systemImage: "lightbulb")
                    }
                    .buttonStyle(.capsuleSecondary)
                    .accessibilityHint(Text("Shows a few example answers you can edit"))
                }
                Button("Skip", action: onSkip)
                    .buttonStyle(.capsuleSecondary)
                    .disabled(isSending)
                    .accessibilityHint(Text("Sit this prompt out. You still guess."))
                Spacer(minLength: 0)
                Button(action: onSend) {
                    if isSending {
                        HStack(spacing: AppTheme.Spacing.xs) { ProgressView(); Text("Send") }
                    } else {
                        Label("Send", systemImage: "paperplane.fill")
                    }
                }
                .buttonStyle(.capsulePrimary)
                .disabled(cleaned.isEmpty || isSending)
            }
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.card)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .animation(AppTheme.Motion.state, value: count >= WhoSaidIt.maxAnswerLength - 20)
        .onChange(of: suggestions) { showsIdeas = false }
        .onChange(of: draft) { _, new in
            // Return sends: the field wraps, so a line break can only come from the Return key.
            if new.contains("\n") {
                draft = AnswerText.limit(new.replacingOccurrences(of: "\n", with: ""))
                if !AnswerText.sanitize(draft).isEmpty && !isSending { onSend() }
                return
            }
            let limited = AnswerText.limit(new)
            if limited != new { draft = limited }
        }
    }
}

/// Top zone: players with points (or "Done"), the phase, what to do now and the countdown. While the keyboard is
/// up the player strip folds away so the prompt stays in view on small phones.
struct WhoSaidItTopBar: View {
    let context: GameViewContext<WhoSaidIt>
    let phaseStart: Date
    let compact: Bool
    /// False while a reveal hasn't shown its writer yet: the points it gave wait.
    let writerShown: Bool
    /// In a Learn walk-through the clock stands still: the lesson waits for the player.
    @Environment(\.gameHints) private var hints

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        let mine = context.player(context.me)?.colorIndex ?? 0
        VStack(spacing: AppTheme.Spacing.xxs) {
            if !compact {
                PlayerStrip(players: context.players, current: nil, badges: badges(view), me: context.me)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            HStack(spacing: AppTheme.Spacing.s) {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    if !compact {
                        SwapText(WhoSaidIt.phaseTitle(view))
                            .textRole(.eyebrow)
                            .lineLimit(1)
                            .padding(.leading, AppTheme.Spacing.xxs)
                    }
                    WhoStatusLine(text: WhoSaidIt.statusLine(view, me, name: context.name),
                                  systemImage: WhoSaidIt.phaseSymbol(view.phase),
                                  emphasised: WhoSaidIt.needsAction(view, me),
                                  tint: Color(buttonPaletteIndex: mine))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if view.phase != .gameOver && view.phaseDuration > 0 {
                    if hints?.lesson != nil {
                        CountdownRing(remaining: view.phaseDuration, total: view.phaseDuration, size: 46)
                    } else {
                        WhoSaidItClock(start: phaseStart, duration: view.phaseDuration)
                            .id(view.phaseSerial)
                    }
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            // On an iPad the status and the clock line up with the cards' column instead of the screen's edges.
            .frame(maxWidth: CGFloat(ScreenLayout.sheetWidth))
        }
        .padding(.top, compact ? AppTheme.Spacing.xs : 0)
        .padding(.bottom, AppTheme.Spacing.xs)
    }

    private func badges(_ view: WhoSaidIt.PublicView) -> [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for player in context.players {
            if let badge = WhoSaidIt.badge(for: player.id, in: view, writerShown: writerShown) { out[player.id] = badge }
        }
        return out
    }
}

/// A `CountdownRing` driven locally from when the phase arrived.
struct WhoSaidItClock: View {
    let start: Date
    let duration: Double
    var size: CGFloat = 46

    var body: some View {
        TimelineView(.periodic(from: start, by: 0.25)) { timeline in
            CountdownRing(remaining: duration - timeline.date.timeIntervalSince(start), total: duration, size: size)
        }
    }
}
#endif
