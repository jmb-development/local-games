import Foundation
import GameCore
import RealtimeKit

// MARK: - The throw pad (platform-free: the layout, the mapping and what each button shows)

/// Where to throw after a field, under the right thumb: four round buttons in a diamond laid out like the field
/// seen from home (second at the top, first on the right, third on the left, home at the bottom), each with its
/// base's name on it, drawn as the control kit's base picker (`SpoonBallKit.BaseFace` on a round cream plate with
/// chalk base paths between the bases). Only the player who made the catch (`ThrowChoice.thrower`) sees it; it appears as soon as
/// their fielder has the ball and its buttons come alive when the pick opens (`BaseballClient.canThrow`, with the
/// fresh-touch guard after a steered catch). The base the computer fielder would pick (`Baseball.bestThrow`: the
/// lead runner's force when it beats them) is lit as the best throw. A base with no play is drawn quiet and takes
/// no touch, so the diamond never changes shape. The pick is the same `.throwTo` the field's base rings used to
/// send, with the same window, lag allowance and auto-throw: the pad only replaces where the thumb goes.
///
/// The rectangles come from `Layout`, so the view and the tests read the same numbers. On the 667 x 375 phone with
/// the default 72 pt buttons the pad spans x 461 to 655, y 171 to 365: clear of the app chrome (top-left), the
/// scoreboard (top-right, down to y 46) and the bottom-left column (x 12 to 212), and every button's centre within
/// about 195 pt of the bottom-right corner, where the right thumb rests.
public enum SpoonBallThrowPad {
    /// The four places on the pad, as on the field from home plate.
    public enum Spot: String, CaseIterable, Sendable {
        case top, right, bottom, left
    }

    /// The base a spot throws to: top second, right first, left third, bottom home.
    public static func base(at spot: Spot) -> Int {
        switch spot {
        case .top: return 2
        case .right: return 1
        case .left: return 3
        case .bottom: return 4
        }
    }

    /// The spot a base sits at on the pad (nil for anything but 1 ... 4).
    public static func spot(of base: Int) -> Spot? {
        Spot.allCases.first { self.base(at: $0) == base }
    }

    /// The pad's bases, in the order a screen reader meets them (first round to home).
    public static let bases = [1, 2, 3, 4]

    /// What a button says: "1st", "2nd", "3rd", "Home".
    public static func label(_ base: Int) -> String {
        switch base {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "Home"
        }
    }

    /// A button's diameter at the default text size: a bottom-corner control (72 to 78 pt, docs/ART_DIRECTION.md
    /// 5a), well over the 60 pt a child's thumb needs. It grows with Dynamic Type up to `largestButton`.
    public static let buttonSide: CGFloat = 72
    public static let largestButton: CGFloat = 88
    /// The clear gap between neighbouring buttons (across the diamond's sides).
    public static let gap: CGFloat = 14
    /// From the right edge and the bottom of the safe area to the pad.
    public static let sideMargin: CGFloat = 12
    public static let bottomMargin: CGFloat = 10
    /// The round plate under the buttons reaches this far past the pad's square (inside the margins above, so it
    /// stays inside the safe area).
    public static let platePadding: CGFloat = 6

    /// The pop a live button gives as the pick opens: its scale `age` seconds after it came alive (nil: not live),
    /// up to `openPop` larger and back over `openPopSeconds`, then 1.
    public static let openPop = 0.12
    public static let openPopSeconds = 0.35
    public static func openPulse(since age: Double?) -> Double {
        guard let age, age >= 0, age < openPopSeconds else { return 1 }
        return 1 + openPop * sin(Double.pi * age / openPopSeconds)
    }

    /// The button side for a Dynamic Type scaled side (`@ScaledMetric`), kept between the default and the largest.
    public static func clampedSide(_ scaled: CGFloat) -> CGFloat {
        min(max(scaled, buttonSide), largestButton)
    }

    /// Where the pad and its buttons sit on a landscape screen `size` (points from the top-left), inside the safe
    /// area whose insets are `leading`, `trailing` and `bottom` (either landscape orientation: the insets say
    /// which side the Dynamic Island is on).
    public struct Layout: Sendable {
        public var size: CGSize
        public var leading: CGFloat
        public var trailing: CGFloat
        public var bottom: CGFloat
        public var buttonSide: CGFloat

