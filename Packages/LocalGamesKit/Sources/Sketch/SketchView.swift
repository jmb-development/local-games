import GameCore
import AppUI
#if os(iOS)
import SwiftUI
#endif

extension Sketch: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Sketch>) -> some View {
        // Portrait (the default) said out loud so that on an iPad the game gets its column (`gameOrientation`).
        SketchView(context: context)
            .gameOrientation(.portrait)
    }
    #endif
}

#if os(iOS)
/// The drawer's pad in a plain (not observable) class. The finger adds points to it on every frame, and none of
/// that may re-render the screen; `SketchView.revision` is bumped instead when the page it shows changes (a line
/// ends, an undo, a clear, the host's copy arriving).
@MainActor
final class SketchPadBox {
    var pad = SketchPad()
}

/// Root screen: whose turn and the clock on top, a sketch pad on the kitchen table in the middle, and the
/// drawer's tray or the guess field at the bottom.
struct SketchView: View {
    let context: GameViewContext<Sketch>
    @State private var box = SketchPadBox()
    /// Bumped whenever `box.pad` changes what the page shows.
    @State private var revision = 0
    @State private var ink: SketchInk = .black
    @State private var brush: SketchBrush = .medium
    @State private var erasing = false
    @State private var confirmingClear = false
    @State private var confirmingGiveUp = false
    /// Choice sent but not answered yet, keyed by the phase serial it was sent in.
    @State private var pendingChoice = PendingAction<Int>()
    /// The table area's size, for the reveal's drawing on a big screen (`SketchLayout.revealPaperSide`).
    @State private var tableSize: CGSize = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// First-time hints (drawing, Said it), on this phone's first match only.
    @Environment(\.gameHints) private var hints

    /// A two-line hint's height, growing with the text size as it does (up to the first accessibility size, where it
    /// takes three lines: 110).
    @ScaledMetric(relativeTo: .subheadline) private var hintHeight: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var textSize

    private var drawerHintUp: Bool { isDrawing && hints?.isLesson != true && hints?.current != nil }
    private var view: Sketch.PublicView { context.publicView }
    private var me: Sketch.PrivateView { context.privateView }
    private var isDrawing: Bool { view.phase == .drawing && me.isDrawer }
    private var sheet: Sketch.Sheet { Sketch.Sheet(view, me) }

