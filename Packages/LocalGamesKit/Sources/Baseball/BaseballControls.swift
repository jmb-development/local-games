#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// MARK: - Catching (one tap) and batting (aim, hold and let go)

/// A full-screen layer (below the top HUD band) that acts the moment a thumb goes down anywhere on it: a catch
/// is timed by the touch itself, and a child never has to find a small button.
private struct TapAnywhere: View {
    let action: () -> Void
    @State private var down = false

    var body: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !down else { return }
                        down = true
                        action()
                    }
                    .onEnded { _ in down = false }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
    }
}

/// The big round action in the bottom-right corner (the main-action size): painted in my team's deep colour with
/// a white (or ink) symbol and word while a touch counts, a quiet oat disc when it doesn't. It only draws; the
/// touch layer under it takes the touch.
private struct ActionDisc: View {
    let title: String
    let symbol: String
    let tint: HexColor
    let isLive: Bool
    /// Bumps on every tap (a bounce).
    let taps: Int

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xxs) {
            Image(systemName: symbol)
                .font(.system(size: 32, weight: .bold))
                .symbolEffect(.bounce, value: taps)
            Text(title)
                .font(.headline.weight(.bold))
                .fontDesign(.rounded)
        }
        .foregroundStyle(isLive ? DesignTokens.label(on: tint).color : AppTheme.Ink.secondary)
        .frame(width: AppTheme.HUD.mainActionSize, height: AppTheme.HUD.mainActionSize)
        .hudSolid(in: Circle(), tint: isLive ? tint.color : AppTheme.Surface.oat)
        .scaleEffect(isLive ? 1 : 0.92)
        .animation(AppTheme.Motion.state, value: isLive)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Batting, two thumbs. The left half is the aim stick (`SpoonBallAimStick`): a floating stick that appears where
/// the left thumb lands and moves the spoon ring on the zone in the 3D view the way it is pushed, as fast as it is
/// pushed; let go, the ring stays where it is. At rest the stick is drawn faintly bottom-left, where the thumb
/// usually lands (`RestingAimStick`, in `SpoonBallLayout.aimPad`), with the "Push to aim" label over it while I am
/// learning. Bottom-right is the Swing disc: the thumb going down starts loading the swing (the meter round the disc
/// fills, and the spoon ring shrinks as the power grows), and the thumb lifting swings, timed by the release, with
/// the power loaded so far. A quick tap still swings, lightly, with the biggest ring. The controls stay up through
/// a ball, strike or foul call, so nothing comes and goes between pitches. Places and sizes: `SpoonBallLayout`.
struct BattingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let view: Baseball.PublicView
    let tint: HexColor
    /// The right thumb went down (start loading) and lifted (swing).
    let onPress: () -> Void
    let onRelease: () -> Void
    /// VoiceOver: swing now at half power, with no hold.
    let onAccessibleSwing: () -> Void
    @State private var pressed = false
    @State private var swings = 0
    /// Where the left thumb landed on the stick's half and where it is now (points in that half), while it is down.
    @State private var stickOrigin: CGPoint?
    @State private var stickPoint: CGPoint?

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                stickSurface
                    .frame(width: geo.size.width / 2)
                swingSurface
            }
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: SpoonBallLayout.padLabelGap) {
                if client.showsAimHint {
                    Text("Push to aim")
                        .textRole(.hudCaption)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .frame(height: SpoonBallLayout.padLabelSize.height)
                        .hudSolid()
                        .transition(.opacity)
                        .accessibilityHidden(true)
                }
                RestingAimStick(client: client, clock: clock, tint: tint, hidden: stickOrigin != nil)
                    .frame(width: SpoonBallLayout.padSide, height: SpoonBallLayout.padSide)
            }
            .padding(.leading, SpoonBallLayout.sideMargin)
            .padding(.bottom, SpoonBallLayout.padBottom)
            .animation(AppTheme.Motion.state, value: client.showsAimHint)
            .spoonBallThumbReach(.bottomLeading)
            // Drawn only: a thumb landing on it lands on the stick's half under it.
            .allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) {
            SwingDisc(client: client, clock: clock, tint: tint, swings: swings)
                .padding(SpoonBallLayout.discMargin)
                .spoonBallThumbReach(.bottomTrailing)
        }
        .defersSystemGestures(on: .bottom)
        // The load ended without the thumb's release reaching us (the pitch went by, a cancelled touch): the next
        // press starts a new load instead of being ignored.
        .onChange(of: client.chargeStart == nil) { _, idle in
            if idle { pressed = false }
        }
        // Paused (`BaseballClient.releaseHeldInputs` let the stick go): stop drawing it under the thumb.
        .onChange(of: client.aimStick == nil) { _, up in
            if up {
                stickOrigin = nil
                stickPoint = nil
            }
        }
        .sensoryFeedback(.selection, trigger: client.chargeStart != nil)
        .onDisappear {
            // The controls went under a held thumb: the stick lets go and the ring stays where it is.
            stickOrigin = nil
            stickPoint = nil
            if client.aimStick != nil { client.aimStickReleased(at: clock.now()) }
        }
    }

    /// The right half: thumb down loads, thumb up swings.
    private var swingSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !pressed else { return }
                        pressed = true
                        onPress()
                    }
                    .onEnded { _ in
                        guard pressed else { return }
                        pressed = false
                        swings += 1
                        onRelease()
                    }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            .accessibilityElement()
            .accessibilityLabel(Text("Swing"))
            .accessibilityHint(Text("Press and hold to load the swing, let go as the ring closes on the ball. Double tap swings at half power."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onAccessibleSwing() }
    }

    /// The left half: the floating aim stick. It appears where the thumb lands and moves the spoon ring the way it
    /// is pushed (`BaseballClient.aimStickMoved`); the view's loop moves the ring on between touches
    /// (`BaseballClient.stepAimStick`).
    private var stickSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .overlay(alignment: .topLeading) { stickDrawing }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        let origin = stickOrigin ?? value.startLocation
                        stickOrigin = origin
                        stickPoint = value.location
                        let stick = SpoonBallAimStick.vector(from: Vec2(origin), to: Vec2(value.location))
                        client.aimStickMoved(stick, at: clock.now())
                    }
                    .onEnded { _ in
                        stickOrigin = nil
                        stickPoint = nil
                        client.aimStickReleased(at: clock.now())
                    }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            .accessibilityElement()
            .accessibilityLabel(Text("Spoon ring"))
            .accessibilityValue(Text(aimDescription))
            // VoiceOver: swipe up or down adjusts the height; the actions rotor moves it sideways or back.
            .accessibilityHint(Text("Swipe up or down to swing higher or lower. Use the actions to move left, move right, or go back to the middle."))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.25 : -0.25
                client.setAim(Vec2(client.batAim.x, client.batAim.y + step))
            }
            .accessibilityAction(named: Text("Move left")) { client.setAim(Vec2(client.batAim.x - 0.25, client.batAim.y)) }
            .accessibilityAction(named: Text("Move right")) { client.setAim(Vec2(client.batAim.x + 0.25, client.batAim.y)) }
            .accessibilityAction(named: Text("Back to the middle")) { client.setAim(.zero) }
    }

    /// The stick under the thumb: its ring where the thumb landed and the knob under the thumb (never past the
    /// ring), as the fielding stick draws it.
    @ViewBuilder private var stickDrawing: some View {
        if let origin = stickOrigin, let point = stickPoint {
            let radius = CGFloat(SpoonBallAimStick.radius)
            let knob = SpoonBallAimStick.knob(from: Vec2(origin), to: Vec2(point))
            ZStack {
                Circle()
                    .fill(AppTheme.Surface.oat.opacity(0.35))
                    .overlay(Circle().strokeBorder(AppTheme.Surface.oat.opacity(0.9), lineWidth: 3))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(origin)
                Circle()
                    .fill(tint.color)
                    .overlay(Circle().strokeBorder(AppTheme.Surface.oat, lineWidth: 2))
                    .frame(width: SpoonBallAimStick.knobSize, height: SpoonBallAimStick.knobSize)
                    .position(knob.cgPoint)
            }
            .allowsHitTesting(false)
        }
    }

    private var aimDescription: String {
        let a = client.batAim
        let height = a.y > 0.4 ? "high" : a.y < -0.4 ? "low" : "middle"
        let side = a.x > 0.4 ? ", right" : a.x < -0.4 ? ", left" : ""
        return height + side
    }
}

