#if os(iOS)
import Foundation
import SwiftUI
import AppUI

// MARK: - The Spoon Ball control kit
//
// Reusable on-screen controls for Spoon Ball (CONTROLS-DESIGN.md beside this file maps every current control to a
// piece here). Each piece is a plain view: values, bindings and closures in, no layout opinions out. The caller
// decides where it sits (`spoonBallThumbReach`, `SpoonBallLayout`), when it shows and what a touch means.
//
// The look, in one breath: soft round shapes on a frosted cream plate with a chalk edge (solid crockery under
// Reduce Transparency, as docs/ART_DIRECTION.md 5b asks), one accent per role (the team's control colour for the
// thing you press; sky blue, gold and plum only for timing: good, perfect, too much, never near a team colour),
// large rounded labels a six-year-old can read, SF Symbols, and short springs that turn into plain fades under
// Reduce Motion. Quiet at rest so the field stays the star; it lights up under a thumb.
//
// Every piece is namespaced in `SpoonBallKit`, so the control rewrites in flight can adopt it one piece at a time
// without a name clash.

/// The namespace for the Spoon Ball control kit's pieces and their shared sizes and colours.
enum SpoonBallKit {
    /// Sizes shared by the pieces. Touch targets never go under `AppTheme.HUD.hitTarget` (44 pt); the main thumb
    /// controls are well over it.
    enum Metrics {
        /// The thumb stick's base ring.
        static let stickDiameter: CGFloat = 148
        /// The knob's share of the base's diameter.
        static let stickKnobShare: CGFloat = 0.42
        /// The main action (Swing, Catch, Throw): `AppTheme.HUD.mainActionSize`.
        static let primaryButton: CGFloat = AppTheme.HUD.mainActionSize
        /// A second action beside it (Dive, Back): inside the 72 to 78 pt control range.
        static let secondaryButton: CGFloat = 76
        /// The timing ring round an action button: its stroke and its gap from the disc.
        static let ringWidth: CGFloat = SpoonBallKitGeometry.ringWidth
        static let ringGap: CGFloat = SpoonBallKitGeometry.ringGap
        /// A base on the base picker (the throw pad's 72 pt; the runner picker can pass a smaller one, 56 or more).
        static let baseButton: CGFloat = 72
        /// The smallest base button the picker draws.
        static let smallestBase: CGFloat = SpoonBallKitGeometry.smallestBase
        /// The base picker's middle button ("All") never goes under a touch target.
        static let minTouchCentre: CGFloat = SpoonBallKitGeometry.minTouchCentre
        /// A pitch chip's least height.
        static let chipHeight: CGFloat = 54
        /// The hint pill's least height.
        static let hintHeight: CGFloat = 40
        /// The hold meter's track thickness.
        static let meterTrack: CGFloat = 14
    }

    /// The kit's colours: one accent per role. The thing you press takes the caller's tint (the team's control
    /// colour, `TeamStyle.control`); timing always reads the same everywhere and never uses a team's colour or
    /// anything near one. The Tomatoes are red and the Basils green, so timing is sky blue (good), gold with a
    /// chalk edge (perfect) and plum (too much): apart from both teams and from each other in lightness too, and
    /// each has a second cue besides colour (the chalk edge, a bigger knob, a check or a cross).
    enum Palette {
        /// Good timing: sky blue.
        static let good = HexColor(0x7FB2E8).color
        /// Perfect timing, the sweet spot: bright gold, always with a chalk edge. Labels on it are ink.
        static let perfect = HexColor(0xF5B800).color
        /// Too much (a pitch boiling over, a late swing, a missed target): plum. Labels on it are chalk.
        static let over = HexColor(0x7A4A9E).color
        /// A timing ring's progress: neutral ink, so the ring never wears a team's colour.
        static let progress = AppTheme.Ink.primary.opacity(0.7)
        /// The "best" pick (the best throw): the app's butter highlight, the current-turn colour.
        static let best = AppTheme.Accent.butter
        /// Chalk edges and lines (the world's white).
        static let chalk = KitchenPalette.chalk.color
        /// Ink for labels on the plate.
        static let ink = AppTheme.Ink.primary
        /// Quiet ink for idle labels and hints.
        static let quietInk = AppTheme.Ink.secondary
        /// Empty tracks and disabled fills.
        static let track = AppTheme.Surface.oat
    }

    /// The spring every piece moves with, or the short Reduce Motion fade.
    static func spring(reduceMotion: Bool) -> Animation {
        AppTheme.Motion.resolved(.spring(response: 0.26, dampingFraction: 0.68), reduceMotion: reduceMotion)
    }
}

// MARK: - The plate

