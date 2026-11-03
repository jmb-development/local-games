#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// MARK: - Batting

/// Batting thumbs. The left half moves the spoon ring over the strike zone (a relative drag, so the thumb can land
/// anywhere; the ring itself shows on the zone in the 3D view, with a small map under the thumb). The right half
/// loads the swing while pressed (the power arc fills, here and around the ring) and swings the moment the thumb
/// lifts, so letting go is the timing and how long it was held is the power.
struct BattingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    /// A pitch is on its way (a release swings); otherwise a release just drops the load.
    let isLive: Bool
    let onPress: () -> Void
    let onRelease: () -> Void
    /// VoiceOver: swing now at a medium power.
    let onAccessibleSwing: () -> Void

    @State private var dragStart: Vec2?
    @State private var pressed = false

    /// Points of thumb travel across the whole range of the ring (both ways).
    private static let dragSpan: Double = 230

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    Rectangle().fill(.clear).contentShape(.rect)
                    ReticleMap(x: client.batX, y: client.batHeight)
                        .frame(width: 104, height: 104)
                        .padding(.leading, 10)
                        .padding(.bottom, 12)
                }
                .frame(width: geo.size.width / 2)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let start = dragStart ?? Vec2(client.batX, client.batHeight)
                            if dragStart == nil { dragStart = start }
                            client.moveReticle(from: start, dx: Double(value.translation.width),
                                               dy: Double(value.translation.height), span: Self.dragSpan)
                        }
                        .onEnded { _ in dragStart = nil }
                )
                .accessibilityElement()
                .accessibilityLabel(Text("Spoon ring"))
                .accessibilityValue(Text(spotDescription))
                .accessibilityAdjustableAction { direction in
                    let step = direction == .increment ? 0.25 : -0.25
                    client.batHeight = min(max(client.batHeight + step, -Baseball.batLimit), Baseball.batLimit)
                }
                .accessibilityAction(named: Text("Move left")) {
                    client.batX = max(client.batX - 0.25, -Baseball.batLimit)
                }
                .accessibilityAction(named: Text("Move right")) {
                    client.batX = min(client.batX + 0.25, Baseball.batLimit)
                }

                ZStack(alignment: .bottomTrailing) {
                    Rectangle().fill(.clear).contentShape(.rect)
                    PowerDial(client: client, clock: clock, isLive: isLive)
                        .padding(.trailing, 12)
                        .padding(.bottom, 12)
                }
                .frame(width: geo.size.width / 2)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in
                            guard !pressed else { return }
                            pressed = true
                            onPress()
                        }
                        .onEnded { _ in
                            pressed = false
                            onRelease()
                        }
                )
                .accessibilityElement()
                .accessibilityLabel(Text("Swing"))
                .accessibilityHint(Text("Press and hold to load the swing, let go to swing"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onAccessibleSwing() }
            }
            .padding(.top, GameChrome.landscapeCorner.height)
        }
        // A thumb near the bottom edge mustn't open the home gesture mid-swing.
        .defersSystemGestures(on: .bottom)
        // The load ended without the thumb's release reaching us (a take, a cancelled touch): the next press
        // starts a new load instead of being ignored.
        .onChange(of: client.chargeStart == nil) { _, idle in
            if idle { pressed = false }
        }
    }

    private var spotDescription: String {
        let h = client.batHeight, x = client.batX
        let height = h > 0.5 ? "high" : h < -0.5 ? "low" : "middle"
        let side = x > 0.5 ? ", right" : x < -0.5 ? ", left" : ""
        return height + side
    }
}

/// A small map of the zone under the left thumb: the strike zone in chalk and the spoon ring's spot as an oval.
private struct ReticleMap: View {
    let x: Double
    let y: Double