        public init(size: CGSize, leading: CGFloat = 0, trailing: CGFloat = 0, bottom: CGFloat = 0,
                    buttonSide: CGFloat = SpoonBallThrowPad.buttonSide) {
            self.size = size
            self.leading = leading
            self.trailing = trailing
            self.bottom = bottom
            self.buttonSide = SpoonBallThrowPad.clampedSide(buttonSide)
        }

        /// From the pad's centre to each button's centre: neighbours (top and right, say) are `spread * sqrt(2)`
        /// apart, a button and `gap` more.
        public var spread: CGFloat { (buttonSide + SpoonBallThrowPad.gap) / 2.squareRoot() }

        /// The pad's square: three buttons' worth across the diamond, in the bottom-right corner of the safe area.
        public var bounds: CGRect {
            let side = 2 * spread + buttonSide
            return CGRect(x: size.width - trailing - SpoonBallThrowPad.sideMargin - side,
                          y: size.height - bottom - SpoonBallThrowPad.bottomMargin - side, width: side, height: side)
        }

        public var centre: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

        /// The round plate under the buttons (drawn only; touches go by the buttons' squares): the circle through
        /// the buttons' outer edges, `platePadding` more.
        public var plate: CGRect {
            bounds.insetBy(dx: -SpoonBallThrowPad.platePadding, dy: -SpoonBallThrowPad.platePadding)
        }

        /// The centre of the button at `spot`.
        public func centre(of spot: Spot) -> CGPoint {
            let c = centre
            switch spot {
            case .top: return CGPoint(x: c.x, y: c.y - spread)
            case .right: return CGPoint(x: c.x + spread, y: c.y)
            case .bottom: return CGPoint(x: c.x, y: c.y + spread)
            case .left: return CGPoint(x: c.x - spread, y: c.y)
            }
        }

        /// The button for `base` (1 first ... 4 home), as a square round its circle.
        public func frame(of base: Int) -> CGRect {
            let spot = SpoonBallThrowPad.spot(of: base) ?? .bottom
            let c = centre(of: spot)
            return CGRect(x: c.x - buttonSide / 2, y: c.y - buttonSide / 2, width: buttonSide, height: buttonSide)
        }

        /// The same, relative to the pad's own top-left (for laying the buttons out inside it).
        public func localCentre(of base: Int) -> CGPoint {
            let c = centre(of: SpoonBallThrowPad.spot(of: base) ?? .bottom)
            return CGPoint(x: c.x - bounds.minX, y: c.y - bounds.minY)
        }

        /// The button a touch at `point` (relative to the pad's top-left) is on: each button takes the whole square
        /// round its circle, not just the circle, and where two squares overlap (the diamond's corners) the nearer
        /// centre wins. nil off every square (the middle of the diamond, the pad's corners).
        public func base(atLocal point: CGPoint) -> Int? {
            let half = buttonSide / 2
            var best: (base: Int, distance: CGFloat)?
            for base in SpoonBallThrowPad.bases {
                let c = localCentre(of: base)
                let dx = point.x - c.x, dy = point.y - c.y
                guard abs(dx) <= half, abs(dy) <= half else { continue }
                let d = (dx * dx + dy * dy).squareRoot()
                if best.map({ d < $0.distance }) ?? true { best = (base, d) }
            }
            return best?.base
        }

        /// The HUD the pad must stay clear of while a throw is picked (the field shot's HUD,
        /// `SpoonBallLayout`): the app's chrome, the scoreboard and the bottom-left column.
        public var hud: [(rect: CGRect, name: String)] {
            let layout = SpoonBallLayout(size: size, leading: leading, trailing: trailing, bottom: bottom)
            return [(layout.chrome, "chrome"), (layout.scoreboard, "scoreboard"), (layout.column, "column")]
        }
    }

    /// How one button looks on the thrower's phone.
    public enum Look: String, Sendable, Hashable {
        /// No play at this base: quiet, takes no touch.
        case idle
        /// A live base, before the pick opens (the camera is still on the catch) or inside the pad's guard (a
        /// touch only counts from `BaseballClient.throwAfterChoice` after the pad came up).
        case waiting
        /// A live base the thumb can throw to now.
        case live
        /// The live base the computer would throw to (the lead runner's force when it beats them): lit.
        case best
        /// The base I threw to.
        case picked
        /// Another base, once I have thrown or the pick has closed.
        case done
    }
}