/// The kit's backplate: frosted cream (a thin material under a cream wash, so it stays readable over the light
/// field, never clear glass), a chalk edge and a warm inner hairline, with the resting shadow. Solid cream
/// crockery under Reduce Transparency.
private struct SpoonBallPlate<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    shape.fill(AppTheme.Surface.card)
                } else {
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(AppTheme.Surface.card.opacity(0.72))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(SpoonBallKit.Palette.chalk.opacity(0.9), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.inset(by: 1.5)
                    .strokeBorder(AppTheme.Shadow.warm.opacity(0.14), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .elevation(.resting)
    }
}

extension View {
    /// The kit's frosted cream backplate in `shape` (see `SpoonBallPlate`).
    func spoonBallPlate<S: InsettableShape>(in shape: S) -> some View {
        modifier(SpoonBallPlate(shape: shape))
    }
}

/// A painted disc or capsule: the role's tint with the glaze, a warm hairline and the resting shadow.
private struct SpoonBallPaint<S: InsettableShape>: ViewModifier {
    let shape: S
    let tint: Color

    func body(content: Content) -> some View {
        content
            .background { shape.fill(tint) }
            .glazeFinish(shape)
            .overlay {
                shape.strokeBorder(AppTheme.Shadow.warm.opacity(0.22), lineWidth: AppTheme.Stroke.hairline)
                    .allowsHitTesting(false)
            }
            .elevation(.resting)
    }
}

extension View {
    /// Painted in `tint`, glazed (see `SpoonBallPaint`).
    fileprivate func spoonBallPaint<S: InsettableShape>(in shape: S, tint: Color) -> some View {
        modifier(SpoonBallPaint(shape: shape, tint: tint))
    }
}

// MARK: - 1. Thumb stick

extension SpoonBallKit {
    /// Which direction hints the stick's base shows.
    enum StickHint: Sendable, Hashable {
        /// Four little chevrons: up, right, down, left.
        case fourWay
        /// Left and right only (a lean, a lead off the base).
        case horizontal
        /// None.
        case none
    }

    /// The look of a thumb stick, drawing only (no touch): a frosted base ring with faint direction chevrons and a
    /// glazed knob. At rest the knob is cream and the stick a little quiet; under a thumb the knob is painted in
    /// `tint`, swells a touch, the chevrons fade back and a short arc of the tint lights the rim on the side it
    /// leans (the direction hint); disabled (`.disabled(true)`) it fades and the knob goes oat. Use it as is for a
    /// floating stick (place it where the thumb went down, in your own touch layer), or use `ThumbStick` for a
    /// fixed one that takes its own touches.
    ///
    ///     SpoonBallKit.ThumbStickFace(value: stick, isActive: touching, tint: team.control.color)
    struct ThumbStickFace: View {
        /// Where the knob is, in the unit disc: (0, 0) centred, x right, y down (y = -1 is straight up).
        let value: CGPoint
        /// A thumb is on the stick.
        let isActive: Bool
        /// The knob's colour while held: the team's control colour.
        let tint: Color
        var diameter: CGFloat = Metrics.stickDiameter
        var hint: StickHint = .fourWay
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// The knob's diameter for a base of `diameter`.
        static func knobSide(_ diameter: CGFloat) -> CGFloat { diameter * Metrics.stickKnobShare }

        /// How far the knob's centre travels from the base's centre at full tilt.
        static func travel(_ diameter: CGFloat) -> CGFloat { (diameter - knobSide(diameter)) / 2 - 6 }

        var body: some View {
            let knob = Self.knobSide(diameter)
            let travel = Self.travel(diameter)
            let tilt = Self.clamped(value)
            ZStack {
                Circle()
                    .fill(.clear)
                    .spoonBallPlate(in: Circle())
                // The gate: the circle the knob's centre rides, a faint guide.
                Circle()
                    .strokeBorder(SpoonBallKit.Palette.ink.opacity(0.07), lineWidth: 1)
                    .padding(knob / 2 + 6)
                chevrons
                rimGlow(tilt: tilt)
                knobView(side: knob)
                    .offset(x: tilt.x * travel, y: tilt.y * travel)
            }
            .frame(width: diameter, height: diameter)
            .opacity(isEnabled ? (isActive ? 1 : 0.88) : 0.45)
            .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: isActive)
            .animation(AppTheme.Motion.state, value: isEnabled)
        }

        private func knobView(side: CGFloat) -> some View {
            let painted = isActive && isEnabled
            return Circle()
                .fill(painted ? tint : (isEnabled ? AppTheme.Surface.card : SpoonBallKit.Palette.track))
                .glazeFinish(Circle())
                .overlay {
                    Circle()
                        .strokeBorder(painted ? AppTheme.Shadow.warm.opacity(0.22) : AppTheme.Line.hairline,
                                      lineWidth: AppTheme.Stroke.hairline)
                }
                // The thumb grip: a soft inner ring.
                .overlay {
                    Circle()
                        .strokeBorder((painted ? Color.white : SpoonBallKit.Palette.ink).opacity(painted ? 0.35 : 0.1),
                                      lineWidth: 1.5)
                        .padding(side * 0.24)
                }
                .frame(width: side, height: side)
                .elevation(isActive ? .lifted : .contact)
                .scaleEffect(isActive && !reduceMotion ? 1.06 : 1)
        }

        /// The direction chevrons inside the rim: clear at rest (this is a stick, it goes these ways), faint under
        /// a thumb (the knob says where it is going then).
        private var chevrons: some View {
            let reach = diameter / 2 - diameter * 0.085
            return ForEach(Self.directions(hint), id: \.self) { degrees in
                let radians = degrees * .pi / 180
                Image(systemName: "chevron.up")
                    .font(.system(size: diameter * 0.085, weight: .heavy))
                    .foregroundStyle(SpoonBallKit.Palette.quietInk)
                    .opacity(isActive ? 0.25 : 0.55)
                    .rotationEffect(.degrees(degrees + 90))
                    .offset(x: reach * CGFloat(cos(radians)), y: reach * CGFloat(sin(radians)))
                    // Decoration: `ThumbStick` (or the caller's touch layer) speaks for the stick.
                    .accessibilityHidden(true)
            }
        }

        /// The direction hint under a thumb: a short arc of the tint on the rim, on the side the knob leans,
        /// stronger the further it leans. It sits outside the knob's reach, so the knob never covers it.
        private func rimGlow(tilt: CGPoint) -> some View {
            let lean = min(1, (tilt.x * tilt.x + tilt.y * tilt.y).squareRoot())
            let heading = atan2(Double(tilt.y), Double(tilt.x))
            let half = diameter / 2
            return Path { p in
                p.addArc(center: CGPoint(x: half, y: half), radius: half - 4, startAngle: .radians(heading - 0.55),
                         endAngle: .radians(heading + 0.55), clockwise: false)
            }
            .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .frame(width: diameter, height: diameter)
            .opacity(isActive && isEnabled && lean > 0.15 ? Double(lean) : 0)
            .accessibilityHidden(true)
        }

        /// The chevrons' directions, in degrees from +x (y down, so 270 is up).
        static func directions(_ hint: StickHint) -> [Double] {
            switch hint {
            case .fourWay: return [270, 0, 90, 180]
            case .horizontal: return [0, 180]
            case .none: return []
            }
        }

        /// `point` pulled inside the unit disc.
        static func clamped(_ point: CGPoint) -> CGPoint {
            let length = (point.x * point.x + point.y * point.y).squareRoot()
            guard length > 1 else { return point }
            return CGPoint(x: point.x / length, y: point.y / length)
        }

        /// Words for a stick position, for VoiceOver: "Centred", "Up", "Down and left".
        static func describe(_ point: CGPoint) -> String {
            let p = clamped(point)
            guard (p.x * p.x + p.y * p.y).squareRoot() > 0.2 else { return "Centred" }
            var parts: [String] = []
            if p.y < -0.38 { parts.append("up") } else if p.y > 0.38 { parts.append("down") }
            if p.x < -0.38 { parts.append("left") } else if p.x > 0.38 { parts.append("right") }
            let words = parts.joined(separator: " and ")
            return words.prefix(1).uppercased() + String(words.dropFirst())
        }
    }

    /// A fixed thumb stick that takes its own touches: the thumb anywhere on the base moves the knob there (held
    /// to the rim), `value` follows in the unit disc (x right, y down), and lifting springs it back to the centre
    /// and calls `onRelease`. VoiceOver gets named nudges (up, down, left, right, stop) that set `value` the same
    /// way, so a game reading `value` needs nothing extra.
    ///
    ///     SpoonBallKit.ThumbStick(value: $fielderStick, tint: team.control.color, label: "Move fielder")
    struct ThumbStick: View {
        @Binding var value: CGPoint
        let tint: Color
        var diameter: CGFloat = Metrics.stickDiameter
        var hint: StickHint = .fourWay
        /// What VoiceOver calls it ("Move fielder").
        var label: String = "Move"
        /// The thumb lifted (after `value` is back at the centre).
        var onRelease: (() -> Void)? = nil
        /// A thumb is down on the stick. Gesture state, so the system resets it when it cancels the touch
        /// (Notification Center, a call, the view going away: `onEnded` does not run then); the `onChange` of it
        /// is the one place a touch ends, cancelled or lifted.
        @GestureState private var touching = false
        /// The stick is steering (a thumb went down while it was enabled) and has not been released yet.
        @State private var active = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            ThumbStickFace(value: value, isActive: active, tint: tint, diameter: diameter, hint: hint)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($touching) { _, down, _ in down = true }
                        .onChanged { drag in
                            guard isEnabled else { return }
                            active = true
                            value = Self.unit(drag.location, diameter: diameter, hint: hint)
                        }
                )
                // Lifted or cancelled: back to the centre, and `onRelease`.
                .onChange(of: touching) { _, down in
                    if !down { release() }
                }
                // Disabled under a thumb: the same release, so the game hears it.
                .onChange(of: isEnabled) { _, enabled in
                    if !enabled { release() }
                }
                // Taken off screen under a thumb: no gesture end will come.
                .onDisappear { release() }
                .sensoryFeedback(.impact(weight: .light), trigger: active) { _, now in now }
                .accessibilityElement()
                .accessibilityLabel(Text(label))
                .accessibilityValue(Text(ThumbStickFace.describe(value)))
                .accessibilityAction(named: Text("Up")) { value = CGPoint(x: 0, y: -1) }
                .accessibilityAction(named: Text("Down")) { value = CGPoint(x: 0, y: 1) }
                .accessibilityAction(named: Text("Left")) { value = CGPoint(x: -1, y: 0) }
                .accessibilityAction(named: Text("Right")) { value = CGPoint(x: 1, y: 0) }
                .accessibilityAction(named: Text("Stop")) {
                    value = .zero
                    onRelease?()
                }
        }

        /// Springs the knob back to the centre and calls `onRelease`, once per steer.
        private func release() {
            guard active else { return }
            withAnimation(SpoonBallKit.spring(reduceMotion: reduceMotion)) {
                active = false
                value = .zero
            }
            onRelease?()
        }

        /// A touch at `location` (in the stick's own frame) as a stick value in the unit disc.
        static func unit(_ location: CGPoint, diameter: CGFloat, hint: StickHint = .fourWay) -> CGPoint {
            let travel = max(ThumbStickFace.travel(diameter), 1)
            let raw = CGPoint(x: (location.x - diameter / 2) / travel,
                              y: hint == .horizontal ? 0 : (location.y - diameter / 2) / travel)
            return ThumbStickFace.clamped(raw)
        }
    }
}

// MARK: - 2. Round action button

extension SpoonBallKit {
    /// A round action button: a symbol and a one-word label in a disc. `.primary` is painted in the role's tint
    /// (the main action under the right thumb: Swing, Catch, Throw); `.secondary` is the frosted plate with the
    /// symbol in the tint (Dive, Back). Pressed, it sinks a little and darkens, with a chalk ring inside its edge
    /// and a light tap; disabled (`.disabled(true)`) it is an oat disc with quiet ink.
    ///
    /// Two ways to trigger it: `action` on a tap (fires on lift, if the thumb is still on the button and the
    /// button still enabled), or `onPress` and `onRelease` for a hold (fires as the thumb goes down and as it
    /// lifts, wherever it lifts). A hold always gets its `onRelease`: when the touch is cancelled by the system
    /// (Notification Center, a call, the view going away) and when the button is disabled mid-hold. A cancelled
    /// tap fires nothing.
    ///
    /// With `progress` a timing ring runs round the outside, clockwise from the top (0 ... 1), in neutral ink,
    /// with the `window` (the timing sweet spot) marked in gold on a chalk edge; the ring's head turns gold and
    /// swells while it is inside the window, so the cue is never colour alone. The ring never takes the team tint.
    ///
    ///     SpoonBallKit.ActionButton("Catch", systemImage: "hand.raised.fill", tint: team, action: catchBall)
    ///     SpoonBallKit.ActionButton("Swing", systemImage: "hand.tap.fill", tint: team, progress: load,
    ///                               onPress: startLoad, onRelease: swing)
    struct ActionButton: View {
        enum Emphasis: Sendable, Hashable {
            case primary
            case secondary
        }

        private enum Trigger {
            case tap(() -> Void)
            case hold(press: () -> Void, release: () -> Void)
        }

        let title: String
        let systemImage: String
        let emphasis: Emphasis
        let tint: Color
        let size: CGFloat?
        let progress: Double?
        let window: ClosedRange<Double>?
        let hint: String?
        /// Ink ticks across the timing ring, as shares of it (the swing's tap, half and full power).
        let marks: [Double]
        /// How much of the circle the ring's track covers, from the top clockwise (1: all of it). A meter that
        /// fills only part of the way round (the swing's) draws its track only that far, so full reads full.
        let ringSpan: Double
        /// The ring is drawn just inside the disc's edge (`SpoonBallKitGeometry.innerRingInset`) rather than round
        /// it, for a button with no room round it (the Swing disc, under the call slot); the label steps in.
        let ringInside: Bool
        /// What VoiceOver calls it, when that is more than the word on the disc ("Runner on 2nd: go to 3rd" for
        /// "Go 3rd"); nil: the word.
        let spoken: String?
        /// Draws the pressed look whatever the touch says: a teaching ghost, a demo, previews.
        let showsPressed: Bool
        private let trigger: Trigger
        /// A thumb is down on the button. Gesture state, so the system resets it when it cancels the touch
        /// (`onEnded` does not run then); `onChange` of it finishes a press that never ended.
        @GestureState private var touching = false
        /// A press has started (`onPress` sent, for a hold) and has not been finished yet.
        @State private var pressed = false
        @State private var presses = 0
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        /// A tap button: `action` on lift.
        init(_ title: String, systemImage: String, emphasis: Emphasis = .primary, tint: Color, size: CGFloat? = nil,
             progress: Double? = nil, window: ClosedRange<Double>? = nil, marks: [Double] = [], ringSpan: Double = 1,
             ringInside: Bool = false, hint: String? = nil, spoken: String? = nil, showsPressed: Bool = false,
             action: @escaping () -> Void) {
            self.title = title
            self.systemImage = systemImage
            self.emphasis = emphasis
            self.tint = tint
            self.size = size
            self.progress = progress
            self.window = window
            self.marks = marks
            self.ringSpan = ringSpan
            self.ringInside = ringInside
            self.hint = hint
            self.spoken = spoken
            self.showsPressed = showsPressed
            self.trigger = .tap(action)
        }