    var body: some View {
        Canvas { ctx, size in
            let limit = Baseball.batLimit
            let point = { (v: Vec2) in
                CGPoint(x: CGFloat((v.x / limit + 1) / 2) * size.width, y: CGFloat((1 - v.y / limit) / 2) * size.height)
            }
            let edge = 1 + Baseball.ballRadius
            let a = point(Vec2(-edge, edge)), b = point(Vec2(edge, -edge))
            let zone = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            ctx.fill(Path(roundedRect: zone, cornerRadius: 4), with: .color(KitchenPalette.chalk.color.opacity(0.45)))
            ctx.stroke(Path(roundedRect: zone, cornerRadius: 4), with: .color(AppTheme.Ink.primary.opacity(0.5)),
                       lineWidth: 1.5)
            let c = point(Vec2(x, y))
            let rx = CGFloat(Baseball.reachWidth / limit / 2) * size.width
            let ry = CGFloat(Baseball.reachWindow / limit / 2) * size.height
            let oval = Path(ellipseIn: CGRect(x: c.x - rx, y: c.y - ry, width: 2 * rx, height: 2 * ry))
            ctx.stroke(oval, with: .color(KitchenPalette.rubber.color.opacity(0.7)), lineWidth: 4)
            ctx.stroke(oval, with: .color(KitchenPalette.butter.color), lineWidth: 2.5)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)),
                     with: .color(AppTheme.Ink.primary))
        }
        .padding(6)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .overlay(alignment: .top) {
            Text("Drag to aim")
                .textRole(.hudCaption)
                .foregroundStyle(AppTheme.Ink.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .hudGlass()
                .offset(y: -14)
        }
        .accessibilityHidden(true)
    }
}

/// The swing pad: a dial whose arc fills while the swing loads, with the power written in it.
private struct PowerDial: View {
    let client: BaseballClient
    let clock: SystemClock
    let isLive: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: client.chargeStart == nil)) { _ in
            let power = client.chargePower(at: clock.now())
            let fill = power.map { ($0 - BaseballClient.minimumPower) / (1 - BaseballClient.minimumPower) } ?? 0
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .trim(from: 0, to: 0.75)
                        .stroke(AppTheme.Surface.oat, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(135))
                    Circle()
                        .trim(from: 0, to: 0.75 * max(0.01, fill))
                        .stroke(power == nil ? AppTheme.Ink.tertiary : AppTheme.Accent.butter,
                                style: StrokeStyle(lineWidth: 12, lineCap: .round))
                        .rotationEffect(.degrees(135))
                        .opacity(power == nil ? 0 : 1)
                    Circle()
                        .trim(from: 0, to: 0.75)
                        .stroke(AppTheme.Ink.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1))
                        .padding(-6)
                        .rotationEffect(.degrees(135))
                    VStack(spacing: 0) {
                        if let power {
                            Text("\(Int((power * 100).rounded()))")
                                .font(.system(size: 30, weight: .heavy, design: .rounded).monospacedDigit())
                            Text("power")
                                .textRole(.hudCaption)
                        } else {
                            Image(systemName: "hand.tap.fill")
                                .font(.system(size: 26, weight: .bold))
                                .symbolEffect(.pulse, isActive: isLive)
                        }
                    }
                    .foregroundStyle(AppTheme.Ink.primary)
                }
                .frame(width: 96, height: 96)
                .padding(10)
                .hudGlass(in: .circle)
                Text(caption(power: power))
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.horizontal, AppTheme.Spacing.s)
                    .padding(.vertical, 4)
                    .hudGlass()
            }
        }
        .opacity(isLive || client.chargeStart != nil ? 1 : 0.8)
        .accessibilityHidden(true)
    }

    private func caption(power: Double?) -> String {
        if power != nil { return isLive ? "Let go to swing" : "Loaded, wait for it" }
        return isLive ? "Hold, let go to swing" : "Hold to load early"
    }
}

// MARK: - Pitching