extension BaseballClient {
    /// The throw pad is up on this phone: a throw is being picked and it is mine (I made the catch, or my fielder
    /// picked up the loose ball). Everyone else watches the throw on the field. On a live play (base running) it is
    /// up from the moment the ball is in my fielder's hand for as long as anyone is still on the bases (running or
    /// standing on a bag), whether or not a throw would get them yet: every base takes a throw on a live play
    /// (`takesThrow`), and a base where one would get someone is starred. It used to wait until a throw could get
    /// someone (`ThrowChoice.targets`), so on a clean single it never came up at all and the host threw for the
    /// player (John: "the throw stuff wasn't always showing up"). The host's own throw when the pick runs out stays
    /// as the fallback. It is up only while someone can still be put out (someone on their way, or off their bag
    /// after a catch: `RunPlay.anyoneToGet`), so a fly caught with the bases empty, or a batter already standing on
    /// first, brings no pad and no throw. After my throw is caught on a bag the pad comes back for the fielder there
    /// (the throw on, `Baseball.openRelayPick`), the bag the ball is on idle.
    public var showsThrowPad: Bool {
        guard isFielding, let view, view.phase == .play, Baseball.openPick(view)?.thrower == me else { return false }
        guard let run = view.run else { return true }
        return run.anyoneToGet
    }

    /// Whether a throw to `base` can be picked on the open choice: a base where it would get someone, or, on a
    /// live play, any base (the host takes any base then: `Baseball.validateThrow`).
    /// A bag nobody covers (`Baseball.LiveCovers.onBag` nil: its cover went for a loose ball and nobody could take it
    /// over) takes no throw: the pad shows it idle.
    func takesThrow(_ base: Int, choice: Baseball.ThrowChoice) -> Bool {
        // The throw on: not to the bag the ball is already on.
        if let from = view.flatMap(Baseball.relayPickBase), from == base { return false }
        if choice.targets.contains(base) { return true }
        guard let run = view?.run, (1...4).contains(base) else { return false }
        return run.covers.map { $0.onBag(base) != nil } ?? true
    }

    /// The base the pad lights as the best throw: where the computer fielder would throw
    /// (`Baseball.bestThrow`: outs first, then the lead runner). nil when no throw is being picked.
    public var recommendedThrow: Int? {
        guard let view, view.phase == .play, let choice = Baseball.openPick(view) else { return nil }
        if view.run != nil {
            // A live play (base running): the throw the host makes if nobody picks, the computer's own; no star
            // while a throw would get nobody. The same for the throw on from a bag (`Baseball.openRelayPick`).
            return choice.targets.contains(choice.auto) ? choice.auto : nil
        }
        guard let chance = view.chance else { return nil }
        return Baseball.bestThrow(chance: chance, choice: choice, bases: view.bases, outs: view.outs)
    }

    /// How the pad button for `base` looks now.
    public func throwPadLook(_ base: Int, at now: Double) -> SpoonBallThrowPad.Look {
        guard showsThrowPad, let choice = view.flatMap(Baseball.openPick) else { return .idle }
        if let mine = myThrow?.base { return mine == base ? .picked : .done }
        guard takesThrow(base, choice: choice) else { return .idle }
        guard canThrow(at: now, checkMash: false) else { return playTime(at: now) > choice.lastPick ? .done : .waiting }
        return recommendedThrow == base ? .best : .live
    }

    /// The pad button for `base` throws now, for a touch that came down at `touchBegan` (default: now): the throw
    /// to send, or nil when it isn't live (not mine, not open yet, a touch that came down inside the pad's guard
    /// after it came up or, with steering, after the catch, already thrown, the window closed, or no play there).
    /// `release`: a throw meter release to send with it (`Baseball.throwMeter`; VoiceOver's activate sends the
    /// middle of the green), nil without the meter.
    public func pressThrowPad(_ base: Int, at now: Double, touchBegan: Double? = nil,
                              release: Double? = nil) -> Baseball.Action? {
        guard showsThrowPad else { return nil }
        let began = touchBegan ?? now
        if began <= now { notePadTouch(at: began) }
        guard SpoonBallThrowPad.spot(of: base) != nil else { return nil }
        return throwTo(base: base, at: now, touchBegan: touchBegan, release: release)
    }
}

#if os(iOS)
import SwiftUI
import AppUI

// MARK: - The pad's view

