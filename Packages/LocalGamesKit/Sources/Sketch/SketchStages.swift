#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// The stages that sit on the kitchen table in the middle of the Sketch screen. Text never sits on the wood
// itself: it is on a crockery plate or on paper.

// MARK: - Choosing

/// The drawer's three words, dealt onto the table as index cards, easy to hard.
struct SketchChoiceStage: View {
    let options: [Sketch.WordOption]
    let disabled: Bool
    let choose: (Int) -> Void
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            SketchPlate {
                VStack(spacing: AppTheme.Spacing.xxs) {
                    Text("Pick a word to draw")
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                    Text("Only you can see these. Harder words score more.")
                        .textRole(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                Button {
                    choose(index)
                } label: {
                    SketchWordCard(option: option)
                }
                .buttonStyle(.pressable)
                .disabled(disabled)
                .rotationEffect(.degrees(reduceMotion ? 0 : [-1.2, 0.8, -0.5][index % 3]))
                .opacity(landed ? 1 : 0)
                .offset(y: landed || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
                .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                    .delay(reduceMotion ? 0 : Double(index) * 0.06), value: landed)
                .accessibilityLabel(Text("\(option.word), \(option.tier.title)"
                                         + (option.tier.bonus > 0 ? ", \(option.tier.bonus) bonus points" : "")))
            }
        }
        .frame(maxWidth: 420)
        // Centred on the table (which is top-aligned for the paper) rather than huddled under the header.
        .frame(maxHeight: .infinity)
        .padding(.bottom, AppTheme.Spacing.l)
        .onAppear { landed = true }
    }
}

/// One word on an index card: the tier, the word, its difficulty as dots and the bonus. Paper, so it stays
/// cream with dark ink in dark mode too.
struct SketchWordCard: View {
    let option: Sketch.WordOption

    var body: some View {
        let dots = SketchPresentation.difficultyDots(option.tier)
        HStack(spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(option.tier.title)
                    .textRole(.eyebrow)
                Text(option.word.capitalized)
                    .font(.title2.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Spacer(minLength: AppTheme.Spacing.xs)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { k in
                        Circle()
                            .fill(k < dots ? AppTheme.Ink.primary : Color.clear)
                            .overlay { Circle().strokeBorder(AppTheme.Ink.primary.opacity(0.5), lineWidth: 1) }
                            .frame(width: 8, height: 8)
                    }
                }
                if option.tier.bonus > 0 {
                    Text("+\(option.tier.bonus)")
                        .textRole(.badge)
                        .foregroundStyle(AppTheme.Label.onButter)
                        .padding(.horizontal, AppTheme.Spacing.xs)
                        .padding(.vertical, 2)
                        .background(AppTheme.Accent.butter, in: .capsule)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, minHeight: 72)
        .background(SketchLook.paper.color, in: .rect(cornerRadius: SketchLook.paperRadius + 3, style: .continuous))
        .overlay(alignment: .top) {
            // An index card's ruled header line.
            Rectangle()
                .fill(AppTheme.Accent.boxRed.opacity(0.45))
                .frame(height: 1.5)
                .padding(.top, 10)
        }
        .overlay {
            RoundedRectangle(cornerRadius: SketchLook.paperRadius + 3, style: .continuous)
                .strokeBorder(KitchenPalette.contact.color.opacity(0.14), lineWidth: AppTheme.Stroke.hairline)
        }
        .shadow(color: AppTheme.Shadow.warm.opacity(0.32), radius: 5, y: 3)
        .environment(\.colorScheme, .light)
    }
}

/// Everyone else while the drawer picks: the blank pad already on the table, and who is about to draw.
struct SketchWaitingStage: View {
    let drawer: PlayerInfo?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let name = drawer?.name ?? "The drawer"
        SketchPaper(strokes: [])
            .overlay {
                VStack(spacing: AppTheme.Spacing.s) {
                    if let drawer {
                        PlayerAvatarView(player: drawer, size: 64, isHighlighted: true)
                            .playerMark(colorIndex: drawer.colorIndex, avatarSize: 64)
                    }
                    Text("\(name) is picking a word")
                        .font(.title3.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .multilineTextAlignment(.center)
                    Text("Then say your guesses out loud, or type them.")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .multilineTextAlignment(.center)
                    Image(systemName: "pencil.and.scribble")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                        .accessibilityHidden(true)
                }
                .lineLimit(3)
                .minimumScaleFactor(0.7)
                .padding(AppTheme.Spacing.l)
                .environment(\.colorScheme, .light)
            }
            // The same size as the page that replaces it once drawing starts: on an iPad the stage is wider than
            // this cap, and the paper would jump from 420 pt to the full page. Phones (408 pt at most) never reach it.
            .frame(maxWidth: CGFloat(SketchLayout.stageMaxWidth))
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .combine)
    }
}

// MARK: - Word line

