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

/// Batting, two thumbs. Bottom-left is the aim pad (`BattingAimPad`): a small picture of the strike zone with the
/// spoon ring on it; touch or drag on it and the ring on the zone in the 3D view goes there at once. (The rest of
/// the left half still moves the ring by a relative drag, as a fallback for a thumb that lands off the pad.)
/// Bottom-right is the Swing disc: the thumb going down starts loading the swing (the meter round the disc fills,
/// and the spoon ring shrinks as the power grows), and the thumb lifting swings, timed by the release, with the
/// power loaded so far. A quick tap still swings, lightly, with the biggest ring. The controls stay up through a
/// ball, strike or foul call, so nothing comes and goes between pitches. Places and sizes: `SpoonBallLayout`.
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
    @State private var dragStart: Vec2?

    /// Points of thumb travel that move the ring across its whole range (both ways) in the fallback drag.
    static let dragSpan: Double = 240

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                aimSurface
                    .frame(width: geo.size.width / 2)
                swingSurface
            }
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: SpoonBallLayout.padLabelGap) {
                if client.showsAimHint {
                    Text("Drag to aim")
                        .textRole(.hudCaption)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .frame(height: SpoonBallLayout.padLabelSize.height)
                        .hudSolid()
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                BattingAimPad(client: client, clock: clock, view: view)
                    .frame(width: SpoonBallLayout.padSide, height: SpoonBallLayout.padSide)
            }
            .padding(.leading, SpoonBallLayout.sideMargin)
            .padding(.bottom, SpoonBallLayout.padBottom)
            .animation(AppTheme.Motion.state, value: client.showsAimHint)
        }
        .overlay(alignment: .bottomTrailing) {
            SwingDisc(client: client, clock: clock, tint: tint, swings: swings)
                .padding(SpoonBallLayout.discMargin)
        }
        .defersSystemGestures(on: .bottom)
        // The load ended without the thumb's release reaching us (the pitch went by, a cancelled touch): the next
        // press starts a new load instead of being ignored.
        .onChange(of: client.chargeStart == nil) { _, idle in
            if idle { pressed = false }
        }
        .sensoryFeedback(.selection, trigger: client.chargeStart != nil)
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

    /// The left half, under the pad: drag to move the spoon ring (relative, from wherever it was).
    private var aimSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = dragStart ?? client.batAim
                        if dragStart == nil {
                            dragStart = start
                            client.cancelGhost()
                        }
                        client.moveAim(from: start, dx: Double(value.translation.width),
                                       dy: Double(value.translation.height), span: Self.dragSpan)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            .accessibilityHidden(true)
    }
}

/// The batter's aim pad: the strike zone as the camera sees it (a linen square with its 3 x 3 grid, drawn like the
/// pitcher's pad), spanning the spoon ring's whole range, with the spoon ring on it at its live size and a centre
/// dot. A touch anywhere on it puts the ring there at once; dragging moves it; lifting leaves it. After a pitch
/// has crossed, a tomato dot shows where, joined to the ring by a line when the swing missed or the pitch was
/// taken. During the first-pitch teaching ghost a chalk fingertip slides over it.
private struct BattingAimPad: View {
    let client: BaseballClient
    let clock: SystemClock
    let view: Baseball.PublicView

