import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension Sketch: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Sketch>) -> some View {
        SketchView(context: context)
    }
    #endif
}

#if os(iOS)
/// Root screen: timer and scores on top, the paper in the middle, and the drawer's tools or the guess field at the
/// bottom. Keeps this phone's drawing pad (strokes show at once while they stream to the host).
struct SketchView: View {
    let context: GameViewContext<Sketch>
    @State private var pad = SketchPad()
    @State private var confirmingClear = false
    @State private var confirmingGiveUp = false
    /// Choice sent but not answered yet, keyed by the phase serial it was sent in.
    @State private var pendingChoice = PendingAction<Int>()

    private var view: Sketch.PublicView { context.publicView }
    private var me: Sketch.PrivateView { context.privateView }
    private var isDrawing: Bool { view.phase == .drawing && me.isDrawer }
    private var sheet: Sketch.Sheet { Sketch.Sheet(view, me) }
    private var tint: Color { AppTheme.color(for: Sketch.info) }

    var body: some View {
        GameScaffold {
            SketchTopBar(context: context)
        } table: {
            stage
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.vertical, AppTheme.Spacing.xs)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } hand: {
            bottom
        }
        .animation(.smooth(duration: 0.35), value: view.phase)
        .onChange(of: view.phaseSerial) { _, _ in
            pad.reset()
            pendingChoice.clear()
        }
        .onChange(of: context.updateCount) { _, _ in pad.reconcile(with: sheet) }
        .onChange(of: context.lastError) { _, error in
            if error != nil { pad.dropUnconfirmed(page: sheet) }
        }
        .releasesPending($pendingChoice, error: context.lastError)
        .confirmationDialog("Clear the whole page?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                if pad.clear(page: sheet) { context.send(.clear) }
            }
        }
        .confirmationDialog("Give up and show the word?", isPresented: $confirmingGiveUp, titleVisibility: .visible) {
            Button("Show the word", role: .destructive) { context.send(.giveUp) }
        } message: {
            Text("Nobody scores for this round.")
        }
    }

    // MARK: Stages

    @ViewBuilder
    private var stage: some View {
        switch view.phase {
        case .choosing:
            if me.isDrawer {
                SketchChoiceStage(options: me.options, tint: tint, disabled: pendingChoice.isPending(at: view.phaseSerial)) { index in
                    guard pendingChoice.begin(at: view.phaseSerial) else { return }
                    context.send(.choose(index))
                }
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else {
                SketchWaitingStage(drawer: view.drawer.flatMap(context.player))
                    .transition(.opacity)
            }
        case .drawing:
            drawingStage
                .transition(.opacity)
        case .reveal, .gameOver:
            // Scrolls when a big table's points list doesn't fit (iPhone SE with eight players).
            ScrollView {
                SketchRevealStage(context: context)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .transition(.opacity.combined(with: .scale(scale: 1.03)))
        }
    }

    private var drawingStage: some View {
        VStack(spacing: 8) {
            SketchWordLine(view: view, me: me)
            if isDrawing {
                SketchDrawingSurface(strokes: pad.strokes(sheet), canDraw: view.inkLeft > 0,
                                     onBegin: begin, onMove: move, onEnd: end)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Your drawing"))
                    .accessibilityValue(Text("\(pad.strokes(sheet).count) lines"))
                    .accessibilityHint(Text("Draw with one finger. VoiceOver users can describe the word out loud instead."))
            } else {
                SketchPaper(strokes: sheet.strokes)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(view.drawer.map { "\(context.name($0))'s drawing" } ?? "The drawing"))
                    .accessibilityValue(Text("\(sheet.strokes.count) lines"))
            }
            SketchFeed(entries: view.feed, name: context.name)
        }
    }

    // MARK: Bottom

    @ViewBuilder
    private var bottom: some View {
        if view.phase == .reveal {
            SketchNextBar(context: context)
        } else if view.phase == .drawing {
            if me.isDrawer {
                VStack(spacing: 10) {
                    SketchToolbar(pad: $pad, inkLeft: view.inkLeft, canUndo: !pad.strokes(sheet).isEmpty,
                                  onUndo: undo, onClear: { confirmingClear = true }, onGiveUp: { confirmingGiveUp = true })
                    SketchAwardRow(context: context)
                }
                .padding(AppTheme.Spacing.s)
                .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
                .padding(.horizontal, AppTheme.Spacing.xs)
                .padding(.bottom, 4)
            } else if !me.hasSolved {
                SketchGuessBar(context: context)
            }
        }
    }

    // MARK: Drawing

    private func begin(_ point: SketchPoint) {
        guard isDrawing, view.inkLeft > 0 else { return }
        context.send(.ink(pad.begin(at: point, page: sheet, now: .now)))
    }

    private func move(_ point: SketchPoint) {
        for chunk in pad.move(to: point, now: .now) { context.send(.ink(chunk)) }
    }

    private func end() {
        for chunk in pad.end(now: .now) { context.send(.ink(chunk)) }
    }

    private func undo() {
        if let id = pad.undo(page: sheet) { context.send(.undo(strokeID: id)) }
    }
}