/// Pitching in three steps: pick a pitch on the left, tap the zone on the right to aim, then hold the wind-up
/// button and let go while the gauge's needle is in the green band (Perfect) or the yellow one (Good). Too soon
/// and the pitch hangs; too long and it boils over into a wild one. The needle's spot is sent to the host, which
/// judges it.
struct PitchingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    /// Seconds the pitcher had when this aim phase began.
    let aimSeconds: Double
    let onPress: () -> Void
    let onRelease: () -> Void
    let onAccessibleThrow: () -> Void
    @State private var pressed = false

    var body: some View {
        GeometryReader { geo in
            // Capped so the pad and gauge stay right of the 3D strike zone (centre screen) on a 667 x 375 phone
            // and below the scoreboard.
            let pad = max(120, min(170, geo.size.height - GameChrome.landscapeCorner.height - 86))
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    AimClock(client: client, clock: clock, total: aimSeconds)
                    StepLabel(number: 1, text: "Pick a pitch", done: true)
                    ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
                        PitchKindButton(kind: kind, isSelected: client.pitchKind == kind) {
                            guard client.windStart == nil else { return }
                            client.pitchKind = kind
                        }
                    }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(alignment: .bottom, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            StepLabel(number: 2, text: "Tap to aim", done: client.aimTarget != nil)
                            AimPad(client: client, clock: clock)
                                .frame(width: pad, height: pad)
                        }
                        HeatGauge(client: client, clock: clock, kind: client.pitchKind)
                            .frame(width: 46, height: pad)
                    }
                    WindUpButton(client: client, clock: clock, pressed: pressed)
                        .frame(width: pad + 54)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    guard !pressed, client.aimTarget != nil else { return }
                                    pressed = true
                                    onPress()
                                }
                                .onEnded { _ in
                                    guard pressed else { return }
                                    pressed = false
                                    onRelease()
                                }
                        )
                        .accessibilityElement()
                        .accessibilityLabel(Text("Wind up and throw"))
                        .accessibilityHint(Text("Press and hold, let go in the green band"))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { onAccessibleThrow() }
                }
            }
            .padding(.top, GameChrome.landscapeCorner.height)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .defersSystemGestures(on: .bottom)
        .sensoryFeedback(.selection, trigger: client.pitchKind)
        .onChange(of: client.windStart == nil) { _, idle in
            if idle { pressed = false }
        }
    }
}

/// "1 Pick a pitch": a numbered step, the number filled once the step is done.
private struct StepLabel: View {
    let number: Int
    let text: String
    let done: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text("\(number)")
                .font(.caption2.weight(.heavy).monospacedDigit())
                .fontDesign(.rounded)
                .foregroundStyle(done ? AppTheme.Label.onTerracotta : AppTheme.Ink.primary)
                .frame(width: 16, height: 16)
                .background(done ? AppTheme.Accent.terracotta : AppTheme.Surface.oat, in: .circle)
            Text(text)
                .textRole(.hudCaption)
                .foregroundStyle(AppTheme.Ink.primary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .hudGlass()
        .accessibilityElement(children: .combine)
    }
}

private struct PitchKindButton: View {
    let kind: Baseball.PitchKind
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppTheme.Spacing.xs + 2) {
                Image(systemName: kind.symbol)
                    .font(.title3.weight(.semibold))
                    .symbolEffect(.bounce, value: isSelected)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text(kind.title)
                        .textRole(.cardTitle)
                    Text(kind.blurb)
                        .font(.caption2.weight(.semibold))
                        .fontDesign(.rounded)
                        .opacity(0.85)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? AppTheme.Label.onTerracotta : AppTheme.Ink.primary)
            .frame(width: 150, alignment: .leading)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, AppTheme.Spacing.xs)
            .modifier(PitchKindSurface(isSelected: isSelected))
            .contentShape(.capsule)
        }
        .buttonStyle(.pressable)
        .animation(AppTheme.Motion.state, value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A picked pitch is a terracotta capsule (the chip convention); the others are glass.
private struct PitchKindSurface: ViewModifier {
    let isSelected: Bool

    func body(content: Content) -> some View {
        if isSelected {
            content
                .background(AppTheme.Accent.terracotta, in: .capsule)
                .glazeFinish(Capsule())
                .elevation(.contact)
        } else {
            content.hudGlass(interactive: true)
        }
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
                .foregroundStyle(left <= 5 ? AppTheme.Accent.tomato : AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, 5)
                .hudGlass()
                .accessibilityLabel(Text("\(left) seconds to throw"))
        }
    }
}

