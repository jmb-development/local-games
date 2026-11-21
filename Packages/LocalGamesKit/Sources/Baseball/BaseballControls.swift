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
#endif