/// The throw pad (`SpoonBallThrowPad`) on the thrower's phone, laid out on the whole screen so its rectangles are
/// the ones `SpoonBallThrowPad.Layout` (and the tests) give. One touch handler covers the pad's whole square, and
/// a touch belongs to the button whose square it came down in (`Layout.base(atLocal:)`): the whole square, not
/// just the circle. A touch counts only if it came down at least `BaseballClient.throwAfterChoice` after the pad
/// came up (and, with steering, after the catch), so a thumb still mashing the Catch disc that was here never
/// throws, and nor does a thumb that keeps mashing once it is up (a touch counts only after a
/// `BaseballClient.padTouchGap` pause); and only where it came down, never by sliding onto a button. With steering
/// on (`Baseball.chaseFielding`) a button throws as the thumb comes down; with it off it throws on lift, if the
/// thumb is still on that button.
/// With the throw meter on (`Baseball.throwMeter`, `meter` given) the thumb holds instead: a needle runs round the
/// button and letting go throws (`SpoonBallThrowMeter`). A touch the system cancels throws nothing and leaves no
/// hold behind. Over the 3D view and its watcher markers (`ThrowMarkers`).
struct ThrowPad: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    /// A button's throw: the base, and when the touch came down on this phone's clock (nil for VoiceOver's
    /// activate, which counts as it happens).
    let onThrow: (Int, Double?) -> Void
    /// The meter's hold (the match view keeps it, so it can let go for a thumb still down as the pick closes),
    /// and where its throw goes. nil: no meter.
    var meter: Binding<SpoonBallThrowMeter>? = nil
    var onMeterThrow: (Baseball.Action) -> Void = { _ in }
    @ScaledMetric(relativeTo: .title3) private var scaledSide: CGFloat = SpoonBallThrowPad.buttonSide
    /// The touch on the pad now: the button it came down on (nil: between them) and when. Cleared when it lifts or
    /// the system cancels it.
    @State private var touch: PadTouch?
    /// True while a touch is down on the pad; the system resets it when it cancels the touch, which never reaches
    /// `onEnded`.
    @GestureState private var touching = false

    private struct PadTouch: Equatable {
        let base: Int?
        let began: Double
    }

    /// How the buttons take a touch: held on the meter, thrown on touch-down (steering), or thrown on lift.
    private enum Mode { case tap, touchDown, hold }

    private var mode: Mode {
        if meter != nil { return .hold }
        return client.steeringEnabled ? .touchDown : .tap
    }

    var body: some View {
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let full = CGSize(width: geo.size.width + insets.leading + insets.trailing,
                              height: geo.size.height + insets.top + insets.bottom)
            // iPad: the pad in from the right edge and up off the bottom, under the thumb (`ThumbReach`; 0 on a phone).
            let reach = (x: CGFloat(ThumbReach.sideInset(width: Double(full.width), height: Double(full.height))),
                         y: CGFloat(ThumbReach.bottomInset(width: Double(full.width), height: Double(full.height))))
            let layout = SpoonBallThrowPad.Layout(size: full, leading: insets.leading, trailing: insets.trailing + reach.x,
                                                  bottom: insets.bottom + reach.y, buttonSide: scaledSide)
            TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
                let now = clock.now()
                ZStack(alignment: .topLeading) {
                    PadPlate(layout: layout)
                    // No timing on the pad: a tap on a base throws there at once.
                    ForEach(SpoonBallThrowPad.bases, id: \.self) { base in
                        let c = layout.localCentre(of: base)
                        ThrowPadButton(base: base, look: client.throwPadLook(base, at: now), tint: tint,
                                       side: layout.buttonSide, now: now, pressed: touch?.base == base,
                                       needle: needle(base, now: now)) {
                            onThrow(base, nil)
                        }
                        .position(x: c.x, y: c.y)
                    }
                }
                .frame(width: layout.bounds.width, height: layout.bounds.height)
                .contentShape(.rect)
                .gesture(padGesture(layout))
                .position(x: layout.bounds.midX - insets.leading, y: layout.bounds.midY - insets.top)
            }
        }
        .defersSystemGestures(on: .bottom)
        .onChange(of: touching) { _, down in
            guard !down else { return }
            // A lifted thumb is handled in `onEnded`, which clears `touch`; a cancelled one never gets there, so
            // whatever is still set after this update was cancelled: forget it, throwing nothing.
            DispatchQueue.main.async {
                guard touch != nil else { return }
                touch = nil
                if let meter { meter.wrappedValue.cancel() }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Throw to a base"))
    }

    private func needle(_ base: Int, now: Double) -> Double? {
        guard let meter, meter.wrappedValue.base == base else { return nil }
        return meter.wrappedValue.needle(at: now)
    }

    private func padGesture(_ layout: SpoonBallThrowPad.Layout) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                // Only the moment the thumb comes down: a touch belongs to where it landed, and sliding onto
                // another button later does nothing.
                // Paused: touches don't count, not even toward the mash check.
                guard touch == nil, !clock.isPaused else { return }
                let now = clock.now()
                let base = layout.base(atLocal: value.startLocation)
                touch = PadTouch(base: base, began: now)
                // Every touch-down on the pad counts for the mash check, on a button or not, live or not.
                client.notePadTouch(at: now)
                guard let base else { return }
                switch mode {
                case .touchDown: onThrow(base, now)
                case .hold: if let meter { _ = meter.wrappedValue.press(base, client: client, at: now) }
                case .tap: break
                }
            }
            .onEnded { value in
                guard let down = touch else { return }
                touch = nil
                guard !clock.isPaused, let base = down.base else { return }
                switch mode {
                case .tap:
                    // A tap: thrown on lift if the thumb is still on the button it came down on.
                    if layout.base(atLocal: value.location) == base { onThrow(base, down.began) }
                case .hold:
                    if let meter, let action = meter.wrappedValue.release(client: client, at: clock.now()) {
                        onMeterThrow(action)
                    }
                case .touchDown: break
                }
            }
    }
}