/// The strike zone seen from behind the plate (as the camera sees it): tap or drag to place the target.
private struct AimPad: View {
    let client: BaseballClient
    let clock: SystemClock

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
                        guard client.windStart == nil else { return }
                        let limit = Baseball.aimLimit
                        let x = (Double(value.location.x / side) * 2 - 1) * limit
                        let y = -(Double(value.location.y / side) * 2 - 1) * limit
                        client.placeTarget(Vec2(x, y), at: clock.now())
                    }
            )
        }
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(Text("Aim pad"))
        .accessibilityHint(Text("Tap to place the target"))
        .accessibilityAction(named: Text("Aim down the middle")) {
            client.placeTarget(.zero, at: clock.now())
        }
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
        let chalk = KitchenPalette.chalk.color
        ctx.fill(Path(roundedRect: zone, cornerRadius: 6), with: .color(chalk.opacity(0.4)))
        ctx.stroke(Path(roundedRect: zone, cornerRadius: 6), with: .color(AppTheme.Ink.primary.opacity(0.55)),
                   lineWidth: 2.5)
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
/// wild. The needle climbs while the button is held.
private struct HeatGauge: View {
    let client: BaseballClient
    let clock: SystemClock
    let kind: Baseball.PitchKind

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: client.windStart == nil)) { _ in
            let needle = client.needle(at: clock.now())
            Canvas { ctx, size in
                let inset: CGFloat = 8
                let track = CGRect(x: 12, y: inset, width: size.width - 24, height: size.height - 2 * inset)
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
                let bar = CGRect(x: 4, y: y(v) - 3, width: size.width - 8, height: 6)
                ctx.fill(Path(roundedRect: bar.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 4),
                         with: .color(KitchenPalette.chalk.color))
                ctx.fill(Path(roundedRect: bar, cornerRadius: 3), with: .color(KitchenPalette.rubber.color))
            }
            .opacity(client.aimTarget == nil ? 0.55 : 1)
        }
        .padding(.vertical, 2)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Step 3: the big hold button. Its label says what to do next.
private struct WindUpButton: View {
    let client: BaseballClient
    let clock: SystemClock
    let pressed: Bool

    var body: some View {
        let ready = client.aimTarget != nil
        let deep = SpoonBallColors.style(client.view?.pitchingTeam ?? 0).deep
        let tint = deep.color
        HStack(spacing: AppTheme.Spacing.xs) {
            Text("3")
                .font(.caption.weight(.heavy).monospacedDigit())
                .fontDesign(.rounded)
                .frame(width: 20, height: 20)
                .background(KitchenPalette.chalk.color.opacity(ready ? 0.3 : 0.6), in: .circle)
            Image(systemName: pressed ? "flame.fill" : "hand.raised.fill")
            Text(!ready ? "Aim first" : pressed ? "Let go in the green" : "Hold to wind up")
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .font(.headline.weight(.bold))
        .fontDesign(.rounded)
        .foregroundStyle(ready ? DesignTokens.label(on: deep).color : AppTheme.Ink.secondary)
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(ready ? tint : AppTheme.Surface.oat, in: .capsule)
        .glazeFinish(Capsule())
        .elevation(.contact)
        .scaleEffect(pressed ? 0.96 : 1)
        .animation(AppTheme.Motion.state, value: pressed)
        .contentShape(.capsule)
    }
}
#endif