    var body: some View {
        let touching = client.aimTouching
        // Per frame only while something on the pad changes with time: the ring shrinking as a swing loads, the
        // pitch crossing, the ghost. Otherwise it redraws when the aim does.
        let live = client.chargeStart != nil || view.phase != .aim || (client.ghostStart != nil && !client.ghostDone)
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { _ in
                Canvas { ctx, _ in
                    draw(&ctx, side: side, now: clock.now())
                }
            }
            .frame(width: side, height: side)
            // At the edge of the aim range the oval is centred on the pad's edge: keep it inside the tile.
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !client.aimTouching {
                            client.cancelGhost()
                            client.aimTouching = true
                        }
                        client.setAim(BaseballClient.aimPoint(x: Double(value.location.x), y: Double(value.location.y),
                                                              side: Double(side)))
                    }
                    .onEnded { _ in client.aimTouching = false }
            )
        }
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
                .strokeBorder(AppTheme.Accent.butter, lineWidth: 3)
                .opacity(touching ? 1 : 0)
                .allowsHitTesting(false)
        }
        .animation(AppTheme.Motion.state, value: touching)
        .onDisappear { client.aimTouching = false }
        .accessibilityElement()
        .accessibilityLabel(Text("Spoon ring"))
        .accessibilityValue(Text(aimDescription))
        .accessibilityHint(Text("Drag on the pad to move where you swing"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.25 : -0.25
            client.setAim(Vec2(client.batAim.x, client.batAim.y + step))
        }
        .accessibilityAction(named: Text("Move left")) { client.setAim(Vec2(client.batAim.x - 0.25, client.batAim.y)) }
        .accessibilityAction(named: Text("Move right")) { client.setAim(Vec2(client.batAim.x + 0.25, client.batAim.y)) }
        .accessibilityAction(named: Text("Back to the middle")) { client.setAim(.zero) }
    }

    private var aimDescription: String {
        let a = client.batAim
        let height = a.y > 0.4 ? "high" : a.y < -0.4 ? "low" : "middle"
        let side = a.x > 0.4 ? ", right" : a.x < -0.4 ? ", left" : ""
        return height + side
    }

    private func point(_ v: Vec2, side: CGFloat) -> CGPoint {
        let p = SpoonBallLayout.padPoint(v, side: Double(side))
        return CGPoint(x: p.x, y: p.y)
    }

    private func draw(_ ctx: inout GraphicsContext, side: CGFloat, now: Double) {
        // The strike zone and its 3x3 grid, as on the pitcher's pad.
        let zoneEdge = 1 + Baseball.ballRadius
        let topLeft = point(Vec2(-zoneEdge, zoneEdge), side: side)
        let bottomRight = point(Vec2(zoneEdge, -zoneEdge), side: side)
        let zone = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
        ctx.fill(Path(roundedRect: zone, cornerRadius: 6), with: .color(KitchenPalette.linen.color))
        ctx.stroke(Path(roundedRect: zone, cornerRadius: 6), with: .color(AppTheme.Ink.primary.opacity(0.6)), lineWidth: 2.5)
        var grid = Path()
        for i in 1...2 {
            let fx = zone.minX + zone.width * CGFloat(i) / 3
            let fy = zone.minY + zone.height * CGFloat(i) / 3
            grid.move(to: CGPoint(x: fx, y: zone.minY))
            grid.addLine(to: CGPoint(x: fx, y: zone.maxY))
            grid.move(to: CGPoint(x: zone.minX, y: fy))
            grid.addLine(to: CGPoint(x: zone.maxX, y: fy))
        }
        ctx.stroke(grid, with: .color(AppTheme.Ink.primary.opacity(0.3)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))

        // The spoon ring: where the swing I sent was aimed, or my live aim at the power loaded so far.
        var aim = client.batAim
        var power = client.livePower(at: now)
        if let swing = client.mySwing {
            aim = Vec2(swing.x ?? aim.x, swing.height)
            power = swing.power
        }
        let centre = point(aim, side: side)
        let reach = Baseball.reachScale(power: power) * view.level.tuning.reach / (2 * Baseball.batLimit) * Double(side)
        let rx = CGFloat(Baseball.reachWidth * reach), ry = CGFloat(Baseball.reachHeight * reach)
        let oval = Path(ellipseIn: CGRect(x: centre.x - rx, y: centre.y - ry, width: 2 * rx, height: 2 * ry))

        // Where the pitch crossed, once it has (not while a ball I hit is on its way out), and the line to it.
        var crossing: CGPoint?
        if let pitch = view.pitch, view.phase == .pitch || view.phase == .play, client.myContact == nil,
           view.phase == .play || client.pitchTime(at: now) >= pitch.plateTime {
            crossing = point(Vec2(pitch.x, pitch.y), side: side)
        }
        if let crossing, view.phase == .play || client.mySwing != nil {
            var line = Path()
            line.move(to: centre)
            line.addLine(to: crossing)
            ctx.stroke(line, with: .color(AppTheme.Ink.primary.opacity(0.55)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }

        ctx.fill(oval, with: .color(AppTheme.Accent.butter.opacity(0.85)))
        ctx.stroke(oval, with: .color(AppTheme.Ink.primary.opacity(0.8)), lineWidth: 1.5)
        let dotRadius: CGFloat = client.aimTouching ? 4 : 3
        let dot = Path(ellipseIn: CGRect(x: centre.x - dotRadius, y: centre.y - dotRadius, width: 2 * dotRadius,
                                         height: 2 * dotRadius))
        ctx.fill(dot, with: .color(KitchenPalette.chalk.color))
        ctx.stroke(dot, with: .color(AppTheme.Ink.primary), lineWidth: 1.5)

        if let crossing {
            let mark = Path(ellipseIn: CGRect(x: crossing.x - 4, y: crossing.y - 4, width: 8, height: 8))
            ctx.fill(mark, with: .color(KitchenPalette.tomato.color))
            ctx.stroke(mark, with: .color(AppTheme.Ink.primary.opacity(0.8)), lineWidth: 1)
        }

        // The teaching ghost: a chalk fingertip riding the ring's middle while it slides.
        if let t = client.ghostTime(at: now), t < SpoonBallAimDemo.ghostAimSeconds {
            let tip = Path(ellipseIn: CGRect(x: centre.x - 14, y: centre.y - 14, width: 28, height: 28))
            ctx.fill(tip, with: .color(KitchenPalette.chalk.color.opacity(0.5)))
            ctx.stroke(tip, with: .color(AppTheme.Ink.primary.opacity(0.5)), lineWidth: 1.5)
        }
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
        }
        .defersSystemGestures(on: .bottom)
    }
}