/// The pad's plate: the control kit's frosted cream disc (`spoonBallPlate`) a little past the buttons
/// (`SpoonBallThrowPad.Layout.plate`), with the chalk base paths running between the four bases, so the pad reads
/// as a little diamond. Drawn only: touches go by the buttons' squares.
private struct PadPlate: View {
    let layout: SpoonBallThrowPad.Layout

    var body: some View {
        // Second, first, home, third: round the diamond.
        let corners = [2, 1, 4, 3].map { layout.localCentre(of: $0) }
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(.clear)
                .spoonBallPlate(in: Circle())
                .padding(-SpoonBallThrowPad.platePadding)
            Path { p in
                p.addLines(corners)
                p.closeSubpath()
            }
            .stroke(SpoonBallKit.Palette.chalk, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            Path { p in
                p.addLines(corners)
                p.closeSubpath()
            }
            .stroke(SpoonBallKit.Palette.ink.opacity(0.1), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }
        .frame(width: layout.bounds.width, height: layout.bounds.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One pad button, in the control kit's base look (`SpoonBallKit.BaseFace`): live, painted in my team's colour
/// with a light label and a chalk ring inside its edge (`paintsLive`), so "throw now" stands right out from
/// waiting; the best throw, painted the same with a butter halo (gently breathing, still under Reduce Motion) and
/// a star; waiting (the pick opens in a moment), the cream base with no ring yet; picked, painted with a check;
/// idle and done, faint. As the pick opens the live buttons give one short pop (`SpoonBallThrowPad.openPulse`;
/// none under Reduce Motion). The name ("1st", "2nd", "3rd", "Home") is in the kit's big rounded type, so it
/// reads at a glance. The pad (`ThrowPad`) takes the touches; the button only draws them (`pressed`) and carries
/// VoiceOver's activate (`action`).
private struct ThrowPadButton: View {
    let base: Int
    let look: SpoonBallThrowPad.Look
    let tint: HexColor
    let side: CGFloat
    let now: Double
    /// A thumb is down on this button.
    let pressed: Bool
    /// The throw meter's needle while this button is held (`Baseball.throwMeter`), else nil.
    let needle: Double?
    /// The throw for VoiceOver's activate (with the meter on, a release in the middle of the green).
    let action: () -> Void

    /// When this button last came alive (the pick opened), for the pop.
    @State private var liveSince: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLive: Bool { look == .live || look == .best }

    var body: some View {
        let pop = reduceMotion ? 1 : SpoonBallThrowPad.openPulse(since: liveSince.map { now - $0 })
        SpoonBallKit.BaseFace(title: SpoonBallThrowPad.label(base), look: Self.kitLook(look), tint: tint.color,
                              side: side, pressed: pressed && isLive,
                              haloScale: look == .best ? 1 + 0.04 * CGFloat(sin(now * 5)) : 1, paintsLive: true)
            .scaleEffect(CGFloat(pop))
            .onAppear { if isLive { liveSince = now } }
            .onChange(of: isLive) { _, live in liveSince = live ? now : nil }
            .overlay { if let needle { ThrowMeterRing(needle: needle, side: side) } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Throw to \(Baseball.baseName(base))"))
            .accessibilityHint(look == .best ? Text("The best throw") : Text(""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(look == .picked ? .isSelected : [])
            .accessibilityAction { if isLive { action() } }
            .accessibilityHidden(look == .idle)
    }

    /// The kit's look for a pad look.
    static func kitLook(_ look: SpoonBallThrowPad.Look) -> SpoonBallKit.BasePicker.Look {
        switch look {
        case .idle: return .empty
        case .waiting: return .waiting
        case .live: return .live
        case .best: return .best
        case .picked: return .selected
        case .done: return .done
        }
    }
}

/// The throw meter round a held pad button (`Baseball.throwMeter`): an oat track, the green band
/// (`Baseball.throwMeterGreen`, sage on a chalk edge, so it is not colour alone) and the needle, an ink dot with a
/// chalk rim, running clockwise from the top and back.
private struct ThrowMeterRing: View {
    let needle: Double
    let side: CGFloat

    var body: some View {
        let green = Baseball.throwMeterGreen
        ZStack {
            Group {
                Circle()
                    .stroke(AppTheme.Surface.oat, lineWidth: 8)
                Circle()
                    .trim(from: CGFloat(green.lowerBound), to: CGFloat(green.upperBound))
                    .stroke(KitchenPalette.chalk.color, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                Circle()
                    .trim(from: CGFloat(green.lowerBound), to: CGFloat(green.upperBound))
                    .stroke(AppTheme.Accent.sage, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                Circle()
                    .trim(from: 0, to: CGFloat(needle))
                    .stroke(AppTheme.Ink.primary.opacity(0.35), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .rotationEffect(.degrees(-90))
            Circle()
                .fill(AppTheme.Ink.primary)
                .overlay { Circle().strokeBorder(KitchenPalette.chalk.color, lineWidth: 2) }
                .frame(width: 14, height: 14)
                .offset(y: -(side / 2 + 10))
                .rotationEffect(.degrees(360 * needle))
        }
        .padding(-10)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Watchers' markers

/// The bases a throw can go to, marked on the field for everyone (the thrower picks on the pad): a quiet chalk ring
/// round each live base with its name, projected through the camera where it is this frame
/// (`BaseballClient.cameraShot`), at the display's rate, so the rings stay on the bases while it glides to the
/// throw's shot. Only up while there is a throw to pick (`SpoonBallControlSet.throwPick`). Once the
/// throw is picked, only that base stays marked, in my team's colour if it was mine. Never touchable.
struct ThrowMarkers: View {
    let client: BaseballClient
    let clock: SystemClock
    let choice: Baseball.ThrowChoice
    let tint: HexColor

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
                let bases = client.throwTargets(at: clock.now())
                let shot = client.cameraShot ?? SpoonBallFraming.throwShot(for: choice).shot
                let best = client.showsThrowPad && client.myThrow == nil ? client.recommendedThrow : nil
                ZStack {
                    ForEach(bases, id: \.self) { base in
                        if let p = SpoonBallFraming.throwTargetPoint(base, in: shot, width: Float(geo.size.width),
                                                                     height: Float(geo.size.height)) {
                            ThrowMarker(base: base, tint: tint, isPicked: client.myThrow?.base == base,
                                        isBest: best == base)
                                .position(x: CGFloat(p.x), y: CGFloat(p.y))
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(AppTheme.Motion.state, value: client.myThrow?.base)
    }
}

/// One marker: a chalk ring round the base (my team's colour once I threw there, butter on the thrower's best
/// throw, matching the lit pad button) with the base's name on a small solid label above it.
private struct ThrowMarker: View {
    let base: Int
    let tint: HexColor
    let isPicked: Bool
    let isBest: Bool

    var body: some View {
        let size = CGFloat(SpoonBallFraming.throwTargetSize)
        let ring: Color = isPicked ? tint.color : isBest ? AppTheme.Accent.butter : KitchenPalette.chalk.color
        ZStack {
            Circle()
                .fill(KitchenPalette.chalk.color.opacity(0.18))
            Circle()
                .strokeBorder(ring, lineWidth: isPicked ? 6 : 4)
            Text(SpoonBallThrowPad.label(base))
                .font(.subheadline.weight(.heavy))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .padding(.horizontal, AppTheme.Spacing.xs)
                .padding(.vertical, 2)
                .hudSolid(in: Capsule())
                .offset(y: -(size / 2 + 12))
        }
        .frame(width: size, height: size)
    }
}
#endif
