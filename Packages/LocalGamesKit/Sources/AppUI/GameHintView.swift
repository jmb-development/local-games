#if os(iOS)
import SwiftUI

// The first-time hints' views (the rules are in `GameHints.swift`): the environment values a game reads, the slot
// a game marks for its hint, and the overlay the session container draws the hint with.

private struct GameHintsKey: EnvironmentKey {
    static let defaultValue: GameHints? = nil
}

private struct FirstMatchOfGameKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// This match's hints (set by the session container). A game reports with `hints?.complete(...)` and
    /// `hints?.cue(...)`; both do nothing once the game has been played on this phone.
    var gameHints: GameHints? {
        get { self[GameHintsKey.self] }
        set { self[GameHintsKey.self] = newValue }
    }

    /// True during this phone's first match of the running game (read before the match was recorded as played).
    var firstMatchOfGame: Bool {
        get { self[FirstMatchOfGameKey.self] }
        set { self[FirstMatchOfGameKey.self] = newValue }
    }
}

// MARK: - The game's hint slot

/// Which side of its slot the hint goes.
public enum GameHintPlacement: Sendable, Equatable {
    /// Hanging under the slot's view (a slot along the top of the play area).
    case below
    /// Standing on top of the slot's view (a slot above the bottom controls).
    case above
    /// Centred on the slot's view (a place the game keeps for its own short lines).
    case center
    /// Level with the slot's top edge, growing down: a one-line place with something of the game's right above it.
    case fromTop
    /// Level with the slot's bottom edge, growing up: a one-line place at the bottom of the screen.
    case fromBottom
}

/// Where a game wants its hint: next to a view it marks, and whether something of its own is there now.
public struct GameHintSlot: Equatable {
    public var bounds: Anchor<CGRect>
    public var placement: GameHintPlacement
    /// The game's own line is in that place now (a countdown tip, a notice): the hint waits, its clock stopped.
    public var busy: Bool
}

/// Where the hint can go, carried up to the session container: the game's hint slot and its toast slot (the
/// fallback), from wherever in the game each was marked. Use `.gameHintSlot(_:busy:)`, not this key.
public struct GameHintPlacesKey: PreferenceKey {
    /// Equatable, so a game redrawn on every snapshot with its slots unchanged sends nothing up.
    public struct Places: Equatable {
        public var slot: GameHintSlot?
        public var toast: ToastPlace?
        /// A Learn lesson's coach card stays off the screen for now (`lessonCoachHidden(_:)`).
        public var coachHidden = false
    }

    /// The game's toast slot (`sessionToastSlot`) and whether the game holds it now.
    public struct ToastPlace: Equatable {
        public var bounds: Anchor<CGRect>
        public var holding: Bool
    }

    public static let defaultValue = Places()
    public static func reduce(value: inout Places, nextValue: () -> Places) {
        let next = nextValue()
        if let slot = next.slot { value.slot = slot }
        if let toast = next.toast { value.toast = toast }
        if next.coachHidden { value.coachHidden = true }
    }
}

public extension View {
    /// Marks where the game's first-time hint goes: under this view (`.below`) or on top of it (`.above`), centred
    /// on it and at least a readable width. Pick a place clear of the thumbs' corners and of the control the hints
    /// describe, and of what the game itself says: its score, whose turn it is, a clock. While `busy` (the game's own
    /// line is there), the hint waits. Without a slot the hint goes in the game's toast slot (as a toast would, and
    /// the game steps its banners aside the same way), else at the top.
    func gameHintSlot(_ placement: GameHintPlacement = .below, busy: Bool = false) -> some View {
        transformAnchorPreference(key: GameHintPlacesKey.self, value: .bounds) { places, anchor in
            places.slot = GameHintSlot(bounds: anchor, placement: placement, busy: busy)
        }
    }

    /// Lends this row to the first-time hint `id`: the hint shows in it and the row's own line steps aside meanwhile.
    /// For a game with no free place beside its controls. The room is kept for the whole match while hints are on, so
    /// nothing moves under a thumb as the hint comes and goes; it is taken only then. A Learn lesson's coach card
    /// needs a place of its own (`lessonHintSlot`).
    func firstHintRow(_ id: String) -> some View {
        modifier(FirstHintRow(id: id))
    }

    /// Cues the first-time hint `id` while `ready` (`GameHints.cue`), also when it is ready as the game opens (I go
    /// first): the match's hints reach the game just after its first look, too late for a plain `onChange`.
    func cuesHint(_ id: String, when ready: Bool) -> some View {
        modifier(HintCue(id: id, ready: ready))
    }

    /// Keeps a Learn lesson's coach card off the screen while `hidden`: for a moment that fills the screen and
    /// teaches itself (a minigame with its own intro card). The step waits, and a report still counts for it.
    /// First-time hints are not affected (they use the slot's `busy`).
    func lessonCoachHidden(_ hidden: Bool) -> some View {
        transformPreference(GameHintPlacesKey.self) { places in
            if hidden { places.coachHidden = true }
        }
    }
}

private struct HintCue: ViewModifier {
    let id: String
    let ready: Bool
    @Environment(\.gameHints) private var hints

    private struct Moment: Equatable {
        var ready: Bool
        var hints: ObjectIdentifier?
    }

    func body(content: Content) -> some View {
        content.onChange(of: Moment(ready: ready, hints: hints.map(ObjectIdentifier.init)), initial: true) { _, moment in
            hints?.cue(id, moment.ready)
        }
    }
}