    var body: some View {
        let _ = revision
        GameScaffold {
            SketchTopBar(context: context)
        } table: {
            // The page is square and fits the stage: on an iPad the wider cap lets it fill most of the screen
            // (phones never reach it). See `SketchLayout.stageMaxWidth`.
            stage
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.vertical, AppTheme.Spacing.s)
                .frame(maxWidth: CGFloat(SketchLayout.stageMaxWidth))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { tableSize = $0 }
                .background { SketchTableBackground() }
        } hand: {
            bottom
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.screen, reduceMotion: reduceMotion), value: view.phase)
        .onChange(of: view.phaseSerial) { _, _ in
            box.pad.reset()
            pendingChoice.clear()
            erasing = false
            revision += 1
        }
        .onChange(of: context.updateCount) { _, _ in
            guard me.isDrawer else { return }
            box.pad.reconcile(with: sheet)
            revision += 1
        }
        .onChange(of: context.lastError) { _, error in
            guard error != nil, me.isDrawer else { return }
            box.pad.dropUnconfirmed(page: sheet)
            revision += 1
        }
        .releasesPending($pendingChoice, error: context.lastError)
        // First-time hints on my first turn to draw: draw, then who said it (in that order).
        .onChange(of: isDrawing, initial: true) { _, drawing in
            hints?.cue(GameHintCatalog.ID.draw, drawing)
            hints?.cue(GameHintCatalog.ID.award, drawing)
        }
        .confirmationDialog("Clear the whole page?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) {
                if box.pad.clear(page: sheet) {
                    context.send(.clear)
                    revision += 1
                }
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
                SketchChoiceStage(options: me.options, disabled: pendingChoice.isPending(at: view.phaseSerial)) { index in
                    guard pendingChoice.begin(at: view.phaseSerial) else { return }
                    context.send(.choose(index))
                }
                .transition(.opacity)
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
                SketchRevealStage(context: context,
                                  paperSide: CGFloat(SketchLayout.revealPaperSide(tableWidth: Double(tableSize.width),
                                                                                  tableHeight: Double(tableSize.height))))
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var drawingStage: some View {
        let page = self.sheet
        VStack(spacing: AppTheme.Spacing.s) {
            if isDrawing {
                let shown = box.pad.strokes(page)
                let current = box.pad.current
                SketchDrawingSurface(strokes: shown.filter { $0.id != current },
                                     ink: erasing ? .eraser : ink, brush: brush, canDraw: view.inkLeft > 0,
                                     onBegin: begin, onMove: move, onEnd: end)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Your drawing"))
                    .accessibilityValue(Text("\(shown.count) lines"))
                    .accessibilityHint(Text("Draw with one finger. VoiceOver users can describe the word out loud instead."))
            } else {
                SketchPaper(strokes: page.strokes, liveStrokeID: page.liveStrokeID)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(view.drawer.map { "\(context.name($0))'s drawing" } ?? "The drawing"))
                    .accessibilityValue(Text("\(page.strokes.count) lines"))
            }
            // The drawer's first-time hint stands on the tray, where the guesses are: they rise over the paper's edge
            // meanwhile, and let the pen through.
            SketchFeed(entries: view.feed, name: context.name)
                .offset(y: drawerHintUp ? -(textSize.isAccessibilitySize ? 110 : hintHeight) : 0)
                .allowsHitTesting(!drawerHintUp)
                .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion), value: drawerHintUp)
        }
    }

    // MARK: Bottom

    @ViewBuilder
    private var bottom: some View {
        // Each bar keeps to a readable column on an iPad (no change on a phone, which is narrower), so the
        // colours, the guess field and Next don't stretch across a 1000 pt screen.
        if view.phase == .reveal {
            SketchNextBar(context: context)
                .readableColumn()
        } else if view.phase == .drawing {
            if me.isDrawer {
                VStack(spacing: AppTheme.Spacing.xs) {
                    SketchToolbar(ink: $ink, brush: $brush, erasing: $erasing, inkLeft: view.inkLeft,
                                  canUndo: !box.pad.strokes(sheet).isEmpty,
                                  onUndo: undo, onClear: { confirmingClear = true }, onGiveUp: { confirmingGiveUp = true })
                    SketchAwardRow(context: context)
                }
                .padding(10)
                .cardSurface(radius: AppTheme.Radius.card)
                // First-time hints stand on top of the drawer's tray (the word is up top: never cover it).
                .gameHintSlot(.above)
                .padding(.horizontal, AppTheme.Spacing.xs)
                .padding(.top, AppTheme.Spacing.xs)
                .padding(.bottom, AppTheme.Spacing.xxs)
                .readableColumn()
            } else if me.hasSolved {
                SketchSolvedBar()
                    .readableColumn()
                    .lessonHintSlot(.above)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                SketchGuessBar(context: context)
                    .readableColumn()
                    .lessonHintSlot(.above)
                    .transition(.opacity)
            }
        }
    }

    // MARK: Drawing

    private func begin(_ point: SketchPoint) -> Bool {
        guard isDrawing, view.inkLeft > 0 else { return false }
        box.pad.ink = ink
        box.pad.brush = brush
        box.pad.erasing = erasing
        context.send(.ink(box.pad.begin(at: point, page: sheet, now: .now)))
        hints?.complete(GameHintCatalog.ID.draw)
        return true
    }

    private func move(_ point: SketchPoint) {
        for chunk in box.pad.move(to: point, now: .now) { context.send(.ink(chunk)) }
    }

    private func end() {
        for chunk in box.pad.end(now: .now) { context.send(.ink(chunk)) }
        revision += 1
    }

    private func undo() {
        if let id = box.pad.undo(page: sheet) {
            context.send(.undo(strokeID: id))
            revision += 1
        }
    }
}

// MARK: - Top bar

