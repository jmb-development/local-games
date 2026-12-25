#if os(iOS)
import GameCore
import SwiftUI

// Learn's coach card (the rules are in `Lessons.swift`): one step at a time, "Step 2 of 7", what to do, and a tick
// once it's done. It sits where the game's first-time hint would (its hint slot, else its toast slot, else the
// top). Only the card itself takes touches, so a thumb anywhere else still plays.

/// The coach card over a lesson match or walk-through. Moves the lesson on a beat after each step is done, and
/// ends with "You've got it" (Keep playing, or `onLeave`).
struct LessonCoachOverlay: View {
    let hints: GameHints
    let place: GameHintOverlay.Place
    /// Something has the screen now (the curtain, a toast): the card waits.
    var blocked = false
    /// The label of the finish card's way out ("Leave" in a match, "Done" in a walk-through) and what it does.
    var leaveTitle = "Leave"
    let onLeave: () -> Void
    /// The finish card offers Keep playing (a match against the computer goes on); a walk-through ends there.
    var canKeepPlaying = true
    @State private var finishClosed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long a done step stays ticked before the next.
    static let doneBeat: Duration = .milliseconds(1100)
    static let maxWidth: CGFloat = 420
    static let minWidth: CGFloat = 280

    var body: some View {
        if let lesson = hints.lesson, !blocked {
            GeometryReader { proxy in
                let width = GameHintOverlay.width(for: place, in: proxy.size, minWidth: Self.minWidth,
                                                  maxWidth: Self.maxWidth)
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .allowsHitTesting(false)
                    if let step = lesson.current {
                        LessonCoachCard(step: step, number: lesson.index + 1, count: lesson.steps.count,
                                        done: lesson.currentDone,
                                        onNext: { hints.advanceLesson() },
                                        onSkip: { hints.skipLesson() })
                            .frame(width: width)
                            .alignmentGuide(.leading) { _ in
                                -GameHintOverlay.left(width: width, for: place, in: proxy.size)
                            }
                            .alignmentGuide(.top) { d in -GameHintOverlay.top(height: d.height, for: place) }
                            .id(step.id)
                            .transition(transition)
                    } else if !lesson.skipped, !finishClosed {
                        LessonFinishCard(canKeepPlaying: canKeepPlaying, leaveTitle: leaveTitle,
                                         onKeepPlaying: { finishClosed = true }, onLeave: onLeave)
                            .frame(width: width)
                            .alignmentGuide(.leading) { _ in
                                -GameHintOverlay.left(width: width, for: place, in: proxy.size)
                            }
                            .alignmentGuide(.top) { d in -GameHintOverlay.top(height: d.height, for: place) }
                            .transition(transition)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion),
                       value: lesson.index)
            .animation(AppTheme.Motion.resolved(AppTheme.Motion.state, reduceMotion: reduceMotion),
                       value: lesson.currentDone)
            .task(id: DoneKey(index: lesson.index, done: lesson.currentDone)) {
                guard lesson.currentDone else { return }
                try? await Task.sleep(for: Self.doneBeat)
                guard !Task.isCancelled else { return }
                hints.advanceLesson()
            }
            .sensoryFeedback(.success, trigger: lesson.currentDone) { _, done in done }
        }
    }

    private struct DoneKey: Equatable {
        var index: Int
        var done: Bool
    }

    private var transition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8))
    }
}