/// Running to the ball (the chance is mine to run, `BaseballClient.steersChance`): one thumb anywhere on the field.
/// Held, the fielder runs to the spot under it (aimed through the camera, every frame, `chaseTick`); lifted before
/// the circle, the fielder runs on by itself; held into the circle ("Let go!"), lifting it is the catch; down fresh
/// inside the circle, the touch itself is the catch (a beat early, it waits for the circle). Before the circle a
/// touch never spends the catch. Laid out on
/// the whole screen, like the 3D view, so the spot is the one under the thumb; the top HUD band stays clear.
struct ChaseControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    /// Sends what a touch came to (a steering mark or the catch).
    let onAction: (Baseball.Action) -> Void
    /// VoiceOver: the catch as a plain tap (the fielder runs there by itself).
    let onAccessibleCatch: () -> Void
    @State private var down = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // The whole screen (like the 3D view, so the spot is the one under the thumb), less the top band.
            GeometryReader { geo in
                let size = SIMD2<Float>(Float(geo.size.width), Float(geo.size.height))
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                    .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                let point = SIMD2<Float>(Float(value.location.x), Float(value.location.y))
                                let now = clock.now()
                                if !down {
                                    down = true
                                    send(client.chaseTouchDown(point, size: size, now: now))
                                } else {
                                    send(client.chaseTouchMoved(point, size: size, now: now))
                                }
                            }
                            .onEnded { _ in
                                down = false
                                send(client.chaseUp(now: clock.now()))
                            }
                    )
                    .accessibilityElement()
                    .accessibilityLabel(Text("Catch"))
                    .accessibilityHint(Text("Tap when the closing ring meets the ring at the fielder"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onAccessibleCatch() }
            }
            .ignoresSafeArea()
            // The disc says what a touch does now: run, then catch (a bounce as the catch window opens; a touch in
            // the beat before it waits for it, `BaseballClient.tryOrWait`).
            TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
                let now = clock.now()
                let band = client.chaseWindowIsOpen(at: now)
                let dive = band && client.showsDive(at: now)
                ActionDisc(title: dive ? "Dive" : band ? "Catch" : "Run",
                           symbol: dive ? "figure.fall" : band ? "hand.raised.fill" : "figure.run",
                           tint: tint, isLive: true, taps: band ? 1 : 0)
            }
            .padding(AppTheme.Spacing.m)
        }
        .defersSystemGestures(on: .bottom)
        .onDisappear {
            // The layer went (the catch, or the play ended under a held thumb): nothing is held any more.
            if down { send(client.chaseUp(now: clock.now())) }
            down = false
        }
    }

    private func send(_ action: Baseball.Action?) {
        if let action { onAction(action) }
    }
}

// MARK: - Throwing (tap a base)

/// The bases a throw can go to, as big rings round each base over the 3D field, projected through the camera
/// where it is this frame (`BaseballClient.cameraShot`), so they stay on the bases while it glides to the throw's
/// shot (`SpoonBallFraming.throwShot`, where `BaseballThrowTests` checks them clear of the HUD on both phones). In
/// my team's colour, gently pulsing and tappable when the throw is mine (I made the catch); quiet chalk rings that
/// don't take a touch for everyone else, who still sees the choice. Once I pick, only that ring stays. Laid out on
/// the whole screen, like the 3D view, so the rings sit on the bases.
struct ThrowTargets: View {
    let client: BaseballClient
    let clock: SystemClock
    let choice: Baseball.ThrowChoice
    let tint: HexColor
    let onThrow: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let now = clock.now()
            let bases = client.throwTargets(at: now)
            let live = client.canThrow(at: now)
            let pulse: CGFloat = live && !reduceMotion ? 1 + 0.05 * CGFloat(sin(now * 6)) : 1
            GeometryReader { geo in
                let shot = client.cameraShot ?? SpoonBallFraming.throwShot(for: choice).shot
                ForEach(bases, id: \.self) { base in
                    if let p = SpoonBallFraming.throwTargetPoint(base, in: shot, width: Float(geo.size.width),
                                                                 height: Float(geo.size.height)) {
                        ThrowRing(base: base, tint: tint, isLive: live, isPicked: client.myThrow?.base == base,
                                  pulse: pulse, throwsOnTouchDown: client.steeringEnabled) {
                            onThrow(base)
                        }
                        .position(x: CGFloat(p.x), y: CGFloat(p.y))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
            }
        }
        .ignoresSafeArea()
        .animation(AppTheme.Motion.state, value: client.myThrow?.base)
    }
}