/// Whose turn it is and what to do, the clock, then every player's score.
struct SketchTopBar: View {
    let context: GameViewContext<Sketch>

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        let myTurn = me.isDrawer && (view.phase == .choosing || view.phase == .drawing)
        let mine = context.player(context.me)?.colorIndex ?? 0
        let status = SketchPresentation.status(view, me: context.me, isDrawer: me.isDrawer,
                                               hasSolved: me.hasSolved, name: context.name)
        VStack(spacing: AppTheme.Spacing.xs) {
            HStack(alignment: .center, spacing: AppTheme.Spacing.s) {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.xxs) {
                    // While drawing, the plate holds the word (or its letter boxes) and the line above it says
                    // what to do; otherwise the round number sits above the status.
                    SwapText(view.phase == .drawing ? status : SketchPresentation.roundLabel(view))
                        .textRole(.eyebrow)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.leading, AppTheme.Spacing.xxs)
                    if view.phase == .drawing {
                        SketchWordLine(view: view, me: me, tint: Color(buttonPaletteIndex: mine))
                    } else {
                        SketchStatusLine(text: status, systemImage: symbol(view, me), emphasised: myTurn,
                                         tint: Color(buttonPaletteIndex: mine))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if view.phase != .gameOver {
                    SketchClock(secondsLeft: view.secondsLeft, total: view.phaseDuration, serial: view.phaseSerial)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            // On an iPad the status and the clock line up with the paper's edges instead of the screen's.
            .frame(maxWidth: CGFloat(SketchLayout.stageMaxWidth))
            SketchScoreRow(context: context)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.top, AppTheme.Spacing.xxs)
        .padding(.bottom, AppTheme.Spacing.xs)
    }

    private func symbol(_ view: Sketch.PublicView, _ me: Sketch.PrivateView) -> String {
        switch view.phase {
        case .choosing: return me.isDrawer ? "hand.point.down.fill" : "hourglass"
        case .drawing:
            if me.isDrawer { return "pencil.tip" }
            return me.hasSolved ? "checkmark.circle.fill" : "bubble.left.fill"
        case .reveal: return "bubble.left.and.bubble.right.fill"
        case .gameOver: return "flag.checkered"
        }
    }
}

/// The status on solid crockery: cream with ink, or painted in my deep colour when it is my turn to draw.
struct SketchStatusLine: View {
    let text: String
    let systemImage: String
    let emphasised: Bool
    let tint: Color
    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage)
                .symbolEffect(.bounce, value: emphasised)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(emphasised ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 44)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous), tint: emphasised ? tint : nil)
        .animation(AppTheme.Motion.state, value: emphasised)
        .sensoryFeedback(.impact(weight: .light), trigger: emphasised) { _, new in new }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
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
            CountdownRing(remaining: max(0, remaining), total: Double(max(1, total)), size: 48)
        }
        .onChange(of: secondsLeft) { _, _ in anchor = .now }
        .onChange(of: serial) { _, _ in anchor = .now }
    }
}

/// Every player's avatar and score: the drawer has the butter ring and a pencil, whoever has got it a tick.
struct SketchScoreRow: View {
    let context: GameViewContext<Sketch>

    var body: some View {
        let view = context.publicView
        ViewThatFits(in: .horizontal) {
            row(view).frame(maxWidth: .infinity)
            ScrollView(.horizontal) { row(view) }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
        }
    }

    private func row(_ view: Sketch.PublicView) -> some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
            ForEach(view.seats, id: \.self) { id in
                if let player = context.player(id) {
                    chip(player, view: view)
                }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.vertical, AppTheme.Spacing.xxs)
    }

    private func chip(_ player: PlayerInfo, view: Sketch.PublicView) -> some View {
        let isDrawer = view.drawer == player.id && view.phase != .gameOver
        let solved = view.solved.contains(player.id)
        let departed = view.departed.contains(player.id)
        let score = view.scores[player.id] ?? 0
        return VStack(spacing: 2) {
            PlayerAvatarView(player: player, size: 32, isHighlighted: isDrawer)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 32)
                .overlay(alignment: .topTrailing) {
                    if isDrawer {
                        badge("pencil", fill: AppTheme.Accent.butter, label: AppTheme.Label.onButter)
                    } else if solved {
                        badge("checkmark", fill: AppTheme.Accent.sage, label: AppTheme.Label.onSage)
                    }
                }
                .scaleEffect(isDrawer ? 1.06 : 1)
            Text(player.id == context.me ? "You" : player.name)
                .font(.caption.weight(isDrawer ? .bold : .medium))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .frame(maxWidth: 64)
            Text("\(score)")
                .textRole(.badge)
                .foregroundStyle(AppTheme.Ink.primary)
                .contentTransition(.numericText(value: Double(score)))
                .padding(.horizontal, AppTheme.Spacing.xs)
                .padding(.vertical, 1)
                .background(AppTheme.Surface.oat, in: .capsule)
                .overlay { Capsule().strokeBorder(Color(adaptivePaletteIndex: player.colorIndex).opacity(0.55), lineWidth: 1) }
        }
        .opacity(departed ? 0.4 : 1)
        .animation(AppTheme.Motion.setDown, value: score)
        .animation(AppTheme.Motion.setDown, value: solved)
        .animation(AppTheme.Motion.state, value: isDrawer)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label(player, isDrawer: isDrawer, solved: solved, departed: departed, score: score)))
    }

    private func badge(_ symbol: String, fill: Color, label: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(label)
            .frame(width: 17, height: 17)
            .background(fill, in: .circle)
            .overlay { Circle().strokeBorder(AppTheme.Surface.card, lineWidth: 1.5) }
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

// MARK: - Bottom panels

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
        .buttonStyle(.bigPrimary)
        .disabled(done)
        .accessibilityHint(Text("The next round starts when everyone is ready"))
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.top, AppTheme.Spacing.xs)
        .padding(.bottom, AppTheme.Spacing.xxs)
    }
}

/// The drawer's "they said it" buttons: tap whoever said the word on the call; tap again to take it back.
struct SketchAwardRow: View {
    let context: GameViewContext<Sketch>
    @State private var revoking: PlayerID?
    @Environment(\.gameHints) private var hints