/// The aim stick at rest, drawn faintly where the left thumb usually lands (`SpoonBallLayout.aimPad`): its ring and
/// its knob, so there is plainly a stick to push. While the first-pitch teaching ghost slides the ring, a chalk
/// fingertip pushes the knob the way the ring is going (`SpoonBallAimStick.ghostPush`). Hidden while a thumb is on
/// the stick (it is drawn under the thumb then). Drawn only: touches pass through to the stick's half.
private struct RestingAimStick: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let hidden: Bool

    var body: some View {
        // Per frame only while the ghost plays; otherwise it is still.
        let ghosting = client.ghostStart != nil && !client.ghostDone
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !ghosting)) { _ in
            let t = client.ghostTime(at: clock.now())
            let sliding = t.map { $0 < SpoonBallAimDemo.ghostAimSeconds } ?? false
            let push = t.map { SpoonBallAimStick.ghostPush(at: $0) } ?? .zero
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let radius = side / 2
                let knob = CGPoint(x: radius + CGFloat(push.x) * radius, y: radius - CGFloat(push.y) * radius)
                let knobSize = SpoonBallAimStick.knobSize
                ZStack {
                    Circle()
                        .fill(AppTheme.Surface.oat.opacity(0.25))
                        .overlay(Circle().strokeBorder(AppTheme.Surface.oat.opacity(0.7), lineWidth: 3))
                        .frame(width: side, height: side)
                        .position(x: radius, y: radius)
                    Circle()
                        .fill(tint.color.opacity(0.7))
                        .overlay(Circle().strokeBorder(AppTheme.Surface.oat.opacity(0.9), lineWidth: 2))
                        .frame(width: knobSize, height: knobSize)
                        .position(knob)
                    if sliding {
                        // The teaching ghost's fingertip on the knob.
                        Circle()
                            .fill(KitchenPalette.chalk.color.opacity(0.5))
                            .overlay(Circle().strokeBorder(AppTheme.Ink.primary.opacity(0.5), lineWidth: 1.5))
                            .frame(width: 28, height: 28)
                            .position(knob)
                    }
                }
            }
        }
        .opacity(hidden ? 0 : 1)
        .animation(AppTheme.Motion.state, value: hidden)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The Swing disc with its power meter: a track round the disc's edge that is always there while I bat, with
