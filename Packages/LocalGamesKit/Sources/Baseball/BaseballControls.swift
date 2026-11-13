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

/// Batting, two thumbs or one. The left half of the screen moves the spoon ring over the strike zone (a relative
/// drag, so the thumb can land anywhere; the ring itself shows on the zone frame in the 3D view, where the player
/// is already looking). The right half is one Swing control: the thumb going down starts loading the swing (a
/// butter ring sweeps round the Swing disc, and the spoon ring on the zone shrinks as the power grows), and the
/// thumb lifting swings, timed by the release, with the power loaded so far. A quick tap still swings, lightly,
/// with the biggest ring, so a beginner can leave the ring in the middle and just tap.
struct BattingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    /// The right thumb went down (start loading) and lifted (swing).
    let onPress: () -> Void
    let onRelease: () -> Void
    /// VoiceOver: swing now at half power, with no hold.
    let onAccessibleSwing: () -> Void
    @State private var pressed = false
    @State private var swings = 0
    @State private var dragStart: Vec2?

    /// Points of thumb travel that move the ring across its whole range (both ways): about 75 pt per zone width.
    static let dragSpan: Double = 240
    /// The Swing disc's margin from the corner of the safe area. With the 108 pt disc its top is 116 pt up, which
    /// leaves the call and pitch-note block above it clear of the far fielders in the batting shot
    /// (`SpoonBallFraming`).
    static let discMargin: CGFloat = 8

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                aimSurface
                    .frame(width: geo.size.width / 2)
                swingSurface
            }
        }
        .overlay(alignment: .bottomTrailing) {
            SwingDisc(client: client, clock: clock, tint: tint, swings: swings)
                .padding(Self.discMargin)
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
            .accessibilityHint(Text("Press and hold to load the swing, let go as the frame meets the strike box. Double tap swings at half power."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onAccessibleSwing() }
    }

    /// The left half: drag to move the spoon ring (relative, from wherever it was).
    private var aimSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = dragStart ?? client.batAim
                        if dragStart == nil { dragStart = start }
                        client.moveAim(from: start, dx: Double(value.translation.width),
                                       dy: Double(value.translation.height), span: Self.dragSpan)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            .accessibilityElement()
            .accessibilityLabel(Text("Spoon ring"))
            .accessibilityValue(Text(aimDescription))
            .accessibilityHint(Text("Drag to move where you swing"))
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
}

/// The Swing disc with its power meter: a butter ring that sweeps round the disc's edge from the top while the
/// thumb is down (full after `Baseball.swingChargeSeconds`), on a dark track so it never rests on colour alone.
/// It redraws per frame only while a swing is loading.
private struct SwingDisc: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let swings: Int

    var body: some View {
        let loading = client.chargeStart != nil
        ActionDisc(title: loading ? "Let go" : "Swing", symbol: "hand.tap.fill", tint: tint,
                   isLive: client.canSwing || loading, taps: swings)
            .overlay {
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !loading)) { _ in
                    let power = client.chargePower(at: clock.now())
                    let fill = power.map { ($0 - Baseball.minimumSwingPower) / (1 - Baseball.minimumSwingPower) } ?? 0
                    ZStack {
                        Circle()
                            .stroke(KitchenPalette.rubber.color.opacity(0.3), lineWidth: 7)
                        Circle()
                            .trim(from: 0, to: CGFloat(max(0.02, fill)))
                            .stroke(AppTheme.Accent.butter, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .padding(6)
                    .opacity(loading ? 1 : 0)
                }
                .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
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
            .accessibilityHint(Text("Tap as the ring closes on the fielder"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onCatch() }
            ActionDisc(title: "Catch", symbol: "hand.raised.fill", tint: tint, isLive: client.canField, taps: taps)
                .padding(AppTheme.Spacing.m)
        }
        .defersSystemGestures(on: .bottom)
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