// MARK: - Top bar

/// Round, status and timer, then every player's score.
struct SketchTopBar: View {
    let context: GameViewContext<Sketch>

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(SketchPresentation.roundLabel(view))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    SwapText(SketchPresentation.status(view, me: context.me, isDrawer: me.isDrawer,
                                                       hasSolved: me.hasSolved, name: context.name))
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .fontDesign(.rounded)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                if view.phase != .gameOver {
                    SketchClock(secondsLeft: view.secondsLeft, total: view.phaseDuration, serial: view.phaseSerial)
                }
            }
            .padding(.horizontal, 16)
            SketchScoreRow(context: context)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.top, 6)
    }
}

/// A `CountdownRing` that runs smoothly between the host's whole-second updates.
struct SketchClock: View {
    let secondsLeft: Int
    let total: Int
    let serial: Int
    @State private var anchor = Date()

    var body: some View {
        TimelineView(.periodic(from: anchor, by: 0.25)) { timeline in
            let since = timeline.date.timeIntervalSince(anchor)
            let remaining = max(Double(secondsLeft) - 1, Double(secondsLeft) - since)
            CountdownRing(remaining: max(0, remaining), total: Double(max(1, total)), size: 44,
                          tint: AppTheme.color(for: Sketch.info))
        }
        .onChange(of: secondsLeft) { _, _ in anchor = .now }
        .onChange(of: serial) { _, _ in anchor = .now }
    }
}

/// Every player's avatar and score; a pencil marks the drawer and a tick marks who has got it.
struct SketchScoreRow: View {
    let context: GameViewContext<Sketch>

    var body: some View {
        let view = context.publicView
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(view.seats, id: \.self) { id in
                    if let player = context.player(id) {
                        chip(player, view: view)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(minWidth: 0)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func chip(_ player: PlayerInfo, view: Sketch.PublicView) -> some View {
        let isDrawer = view.drawer == player.id
        let solved = view.solved.contains(player.id)
        let departed = view.departed.contains(player.id)
        let score = view.scores[player.id] ?? 0
        return VStack(spacing: 2) {
            PlayerAvatarView(player: player, size: 34, isHighlighted: isDrawer && view.phase != .gameOver)
                .overlay(alignment: .topTrailing) {
                    if isDrawer && view.phase != .gameOver {
                        badge("pencil", Color(buttonPaletteIndex: 5))
                    } else if solved {
                        badge("checkmark", Color(buttonPaletteIndex: 2))
                    }
                }
            Text(player.id == context.me ? "You" : player.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .frame(maxWidth: 58)
            Text("\(score)")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(score)))
        }
        .fontDesign(.rounded)
        .opacity(departed ? 0.4 : 1)
        .animation(.snappy, value: score)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label(player, isDrawer: isDrawer, solved: solved, departed: departed, score: score)))
    }

    private func badge(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.readableLabel(on: color))
            .frame(width: 16, height: 16)
            .background(color, in: .circle)
            .offset(x: 4, y: -4)
            .transition(.scale.combined(with: .opacity))
    }

    private func label(_ player: PlayerInfo, isDrawer: Bool, solved: Bool, departed: Bool, score: Int) -> String {
        var parts = [player.id == context.me ? "\(player.name), you" : player.name, "\(score) points"]
        if isDrawer { parts.append("drawing") }
        if solved { parts.append("got it") }
        if departed { parts.append("left the game") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - Stages

/// The drawer's three words, easy to hard.
struct SketchChoiceStage: View {
    let options: [Sketch.WordOption]
    let tint: Color
    let disabled: Bool
    let choose: (Int) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "hand.draw.fill")
                .font(.system(size: 56))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: options.first?.word)
                .padding(.top, 8)
                .accessibilityHidden(true)
            Text("Pick a word to draw. Only you can see these.")
                .font(.body.weight(.medium))
                .multilineTextAlignment(.center)
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button {
                    choose(index)
                } label: {
                    VStack(spacing: 4) {
                        Text(option.word.capitalized)
                            .font(.title.weight(.heavy))
                        Text(option.tier.bonus > 0 ? "\(option.tier.title): \(option.tier.bonus) bonus points" : option.tier.title)
                            .font(.subheadline.weight(.semibold))
                            .opacity(0.85)
                    }
                    .padding(.vertical, 10)
                }
                .buttonStyle(.bigPrimary(tint: tierColor(option.tier)))
                .disabled(disabled)
                .accessibilityLabel(Text("\(option.word), \(option.tier.title)"))
            }
        }
        .frame(maxWidth: 420)
        // Centered in the table (which is top-aligned for the canvas) rather than huddled under the header.
        .frame(maxHeight: .infinity)
        .padding(.bottom, 24)
    }

    private func tierColor(_ tier: SketchTier) -> Color {
        switch tier {
        case .easy: return Color(buttonPaletteIndex: 2)
        case .medium: return Color(buttonPaletteIndex: 1)
        case .hard: return Color(buttonPaletteIndex: 4)
        }
    }
}