/// The top plate while drawing: the drawer's word (painted in their colour: it is their turn), the word on sage
/// for someone who has got it, or letter boxes with any hints for everyone still guessing.
struct SketchWordLine: View {
    let view: Sketch.PublicView
    let me: Sketch.PrivateView
    /// My deep colour.
    let tint: Color
    @Environment(\.self) private var environment

    var body: some View {
        Group {
            if let word = me.word {
                let fill = me.isDrawer ? tint : AppTheme.Accent.sage
                let label = Color.readableLabel(on: fill, in: environment)
                HStack(spacing: AppTheme.Spacing.xs) {
                    Image(systemName: me.isDrawer ? "pencil.tip" : "checkmark.circle.fill")
                        .font(.headline)
                    Text(word.uppercased())
                        .font(.title3.weight(.heavy))
                        .fontDesign(.rounded)
                        .tracking(1.5)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .foregroundStyle(label)
                .padding(.horizontal, AppTheme.Spacing.m)
                .frame(minHeight: 44)
                .hudSolid(in: Capsule(), tint: fill)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(me.isDrawer ? "Your word: \(word)" : "You got it: \(word)"))
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else if let pattern = view.pattern {
                SketchHintRow(pattern: pattern, tier: view.tier)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(SketchPresentation.spokenPattern(pattern)))
            }
        }
        .animation(AppTheme.Motion.setDown, value: me.word)
    }
}

/// The word as letter boxes on a plate: empty boxes, hint letters that drop in as they are given, gaps between
/// words, and the bonus for a harder word.
struct SketchHintRow: View {
    let pattern: String
    let tier: SketchTier?

    var body: some View {
        let cells = SketchPresentation.patternCells(pattern)
        HStack(spacing: AppTheme.Spacing.xs) {
            HStack(spacing: 3) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                    switch cell {
                    case .letter(let letter):
                        ZStack {
                            RoundedRectangle(cornerRadius: AppTheme.Radius.tiny, style: .continuous)
                                .fill(letter == nil ? AppTheme.Surface.oat : AppTheme.Accent.butter)
                            if let letter {
                                Text(String(letter))
                                    .font(.headline.weight(.heavy))
                                    .fontDesign(.rounded)
                                    .foregroundStyle(AppTheme.Label.onButter)
                                    .minimumScaleFactor(0.5)
                                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                            }
                        }
                        .frame(minWidth: 10, idealWidth: 22, maxWidth: 22, minHeight: 30, maxHeight: 30)
                    case .gap:
                        Color.clear.frame(width: 10, height: 30)
                    case .mark(let mark):
                        Text(String(mark))
                            .font(.headline.weight(.heavy))
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                }
            }
            if let tier, tier.bonus > 0 {
                Text("+\(tier.bonus)")
                    .textRole(.badge)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, 7)
        .hudSolid(in: Capsule())
        .animation(AppTheme.Motion.setDown, value: pattern)
    }
}

// MARK: - Feed

/// The latest typed guesses and who got it, newest first, as notes on the table.
struct SketchFeed: View {
    let entries: [Sketch.FeedEntry]
    let name: (PlayerID) -> String

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if entries.isEmpty {
                    Text("Typed guesses show up here")
                        .font(.footnote.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .frame(minHeight: 30)
                        .background(AppTheme.Surface.oat, in: .capsule)
                        .transition(.opacity)
                }
                ForEach(entries.reversed()) { entry in
                    bubble(entry)
                        .transition(.asymmetric(insertion: .scale(scale: 0.8, anchor: .leading).combined(with: .opacity),
                                                removal: .opacity))
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 3)
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 36)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(AppTheme.Motion.setDown, value: entries.last?.serial)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(entries.isEmpty ? "No guesses yet" : entries.reversed().map { SketchPresentation.feedLine($0, name: name) }.joined(separator: ". ")))
    }

    private func bubble(_ entry: Sketch.FeedEntry) -> some View {
        let style = style(entry.kind)
        return HStack(spacing: 4) {
            if let symbol = style.symbol {
                Image(systemName: symbol).font(.caption.weight(.heavy))
            }
            Text(SketchPresentation.feedLine(entry, name: name))
                .lineLimit(1)
        }
        .font(.footnote.weight(.semibold))
        .fontDesign(.rounded)
        .foregroundStyle(style.label)
        .padding(.horizontal, AppTheme.Spacing.s)
        .frame(minHeight: 30)
        .background(style.fill, in: .capsule)
        .overlay { Capsule().strokeBorder(AppTheme.Line.hairline, lineWidth: style.outlined ? AppTheme.Stroke.hairline : 0) }
        .elevation(.contact)
    }

    private func style(_ kind: Sketch.FeedKind) -> (fill: Color, label: Color, symbol: String?, outlined: Bool) {
        switch kind {
        case .guess: return (AppTheme.Surface.card, AppTheme.Ink.primary, nil, true)
        case .close: return (AppTheme.Accent.butter, AppTheme.Label.onButter, "flame.fill", false)
        case .correct, .award: return (AppTheme.Accent.sage, AppTheme.Label.onSage, "checkmark", false)
        case .revoke: return (AppTheme.Surface.oat, AppTheme.Accent.tomato, "arrow.uturn.backward", false)
        }
    }
}