/// One throw target: a ring round the base (my team's colour when I can tap it, or the one I picked), with the
/// base's name on a small solid label above it. With steering (`Baseball.chaseFielding`, where a catch can be a
/// lift) it throws the moment a thumb goes down on it, a fresh touch (the thumb that made the catch, still held or
/// sliding over, never counts, `BaseballClient.canThrow`); without it, it is a plain button, as it always was.
private struct ThrowRing: View {
    let base: Int
    let tint: HexColor
    let isLive: Bool
    let isPicked: Bool
    let pulse: CGFloat
    /// Steering builds (`BaseballClient.steeringEnabled`): throw on touch-down.
    let throwsOnTouchDown: Bool
    let action: () -> Void
    @State private var down = false

    var body: some View {
        if throwsOnTouchDown {
            ring
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !down else { return }
                            down = true
                            action()
                        }
                        .onEnded { _ in down = false }
                )
                .allowsHitTesting(isLive)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Throw to \(Baseball.baseName(base))"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { action() }
                .accessibilityHidden(!isLive)
        } else {
            Button(action: action) { ring }
                .buttonStyle(.plain)
                .allowsHitTesting(isLive)
                .accessibilityLabel(Text("Throw to \(Baseball.baseName(base))"))
                .accessibilityHidden(!isLive)
        }
    }

    private var ring: some View {
        let size = CGFloat(SpoonBallFraming.throwTargetSize)
        let lit = isLive || isPicked
        return ZStack {
            Circle()
                .fill(KitchenPalette.chalk.color.opacity(lit ? 0.3 : 0.15))
            Circle()
                .strokeBorder(lit ? tint.color : KitchenPalette.chalk.color, lineWidth: isPicked ? 7 : 5)
            Text(Baseball.baseName(base).capitalized)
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
        .scaleEffect(pulse)
        .contentShape(Circle())
    }
}

// MARK: - Pitching

/// Pitching in one gesture: pick a pitch on the left (it stays picked), then on the zone pad press where it
/// should go and hold. The needle climbs the gauge beside the pad while the thumb is down (slide to adjust the
/// spot); let go while it is in the green band (Perfect) or the yellow one (Good). Too soon and the pitch hangs;
/// too long and it boils over into a wild one. The needle's spot is sent to the host, which judges it.
struct PitchingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    /// Seconds the pitcher had when this aim phase began.
    let aimSeconds: Double
    let onRelease: () -> Void
    let onAccessibleThrow: () -> Void

    /// Pad side: keeps the pad, gauge and hint right of x = 470 pt and below y = 195 pt on a 667 x 375 phone,
    /// clear of the zone, the pitcher and the batter in the pitching shot (see `SpoonBallFraming.pitching`).
    static let pad: CGFloat = 130

    var body: some View {
        HStack(alignment: .bottom, spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                AimClock(client: client, clock: clock, total: aimSeconds)
                ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
                    PitchKindChip(kind: kind, isSelected: client.pitchKind == kind) {
                        guard client.windStart == nil else { return }
                        client.pitchKind = kind
                    }
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                Text(client.windStart != nil ? "Let go in the green" : client.aimTarget == nil ? "Press where to pitch" : "Press and hold to throw")
                    .textRole(.hudCaption)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                    .padding(.horizontal, AppTheme.Spacing.s)
                    .padding(.vertical, AppTheme.Spacing.xxs)
                    .hudSolid()
                    .animation(AppTheme.Motion.state, value: client.windStart == nil)
                HStack(alignment: .bottom, spacing: AppTheme.Spacing.xs) {
                    AimPad(client: client, clock: clock, onRelease: onRelease, onAccessibleThrow: onAccessibleThrow)
                        .frame(width: Self.pad, height: Self.pad)
                    HeatGauge(client: client, clock: clock, kind: client.pitchKind)
                        .frame(width: 40, height: Self.pad)
                }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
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

private struct AimClock: View {
    let client: BaseballClient
    let clock: SystemClock
    let total: Double

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let left = max(0, Int((total - client.phaseTime(at: clock.now())).rounded(.up)))
            Label("\(left)", systemImage: "timer")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(left <= 4 ? AppTheme.Accent.tomato : AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, 5)
                .hudSolid()
                .accessibilityLabel(Text("\(left) seconds to throw"))
        }
    }
}