/// Everyone else while the drawer picks.
struct SketchWaitingStage: View {
    let drawer: PlayerInfo?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 12)
            if let drawer {
                PlayerAvatarView(player: drawer, size: 84, isHighlighted: true)
            }
            Image(systemName: "pencil.and.scribble")
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
                .symbolEffect(.wiggle, options: .repeat(.periodic(delay: 1.2)), isActive: !reduceMotion)
                .accessibilityHidden(true)
            Text("Get ready to guess!")
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            Text("Get ready to shout it out. \(drawer?.name ?? "The drawer") taps whoever says it first, or you can type a guess.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer(minLength: 12)
        }
        .fontDesign(.rounded)
        .padding(AppTheme.Spacing.l)
        .frame(maxWidth: .infinity)
        .background(tint.opacity(0.10), in: .rect(cornerRadius: AppTheme.Radius.card))
    }

    private var tint: Color { drawer.map { Color(player: $0) } ?? AppTheme.color(for: Sketch.info) }
}

/// Above the paper: the drawer's word, the word for someone who has got it, or blanks with hints.
struct SketchWordLine: View {
    let view: Sketch.PublicView
    let me: Sketch.PrivateView

    var body: some View {
        Group {
            if let word = me.word {
                HStack(spacing: 6) {
                    Text(me.isDrawer ? "Draw:" : "Got it:")
                        .foregroundStyle(.secondary)
                    Text(word.uppercased())
                        .fontWeight(.heavy)
                        .tracking(1.5)
                }
                .accessibilityElement(children: .combine)
            } else if let pattern = view.pattern {
                Text(SketchPresentation.spacedPattern(pattern))
                    .font(.title3.monospaced().weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel(Text(SketchPresentation.spokenPattern(pattern)))
            }
        }
        .font(.title3)
        .fontDesign(.rounded)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy, value: view.pattern)
    }
}

/// The latest guesses and who got it, newest first.
struct SketchFeed: View {
    let entries: [Sketch.FeedEntry]
    let name: (PlayerID) -> String

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(entries.reversed()) { entry in
                    Text(SketchPresentation.feedLine(entry, name: name))
                        .font(.footnote.weight(.semibold))
                        .fontDesign(.rounded)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(color(entry.kind).opacity(0.18), in: .capsule)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 30)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.snappy, value: entries.last?.serial)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(entries.isEmpty ? "No guesses yet" : entries.reversed().map { SketchPresentation.feedLine($0, name: name) }.joined(separator: ". ")))
    }

    private func color(_ kind: Sketch.FeedKind) -> Color {
        switch kind {
        case .guess: return .secondary
        case .close: return Color(paletteIndex: 3)
        case .correct, .award: return Color(paletteIndex: 2)
        case .revoke: return Color(paletteIndex: 0)
        }
    }
}