/// One step: the count, the heading, what to do, and Next (a step that only explains) or Skip.
private struct LessonCoachCard: View {
    let step: LessonStep
    let number: Int
    let count: Int
    let done: Bool
    let onNext: () -> Void
    let onSkip: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
            ZStack {
                Circle()
                    .fill(done ? AppTheme.Accent.sage : AppTheme.Accent.boxRed)
                Image(systemName: done ? "checkmark" : (step.symbol ?? "hand.point.up.left.fill"))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Step \(number) of \(count)")
                        .font(.ktg(.caption, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                    Spacer(minLength: AppTheme.Spacing.xs)
                    if !done {
                        Button("Skip lesson", action: onSkip)
                            .font(.ktg(.caption, weight: .bold))
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .buttonStyle(.plain)
                            .contentShape(.rect.inset(by: -8))
                    }
                }
                Text(done ? "Nice" : step.title)
                    .font(.ktgDisplay(.title3))
                    .foregroundStyle(AppTheme.Ink.primary)
                if !done {
                    Text(step.text)
                        .font(.ktg(.subheadline))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if step.advance == .next {
                        Button("Next", action: onNext)
                            .buttonStyle(.capsulePrimary)
                            .padding(.top, AppTheme.Spacing.xs)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(AppTheme.Spacing.s)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .strokeBorder(done ? AppTheme.Accent.sage : AppTheme.Accent.boxRed, lineWidth: 2)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Step \(number) of \(count). \(done ? "Done" : "\(step.title). \(step.text)")"))
        .onAppear { AccessibilityNotification.Announcement("\(step.title). \(step.text)").post() }
    }
}

/// The end of the lesson.
private struct LessonFinishCard: View {
    let canKeepPlaying: Bool
    let leaveTitle: String
    let onKeepPlaying: () -> Void
    let onLeave: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text("You've got it")
                .font(.ktgDisplay(.title3))
                .foregroundStyle(AppTheme.Ink.primary)
            Text(canKeepPlaying
                 ? "That's everything. Keep playing the computer, or head back and play with friends."
                 : "That's everything. Now play it with friends.")
                .font(.ktg(.subheadline))
                .foregroundStyle(AppTheme.Ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: AppTheme.Spacing.s) {
                if canKeepPlaying {
                    Button("Keep playing", action: onKeepPlaying)
                        .buttonStyle(.capsulePrimary)
                }
                Button(leaveTitle, action: onLeave)
                    .buttonStyle(canKeepPlaying ? .capsuleSecondary : .capsulePrimary)
            }
            .padding(.top, AppTheme.Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(AppTheme.Spacing.m)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .strokeBorder(AppTheme.Accent.sage, lineWidth: 2)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// A game's Learn walk-through (`LessonDemoGame`): its pretend round full screen, the coach card over it.
struct LessonDemoScreen: View {
    let game: AnyGame
    /// This phone's player, so the pretend round shows their own name and character (`\.lessonPlayer`).
    var me: PlayerInfo?
    @State private var hints: GameHints
    @Environment(\.dismiss) private var dismiss

    init(game: AnyGame, me: PlayerInfo? = nil) {
        self.game = game
        self.me = me
        _hints = State(initialValue: GameHints(lesson: LessonCatalog.steps(for: game.id)))
    }

    var body: some View {
        VStack(spacing: 0) {
            // A strip of its own for the way out, so it never sits on the game's top bar (a clock, a score).
            HStack {
                Text("Learn \(game.info.title)")
                    .textRole(.eyebrow)
                    .lineLimit(1)
                Spacer(minLength: AppTheme.Spacing.s)
                Button("Close", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
            }
            .padding(.horizontal, AppTheme.Spacing.gutter)
            .padding(.vertical, AppTheme.Spacing.xxs)
            (game.makeLessonDemo() ?? AnyView(EmptyView()))
                .environment(\.gameHints, hints)
                .environment(\.lessonPlayer, me)
                .overlayPreferenceValue(GameHintPlacesKey.self) { places in
                    GeometryReader { proxy in
                        LessonCoachOverlay(hints: hints, place: Self.place(places, in: proxy), leaveTitle: "Done",
                                           onLeave: { dismiss() }, canKeepPlaying: false)
                    }
                }
        }
        .background { AppBackground() }
    }

    private static func place(_ places: GameHintPlacesKey.Places, in proxy: GeometryProxy) -> GameHintOverlay.Place {
        if let slot = places.slot { return .slot(proxy[slot.bounds], slot.placement) }
        return .top
    }
}

public extension View {
    /// Marks where the coach card goes during a Learn lesson only (`gameHintSlot`); in a match it changes nothing,
    /// so the first-time hints keep their place. For a walk-through whose card must stay clear of what a step is
    /// about (the prompt, the drawing).
    func lessonHintSlot(_ placement: GameHintPlacement, when active: Bool = true) -> some View {
        modifier(LessonHintSlot(placement: placement, active: active))
    }
}

private struct LessonHintSlot: ViewModifier {
    let placement: GameHintPlacement
    let active: Bool
    @Environment(\.gameHints) private var hints

    func body(content: Content) -> some View {
        if active, hints?.lesson != nil {
            content.gameHintSlot(placement)
        } else {
            content
        }
    }
}

private struct LessonPlayerKey: EnvironmentKey {
    static let defaultValue: PlayerInfo? = nil
}

public extension EnvironmentValues {
    /// In a Learn walk-through (`LessonDemoGame`): this phone's player, to seat in the pretend round. Nil in a
    /// preview, where the walk-through seats a plain "You".
    var lessonPlayer: PlayerInfo? {
        get { self[LessonPlayerKey.self] }
        set { self[LessonPlayerKey.self] = newValue }
    }
}
#endif