/// The strike zone seen from behind the plate (as the camera sees it). The thumb going down aims there and starts
/// the wind-up; sliding moves the target; letting go throws.
private struct AimPad: View {
    let client: BaseballClient
    let clock: SystemClock
    let onRelease: () -> Void
    let onAccessibleThrow: () -> Void
    @State private var pressed = false

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            Canvas { ctx, _ in
                draw(&ctx, side: side)
            }
            .frame(width: side, height: side)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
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
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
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
        let limit = Baseball.aimLimit
        return Vec2((Double(location.x / side) * 2 - 1) * limit, -(Double(location.y / side) * 2 - 1) * limit)
    }

    private func point(_ v: Vec2, side: CGFloat) -> CGPoint {
        let limit = Baseball.aimLimit
        return CGPoint(x: CGFloat((v.x / limit + 1) / 2) * side, y: CGFloat((1 - v.y / limit) / 2) * side)
    }

    private func draw(_ ctx: inout GraphicsContext, side: CGFloat) {
        // The strike zone and its 3x3 grid.
        let zoneEdge = 1 + Baseball.ballRadius
        let topLeft = point(Vec2(-zoneEdge, zoneEdge), side: side)
        let bottomRight = point(Vec2(zoneEdge, -zoneEdge), side: side)
        let zone = CGRect(x: topLeft.x, y: topLeft.y, width: bottomRight.x - topLeft.x, height: bottomRight.y - topLeft.y)
        ctx.fill(Path(roundedRect: zone, cornerRadius: 6), with: .color(KitchenPalette.linen.color))
        // Low in the zone is harder to lift: a faint band says so.
        let low = CGRect(x: zone.minX, y: zone.midY + zone.height / 6, width: zone.width, height: zone.height / 3)
        ctx.fill(Path(roundedRect: low, cornerRadius: 4), with: .color(AppTheme.Accent.sage.opacity(0.14)))
        ctx.stroke(Path(roundedRect: zone, cornerRadius: 6), with: .color(AppTheme.Ink.primary.opacity(0.6)), lineWidth: 2.5)
        var grid = Path()
        for i in 1...2 {
            let fx = zone.minX + zone.width * CGFloat(i) / 3
            let fy = zone.minY + zone.height * CGFloat(i) / 3
            grid.move(to: CGPoint(x: fx, y: zone.minY))
            grid.addLine(to: CGPoint(x: fx, y: zone.maxY))
            grid.move(to: CGPoint(x: zone.minX, y: fy))
            grid.addLine(to: CGPoint(x: zone.maxX, y: fy))
        }
        ctx.stroke(grid, with: .color(AppTheme.Ink.primary.opacity(0.3)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))

        guard let target = client.aimTarget else { return }
        let center = point(target, side: side)
        // How far a Good pitch may land from the target, as a dashed circle.
        let r = CGFloat(0.35 * client.pitchKind.driftScale / Baseball.aimLimit / 2) * side
        let spread = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
        ctx.stroke(spread, with: .color(AppTheme.Ink.primary.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        // The target: a little cherry tomato.
        let dot = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
        ctx.toyFill(dot, colour: KitchenPalette.tomato.color,
                    deep: KitchenPalette.tomato.mixed(with: KitchenPalette.chocolate, amount: 0.35).color)
    }
}

/// The wind-up gauge, bottom (cold) to top (boiling over): oat where the pitch would hang, a butter Good band, a
/// sage Perfect band with a chalk edge (thicker, so it is not colour alone), and tomato at the top where it goes
/// wild. The needle climbs while the thumb is down on the pad.
private struct HeatGauge: View {
    let client: BaseballClient
    let clock: SystemClock
    let kind: Baseball.PitchKind

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: client.windStart == nil)) { _ in
            let needle = client.needle(at: clock.now())
            Canvas { ctx, size in
                let inset: CGFloat = 8
                let track = CGRect(x: 10, y: inset, width: size.width - 20, height: size.height - 2 * inset)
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
        .padding(.vertical, 2)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .accessibilityHidden(true)
    }
}
#endif