/// three chalk ticks (a tap, half power, full power), and a butter fill that sweeps round from the top while the
/// thumb is down (full after `Baseball.swingChargeSeconds`), with an ink edge on its leading end so it never rests
/// on colour alone. On release the fill holds for 0.4 s at the power swung, then drains. It redraws per frame only
/// while a swing is loading, just after one, or during the first-pitch ghost hold.
private struct SwingDisc: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let swings: Int

    /// How much of the circle the meter sweeps at full power (so the full tick is not the tap tick).
    static let sweep = 0.86
    /// Seconds the fill holds at the power swung, and then takes to drain.
    static let freeze = 0.4
    static let drain = 0.2

    var body: some View {
        let loading = client.chargeStart != nil
        let ghost = client.ghostStart != nil && !client.ghostDone
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !(loading || ghost || client.mySwing != nil))) { _ in
            let now = clock.now()
            let ghostFill = client.ghostTime(at: now).flatMap { SpoonBallAimDemo.ghostHold(at: $0) }
            let fill = ghostFill ?? Self.fill(client: client, now: now)
            ActionDisc(title: loading ? "Let go" : "Swing", symbol: "hand.tap.fill", tint: tint,
                       isLive: client.canSwing || loading, taps: swings)
                .overlay {
                    Canvas { ctx, size in
                        Self.drawMeter(&ctx, size: size, fill: fill)
                    }
                    .allowsHitTesting(false)
                }
                .scaleEffect(1 + 0.1 * CGFloat(ghostFill ?? 0))
        }
        .accessibilityHidden(true)
    }

    /// The meter's fill, 0 (a tap) ... 1 (full power): the load so far, or the power just swung (held, then
    /// draining).
    private static func fill(client: BaseballClient, now: Double) -> Double {
        func share(_ power: Double) -> Double {
            min(max((power - Baseball.minimumSwingPower) / (1 - Baseball.minimumSwingPower), 0), 1)
        }
        if let power = client.chargePower(at: now) { return share(power) }
        if let swing = client.mySwing, let at = client.mySwingAt {
            let age = now - at
            if age < freeze { return share(swing.power) }
            return share(swing.power) * max(0, 1 - (age - freeze) / drain)
        }
        return 0
    }

    private static func drawMeter(_ ctx: inout GraphicsContext, size: CGSize, fill: Double) {
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 6
        func angle(_ share: Double) -> Angle { .degrees(-90 + 360 * sweep * share) }
        func spot(_ share: Double, _ r: CGFloat) -> CGPoint {
            let a = angle(share).radians
            return CGPoint(x: centre.x + r * CGFloat(cos(a)), y: centre.y + r * CGFloat(sin(a)))
        }
        var track = Path()
        track.addArc(center: centre, radius: radius, startAngle: angle(0), endAngle: angle(1), clockwise: false)
        ctx.stroke(track, with: .color(KitchenPalette.rubber.color.opacity(0.25)), style: StrokeStyle(lineWidth: 8, lineCap: .round))
        if fill > 0.005 {
            var arc = Path()
            arc.addArc(center: centre, radius: radius, startAngle: angle(0), endAngle: angle(fill), clockwise: false)
            ctx.stroke(arc, with: .color(AppTheme.Accent.butter), style: StrokeStyle(lineWidth: 8, lineCap: .round))
            // The leading end: an ink hairline round the cap.
            let end = spot(fill, radius)
            ctx.stroke(Path(ellipseIn: CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)),
                       with: .color(AppTheme.Ink.primary.opacity(0.8)), lineWidth: 1)
        }
        // Ticks: a tap, half power and full power.
        let half = (Baseball.mediumSwingPower - Baseball.minimumSwingPower) / (1 - Baseball.minimumSwingPower)
        for share in [0, half, 1] {
            var tick = Path()
            tick.move(to: spot(share, radius - 4))
            tick.addLine(to: spot(share, radius + 4))
            ctx.stroke(tick, with: .color(KitchenPalette.chalk.color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/// Fielding: while a fielding chance is open, tap anywhere as the ring closes on the glove spot.
struct FieldingControls: View {
    let client: BaseballClient
    let tint: HexColor
    let onCatch: () -> Void
    @State private var taps = 0

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            TapAnywhere {
                taps += 1
                onCatch()
            }
            .accessibilityElement()
            .accessibilityLabel(Text("Catch"))
            .accessibilityHint(Text("Tap when the closing ring meets the ring at the fielder"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onCatch() }
            ActionDisc(title: "Catch", symbol: "hand.raised.fill", tint: tint, isLive: client.canField, taps: taps)
                .padding(AppTheme.Spacing.m)
                .spoonBallThumbReach(.bottomTrailing)
        }
        .defersSystemGestures(on: .bottom)
    }
}

/// Running the fielder on the stick (the chance is mine to run, `BaseballClient.steersChance`). Left half: a
/// floating stick that appears where the thumb lands (`SpoonBallStick`); the fielder runs the way it is pushed, as
/// seen on screen (up is away from the camera). Right half: Catch, timed as the ball arrives (a ring closes onto the
/// Catch disc and it lights while a press is in time, `BaseballClient.catchCue`, on both levels), with the Dive disc
/// beside it (it dives the way the stick points, or at the ball). The top HUD band stays clear.
struct StickFieldingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    /// Sends what a touch came to (a steering mark, the catch or the dive).
    let onAction: (Baseball.Action) -> Void
    /// VoiceOver: the catch as a plain tap (the fielder runs there by itself).
    let onAccessibleCatch: () -> Void
    /// Where the thumb landed on the stick's half and where it is now (points in that half), while it is down.
    @State private var stickOrigin: CGPoint?
    @State private var stickPoint: CGPoint?
    @State private var catchDown = false
    @State private var diveDown = false
    @State private var catchTaps = 0
    @State private var diveTaps = 0
    /// VoiceOver keeps the fielder running to the ball by themselves (the stick never opens the run).
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 0) {
                stickZone
                catchZone
            }
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            // The discs say what the right thumb does now; only Dive takes a touch of its own (Catch is the whole
            // right half under it).
            TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
                let now = clock.now()
                let cue = client.catchCue(at: now)
                let band = client.chaseBandIsOpen(at: now)
                let urgent = client.showsDive(at: now)
                HStack(alignment: .bottom, spacing: AppTheme.Spacing.s) {
                    diveDisc(live: band, urgent: urgent)
                    catchDisc(cue: cue)
                }
                // A light tick as the window opens: press now.
                .sensoryFeedback(trigger: cue?.live ?? false) { _, live in
                    live ? SensoryFeedback.impact(weight: .light, intensity: 0.8) : nil
                }
            }
            .padding(AppTheme.Spacing.m)
            .spoonBallThumbReach(.bottomTrailing)
        }
        .defersSystemGestures(on: .bottom)
        .onAppear {
            // The run is the stick's from now (on Pro the fielder stands until it is pushed); paused, the open
            // mark waits for play to resume (`chaseTick` sends it).
            if !voiceOverEnabled { send(client.stickOpened(now: clock.now(), paused: clock.isPaused)) }
        }
        .onDisappear {
            // The layer went (the try, or the play ended under a held thumb): nothing is held any more.
            stickOrigin = nil
            stickPoint = nil
            if !clock.isPaused { send(client.stickReleased(now: clock.now())) }
        }
    }

    /// The left half: the floating stick.
    private var stickZone: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .overlay(alignment: .topLeading) { stickDrawing }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let origin = stickOrigin ?? value.startLocation
                        stickOrigin = origin
                        stickPoint = value.location
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        let stick = SpoonBallStick.vector(from: Vec2(origin), to: Vec2(value.location))
                        send(client.stickMoved(stick, now: clock.now()))
                    }
                    .onEnded { _ in
                        stickOrigin = nil
                        stickPoint = nil
                        guard !clock.isPaused else { return }
                        send(client.stickReleased(now: clock.now()))
                    }
            )
            .accessibilityHidden(true)
    }

    /// The stick under the thumb: its ring where the thumb landed and the knob under the thumb (never past the ring).
    @ViewBuilder private var stickDrawing: some View {
        if let origin = stickOrigin, let point = stickPoint {
            let radius = CGFloat(SpoonBallStick.radius)
            let knob = SpoonBallStick.knob(from: Vec2(origin), to: Vec2(point))
            ZStack {
                Circle()
                    .fill(AppTheme.Surface.oat.opacity(0.35))
                    .overlay(Circle().strokeBorder(AppTheme.Surface.oat.opacity(0.9), lineWidth: 3))
                    .frame(width: radius * 2, height: radius * 2)
                    .position(origin)
                Circle()
                    .fill(tint.color)
                    .overlay(Circle().strokeBorder(AppTheme.Surface.oat, lineWidth: 2))
                    .frame(width: 46, height: 46)
                    .position(knob.cgPoint)
            }
            .allowsHitTesting(false)
        }
    }

    /// The right half: Catch, the moment the thumb goes down.
    private var catchZone: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !catchDown else { return }
                        catchDown = true
                        guard !clock.isPaused else { return }
                        catchTaps += 1
                        send(client.catchPress(at: clock.now()))
                    }
                    .onEnded { _ in catchDown = false }
            )
            .accessibilityElement()
            .accessibilityLabel(Text("Catch"))
            .accessibilityHint(Text("Tap as the ball arrives"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onAccessibleCatch() }
    }

    /// The Catch disc with its timing ring: closing onto the disc as the ball comes in, a butter band round it as
    /// wide as the window, the disc lit while a press is in time.
    private func catchDisc(cue: Baseball.CatchCue?) -> some View {
        let size = AppTheme.HUD.mainActionSize
        let closing = CGFloat(cue?.closing ?? 1)
        let live = cue?.live ?? false
        return ActionDisc(title: "Catch", symbol: "hand.raised.fill", tint: tint, isLive: live, taps: catchTaps)
            .overlay {
                if let cue {
                    ZStack {
                        Circle()
                            .strokeBorder(AppTheme.Accent.butter.opacity(0.45),
                                          lineWidth: max(4, size * CGFloat(cue.window) * 0.6))
                            .frame(width: size + 16, height: size + 16)
                        Circle()
                            .strokeBorder(live ? AppTheme.Accent.butter : AppTheme.Surface.oat, lineWidth: 4)
                            .frame(width: size + 16 + closing * size * 0.9, height: size + 16 + closing * size * 0.9)
                            .opacity(cue.closing >= 1 ? 0 : 1)
                    }
                    .allowsHitTesting(false)
                }
            }
    }

    /// The Dive disc: live once the catch band is open, painted bright when the run is coming up just short.
    /// Drawn at four fifths of the Catch disc and laid out at that size too, so its touch circle is exactly the
    /// disc drawn (and never reaches over the Catch half beside it).
    private func diveDisc(live: Bool, urgent: Bool) -> some View {
        let size = AppTheme.HUD.mainActionSize * 0.8
        return ActionDisc(title: "Dive", symbol: "figure.fall",
                          tint: urgent ? DesignTokens.Accent.butter.light : tint, isLive: live, taps: diveTaps)
            .scaleEffect(0.8)
            .frame(width: size, height: size)
            .overlay {
                Circle()
                    .fill(.clear)
                    .contentShape(Circle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !diveDown else { return }
                                diveDown = true
                                dive()
                            }
                            .onEnded { _ in diveDown = false }
                    )
                    .accessibilityElement()
                    .accessibilityLabel(Text("Dive"))
                    .accessibilityHint(Text("Dives for the ball"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { dive() }
            }
    }

    private func dive() {
        guard !clock.isPaused else { return }
        diveTaps += 1
        send(client.divePress(at: clock.now()))
    }

    private func send(_ action: Baseball.Action?) {
        if let action { onAction(action) }
    }

    /// Sends a press's actions in order (a stick mark still waiting for its slot, then the try).
    private func send(_ actions: [Baseball.Action]) {
        for action in actions { onAction(action) }
    }
}