/// The word, the drawing and the points of the round that just ended. The word lands first with a little pop
/// (the moment everyone reacts on the call), then the drawing, then who scored.
struct SketchRevealStage: View {
    let context: GameViewContext<Sketch>
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        VStack(spacing: AppTheme.Spacing.s) {
            if let summary = view.summary {
                VStack(spacing: 2) {
                    Text("\(context.name(summary.drawer)) drew")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(summary.word.uppercased())
                        .font(.largeTitle.weight(.heavy))
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .scaleEffect(step >= 1 || reduceMotion ? 1 : 0.6)
                        .opacity(step >= 1 ? 1 : 0)
                    if let note = summary.note {
                        Text(note)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .fontDesign(.rounded)
                .accessibilityElement(children: .combine)
                SketchPaper(strokes: Sketch.Sheet(view, context.privateView).strokes)
                    .frame(maxWidth: 260)
                    .accessibilityLabel(Text("The finished drawing"))
                let lines = SketchPresentation.revealLines(summary, name: context.name)
                Group {
                    if lines.isEmpty {
                        Text("Nobody got it this time")
                            .font(.headline)
                            .fontDesign(.rounded)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(spacing: AppTheme.Spacing.xs) {
                            ForEach(lines, id: \.player) { line in
                                HStack(spacing: 10) {
                                    if let player = context.player(line.player) {
                                        PlayerAvatarView(player: player, size: 26)
                                    }
                                    Text(context.name(line.player)).fontWeight(.semibold)
                                    Text(line.text).foregroundStyle(.secondary)
                                    Spacer()
                                    Text("+\(line.points)").fontWeight(.heavy).monospacedDigit()
                                }
                                .font(.subheadline)
                                .fontDesign(.rounded)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(AppTheme.Spacing.s)
                        .background(AppTheme.color(for: Sketch.info).opacity(0.10),
                                    in: .rect(cornerRadius: AppTheme.Radius.card))
                    }
                }
                .opacity(step >= 2 ? 1 : 0)
                .offset(y: step >= 2 || reduceMotion ? 0 : 12)
            } else {
                Text(view.phase == .gameOver ? "Game over" : "Round over")
                    .font(.title2.bold())
                    .fontDesign(.rounded)
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: step) { _, new in new == 1 }
        .task(id: view.phaseSerial) {
            step = 0
            withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { step = 1 }
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(450)) }
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { step = 2 }
        }
    }
}

/// Next, pinned to the bottom during the reveal; once tapped it names who the table is waiting for.
struct SketchNextBar: View {
    let context: GameViewContext<Sketch>

    var body: some View {
        let view = context.publicView
        let waiting = view.seats.filter { !view.departed.contains($0) && !view.ready.contains($0) }
        let done = view.ready.contains(context.me)
        Button {
            context.send(.next)
        } label: {
            if done {
                SwapText(SketchPresentation.waitingLine(waiting.filter { $0 != context.me }, name: context.name))
            } else {
                Label("Next", systemImage: "arrow.right")
            }
        }
        .buttonStyle(.bigPrimary(tint: AppTheme.buttonColor(for: Sketch.info)))
        .disabled(done)
        .accessibilityHint(Text("The next round starts when everyone is ready"))
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.bottom, 4)
    }
}

// MARK: - Bottom panels

/// The drawer's "They got it!" buttons: tap whoever said the word on the call; tap again to take it back.
struct SketchAwardRow: View {
    let context: GameViewContext<Sketch>
    @State private var revoking: PlayerID?

    var body: some View {
        let view = context.publicView
        let guessers = view.seats.filter { $0 != view.drawer && !view.departed.contains($0) }
        VStack(alignment: .leading, spacing: 6) {
            Text("Someone said it? Tap their name")
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(guessers, id: \.self) { id in
                        let solved = view.solved.contains(id)
                        Button {
                            if solved { revoking = id } else { context.send(.award(id)) }
                        } label: {
                            HStack(spacing: 6) {
                                if let player = context.player(id) {
                                    PlayerAvatarView(player: player, size: 26)
                                }
                                Text(context.name(id))
                                    .lineLimit(1)
                                if solved {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(Color(paletteIndex: 2))
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel(Text(solved ? "\(context.name(id)) got it" : "\(context.name(id)) said it"))
                        .accessibilityHint(Text(solved ? "Double tap to take the point back" : "Double tap to give them the point"))
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
        .confirmationDialog("Take \(revoking.map(context.name) ?? "their") point back?",
                            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible) {
            Button("Take it back", role: .destructive) {
                if let id = revoking { context.send(.revoke(id)) }
                revoking = nil
            }
        }
    }
}

/// The guess field, with a private "So close!" when a typed guess is nearly right.
struct SketchGuessBar: View {
    let context: GameViewContext<Sketch>
    @State private var text = ""
    @State private var bubble: Sketch.GuessFeedback?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            if let bubble {
                Text(SketchPresentation.feedbackText(bubble.match))
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(bubble.match == .close ? Color.black : Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(bubble.match == .close ? Color(paletteIndex: 3) : Color.secondary.opacity(0.18), in: .capsule)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
            HStack(spacing: 8) {
                TextField("Type a guess, or just say it", text: $text)
                    .focused($focused)
                    .submitLabel(.send)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.body.weight(.medium))
                    .fontDesign(.rounded)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .onSubmit(send)
                    .onChange(of: text) { _, new in
                        if new.count > Sketch.Rules.guessLength { text = String(new.prefix(Sketch.Rules.guessLength)) }
                    }
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.glassProminent)
                .tint(AppTheme.color(for: Sketch.info))
                .disabled(GuessMatcher.normalise(text).isEmpty)
                .accessibilityLabel(Text("Send guess"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .animation(.snappy, value: bubble)
        .onChange(of: context.privateView.feedback) { _, new in
            if let new, new.match != .correct { bubble = new }
        }
        .task(id: bubble) {
            guard bubble != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            bubble = nil
        }
    }

    private func send() {
        let guess = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !GuessMatcher.normalise(guess).isEmpty else { return }
        context.send(.guess(guess))
        text = ""
        focused = true
    }
}
#endif