        /// A hold button: `onPress` as the thumb goes down, `onRelease` as it lifts (or the touch is cancelled,
        /// or the button is disabled mid-hold).
        init(_ title: String, systemImage: String, emphasis: Emphasis = .primary, tint: Color, size: CGFloat? = nil,
             progress: Double? = nil, window: ClosedRange<Double>? = nil, marks: [Double] = [], ringSpan: Double = 1,
             ringInside: Bool = false, hint: String? = nil, spoken: String? = nil, showsPressed: Bool = false,
             onPress: @escaping () -> Void, onRelease: @escaping () -> Void) {
            self.title = title
            self.systemImage = systemImage
            self.emphasis = emphasis
            self.tint = tint
            self.size = size
            self.progress = progress
            self.window = window
            self.marks = marks
            self.ringSpan = ringSpan
            self.ringInside = ringInside
            self.hint = hint
            self.spoken = spoken
            self.showsPressed = showsPressed
            self.trigger = .hold(press: onPress, release: onRelease)
        }

        private var diameter: CGFloat {
            size ?? (emphasis == .primary ? Metrics.primaryButton : Metrics.secondaryButton)
        }

        private var isPressed: Bool { (pressed || showsPressed) && isEnabled }

        var body: some View {
            let d = diameter
            face(d)
                .overlay {
                    if let progress {
                        TimingRing(progress: progress, window: window, marks: marks, span: ringSpan)
                            .padding(ringInside ? SpoonBallKitGeometry.innerRingInset
                                     : -(Metrics.ringGap + Metrics.ringWidth))
                    }
                }
                .contentShape(Circle())
                .gesture(touch(d))
                // The touch went away without an end (a system cancel): finish the press, with no tap. Deferred a
                // turn of the run loop, so a normal lift's `onEnded` (which may fire the tap) always goes first,
                // whichever order SwiftUI delivers the two in; `finishPress` then finds nothing left to do.
                .onChange(of: touching) { _, down in
                    if !down { DispatchQueue.main.async { finishPress(fire: false) } }
                }
                // Disabled mid-press: a hold still gets its release; a tap is dropped.
                .onChange(of: isEnabled) { _, enabled in
                    if !enabled { finishPress(fire: false) }
                }
                // Taken off screen mid-press: a hold still gets its release.
                .onDisappear { finishPress(fire: false) }
                .sensoryFeedback(.impact(weight: .light), trigger: presses)
                // VoiceOver meets a real button, so a disabled one is read as dimmed, as the system's buttons are.
                .accessibilityRepresentation {
                    Button { activate() } label: { Text(spoken ?? title) }
                        .disabled(!isEnabled)
                        .accessibilityValue(progress.map { Text(TimingRing.describe($0, window: window)) } ?? Text(""))
                        .accessibilityHint(hint.map { Text($0) } ?? Text(""))
                }
        }