// MARK: - Pitching

/// Pitching in one gesture: pick a pitch on the left (it stays picked), then on the zone board press where it
/// should go and hold. The needle climbs the gauge beside the board while the thumb is down (slide to adjust the
/// spot); let go while it is in the green band (Perfect) or the yellow one (Good). Too soon and the pitch hangs;
/// too long and it boils over into a wild one. The needle's spot is sent to the host, which judges it.
///
/// Where things sit (667 x 375, no insets; 852 x 393 with 59 / 59 / 21 in brackets), inside the rectangles
/// `BaseballFramingTests` keeps the pitching shot clear of:
///
///     pitch chips     3 chips on the left, as before (bottom-left, x 12 to 178)
///     hint and timer  one row, 30 to 33 tall: x 477 to 655, y 203 to 233  (x 603 to 781, y 200 to 230)
///     board, gauge    130 + 8 + 40 across:    x 477 to 655, y 235 to 365  (x 603 to 781, y 232 to 362)
///
/// The aim timer sits in the hint row, a little kitchen timer over the gauge. At the largest row (33) its top is
/// at y 200 (197), the edge of the rectangle.
struct PitchingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    /// Seconds the pitcher had when this aim phase began.
    let aimSeconds: Double
    let onRelease: () -> Void
    let onAccessibleThrow: () -> Void
    /// Left and right swapped on the board, drawing and aim alike, for a pitching camera behind the mound
    /// (`SpoonBallAimBoard`). Off: the shot from behind the plate.
    var mirrored: Bool = false

    /// Board side: keeps the board, gauge and hint right of x = 470 pt and below y = 195 pt on a 667 x 375 phone,
    /// clear of the zone, the pitcher and the batter in the pitcher's view (see `SpoonBallFraming.moundSide`).
    static let pad: CGFloat = 130
    /// The gauge's width and the timer's size (the hint row's height) at the default text size. The row grows
    /// with Dynamic Type up to `largestRow`: any taller and its top would cross into the pitching shot's zone and
    /// pitcher on an 852 x 393 phone (`BaseballFramingTests`); past that the text shrinks to fit instead.
    static let gaugeWidth: CGFloat = 40
    static let timerSide: CGFloat = 30
    static let largestRow: CGFloat = 33
    /// The gap between the hint row and the board.
    static let rowGap: CGFloat = 2
    @ScaledMetric(relativeTo: .caption) private var scaledRow: CGFloat = PitchingControls.timerSide

    /// The hint row's height (and the timer's side) now.
    private var rowHeight: CGFloat { min(max(scaledRow, Self.timerSide), Self.largestRow) }

    var body: some View {
        HStack(alignment: .bottom, spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
                    PitchKindChip(kind: kind, isSelected: client.pitchKind == kind) {
                        guard client.windStart == nil else { return }
                        client.pitchKind = kind
                    }
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: Self.rowGap) {
                HStack(spacing: AppTheme.Spacing.xs) {
                    Text(client.windStart != nil ? "Let go in the green"
                         : client.aimTarget == nil ? "Press where to pitch" : "Hold to throw")
                        .textRole(.hudCaption)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .frame(height: rowHeight)
                        .hudSolid()
                        .animation(AppTheme.Motion.state, value: client.windStart == nil)
                    AimClock(client: client, clock: clock, total: aimSeconds)
                        .frame(width: rowHeight, height: rowHeight)
                        .frame(width: Self.gaugeWidth)
                }
                .frame(width: Self.pad + AppTheme.Spacing.xs + Self.gaugeWidth, alignment: .trailing)
                HStack(alignment: .bottom, spacing: AppTheme.Spacing.xs) {
                    AimPad(client: client, clock: clock, onRelease: onRelease, onAccessibleThrow: onAccessibleThrow,
                           mirrored: mirrored)
                        .frame(width: Self.pad, height: Self.pad)
                    HeatGauge(client: client, clock: clock, kind: client.pitchKind)
                        .frame(width: Self.gaugeWidth, height: Self.pad)
                }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .thumbReach() // iPad: chips and board in from the sides and up, under the thumbs
        .defersSystemGestures(on: .bottom)
        .sensoryFeedback(.selection, trigger: client.pitchKind)
    }
}