private struct FirstHintRow: ViewModifier {
    let id: String
    /// Two lines of the hint, growing with the text as it does.
    @ScaledMetric(relativeTo: .subheadline) private var twoLines: CGFloat = 54
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.gameHints) private var hints

    func body(content: Content) -> some View {
        if let hints, hints.lesson == nil, hints.isOn {
            content
                .opacity(hints.current?.id == id ? 0 : 1)
                // The hint stops growing at the first accessibility size, where it takes three lines.
                .frame(maxWidth: .infinity, minHeight: textSize.isAccessibilitySize ? 110 : twoLines)
                .gameHintSlot(.center)
        } else {
            content
        }
    }
}

// MARK: - The overlay

/// Draws the current hint of `hints` where it goes, after a short beat, for its time; ends it when the time is up.
/// The session container lays it over the game. Never touchable: it sits over play and a thumb on it must still
/// steer. VoiceOver reads each hint as it comes.
struct GameHintOverlay: View {
    let hints: GameHints
    /// Where it goes, in this view's coordinates: next to the game's slot, in its toast slot, or at the top.
    let place: Place
    /// Something else has the place or the screen now (a toast, the curtain, the game's own line): wait.
    let blocked: Bool
    /// Set while a hint shows in the game's toast slot (the container treats it as a toast there).
    @Binding var inToastSlot: Bool
    @State private var shown: GameHint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Place: Equatable {
        case slot(CGRect, GameHintPlacement)
        /// Centred on the game's toast slot, as a toast is.
        case toastSlot(CGRect)
        /// At the top of the screen, where toasts stack.
        case top
    }

    /// A beat between one hint and the next (and after the game starts), so they never seem to flicker.
    static let beat: Duration = .milliseconds(700)
    /// Gap between the hint and its slot's view.
    static let gap: CGFloat = 8
    /// The hint's widest, and its narrowest when a slot is small.
    static let maxWidth: CGFloat = 380
    static let minWidth: CGFloat = 220

    private struct TaskKey: Equatable {
        var id: String?
        var blocked: Bool
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                // The full space, so the hint's alignment guides place it within it (one child alone would just
                // be the ZStack).
                Color.clear
                    .frame(width: proxy.size.width, height: proxy.size.height)
                if let shown {
                    let width = Self.width(for: place, in: proxy.size)
                    GameHintChip(hint: shown)
                        .frame(width: width)
                        .alignmentGuide(.leading) { _ in -Self.left(width: width, for: place, in: proxy.size) }
                        .alignmentGuide(.top) { d in -Self.top(height: d.height, for: place) }
                        .transition(transition)
                        .id(shown.id)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(false)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: shown)
        .task(id: TaskKey(id: hints.current?.id, blocked: blocked)) { await run() }
    }

    /// One hint's spell on screen: wait a beat, show it for the time it has left, then tell the sequence how long it
    /// was up (all of its time: it is done with; less: taken down early, it comes back for the rest).
    private func run() async {
        shown = nil
        inToastSlot = false
        guard let hint = hints.current, !blocked else { return }
        try? await Task.sleep(for: Self.beat)
        guard !Task.isCancelled else { return }
        shown = hint
        if case .toastSlot = place { inToastSlot = true }
        AccessibilityNotification.Announcement(hint.text).post()
        let began = ContinuousClock.now
        try? await Task.sleep(for: .seconds(hints.remaining(hint.id)))
        let up = began.duration(to: .now).components
        hints.noteShown(hint.id, seconds: Double(up.seconds) + Double(up.attoseconds) * 1e-18)
    }

    private var transition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        // Comes in from its slot's side: down from above a slot along the top, up from below one over the controls.
        return .opacity.combined(with: .offset(y: comesFromBelow ? 6 : -6))
    }

    private var comesFromBelow: Bool {
        if case let .slot(_, placement) = place { return placement == .above || placement == .fromBottom }
        return false
    }

    /// The width of a card in `place` (the coach card passes its own limits).
    static func width(for place: Place, in size: CGSize, minWidth: CGFloat = minWidth,
                      maxWidth: CGFloat = maxWidth) -> CGFloat {
        let room = max(size.width - 2 * AppTheme.Spacing.gutter, 0)
        let wanted: CGFloat = switch place {
        case let .slot(rect, _), let .toastSlot(rect): max(rect.width, minWidth)
        case .top: maxWidth
        }
        return min(wanted, maxWidth, room)
    }

    static func left(width: CGFloat, for place: Place, in size: CGSize) -> CGFloat {
        let mid: CGFloat = switch place {
        case let .slot(rect, _), let .toastSlot(rect): rect.midX
        case .top: size.width / 2
        }
        let gutter = AppTheme.Spacing.gutter
        return min(max(mid - width / 2, gutter), max(size.width - width - gutter, gutter))
    }

    static func top(height: CGFloat, for place: Place) -> CGFloat {
        switch place {
        case let .slot(rect, .below): return rect.maxY + gap
        case let .slot(rect, .above): return rect.minY - gap - height
        case let .slot(rect, .center): return rect.midY - height / 2
        case let .slot(rect, .fromTop): return rect.minY
        case let .slot(rect, .fromBottom): return rect.maxY - height
        case let .toastSlot(rect): return rect.midY - height / 2
        case .top: return 4
        }
    }
}

/// The hint itself: a symbol and one or two short lines on the solid warm HUD surface (it reads over a light 3D
/// scene), with a thin terracotta rim so it reads as the app speaking, not the game.
private struct GameHintChip: View {
    let hint: GameHint

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if let symbol = hint.symbol {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.Accent.boxRed)
                    .accessibilityHidden(true)
            }
            Text(hint.text)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.leading)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(minHeight: 40)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
                .strokeBorder(AppTheme.Accent.boxRed.opacity(0.55), lineWidth: AppTheme.Stroke.hairline * 2)
        }
        // Up to the first accessibility size: past it, one hint would cover a sideways game.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
#endif