        private func face(_ d: CGFloat) -> some View {
            let primary = emphasis == .primary
            let labelInk: AnyShapeStyle = !isEnabled ? AnyShapeStyle(SpoonBallKit.Palette.quietInk)
                : primary ? AnyShapeStyle(ReadableLabel(on: tint)) : AnyShapeStyle(SpoonBallKit.Palette.ink)
            let symbolInk: AnyShapeStyle = !isEnabled || primary ? labelInk : AnyShapeStyle(tint)
            return VStack(spacing: d * 0.02) {
                Image(systemName: systemImage)
                    .font(.system(size: d * (primary ? 0.3 : 0.32), weight: .bold))
                    .foregroundStyle(symbolInk)
                    .symbolEffect(.bounce, value: presses)
                Text(title)
                    .font(primary ? .headline.weight(.heavy) : .subheadline.weight(.heavy))
                    .fontDesign(.rounded)
                    .foregroundStyle(labelInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(ringInside && progress != nil
                     ? SpoonBallKitGeometry.innerRingInset + Metrics.ringWidth + 4 : d * 0.12)
            .frame(width: d, height: d)
            .background { disc }
            .overlay {
                // Pressed: a chalk ring just inside the edge, so the press shows even without the sink.
                Circle()
                    .strokeBorder(SpoonBallKit.Palette.chalk.opacity(0.85), lineWidth: 3)
                    .padding(4)
                    .opacity(isPressed ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .scaleEffect(isPressed && !reduceMotion ? 0.93 : 1)
            .brightness(isPressed ? -0.07 : 0)
            .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: isPressed)
            .animation(AppTheme.Motion.state, value: isEnabled)
        }

        @ViewBuilder
        private var disc: some View {
            if !isEnabled {
                Circle().fill(.clear).spoonBallPaint(in: Circle(), tint: SpoonBallKit.Palette.track)
            } else if emphasis == .primary {
                Circle().fill(.clear).spoonBallPaint(in: Circle(), tint: tint)
            } else {
                Circle().fill(.clear).spoonBallPlate(in: Circle())
            }
        }

        private func touch(_ d: CGFloat) -> some Gesture {
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($touching) { _, down, _ in down = true }
                .onChanged { _ in
                    guard isEnabled, !pressed else { return }
                    pressed = true
                    presses += 1
                    if case .hold(let press, _) = trigger { press() }
                }
                .onEnded { drag in
                    // A tap counts if the thumb lifts on the button (a little slack round its edge).
                    let dx = drag.location.x - d / 2, dy = drag.location.y - d / 2
                    finishPress(fire: (dx * dx + dy * dy).squareRoot() <= d / 2 + 20)
                }
        }

        /// Ends a press that started, once: a hold sends its release whatever happened; a tap fires only when
        /// `fire` (it lifted on the button) and the button is still enabled.
        private func finishPress(fire: Bool) {
            guard pressed else { return }
            pressed = false
            switch trigger {
            case .tap(let action):
                guard fire, isEnabled else { return }
                action()
            case .hold(_, let release):
                release()
            }
        }

        private func activate() {
            guard isEnabled else { return }
            presses += 1
            switch trigger {
            case .tap(let action): action()
            case .hold(let press, let release):
                press()
                release()
            }
        }
    }

    /// The timing ring round an action button: an oat track with a chalk edge, the window in gold between chalk
    /// edges, the progress in neutral ink running clockwise from the top, and a head that turns gold and swells
    /// inside the window. Timing colours only: never a team's.
    struct TimingRing: View {
        let progress: Double
        let window: ClosedRange<Double>?
        /// Ink ticks across the ring at these shares (0 ... 1, clockwise from the top): fixed points on the way
        /// round, such as the swing's tap, half and full power.
        var marks: [Double] = []
        /// How far round the track goes (1: the whole circle; less: a meter that stops short of the top).
        var span: Double = 1

        var body: some View {
            Canvas { ctx, size in
                let lw = Metrics.ringWidth
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width, size.height) / 2 - lw / 2
                let p = min(max(progress, 0), 1)
                func arc(_ a: Double, _ b: Double) -> Path {
                    var path = Path()
                    path.addArc(center: centre, radius: radius, startAngle: .degrees(-90 + 360 * a),
                                endAngle: .degrees(-90 + 360 * b), clockwise: false)
                    return path
                }
                let s = min(max(span, 0), 1)
                let full = s >= 1 ? Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius,
                                                           width: 2 * radius, height: 2 * radius)) : arc(0, s)
                ctx.stroke(full, with: .color(SpoonBallKit.Palette.chalk.opacity(0.9)),
                           style: StrokeStyle(lineWidth: lw + 3, lineCap: .round))
                ctx.stroke(full, with: .color(SpoonBallKit.Palette.track), style: StrokeStyle(lineWidth: lw, lineCap: .round))
                if let window {
                    let lo = max(window.lowerBound, 0), hi = min(window.upperBound, 1)
                    ctx.stroke(arc(lo, hi), with: .color(SpoonBallKit.Palette.perfect),
                               style: StrokeStyle(lineWidth: lw, lineCap: .butt))
                    // The window's chalk edges (its outline, so it is not colour alone).
                    for edge in [lo, hi] {
                        let a = Angle.degrees(-90 + 360 * edge).radians
                        var tick = Path()
                        tick.move(to: CGPoint(x: centre.x + (radius - lw / 2 - 1) * CGFloat(cos(a)),
                                              y: centre.y + (radius - lw / 2 - 1) * CGFloat(sin(a))))
                        tick.addLine(to: CGPoint(x: centre.x + (radius + lw / 2 + 1) * CGFloat(cos(a)),
                                                 y: centre.y + (radius + lw / 2 + 1) * CGFloat(sin(a))))
                        ctx.stroke(tick, with: .color(SpoonBallKit.Palette.chalk),
                                   style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    }
                }
                for mark in marks {
                    let a = Angle.degrees(-90 + 360 * min(max(mark, 0), 1)).radians
                    var tick = Path()
                    tick.move(to: CGPoint(x: centre.x + (radius - lw / 2 - 1) * CGFloat(cos(a)),
                                          y: centre.y + (radius - lw / 2 - 1) * CGFloat(sin(a))))
                    tick.addLine(to: CGPoint(x: centre.x + (radius + lw / 2 + 1) * CGFloat(cos(a)),
                                             y: centre.y + (radius + lw / 2 + 1) * CGFloat(sin(a))))
                    ctx.stroke(tick, with: .color(SpoonBallKit.Palette.ink.opacity(0.45)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                if p > 0.003 {
                    ctx.stroke(arc(0, p), with: .color(SpoonBallKit.Palette.progress),
                               style: StrokeStyle(lineWidth: lw * 0.55, lineCap: .round))
                    let inside = window?.contains(p) ?? false
                    let a = Angle.degrees(-90 + 360 * p).radians
                    let head = CGPoint(x: centre.x + radius * CGFloat(cos(a)), y: centre.y + radius * CGFloat(sin(a)))
                    let r: CGFloat = inside ? lw * 0.95 : lw * 0.7
                    let dot = Path(ellipseIn: CGRect(x: head.x - r, y: head.y - r, width: 2 * r, height: 2 * r))
                    ctx.fill(dot, with: .color(inside ? SpoonBallKit.Palette.perfect : SpoonBallKit.Palette.chalk))
                    ctx.stroke(dot, with: .color(SpoonBallKit.Palette.ink.opacity(0.85)), lineWidth: 1.5)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        /// Words for the ring, for VoiceOver.
        static func describe(_ progress: Double, window: ClosedRange<Double>?) -> String {
            let percent = Int((min(max(progress, 0), 1) * 100).rounded())
            if let window, window.contains(progress) { return "\(percent) percent, now" }
            return "\(percent) percent"
        }
    }
}

// MARK: - 3. Hold meter

extension SpoonBallKit {
    /// A hold-and-release meter: while the thumb is down the needle climbs from 0 to 1; let go in the sweet spot.
    /// The track shows the zones (the building stretch in oat, good in sky blue, perfect in gold with chalk edges,
    /// boiling over in plum) and the needle is a chalk knob with an ink edge that turns gold and swells in the
    /// perfect zone, so the cue is never colour alone. Three shapes: an `.arc` gauge (240 degrees, the pitching
    /// meter beside the thumb), a `.bar` (left to right) and a `.column` (bottom to top, a throw meter beside a
    /// button). The caller owns the clock: pass the needle each frame (a `TimelineView`). Size it with a frame:
    /// an arc wants about 3:2 (168 x 112), a bar about 200 x 34, a column about 34 x 160.
    ///
    ///     SpoonBallKit.HoldMeter(value: needle, zones: .pitch(kind), style: .arc, isHolding: winding,
    ///                            caption: winding ? "Let go in the gold" : "Hold to throw")
    struct HoldMeter: View {
        enum Style: Sendable, Hashable {
            case arc
            case bar
            case column
        }

        /// The meter's zones, as shares of the track (0 ... 1).
        struct Zones: Sendable, Hashable {
            /// Good timing.
            var good: ClosedRange<Double>
            /// Perfect timing (inside `good`).
            var perfect: ClosedRange<Double>
            /// From here to the end the meter boils over (nil: it never does).
            var overflowsAt: Double?

            init(good: ClosedRange<Double>, perfect: ClosedRange<Double>, overflowsAt: Double? = nil) {
                self.good = good
                self.perfect = perfect
                self.overflowsAt = overflowsAt
            }

            /// A pitch's zones, as the host judges them (`Baseball.PitchKind`): perfect and good round the sweet
            /// spot, wild past the good band.
            static func pitch(_ kind: Baseball.PitchKind) -> Zones {
                let goodTop = kind.sweetSpot + kind.goodBand
                return Zones(good: max(0, kind.sweetSpot - kind.goodBand)...min(1, goodTop),
                             perfect: max(0, kind.sweetSpot - kind.perfectBand)...min(1, kind.sweetSpot + kind.perfectBand),
                             overflowsAt: goodTop < 1 ? goodTop : nil)
            }

            /// Where `value` falls.
            func zone(of value: Double) -> Zone {
                if perfect.contains(value) { return .perfect }
                if good.contains(value) { return .good }
                if let overflowsAt, value >= overflowsAt { return .over }
                return .building
            }
        }

        enum Zone: Sendable, Hashable {
            case building, good, perfect, over

            /// The word VoiceOver says.
            var word: String {
                switch self {
                case .building: return "building"
                case .good: return "good"
                case .perfect: return "perfect, let go"
                case .over: return "too much"
                }
            }
        }

        /// The needle, 0 ... 1.
        let value: Double
        let zones: Zones
        var style: Style = .arc
        /// A thumb is holding (the knob lifts off the track a little).
        var isHolding: Bool = false
        /// A short line in the bowl of the arc: "Hold", "Let go!" (shrinks to fit; keep it to a few words). The
        /// bar and the column show none: put a `HintPill` beside them.
        var caption: String? = nil
        /// What VoiceOver calls it.
        var label: String = "Power meter"
        /// The bar's or column's track thickness (nil: the kit's `Metrics.meterTrack`, 14), at most the frame's
        /// thickness less 16. The big pitch meter uses a fat one.
        var trackWidth: CGFloat? = nil
        /// The big meter's marks (bar and column): a gold arrow over the gold window pointing at where to let go,
        /// and a tall needle across the track for the value instead of a round knob, so the knob never hides the
        /// window it is passing through.
        var pointer: Bool = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let v = min(max(value, 0), 1)
            let zone = zones.zone(of: v)
            Canvas { ctx, size in
                switch style {
                case .arc: drawArc(&ctx, size: size, value: v, zone: zone)
                case .bar: drawBar(&ctx, size: size, value: v, zone: zone, vertical: false)
                case .column: drawBar(&ctx, size: size, value: v, zone: zone, vertical: true)
                }
            }
            .overlay {
                // The caption sits in the bowl of the arc, clear of the track and the knob.
                if let caption, style == .arc {
                    GeometryReader { geo in
                        let arc = Self.arcGeometry(geo.size)
                        Text(caption)
                            .font(.headline.weight(.heavy))
                            .fontDesign(.rounded)
                            .foregroundStyle(SpoonBallKit.Palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .spoonBallPlate(in: Capsule())
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .frame(maxWidth: max(44, 2 * arc.radius - 2 * Metrics.meterTrack))
                            .position(x: geo.size.width / 2, y: arc.centre.y)
                    }
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
            .accessibilityValue(Text("\(Int((v * 100).rounded())) percent, \(zone.word)"))
        }

        // MARK: Arc

        /// The arc's angles: 150 degrees (bottom left) round through the top to 390 (bottom right), y down.
        private static let arcStart = 150.0
        private static let arcSweep = 240.0

        /// The arc's centre and radius in a frame of `size`: as big as fits, its bowl centred in the frame (the arc
        /// spans from `radius` above its centre to `radius / 2` below, where its ends are).
        static func arcGeometry(_ size: CGSize) -> (centre: CGPoint, radius: CGFloat) {
            let lw = Metrics.meterTrack
            let pad: CGFloat = 6
            let radius = max(1, min((size.width - lw - 2 * pad) / 2, (size.height - lw - 2 * pad) / 1.5))
            return (CGPoint(x: size.width / 2, y: size.height / 2 + 0.25 * radius), radius)
        }

        private func drawArc(_ ctx: inout GraphicsContext, size: CGSize, value: Double, zone: Zone) {
            let lw = Metrics.meterTrack
            let (centre, radius) = Self.arcGeometry(size)
            func angle(_ share: Double) -> Angle { .degrees(Self.arcStart + Self.arcSweep * share) }
            func arc(_ a: Double, _ b: Double) -> Path {
                var path = Path()
                path.addArc(center: centre, radius: radius, startAngle: angle(a), endAngle: angle(b), clockwise: false)
                return path
            }
            func spot(_ share: Double) -> CGPoint {
                let a = angle(share).radians
                return CGPoint(x: centre.x + radius * CGFloat(cos(a)), y: centre.y + radius * CGFloat(sin(a)))
            }
            let whole = arc(0, 1)
            ctx.stroke(whole, with: .color(SpoonBallKit.Palette.chalk.opacity(0.92)),
                       style: StrokeStyle(lineWidth: lw + 5, lineCap: .round))
            ctx.stroke(whole, with: .color(SpoonBallKit.Palette.track), style: StrokeStyle(lineWidth: lw, lineCap: .round))
            ctx.stroke(arc(zones.good.lowerBound, zones.good.upperBound), with: .color(SpoonBallKit.Palette.good),
                       style: StrokeStyle(lineWidth: lw, lineCap: .butt))
            if let over = zones.overflowsAt {
                ctx.stroke(arc(over, 1), with: .color(SpoonBallKit.Palette.over.opacity(0.9)),
                           style: StrokeStyle(lineWidth: lw, lineCap: .round))
            }
            ctx.stroke(arc(zones.perfect.lowerBound, zones.perfect.upperBound), with: .color(SpoonBallKit.Palette.perfect),
                       style: StrokeStyle(lineWidth: lw, lineCap: .butt))
            // The perfect zone's chalk edges (the shape cue, not colour alone).
            for edge in [zones.perfect.lowerBound, zones.perfect.upperBound] {
                let a = angle(edge).radians
                var tick = Path()
                tick.move(to: CGPoint(x: centre.x + (radius - lw / 2) * CGFloat(cos(a)),
                                      y: centre.y + (radius - lw / 2) * CGFloat(sin(a))))
                tick.addLine(to: CGPoint(x: centre.x + (radius + lw / 2) * CGFloat(cos(a)),
                                         y: centre.y + (radius + lw / 2) * CGFloat(sin(a))))
                ctx.stroke(tick, with: .color(SpoonBallKit.Palette.chalk), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            // The trail so far: a thin ink line down the track's middle.
            if value > 0.003 {
                ctx.stroke(arc(0, value), with: .color(SpoonBallKit.Palette.ink.opacity(0.45)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            drawKnob(&ctx, at: spot(value), zone: zone, radius: lw * 0.85)
        }

        // MARK: Bar and column

        private func drawBar(_ ctx: inout GraphicsContext, size: CGSize, value: Double, zone: Zone, vertical: Bool) {
            let lw = max(6, min(trackWidth ?? Metrics.meterTrack, (vertical ? size.width : size.height) - 16))
            let inset: CGFloat = pointer ? 8 : lw * 0.9 + 3
            let track: CGRect
            if vertical {
                track = CGRect(x: (size.width - lw) / 2, y: inset, width: lw, height: max(1, size.height - 2 * inset))
            } else {
                track = CGRect(x: inset, y: (size.height - lw) / 2, width: max(1, size.width - 2 * inset), height: lw)
            }
            func spot(_ share: Double) -> CGPoint {
                vertical ? CGPoint(x: track.midX, y: track.maxY - CGFloat(share) * track.height)
                    : CGPoint(x: track.minX + CGFloat(share) * track.width, y: track.midY)
            }
            func segment(_ a: Double, _ b: Double) -> CGRect {
                let p = spot(a), q = spot(b)
                return vertical ? CGRect(x: track.minX, y: q.y, width: track.width, height: p.y - q.y)
                    : CGRect(x: p.x, y: track.minY, width: q.x - p.x, height: track.height)
            }
            let shape = Path(roundedRect: track, cornerRadius: lw / 2, style: .continuous)
            ctx.stroke(shape, with: .color(SpoonBallKit.Palette.chalk.opacity(0.92)), lineWidth: 5)
            ctx.fill(shape, with: .color(SpoonBallKit.Palette.track))
            var inside = ctx
            inside.clip(to: shape)
            inside.fill(Path(segment(zones.good.lowerBound, zones.good.upperBound)), with: .color(SpoonBallKit.Palette.good))
            if let over = zones.overflowsAt {
                inside.fill(Path(segment(over, 1)), with: .color(SpoonBallKit.Palette.over.opacity(0.9)))
            }
            let perfect = segment(zones.perfect.lowerBound, zones.perfect.upperBound)
            inside.fill(Path(perfect), with: .color(SpoonBallKit.Palette.perfect))
            if pointer {
                // The big meter's gold: ink edges either side (gold on blue alone was hard to see) inside chalk.
                inside.stroke(Path(perfect.insetBy(dx: vertical ? 0 : -1.5, dy: vertical ? -1.5 : 0)),
                              with: .color(SpoonBallKit.Palette.chalk), lineWidth: 3)
                inside.stroke(Path(perfect), with: .color(SpoonBallKit.Palette.ink), lineWidth: 2.5)
            } else {
                inside.stroke(Path(perfect), with: .color(SpoonBallKit.Palette.chalk), lineWidth: 2)
            }
            if value > 0.003 {
                var trail = Path()
                trail.move(to: spot(0))
                trail.addLine(to: spot(value))
                inside.stroke(trail, with: .color(SpoonBallKit.Palette.ink.opacity(0.45)),
                              style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            guard pointer else {
                drawKnob(&ctx, at: spot(value), zone: zone, radius: lw * 0.85)
                return
            }
            // The arrow at the gold: a gold triangle with a chalk edge, just off the track, pointing at the
            // window's middle.
            let gold = spot((zones.perfect.lowerBound + zones.perfect.upperBound) / 2)
            let arrowLength: CGFloat = 15, arrowHalf: CGFloat = 13
            var arrow = Path()
            if vertical {
                let x = track.minX - 4
                arrow.move(to: CGPoint(x: x, y: gold.y))
                arrow.addLine(to: CGPoint(x: x - arrowLength, y: gold.y - arrowHalf))
                arrow.addLine(to: CGPoint(x: x - arrowLength, y: gold.y + arrowHalf))
            } else {
                let y = track.minY - 4
                arrow.move(to: CGPoint(x: gold.x, y: y))
                arrow.addLine(to: CGPoint(x: gold.x - arrowHalf, y: y - arrowLength))
                arrow.addLine(to: CGPoint(x: gold.x + arrowHalf, y: y - arrowLength))
            }
            arrow.closeSubpath()
            ctx.fill(arrow, with: .color(SpoonBallKit.Palette.perfect))
            ctx.stroke(arrow, with: .color(SpoonBallKit.Palette.ink),
                       style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            drawNeedle(&ctx, at: spot(value), zone: zone, across: lw + 18, vertical: vertical)
        }

        /// The big meter's needle: a thick, tall rounded bar across the track in ink, edged in chalk, so it stands
        /// out on the pale track, the blue and the gold alike (a chalk needle on the oat track was lost); in the
        /// gold it turns gold with an ink edge and a halo, past the top plum. It never hides the window.
        private func drawNeedle(_ ctx: inout GraphicsContext, at point: CGPoint, zone: Zone, across: CGFloat,
                                vertical: Bool) {
            let thin: CGFloat = isHolding ? 12 : 11
            let rect = vertical ? CGRect(x: point.x - across / 2, y: point.y - thin / 2, width: across, height: thin)
                : CGRect(x: point.x - thin / 2, y: point.y - across / 2, width: thin, height: across)
            let shape = Path(roundedRect: rect, cornerRadius: thin / 2, style: .continuous)
            if zone == .perfect {
                let halo = Path(roundedRect: rect.insetBy(dx: -7, dy: -7), cornerRadius: thin / 2 + 7, style: .continuous)
                ctx.fill(halo, with: .color(SpoonBallKit.Palette.perfect.opacity(0.45)))
            }
            let fill = zone == .perfect ? SpoonBallKit.Palette.perfect
                : zone == .over ? SpoonBallKit.Palette.over : SpoonBallKit.Palette.ink
            ctx.stroke(shape, with: .color(SpoonBallKit.Palette.chalk), lineWidth: 5)
            ctx.fill(shape, with: .color(fill))
            if zone == .perfect || zone == .over {
                ctx.stroke(shape, with: .color(SpoonBallKit.Palette.ink), lineWidth: 2.5)
            }
        }

        // MARK: Knob

        private func drawKnob(_ ctx: inout GraphicsContext, at point: CGPoint, zone: Zone, radius: CGFloat) {
            let perfect = zone == .perfect
            let r = radius * (perfect ? 1.18 : 1) * (isHolding ? 1.06 : 1)
            if isHolding {
                let shadow = Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r + 2, width: 2 * r, height: 2 * r))
                ctx.fill(shadow, with: .color(AppTheme.Shadow.warm.opacity(0.22)))
            }
            if perfect {
                let halo = Path(ellipseIn: CGRect(x: point.x - r - 5, y: point.y - r - 5, width: 2 * r + 10, height: 2 * r + 10))
                ctx.fill(halo, with: .color(SpoonBallKit.Palette.perfect.opacity(0.3)))
            }
            let dot = Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r))
            let fill = zone == .perfect ? SpoonBallKit.Palette.perfect
                : zone == .over ? SpoonBallKit.Palette.over : SpoonBallKit.Palette.chalk
            ctx.fill(dot, with: .color(fill))
            ctx.stroke(dot, with: .color(SpoonBallKit.Palette.ink.opacity(0.85)), lineWidth: 2)
        }
    }
}

// MARK: - 3b. Meter card (a meter where the thumb isn't)

extension SpoonBallKit {
    /// A meter shown while a thumb holds a button, where the thumb never covers it, reading at a glance: a plate
    /// with the button's symbol and one short word, so the meter is never read by its colour or length alone. The
    /// pitch's (`SpoonBallPitchingLayout.timingMeter`, 176 x 128, right under the scoreboard) is a big word over a
    /// fat bar with its gold arrow; a short card puts the word beside the meter instead. (The swing's power meter is
    /// a long bar over the turn strip, `SwingPowerCard`.) The caller fades it in and out; it takes no touches and is
    /// hidden from VoiceOver (the button it belongs to carries the value).
    ///
    ///     SpoonBallKit.MeterCard(caption: "Now!", systemImage: kind.symbol) {
    ///         SpoonBallKit.HoldMeter(value: needle, zones: zones, style: .bar, trackWidth: 30, pointer: true)
    ///     }
    struct MeterCard<Meter: View>: View {
        let caption: String
        var systemImage: String? = nil
        /// The card's size: the word sits over the meter on a card this tall or taller, beside it otherwise.
        var size: CGSize = SpoonBallPitchingLayout.timingMeterSize
        @ViewBuilder let meter: Meter

        /// The least height that stacks the word over the meter.
        static var stackedHeight: CGFloat { 90 }

        var body: some View {
            let stacked = size.height >= Self.stackedHeight
            let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 2))
            layout {
                HStack(spacing: 4) {
                    // Beside the bar there is room for the word alone.
                    if stacked, let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 22, weight: .bold))
                    }
                    Text(caption)
                        .font(stacked ? .largeTitle.weight(.heavy) : .title3.weight(.heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
                .frame(width: stacked ? nil : 54, height: stacked ? 40 : nil)
                meter
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .fontDesign(.rounded)
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(width: size.width, height: size.height)
            .spoonBallPlate(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - 4. Base picker

extension SpoonBallKit {
    /// A round base picker: four round bases on a soft round plate, set out like the field from home (second at
    /// the top, first on the right, third on the left, home at the bottom), joined by chalk base paths, with an
    /// optional round button in the middle ("All"). One picker serves the throw pad (where to throw) and the
    /// runner picker (which runner to send). Each base has a look:
    ///
    /// - `.empty`: nothing there (no play, no runner): faint, takes no touch.
    /// - `.waiting`: can be picked in a moment (the throw pad before the pick opens): the plate with full ink and
    ///   no ring yet, takes no touch.
    /// - `.live`: can be picked: the plate with a ring in the tint.
    /// - `.best`: the one to pick (the best throw): painted in the tint with a butter halo and a star badge.
    /// - `.selected`: picked: painted in the tint with a check badge.
    /// - `.done`: was in play, not now (scored, out, thrown past): faint, takes no touch.
    ///
    /// A base may also carry a state badge (`Base.badge`, an SF Symbol in a chalk circle at its lower left: a
    /// runner running or waiting), so a state is never told by colour alone. A picker that never has a `.best`
    /// base (`showsBest` false, the runner picker) packs its bases closer, with no room kept for the halo.
    ///
    /// The picker's size is the caller's (`SpoonBallKit.BasePicker.side(buttonSide:hasCentre:showsBest:)` says
    /// how big it draws).
    ///
    ///     SpoonBallKit.BasePicker(bases: [.init(.first, look: .live), .init(.second, look: .best), ...],
    ///                             tint: team, onPick: { throwTo($0.base) })
    struct BasePicker: View {
        enum Spot: Sendable, Hashable, CaseIterable {
            case first, second, third, home

            /// The base number: first 1 ... home 4.
            var base: Int {
                switch self {
                case .first: return 1
                case .second: return 2
                case .third: return 3
                case .home: return 4
                }
            }

            /// The short label: "1st", "2nd", "3rd", "Home".
            var shortTitle: String {
                switch self {
                case .first: return "1st"
                case .second: return "2nd"
                case .third: return "3rd"
                case .home: return "Home"
                }
            }

            /// Where it sits from the picker's centre, as a unit vector (y down).
            var direction: CGPoint {
                switch self {
                case .first: return CGPoint(x: 1, y: 0)
                case .second: return CGPoint(x: 0, y: -1)
                case .third: return CGPoint(x: -1, y: 0)
                case .home: return CGPoint(x: 0, y: 1)
                }
            }
        }

        enum Look: Sendable, Hashable {
            case empty, waiting, live, best, selected, done

            /// A base in this look takes a touch.
            var takesTouch: Bool { self == .live || self == .best || self == .selected }
        }

        /// One base on the picker.
        struct Base: Identifiable, Sendable, Hashable {
            var spot: Spot
            var look: Look
            /// What it says (default the base's short title; "Bat" for the batter on the runner picker).
            var title: String
            /// What VoiceOver calls it ("Throw to second", "Runner on first").
            var spoken: String
            /// A state badge's SF Symbol ("figure.run": running), nil: none.
            var badge: String?
            var id: Spot { spot }

            init(_ spot: Spot, look: Look, title: String? = nil, spoken: String? = nil, badge: String? = nil) {
                self.spot = spot
                self.look = look
                self.title = title ?? spot.shortTitle
                self.spoken = spoken ?? (title ?? spot.shortTitle)
                self.badge = badge
            }
        }

        /// The middle button ("All").
        struct Centre: Sendable, Hashable {
            var title: String
            var isSelected: Bool
            var spoken: String

            init(_ title: String, isSelected: Bool, spoken: String? = nil) {
                self.title = title
                self.isSelected = isSelected
                self.spoken = spoken ?? title
            }
        }

        let bases: [Base]
        var centre: Centre? = nil
        let tint: Color
        var buttonSide: CGFloat = Metrics.baseButton
        let onPick: (Spot) -> Void
        var onCentre: (() -> Void)? = nil
        /// Whether a base can be `.best` (the throw pad's picker); false packs the bases closer (the runner
        /// picker), and a `.best` base is then drawn `.live`, so its halo never reaches past the room kept.
        var showsBest: Bool = true
        /// The runner picker's runners (`RunnerDot`), asked every frame while `dotsMoving` (otherwise when the
        /// picker redraws): each a dot on the chalk base path where the runner is, with a small chevron the way
        /// they are going; the picked runner's painted in the tint and a size bigger. Drawn only (the bases take
        /// the touches: each picks the runner who started the play there).
        var dots: (() -> [RunnerDot])? = nil
        var dotsMoving = false

        /// The plate's diameter for bases of `buttonSide`, with or without the middle button.
        /// (The maths is `SpoonBallKitGeometry`'s, platform-free, so the play layouts are tested with it.)
        static func side(buttonSide: CGFloat, hasCentre: Bool = false, showsBest: Bool = true) -> CGFloat {
            SpoonBallKitGeometry.pickerSide(buttonSide: buttonSide, hasCentre: hasCentre, halo: showsBest)
        }

        /// From the centre to each base's centre: far enough that a base (with its `.best` halo, `haloReach` out
        /// from its edge, when it can have one) keeps a clear `centreGap` from the middle button, when there is one.
        static func spread(_ buttonSide: CGFloat, hasCentre: Bool = false, showsBest: Bool = true) -> CGFloat {
            SpoonBallKitGeometry.pickerSpread(buttonSide, hasCentre: hasCentre, halo: showsBest)
        }

        /// The middle button's diameter for bases of `buttonSide`.
        static func centreSide(_ buttonSide: CGFloat) -> CGFloat { SpoonBallKitGeometry.centreSide(buttonSide) }

        /// How far the `.best` halo reaches out past a base's edge, and the clear gap kept from it to the middle
        /// button. The plate's padding covers the halo at the rim.
        static let haloReach: CGFloat = SpoonBallKitGeometry.haloReach
        static let centreGap: CGFloat = SpoonBallKitGeometry.centreGap
        static let platePadding: CGFloat = SpoonBallKitGeometry.platePadding

        var body: some View {
            let b = max(buttonSide, Metrics.smallestBase)
            let total = Self.side(buttonSide: b, hasCentre: centre != nil, showsBest: showsBest)
            let half = total / 2
            let spread = Self.spread(b, hasCentre: centre != nil, showsBest: showsBest)
            func spotPoint(_ spot: Spot) -> CGPoint {
                CGPoint(x: half + spot.direction.x * spread, y: half + spot.direction.y * spread)
            }
            return ZStack {
                Circle()
                    .fill(.clear)
                    .spoonBallPlate(in: Circle())
                // The base paths: a chalk diamond through the four bases, round at the corners.
                Path { p in
                    p.move(to: spotPoint(.home))
                    p.addLine(to: spotPoint(.first))
                    p.addLine(to: spotPoint(.second))
                    p.addLine(to: spotPoint(.third))
                    p.closeSubpath()
                }
                .stroke(SpoonBallKit.Palette.chalk, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .overlay {
                    Path { p in
                        p.move(to: spotPoint(.home))
                        p.addLine(to: spotPoint(.first))
                        p.addLine(to: spotPoint(.second))
                        p.addLine(to: spotPoint(.third))
                        p.closeSubpath()
                    }
                    .stroke(SpoonBallKit.Palette.ink.opacity(0.1), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                }
                .accessibilityHidden(true)
                if let centre {
                    CentreButton(centre: centre, tint: tint, side: Self.centreSide(b)) {
                        onCentre?()
                    }
                    .position(x: half, y: half)
                }
                // Read in base order, first round to home.
                ForEach(bases.sorted { $0.spot.base < $1.spot.base }) { base in
                    BaseButton(base: showsBest || base.look != .best ? base : Self.unlit(base), tint: tint, side: b) {
                        onPick(base.spot)
                    }
                    .position(spotPoint(base.spot))
                }
                if let dots {
                    // Over the bases, so a runner on one shows on its rim; takes no touch. Every frame the runners
                    // are read afresh and laid out as plain views at their points: values SwiftUI compares, so
                    // each frame moves them. (The Canvas drawn here before read them inside its drawing closure,
                    // and in John's Nov 21 playtest its dots stood still between the host's runner events.)
                    TimelineView(.animation(paused: !dotsMoving)) { _ in
                        let list = dots()
                        ZStack {
                            ForEach(list) { dot in
                                let place = Self.pathPoint(dot.s, centre: CGPoint(x: half, y: half), spread: spread,
                                                           buttonSide: b)
                                RunnerDotMark(dot: dot, tint: tint, along: place.along)
                                    .position(place.point)
                            }
                        }
                        .frame(width: total, height: total)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .frame(width: total, height: total)
            .accessibilityElement(children: .contain)
        }

        /// Where a runner `s` bases round (0 home ... 4 home again) sits on the picker's chalk diamond, and the way
        /// along it (a unit vector, y down): between two bases' rims, a little inside each, so the whole of a leg
        /// shows between the buttons (a runner just off a base is on its rim).
        static func pathPoint(_ s: Double, centre: CGPoint, spread: CGFloat, buttonSide: CGFloat)
            -> (point: CGPoint, along: CGVector) {
            let order: [Spot] = [.home, .first, .second, .third, .home]
            let c = min(max(s, 0), 4)
            let i = min(Int(c), 3)
            let f = CGFloat(c - Double(i))
            let a = order[i].direction, z = order[i + 1].direction
            let from = CGPoint(x: centre.x + a.x * spread, y: centre.y + a.y * spread)
            let to = CGPoint(x: centre.x + z.x * spread, y: centre.y + z.y * spread)
            let dx = to.x - from.x, dy = to.y - from.y
            let length = max((dx * dx + dy * dy).squareRoot(), 1)
            let inset = min(buttonSide * dotInset, length / 2)
            let d = inset + f * (length - 2 * inset)
            return (CGPoint(x: from.x + dx / length * d, y: from.y + dy / length * d),
                    CGVector(dx: dx / length, dy: dy / length))
        }

        /// How far inside a base's rim (a share of the base's width from its middle) a runner dot starts and ends.
        static let dotInset: CGFloat = 0.3
        /// A runner dot's diameter, and the picked runner's.
        static let dotSide: CGFloat = 18
        static let pickedDotSide: CGFloat = 23

        /// A `.best` base on a picker with no room for the halo: drawn `.live`.
        private static func unlit(_ base: Base) -> Base {
            var plain = base
            plain.look = .live
            return plain
        }
    }

    /// One runner's dot on the runner picker (`RunnerDot`): ink with a chalk ring, the picked runner's painted in
    /// the tint and a size bigger, and a small chalk chevron the way they run (back toward the base behind on a
    /// Back). `along`: the base path's way here (a unit vector, y down). Drawing only.
    private struct RunnerDotMark: View {
        let dot: RunnerDot
        let tint: Color
        let along: CGVector

        var body: some View {
            let side = dot.picked ? BasePicker.pickedDotSide : BasePicker.dotSide
            ZStack {
                Circle().fill(dot.picked ? tint : SpoonBallKit.Palette.ink)
                Circle().strokeBorder(SpoonBallKit.Palette.chalk, lineWidth: dot.picked ? 3 : 2.5)
                if dot.heading != 0 {
                    Chevron()
                        .stroke(SpoonBallKit.Palette.chalk,
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .frame(width: side * 0.4, height: side * 0.4)
                        .rotationEffect(.radians(Double(atan2(along.dy, along.dx)) + (dot.heading < 0 ? .pi : 0)))
                }
            }
            .frame(width: side, height: side)
        }

        /// A chevron pointing right (+x), in its frame.
        private struct Chevron: Shape {
            func path(in rect: CGRect) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.1, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.maxY))
                return p
            }
        }
    }

    /// One base on the picker.
    private struct BaseButton: View {
        let base: BasePicker.Base
        let tint: Color
        let side: CGFloat
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                BaseFace(title: base.title, look: base.look, tint: tint, side: side, badge: base.badge)
            }
            .buttonStyle(.pressable)
            .disabled(!base.look.takesTouch)
            .accessibilityLabel(Text(base.spoken))
            .accessibilityHint(base.look == .best ? Text("The best one") : Text(""))
            .accessibilityAddTraits(base.look == .selected ? .isSelected : [])
            .accessibilityHidden(base.look == .empty)
        }
    }

    /// How a base on a base picker looks, drawing only: the round base with its name, in its `look` (see
    /// `BasePicker`). `BasePicker` puts it in a button; a caller that takes the touches itself (the throw pad,
    /// whose touch rules are its own) draws it as it is, passing `pressed` while a thumb is on it and, for the
    /// best throw, a gently breathing halo (`haloScale`, 1 at rest and under Reduce Motion). `paintsLive`: a
    /// `.live` base is painted in the tint with a light label and a chalk ring inside its edge (the throw pad,
    /// where "pick now" must stand right out from "in a moment"), rather than the plate with a tinted ring.
    /// `badge`: a state symbol in a chalk circle at the lower left.
    struct BaseFace: View {
        let title: String
        let look: BasePicker.Look
        let tint: Color
        var side: CGFloat = Metrics.baseButton
        var pressed: Bool = false
        var haloScale: CGFloat = 1
        var paintsLive: Bool = false
        var badge: String? = nil
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var painted: Bool { look == .best || look == .selected || (paintsLive && look == .live) }

        var body: some View {
            Text(title)
                .font(side >= 64 ? .title3.weight(.heavy) : .headline.weight(.heavy))
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(painted ? AnyShapeStyle(ReadableLabel(on: tint))
                                 : AnyShapeStyle(look == .live || look == .waiting ? SpoonBallKit.Palette.ink
                                                 : SpoonBallKit.Palette.quietInk))
                .padding(side * 0.12)
                .frame(width: side, height: side)
                .background { disc }
                .overlay {
                    if look == .live {
                        // Painted: a chalk ring inside the edge; on the plate: a ring in the tint.
                        Circle().strokeBorder(paintsLive ? SpoonBallKit.Palette.chalk : tint, lineWidth: 3).padding(3)
                    }
                }
                .overlay {
                    if look == .best {
                        Circle().strokeBorder(SpoonBallKit.Palette.best, lineWidth: 4)
                            .padding(-BasePicker.haloReach)
                            .scaleEffect(reduceMotion ? 1 : haloScale)
                    }
                }
                .overlay {
                    // Pressed: a chalk ring just inside the edge, as the action buttons show it.
                    Circle()
                        .strokeBorder(SpoonBallKit.Palette.chalk.opacity(0.85), lineWidth: 3)
                        .padding(4)
                        .opacity(pressed && look.takesTouch ? 1 : 0)
                }
                .overlay(alignment: .topTrailing) { cornerBadge }
                .overlay(alignment: .bottomLeading) { stateBadge }
                .opacity(look == .empty ? 0.4 : look == .done ? 0.5 : 1)
                .scaleEffect(pressed && look.takesTouch && !reduceMotion ? 0.94 : 1)
                .brightness(pressed && look.takesTouch ? -0.06 : 0)
                .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: look)
                .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: pressed)
        }

        @ViewBuilder
        private var disc: some View {
            if painted {
                Circle().fill(.clear).spoonBallPaint(in: Circle(), tint: tint)
            } else {
                Circle().fill(.clear).spoonBallPlate(in: Circle())
            }
        }

        /// The state badge (`badge`): ink on chalk, at the lower left, so it never covers the check or the star.
        @ViewBuilder
        private var stateBadge: some View {
            if let badge {
                let d = max(22, side * 0.34)
                Image(systemName: badge)
                    .font(.system(size: d * 0.52, weight: .heavy))
                    .foregroundStyle(SpoonBallKit.Palette.ink)
                    .frame(width: d, height: d)
                    .background(SpoonBallKit.Palette.chalk, in: Circle())
                    .overlay { Circle().strokeBorder(tint, lineWidth: 2) }
                    .offset(x: -d * 0.18, y: d * 0.18)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }

        @ViewBuilder
        private var cornerBadge: some View {
            let d = max(22, side * 0.34)
            if look == .best || look == .selected {
                Image(systemName: look == .best ? "star.fill" : "checkmark")
                    .font(.system(size: d * 0.5, weight: .heavy))
                    .foregroundStyle(look == .best ? AppTheme.Ink.onFill : tint)
                    .frame(width: d, height: d)
                    .background(look == .best ? SpoonBallKit.Palette.best : SpoonBallKit.Palette.chalk, in: Circle())
                    .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.25), lineWidth: 1) }
                    .offset(x: d * 0.18, y: -d * 0.18)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityHidden(true)
            }
        }
    }

    /// The picker's middle button.
    private struct CentreButton: View {
        let centre: BasePicker.Centre
        let tint: Color
        let side: CGFloat
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Text(centre.title)
                    .font(.headline.weight(.heavy))
                    .fontDesign(.rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(centre.isSelected ? AnyShapeStyle(ReadableLabel(on: tint)) : AnyShapeStyle(tint))
                    .padding(6)
                    .frame(width: side, height: side)
                    .background {
                        if centre.isSelected {
                            Circle().fill(.clear).spoonBallPaint(in: Circle(), tint: tint)
                        } else {
                            Circle().fill(SpoonBallKit.Palette.chalk)
                                .overlay { Circle().strokeBorder(tint, lineWidth: 2.5) }
                        }
                    }
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(Text(centre.spoken))
            .accessibilityAddTraits(centre.isSelected ? .isSelected : [])
        }
    }
}

// MARK: - 5. Pitch chip

extension SpoonBallKit {
    /// A pill for picking a pitch (or any one-of-a-few choice): a round badge with the symbol, the name in big
    /// rounded type and an optional one-line blurb. Picked, the pill is painted in the tint with a chalk badge and
    /// an outline ring 2 pt out (the app's selected convention, so it is not colour alone); otherwise it sits on
    /// the frosted plate with a soft tinted badge. Grows with Dynamic Type (to accessibility 1).
    ///
    ///     ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
    ///         SpoonBallKit.PitchChip(kind.title, subtitle: kind.blurb, systemImage: kind.symbol,
    ///                                isSelected: picked == kind, tint: team) { picked = kind }
    ///     }
    ///
    /// `compact` draws a small chip `compact` points tall for a corner too small for pills: the symbol over the
    /// name in short heavy type (the blurb is still what VoiceOver says), `compactWidth` across (a round disc when
    /// that is nil or no wider). Picked, it is painted with the outline ring; not picked, the frosted plate with
    /// the symbol in the tint. The name is there for the children who can't yet tell a flame from a swirl: in the
    /// playtest video the pitching discs were symbols alone.
    struct PitchChip: View {
        let title: String
        let subtitle: String?
        let systemImage: String
        let isSelected: Bool
        let tint: Color
        let compact: CGFloat?
        let compactWidth: CGFloat?
        let action: () -> Void
        @ScaledMetric(relativeTo: .headline) private var badge: CGFloat = 38
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        init(_ title: String, subtitle: String? = nil, systemImage: String, isSelected: Bool, tint: Color,
             compact: CGFloat? = nil, compactWidth: CGFloat? = nil, action: @escaping () -> Void) {
            self.title = title
            self.subtitle = subtitle
            self.systemImage = systemImage
            self.isSelected = isSelected
            self.tint = tint
            self.compact = compact
            self.compactWidth = compactWidth
            self.action = action
        }

        var body: some View {
            Group {
                if let compact {
                    disc(compact)
                } else {
                    pill
                }
            }
            .buttonStyle(.pressable)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: isSelected)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityValue(subtitle.map { Text($0) } ?? Text(""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction { action() }
        }

        /// The small chip: the symbol over the name, `side` tall and `compactWidth` across (a capsule, round when
        /// it is no wider than tall).
        private func disc(_ side: CGFloat) -> some View {
            let width = max(compactWidth ?? side, side)
            let shape = RoundedRectangle(cornerRadius: side / 2, style: .continuous)
            let ink = isSelected ? AnyShapeStyle(ReadableLabel(on: tint)) : AnyShapeStyle(SpoonBallKit.Palette.ink)
            return Button(action: action) {
                VStack(spacing: 1) {
                    Image(systemName: systemImage)
                        .font(.system(size: side * 0.34, weight: .bold))
                        .foregroundStyle(isSelected ? AnyShapeStyle(ReadableLabel(on: tint)) : AnyShapeStyle(tint))
                        .symbolEffect(.bounce, value: isSelected)
                    Text(title)
                        .font(.system(size: 12, weight: .heavy, design: .rounded))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 4)
                .frame(width: width, height: side)
                .background {
                    if isSelected {
                        shape.fill(.clear).spoonBallPaint(in: shape, tint: tint)
                    } else {
                        shape.fill(.clear).spoonBallPlate(in: shape)
                    }
                }
                .overlay {
                    shape
                        .strokeBorder(tint, lineWidth: AppTheme.Stroke.selected)
                        .padding(-(AppTheme.Stroke.selected + AppTheme.Stroke.selectedOffset))
                        .opacity(isSelected ? 1 : 0)
                }
                .contentShape(shape)
            }
        }

        private var pill: some View {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: systemImage)
                        .font(.system(size: badge * 0.46, weight: .bold))
                        .foregroundStyle(tint)
                        .symbolEffect(.bounce, value: isSelected)
                        .frame(width: badge, height: badge)
                        .background(isSelected ? SpoonBallKit.Palette.chalk : tint.opacity(0.14), in: Circle())
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.headline.weight(.heavy))
                        if let subtitle {
                            Text(subtitle)
                                .font(.footnote.weight(.semibold))
                                .opacity(0.82)
                        }
                    }
                    .fontDesign(.rounded)
                    .foregroundStyle(isSelected ? AnyShapeStyle(ReadableLabel(on: tint)) : AnyShapeStyle(SpoonBallKit.Palette.ink))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                }
                .padding(.leading, 7)
                .padding(.trailing, 18)
                .padding(.vertical, 6)
                .frame(minHeight: Metrics.chipHeight)
                .background {
                    if isSelected {
                        Capsule().fill(.clear).spoonBallPaint(in: Capsule(), tint: tint)
                    } else {
                        Capsule().fill(.clear).spoonBallPlate(in: Capsule())
                    }
                }
                .overlay {
                    Capsule()
                        .strokeBorder(tint, lineWidth: AppTheme.Stroke.selected)
                        .padding(-(AppTheme.Stroke.selected + AppTheme.Stroke.selectedOffset))
                        .opacity(isSelected ? 1 : 0)
                }
                .contentShape(Capsule())
            }
        }
    }
}

// MARK: - 6. Gesture trail

extension SpoonBallKit {
    /// The trail of a drawn gesture (draw-the-pitch): a stroke in the tint on a chalk edge that thins and fades
    /// out behind the fingertip, a chalk tip under the finger, an optional dashed guide to trace, and an optional
    /// target ring at the end: a dashed chalk ring while waiting, a gold disc with a check when hit, a plum
    /// ring with a cross when missed (shape and colour both say it). Drawing only: the caller's gesture records
    /// the points (with their times) and a `TimelineView` passes `now`, so the tail fades with the clock.
    ///
    ///     TimelineView(.animation) { _ in
    ///         SpoonBallKit.GestureTrail(points: stroke, now: clock.now(), tint: team,
    ///                                   target: plate, targetLook: hit ? .hit : .waiting)
    ///     }
    struct GestureTrail: View {
        /// One sample of the finger: where (in the trail view's frame) and when (seconds, any clock).
        struct Point: Equatable, Sendable {
            var location: CGPoint
            var time: Double

            init(_ location: CGPoint, time: Double) {
                self.location = location
                self.time = time
            }
        }

        enum TargetLook: Sendable, Hashable {
            case waiting, hit, missed
        }

        let points: [Point]
        /// The time now, on the points' clock.
        let now: Double
        let tint: Color
        /// How long a piece of the trail takes to fade out, in seconds.
        var fade: Double = 0.7
        /// The trail's width at the fingertip.
        var width: CGFloat = 14
        /// A path to trace, drawn as a dashed chalk line under the trail.
        var guide: [CGPoint] = []
        var target: CGPoint? = nil
        var targetRadius: CGFloat = 30
        var targetLook: TargetLook = .waiting

        var body: some View {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    drawGuide(&ctx)
                    drawTrail(&ctx)
                }
                if let target {
                    TargetMark(look: targetLook, radius: targetRadius)
                        .position(target)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        private func drawGuide(_ ctx: inout GraphicsContext) {
            guard guide.count > 1 else { return }
            var path = Path()
            path.addLines(guide)
            ctx.stroke(path, with: .color(SpoonBallKit.Palette.chalk.opacity(0.75)),
                       style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round, dash: [2, 12]))
        }

        private func drawTrail(_ ctx: inout GraphicsContext) {
            guard let last = points.last else { return }
            // Segment by segment, oldest first: each one's age sets its width and opacity.
            if points.count > 1 {
                for i in 1..<points.count {
                    let a = points[i - 1], b = points[i]
                    let fresh = max(0, 1 - (now - b.time) / max(fade, 0.05))
                    guard fresh > 0.01 else { continue }
                    var segment = Path()
                    segment.move(to: a.location)
                    segment.addLine(to: b.location)
                    let w = width * CGFloat(0.35 + 0.65 * fresh)
                    ctx.stroke(segment, with: .color(SpoonBallKit.Palette.chalk.opacity(0.9 * fresh)),
                               style: StrokeStyle(lineWidth: w + 4, lineCap: .round, lineJoin: .round))
                    ctx.stroke(segment, with: .color(tint.opacity(fresh)),
                               style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
                }
            }
            // The fingertip, while the finger is still down (the newest point is fresh).
            let tipFresh = max(0, 1 - (now - last.time) / max(fade, 0.05))
            if tipFresh > 0.01 {
                let r = width * 0.75
                let tip = Path(ellipseIn: CGRect(x: last.location.x - r, y: last.location.y - r, width: 2 * r, height: 2 * r))
                ctx.fill(tip, with: .color(SpoonBallKit.Palette.chalk.opacity(tipFresh)))
                ctx.stroke(tip, with: .color(tint.opacity(tipFresh)), lineWidth: 3)
            }
        }
    }

    /// The end of a drawn gesture: where it should finish. Timing colours only, never the team tint: chalk and
    /// ink while waiting, gold with a check on a hit, plum with a cross on a miss.
    private struct TargetMark: View {
        let look: GestureTrail.TargetLook
        let radius: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let d = radius * 2
            ZStack {
                switch look {
                case .waiting:
                    Circle().fill(SpoonBallKit.Palette.chalk.opacity(0.3))
                    Circle().strokeBorder(SpoonBallKit.Palette.chalk,
                                          style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [7, 6]))
                    Circle().fill(SpoonBallKit.Palette.chalk).frame(width: 12, height: 12)
                        .overlay { Circle().strokeBorder(AppTheme.Ink.onFill, lineWidth: 2) }
                case .hit:
                    Circle().fill(SpoonBallKit.Palette.perfect)
                    Circle().strokeBorder(SpoonBallKit.Palette.chalk, lineWidth: 3)
                    Image(systemName: "checkmark")
                        .font(.system(size: radius * 0.8, weight: .heavy))
                        .foregroundStyle(AppTheme.Ink.onFill)
                case .missed:
                    Circle().fill(SpoonBallKit.Palette.chalk.opacity(0.85))
                    Circle().strokeBorder(SpoonBallKit.Palette.over, lineWidth: 3.5)
                    Image(systemName: "xmark")
                        .font(.system(size: radius * 0.7, weight: .heavy))
                        .foregroundStyle(SpoonBallKit.Palette.over)
                }
            }
            .frame(width: d, height: d)
            .scaleEffect(look == .hit && !reduceMotion ? 1.12 : 1)
            .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: look)
        }
    }
}

// MARK: - 7. Hint pill

extension SpoonBallKit {
    /// A short instruction on the frosted plate, for the top of a control or the top of the screen ("Drag to
    /// aim", "Let go in the gold", "Go 2nd!"). Headline type, for young readers; grows with
    /// Dynamic Type to accessibility 1. With `tint`, the symbol takes it.
    struct HintPill: View {
        let text: String
        var systemImage: String? = nil
        var tint: Color? = nil
        /// Up to this many lines (a long hint in a narrow corner wraps rather than shrinking past reading).
        var lines: Int = 1

        var body: some View {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(tint ?? SpoonBallKit.Palette.ink)
                }
                Text(text)
                    .foregroundStyle(SpoonBallKit.Palette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: lines > 1)
            }
            .font(.headline.weight(.heavy))
            .fontDesign(.rounded)
            .lineLimit(lines)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 14)
            .padding(.vertical, lines > 1 ? 4 : 0)
            .frame(minHeight: Metrics.hintHeight)
            .spoonBallPlate(in: Capsule())
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: - 8. Toggle pill

extension SpoonBallKit {
    /// An on/off control on a capsule, for a choice that stays made ("Toggle bunt"): a small switch drawn on its
    /// leading end and the words beside it. Off: the frosted plate, an oat track, the knob on the left. On: painted
    /// in `tint`, the knob on the right with a check, so the state never rests on colour alone. Disabled: off is the
    /// oat paint and quiet ink; on stays painted, a little faded, so the state still reads. A tap on the lift (a thumb sliding off does
    /// nothing); VoiceOver hears a toggle with its value.
    struct TogglePill: View {
        let title: String
        let isOn: Bool
        let tint: Color
        var hint: String? = nil
        let action: () -> Void
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        init(title: String, isOn: Bool, tint: Color, hint: String? = nil,
             action: @escaping () -> Void) {
            self.title = title
            self.isOn = isOn
            self.tint = tint
            self.hint = hint
            self.action = action
        }

        var body: some View {
            Button(action: action) {
                HStack(spacing: 8) {
                    knobTrack
                    Text(title)
                        .font(.subheadline.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(labelInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { plate }
                .contentShape(Capsule())
            }
            .buttonStyle(PressSink(reduceMotion: reduceMotion))
            .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: isOn)
            .animation(AppTheme.Motion.state, value: isEnabled)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(isOn ? "On" : "Off"))
            .accessibilityHint(hint.map { Text($0) } ?? Text(""))
            .accessibilityAddTraits(.isToggle)
        }

        private var labelInk: AnyShapeStyle {
            isOn ? AnyShapeStyle(ReadableLabel(on: tint))
                : !isEnabled ? AnyShapeStyle(SpoonBallKit.Palette.quietInk) : AnyShapeStyle(SpoonBallKit.Palette.ink)
        }

        /// The little switch: a 36 x 22 track, a 16 pt knob at the end the state is.
        private var knobTrack: some View {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? SpoonBallKit.Palette.chalk.opacity(0.35) : SpoonBallKit.Palette.track)
                    .overlay(Capsule().strokeBorder(SpoonBallKit.Palette.ink.opacity(0.35), lineWidth: 1))
                Circle()
                    .fill(SpoonBallKit.Palette.chalk)
                    .overlay(Circle().strokeBorder(SpoonBallKit.Palette.ink.opacity(0.45), lineWidth: 1))
                    .overlay {
                        if isOn {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(tint)
                        }
                    }
                    .frame(width: 16, height: 16)
                    .padding(3)
            }
            .frame(width: 36, height: 22)
            .accessibilityHidden(true)
        }

        @ViewBuilder
        private var plate: some View {
            if isOn {
                // On stays painted while it can't be changed (after the bunt is down), so the state still reads.
                Capsule().fill(.clear).spoonBallPaint(in: Capsule(), tint: tint).opacity(isEnabled ? 1 : 0.7)
            } else if !isEnabled {
                Capsule().fill(.clear).spoonBallPaint(in: Capsule(), tint: SpoonBallKit.Palette.track)
            } else {
                Capsule().fill(.clear).spoonBallPlate(in: Capsule())
            }
        }

        /// Pressed: sinks a little and darkens, as the kit's round buttons do.
        private struct PressSink: ButtonStyle {
            let reduceMotion: Bool
            func makeBody(configuration: Configuration) -> some View {
                configuration.label
                    .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                    .brightness(configuration.isPressed ? -0.07 : 0)
                    .animation(SpoonBallKit.spring(reduceMotion: reduceMotion), value: configuration.isPressed)
            }
        }
    }
}
#endif