/// A pitch chip: the picked one is a terracotta capsule (the chip convention), the others cream.
private struct PitchKindChip: View {
    let kind: Baseball.PitchKind
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.xs) {
                Image(systemName: kind.symbol)
                    .font(.headline.weight(.semibold))
                    .symbolEffect(.bounce, value: isSelected)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 0) {
                    Text(kind.title)
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                    Text(kind.blurb)
                        .font(.caption2.weight(.semibold))
                        .fontDesign(.rounded)
                        .opacity(0.85)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? AppTheme.Label.onTerracotta : AppTheme.Ink.primary)
            .frame(width: 142, alignment: .leading)
            .frame(minHeight: AppTheme.HUD.hitTarget)
            .padding(.horizontal, AppTheme.Spacing.s)
            .hudSolid(in: Capsule(), tint: isSelected ? AppTheme.Accent.terracotta : nil)
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .animation(AppTheme.Motion.state, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The aim clock as a little kitchen timer: a round dial with the seconds left and a sage ring running down
/// with them (tomato for the last four). The ring stays under Reduce Motion: it steps down with the clock, it
/// doesn't move about. The number follows Dynamic Type, shrinking to fit the dial.
private struct AimClock: View {
    let client: BaseballClient
    let clock: SystemClock
    let total: Double

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let (remaining, whole) = client.aimClock(total: total, at: clock.now())
            let left = Int(remaining.rounded(.up))
            let urgent = left <= 4
            ZStack {
                Circle()
                    .trim(from: 0, to: CGFloat(min(1, remaining / max(whole, 0.1))))
                    .stroke(urgent ? AppTheme.Accent.tomato : AppTheme.Accent.sage,
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                Text("\(left)")
                    .font(.caption.weight(.heavy).monospacedDigit())
                    .fontDesign(.rounded)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 6)
                    .foregroundStyle(urgent ? AppTheme.Accent.tomato : AppTheme.Ink.primary)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .hudSolid(in: Circle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(left) seconds to throw"))
        }
    }
}

/// The strike zone as a cookie cutter on a little wooden bread board (the 3D scene's cutter strike zone, seen
/// from behind the plate as the camera sees it): wood with a grain, a chalk rim (so it stands out on the wooden
/// field) and a hanging hole, a linen square inside a steel cutter rim, the 3x3 grid in dashes, the low band
/// (harder to lift) in sage, and home plate in chalk under it, so the square reads as the zone over the plate.
/// The thumb going down aims there and starts the wind-up; sliding moves the target; letting go throws. The touch
/// maps exactly as it always has (`zonePoint`, the same gesture): only the drawing changed. While winding up the
/// board settles a little under the thumb (not under Reduce Motion).
///
/// `mirrored` flips the board left to right, the drawing and the aim together (`SpoonBallAimBoard`), for a
/// pitching camera behind the mound; the target drawn under the thumb is always where the touch aims.
private struct AimPad: View {
    let client: BaseballClient
    let clock: SystemClock
    let onRelease: () -> Void
    let onAccessibleThrow: () -> Void
    var mirrored: Bool = false
    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the board settles while held (drawn inside the canvas, not a view scale, so touches map as ever).
    static let pressedScale: CGFloat = 0.97

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            Canvas { ctx, _ in
                // While winding up the board settles a little under the thumb: drawn smaller inside its own frame,
                // so the touch mapping (the frame) never moves.
                if pressed && !reduceMotion {
                    ctx.translateBy(x: side / 2, y: side / 2)
                    ctx.scaleBy(x: Self.pressedScale, y: Self.pressedScale)
                    ctx.translateBy(x: -side / 2, y: -side / 2)
                }
                draw(&ctx, side: side)
            }
            .frame(width: side, height: side)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        let p = zonePoint(value.location, side: side)
                        if !pressed {
                            pressed = true
                            client.pressAim(p, at: clock.now())
                        } else {
                            client.placeTarget(p, at: clock.now())
                        }
                    }
                    .onEnded { _ in
                        guard pressed else { return }
                        pressed = false
                        onRelease()
                    }
            )
        }
        .elevation(.resting)
        // The wind-up ended without the thumb's release reaching us (it boiled over): the next press starts anew.
        .onChange(of: client.windStart == nil) { _, idle in
            if idle { pressed = false }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Aim pad"))
        .accessibilityHint(Text("Press where to pitch, hold, and let go in the green band"))
        .accessibilityAction(named: Text("Aim down the middle")) {
            client.placeTarget(.zero, at: clock.now())
        }
        .accessibilityAction(named: Text("Throw")) { onAccessibleThrow() }
    }

    private func zonePoint(_ location: CGPoint, side: CGFloat) -> Vec2 {
        SpoonBallAimBoard.zonePoint(location, side: side, mirrored: mirrored)
    }

    /// Where `v` is drawn before the board's flip: the drawing is made unmirrored and `draw` flips the whole
    /// canvas when `mirrored`, so the target lands at `SpoonBallAimBoard.point(v, side:, mirrored:)`.
    private func point(_ v: Vec2, side: CGFloat) -> CGPoint {
        SpoonBallAimBoard.point(v, side: side)
    }

    private func draw(_ ctx: inout GraphicsContext, side: CGFloat) {
        if mirrored {
            // Grain, hole, zone and target all flip left to right with the aim.
            ctx.translateBy(x: side, y: 0)
            ctx.scaleBy(x: -1, y: 1)
        }
        let woodDeep = KitchenPalette.woodDark.color
        // The board: light wood, a soft top-lit gloss and a dark-wood edge (`toyFill`, no contact shadow: the
        // view's elevation gives it one outside the canvas).
        // A chalk rim round it first, so the board stands out from the wooden field under it.
        ctx.stroke(Path(roundedRect: CGRect(x: 1, y: 1, width: side - 2, height: side - 2),
                        cornerRadius: AppTheme.Radius.tile + 1, style: .continuous),
                   with: .color(KitchenPalette.chalk.color), lineWidth: 2)
        let boardRect = CGRect(x: 2, y: 2, width: side - 4, height: side - 4)
        let board = Path(roundedRect: boardRect, cornerRadius: AppTheme.Radius.tile, style: .continuous)
        ctx.toyFill(board, colour: KitchenPalette.woodLight.mixed(with: KitchenPalette.woodDark, amount: 0.15).color,
                    deep: woodDeep, lift: 0)
        // The grain: a few long, slightly wavy lines across the board, faint.
        var grain = ctx
        grain.clip(to: board)
        for i in 0..<6 {
            let y0 = side * (0.12 + 0.16 * CGFloat(i))
            var line = Path()
            line.move(to: CGPoint(x: 0, y: y0))
            line.addCurve(to: CGPoint(x: side, y: y0 + side * 0.03),
                          control1: CGPoint(x: side * 0.35, y: y0 - side * (i.isMultiple(of: 2) ? 0.04 : -0.03)),
                          control2: CGPoint(x: side * 0.7, y: y0 + side * (i.isMultiple(of: 2) ? 0.05 : -0.02)))
            grain.stroke(line, with: .color(woodDeep.opacity(0.16)), lineWidth: 1.2)
        }

        // The strike zone and its 3x3 grid, on a linen square.
        let zoneEdge = 1 + Baseball.ballRadius
        let topLeft = point(Vec2(-zoneEdge, zoneEdge), side: side)
        let bottomRight = point(Vec2(zoneEdge, -zoneEdge), side: side)
        let zone = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)

        // The hanging hole, in the board's margin above the zone.
        let margin = zone.minY
        if margin >= 12 {
            let hole = CGRect(x: side / 2 - 11, y: margin / 2 - 3.5, width: 22, height: 7)
            ctx.fill(Path(roundedRect: hole, cornerRadius: 3.5), with: .color(woodDeep.opacity(0.75)))
            ctx.stroke(Path(roundedRect: hole.offsetBy(dx: 0, dy: 1), cornerRadius: 3.5),
                       with: .color(KitchenPalette.chalk.color.opacity(0.25)), lineWidth: 1)
        }
        // Home plate under the zone, its point toward the camera behind it: the square above it is the zone.
        let below = side - zone.maxY
        if below >= 12 {
            let w = zone.width * 0.42, h = below * 0.55
            let x0 = zone.midX - w / 2, y0 = zone.maxY + (below - h) / 2 + 1
            var plate = Path()
            plate.move(to: CGPoint(x: x0, y: y0))
            plate.addLine(to: CGPoint(x: x0 + w, y: y0))
            plate.addLine(to: CGPoint(x: x0 + w, y: y0 + h * 0.45))
            plate.addLine(to: CGPoint(x: zone.midX, y: y0 + h))
            plate.addLine(to: CGPoint(x: x0, y: y0 + h * 0.45))
            plate.closeSubpath()
            ctx.fill(plate, with: .color(KitchenPalette.chalk.color))
            ctx.stroke(plate, with: .color(woodDeep.opacity(0.55)), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
        }

        let zonePath = Path(roundedRect: zone, cornerRadius: 6, style: .continuous)
        ctx.fill(zonePath, with: .color(KitchenPalette.linen.color))
        // Low in the zone is harder to lift: a faint band says so.
        let low = CGRect(x: zone.minX, y: zone.midY + zone.height / 6, width: zone.width, height: zone.height / 3)
        var inside = ctx
        inside.clip(to: zonePath)
        inside.fill(Path(low), with: .color(AppTheme.Accent.sage.opacity(0.16)))
        var grid = Path()
        for i in 1...2 {
            let fx = zone.minX + zone.width * CGFloat(i) / 3
            let fy = zone.minY + zone.height * CGFloat(i) / 3
            grid.move(to: CGPoint(x: fx, y: zone.minY))
            grid.addLine(to: CGPoint(x: fx, y: zone.maxY))
            grid.move(to: CGPoint(x: zone.minX, y: fy))
            grid.addLine(to: CGPoint(x: zone.maxX, y: fy))
        }
        inside.stroke(grid, with: .color(AppTheme.Ink.primary.opacity(0.28)),
                      style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 4]))
        // The cutter: a steel rim with a dark outer edge and a bright inner line, so it reads as metal on wood.
        let steelDeep = KitchenPalette.steel.mixed(with: KitchenPalette.rubber, amount: 0.45).color
        ctx.stroke(zonePath, with: .color(steelDeep), lineWidth: 5)
        ctx.stroke(zonePath, with: .color(KitchenPalette.steel.color), lineWidth: 3)
        ctx.stroke(Path(roundedRect: zone.insetBy(dx: 2, dy: 2), cornerRadius: 4, style: .continuous),
                   with: .color(KitchenPalette.chalk.color.opacity(0.7)), lineWidth: 0.8)

        guard let target = client.aimTarget else { return }
        let center = point(target, side: side)
        // How far a Good pitch may land from the target, as a dashed circle.
        let r = CGFloat(0.35 * client.pitchKind.driftScale / Baseball.aimLimit / 2) * side
        let spread = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        ctx.stroke(spread, with: .color(AppTheme.Ink.primary.opacity(0.5)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        // The target: a little cherry tomato with a leaf.
        let dot = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
        ctx.toyFill(dot, colour: KitchenPalette.tomato.color,
                    deep: KitchenPalette.tomato.mixed(with: KitchenPalette.chocolate, amount: 0.35).color)
        let leaf = Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 10, width: 6, height: 4))
        ctx.fill(leaf, with: .color(KitchenPalette.leaf.color))
    }
}