    var body: some View {
        let view = context.publicView
        let guessers = view.seats.filter { $0 != view.drawer && !view.departed.contains($0) }
        HStack(spacing: AppTheme.Spacing.xs) {
            Text("Said it")
                .textRole(.eyebrow)
                .fixedSize()
                .accessibilityHidden(true)
            ScrollView(.horizontal) {
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(guessers, id: \.self) { id in
                        let solved = view.solved.contains(id)
                        Button {
                            if solved {
                                revoking = id
                            } else {
                                hints?.complete(GameHintCatalog.ID.award)
                                context.send(.award(id))
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if let player = context.player(id) {
                                    PlayerAvatarView(player: player, size: 28)
                                }
                                Text(context.name(id))
                                    .lineLimit(1)
                                if solved {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.heavy))
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .font(.subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(solved ? AppTheme.Label.onSage : AppTheme.Ink.primary)
                            .padding(.leading, AppTheme.Spacing.xxs)
                            .padding(.trailing, AppTheme.Spacing.s)
                            .frame(minHeight: 40)
                            .background(solved ? AppTheme.Accent.sage : AppTheme.Surface.oat, in: .capsule)
                            .padding(.vertical, 2)
                            .contentShape(.capsule)
                        }
                        .buttonStyle(.pressable)
                        .animation(AppTheme.Motion.setDown, value: solved)
                        .accessibilityLabel(Text(solved ? "\(context.name(id)) got it" : "\(context.name(id)) said it"))
                        .accessibilityHint(Text(solved ? "Double tap to take the point back"
                                                : "Someone said the word out loud? Double tap to give them the point"))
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

/// After I got the word: a sage note in place of the guess field.
struct SketchSolvedBar: View {
    @State private var landed = false

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: "checkmark.circle.fill")
                .symbolEffect(.bounce, value: landed)
            Text("You got it. Watch the others guess.")
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Label.onSage)
        .padding(.horizontal, AppTheme.Spacing.l)
        .frame(maxWidth: .infinity, minHeight: 52)
        .hudSolid(in: Capsule(), tint: AppTheme.Accent.sage)
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.top, AppTheme.Spacing.xs)
        .padding(.bottom, AppTheme.Spacing.xxs)
        .onAppear { landed = true }
        .accessibilityElement(children: .combine)
    }
}

/// The guess field, with a private "So close" when a typed guess is nearly right.
struct SketchGuessBar: View {
    let context: GameViewContext<Sketch>
    @State private var text = ""
    @State private var bubble: Sketch.GuessFeedback?
    @FocusState private var focused: Bool

    var body: some View {
        let canSend = !GuessMatcher.normalise(text).isEmpty
        HStack(spacing: AppTheme.Spacing.xs) {
            TextField("Type a guess, or say it out loud", text: $text)
                .focused($focused)
                .submitLabel(.send)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.body.weight(.medium))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.m)
                .frame(minHeight: 50)
                .background(AppTheme.Surface.card, in: .capsule)
                .overlay {
                    Capsule().strokeBorder(focused ? AppTheme.Accent.boxRed : AppTheme.Line.hairline,
                                           lineWidth: focused ? AppTheme.Stroke.selected : AppTheme.Stroke.hairline)
                }
                .elevation(.resting)
                .onSubmit(send)
                .onChange(of: text) { _, new in
                    if new.count > Sketch.Rules.guessLength { text = String(new.prefix(Sketch.Rules.guessLength)) }
                }
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(canSend ? AppTheme.Label.onBoxRed : AppTheme.Ink.tertiary)
                    .frame(width: 50, height: 50)
                    .background(canSend ? AppTheme.Accent.boxRed : AppTheme.Surface.oat, in: .circle)
                    .contentShape(.circle)
            }
            .buttonStyle(.pressable)
            .disabled(!canSend)
            .accessibilityLabel(Text("Send guess"))
        }
        // The answer to a typed guess floats just above the field, over the table, so the paper never jumps.
        .overlay(alignment: .top) {
            if let bubble {
                let close = bubble.match == .close
                Text(SketchPresentation.feedbackText(bubble.match))
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(close ? AppTheme.Label.onButter : AppTheme.Ink.primary)
                    .padding(.horizontal, AppTheme.Spacing.m)
                    .frame(minHeight: 32)
                    .hudSolid(in: Capsule(), tint: close ? AppTheme.Accent.butter : nil)
                    .offset(y: -42)
                    .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.top, AppTheme.Spacing.xs)
        .padding(.bottom, 6)
        .animation(AppTheme.Motion.setDown, value: bubble)
        .animation(AppTheme.Motion.state, value: canSend)
        .animation(AppTheme.Motion.state, value: focused)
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