// MARK: - Reveal

/// The word, the drawing and the points of the round that just ended. The word is set down first (the moment
/// everyone reacts on the call), then the drawing drops onto the table, then who scored, one after another.
struct SketchRevealStage: View {
    let context: GameViewContext<Sketch>
    /// The finished drawing's side: 250 pt on a phone, larger on an iPad (`SketchLayout.revealPaperSide`).
    var paperSide: CGFloat = CGFloat(SketchLayout.phoneRevealPaper)
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A Learn lesson's coach card goes on the drawing (`lessonHintSlot`); nothing in a match.
    @Environment(\.gameHints) private var hints

    var body: some View {
        let view = context.publicView
        VStack(spacing: AppTheme.Spacing.m) {
            if let summary = view.summary {
                wordTag(summary)
                    .scaleEffect(step >= 1 || reduceMotion ? 1 : 0.86)
                    .opacity(step >= 1 ? 1 : 0)
                SketchPaper(strokes: Sketch.Sheet(view, context.privateView).strokes)
                    .frame(maxWidth: paperSide)
                    .rotationEffect(.degrees(reduceMotion ? 0 : (step >= 2 ? -1.5 : -4)))
                    .offset(y: step >= 2 || reduceMotion ? 0 : -18)
                    .opacity(step >= 2 ? 1 : 0)
                    .padding(.vertical, AppTheme.Spacing.xxs)
                    .accessibilityLabel(Text("The finished drawing"))
                    // Learn's coach card sits on the drawing, clear of the word and the points, once the
                    // drawing has been seen: the round-over step (the first reveal) leaves it at the top.
                    .lessonHintSlot(.center, when: hints?.lessonStep?.id != LessonCatalog.SketchStep.next)
                scorers(summary)
            } else {
                SketchPlate {
                    Text(view.phase == .gameOver ? "Game over" : "Round over")
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                }
            }
        }
        .padding(.bottom, AppTheme.Spacing.s)
        // The word and the points list keep to a card's width on an iPad's wide stage (a phone is narrower).
        .readableColumn(maxWidth: ScreenLayout.sheetWidth)
        .task(id: view.phaseSerial) {
            step = 0
            let motion = AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
            withAnimation(motion) { step = 1 }
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(260)) }
            guard !Task.isCancelled else { return }
            withAnimation(motion) { step = 2 }
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            withAnimation(motion) { step = 3 }
        }
    }

    private func wordTag(_ summary: Sketch.RoundSummary) -> some View {
        SketchPlate(radius: AppTheme.Radius.card, padding: AppTheme.Spacing.m) {
            VStack(spacing: AppTheme.Spacing.xxs) {
                Text("\(context.name(summary.drawer)) drew")
                    .textRole(.eyebrow)
                Text(summary.word.capitalized)
                    .textRole(.displayLarge)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.center)
                if let note = summary.note {
                    Text(note)
                        .textRole(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func scorers(_ summary: Sketch.RoundSummary) -> some View {
        let lines = SketchPresentation.revealLines(summary, name: context.name)
        if lines.isEmpty {
            SketchPlate {
                Text("Nobody got it this time")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            .opacity(step >= 3 ? 1 : 0)
            .offset(y: step >= 3 || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
        } else {
            VStack(spacing: AppTheme.Spacing.xs) {
                ForEach(Array(lines.enumerated()), id: \.element.player) { index, line in
                    HStack(spacing: AppTheme.Spacing.s) {
                        if let player = context.player(line.player) {
                            PlayerAvatarView(player: player, size: 32)
                                .playerMark(colorIndex: player.colorIndex, avatarSize: 32)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(line.player == context.me ? "You" : context.name(line.player))
                                .textRole(.cardTitle)
                                .foregroundStyle(AppTheme.Ink.primary)
                                .lineLimit(1)
                            Text(line.text)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.Ink.secondary)
                        }
                        Spacer(minLength: AppTheme.Spacing.xs)
                        Text("+\(line.points)")
                            .font(.headline.weight(.heavy))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.Label.onSage)
                            .padding(.horizontal, AppTheme.Spacing.s)
                            .padding(.vertical, AppTheme.Spacing.xxs)
                            .background(AppTheme.Accent.sage, in: .capsule)
                    }
                    .opacity(step >= 3 ? 1 : 0)
                    .offset(y: step >= 3 || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
                    .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                        .delay(reduceMotion ? 0 : AppTheme.Motion.entranceStagger * Double(min(index, AppTheme.Motion.entranceStaggerCap))),
                               value: step)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(AppTheme.Spacing.s)
            .frame(maxWidth: .infinity)
            .cardSurface(radius: AppTheme.Radius.card)
        }
    }
}
#endif