/// The wind-up gauge as a kitchen thermometer standing beside the board: a steel case with a tomato bulb at the
/// foot and ticks up one side, and in its glass, bottom (cold) to top (boiling over), oat where the pitch would
/// hang, a butter Good band, a sage Perfect band with a chalk edge (thicker, so it is not colour alone), and tomato
/// at the top where it goes wild. The needle climbs while the thumb is down on the board; the bands and the needle
/// read exactly as before.
private struct HeatGauge: View {
    let client: BaseballClient
    let clock: SystemClock
    let kind: Baseball.PitchKind

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: client.windStart == nil)) { _ in
            let needle = client.needle(at: clock.now())
            Canvas { ctx, size in
                // The case: brushed steel with a darker edge, round at the top and the foot.
                let steelDeep = KitchenPalette.steel.mixed(with: KitchenPalette.rubber, amount: 0.45).color
                let shell = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2)
                ctx.toyFill(Path(roundedRect: shell, cornerRadius: shell.width / 2, style: .continuous),
                            colour: KitchenPalette.steel.color, deep: steelDeep, lift: 0)
                // The bulb at the foot, under the glass.
                let bulbRadius: CGFloat = 9
                let bulbCentre = CGPoint(x: size.width / 2, y: size.height - 6 - bulbRadius)
                let bulb = Path(ellipseIn: CGRect(x: bulbCentre.x - bulbRadius, y: bulbCentre.y - bulbRadius,
                                                  width: 2 * bulbRadius, height: 2 * bulbRadius))
                let tomatoDeep = KitchenPalette.tomato.mixed(with: KitchenPalette.chocolate, amount: 0.35).color
                ctx.toyFill(bulb, colour: KitchenPalette.tomato.color, deep: tomatoDeep, lift: 0)
                let inset: CGFloat = 8
                let track = CGRect(x: 12, y: inset, width: size.width - 24,
                                   height: bulbCentre.y - bulbRadius - 2 - inset)
                // Ticks up the case's side, every tenth, longer at the half.
                var ticks = Path()
                for i in 0...10 {
                    let ty = track.maxY - CGFloat(i) / 10 * track.height
                    ticks.move(to: CGPoint(x: track.maxX + 3, y: ty))
                    ticks.addLine(to: CGPoint(x: track.maxX + (i == 5 ? 9 : 6), y: ty))
                }
                ctx.stroke(ticks, with: .color(steelDeep), lineWidth: 1)
                let y = { (v: Double) in track.maxY - CGFloat(v) * track.height }
                let band = { (lo: Double, hi: Double) in
                    CGRect(x: track.minX, y: y(min(hi, 1)), width: track.width, height: y(max(lo, 0)) - y(min(hi, 1)))
                }
                let clip = Path(roundedRect: track, cornerRadius: track.width / 2)
                ctx.fill(clip, with: .color(AppTheme.Surface.oat))
                var inner = ctx
                inner.clip(to: clip)
                let goodTop = kind.sweetSpot + kind.goodBand
                inner.fill(Path(band(goodTop, 1)), with: .color(AppTheme.Accent.tomato.opacity(0.85)))
                inner.fill(Path(band(kind.sweetSpot - kind.goodBand, goodTop)), with: .color(AppTheme.Accent.butter))
                let perfect = band(kind.sweetSpot - kind.perfectBand, kind.sweetSpot + kind.perfectBand)
                inner.fill(Path(perfect), with: .color(AppTheme.Accent.sage))
                inner.stroke(Path(perfect.insetBy(dx: 1, dy: 1)), with: .color(KitchenPalette.chalk.color), lineWidth: 2)
                ctx.stroke(clip, with: .color(AppTheme.Ink.primary.opacity(0.4)), lineWidth: 1.5)
                // The needle: an ink bar with a chalk edge, poking out both sides.
                let v = needle ?? 0
                let bar = CGRect(x: 3, y: y(v) - 3, width: size.width - 6, height: 6)
                ctx.fill(Path(roundedRect: bar.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 4),
                         with: .color(KitchenPalette.chalk.color))
                ctx.fill(Path(roundedRect: bar, cornerRadius: 3), with: .color(KitchenPalette.rubber.color))
            }
            .opacity(client.aimTarget == nil ? 0.6 : 1)
        }
        // Stands on the table beside the board, with the same resting shadow.
        .elevation(.resting)
        .accessibilityHidden(true)
    }
}
#endif
