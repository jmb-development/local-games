#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// MARK: - Batting

/// Batting thumbs: the left half moves the spoon up and down (relative drag, so the thumb can land anywhere), the
/// right half swings on an upward swipe. The swing fires the moment the swipe has gone far enough (or when the
/// thumb lifts after a shorter flick), so the swipe's moment is the timing; its length and speed are the power.
struct BattingControls: View {
    let client: BaseballClient
    /// A pitch is on its way (swings count); otherwise the swing pad only shows how to swing.
    let isLive: Bool
    let onSwing: (_ length: Double, _ duration: Double) -> Void

    @State private var dragStartHeight: Double?
    @State private var swipeStart: Date?
    @State private var swipeFired = false

    /// Upward travel (points) that swings at once, and the least that counts as a swing on lift.
    private static let fullSwipe: CGFloat = 170
    private static let minSwipe: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let trackHeight = max(140, geo.size.height - GameChrome.landscapeCorner.height - 40)
            HStack(spacing: 0) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(.clear).contentShape(.rect)
                    SpoonHeightTrack(height: client.batHeight)
                        .frame(width: 58, height: trackHeight)
                        .padding(.leading, 8)
                }
                .frame(width: geo.size.width / 2)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let start = dragStartHeight ?? client.batHeight
                            if dragStartHeight == nil { dragStartHeight = start }
                            _ = client.moveBat(from: start, dy: Double(value.translation.height),
                                               span: Double(trackHeight))
                        }
                        .onEnded { _ in dragStartHeight = nil }
                )
                .accessibilityElement()
                .accessibilityLabel(Text("Spoon height"))
                .accessibilityValue(Text(heightDescription))
                .accessibilityAdjustableAction { direction in
                    let step = direction == .increment ? 0.2 : -0.2
                    _ = client.moveBat(from: client.batHeight, dy: -step / (2 * Baseball.batLimit) * 100, span: 100)
                }

                ZStack(alignment: .bottomTrailing) {
                    Rectangle().fill(.clear).contentShape(.rect)
                    SwingHint(isLive: isLive)
                        .padding(.trailing, 12)
                        .padding(.bottom, 12)
                }
                .frame(width: geo.size.width / 2)
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            if swipeStart == nil {
                                swipeStart = value.time
                                swipeFired = false
                            }
                            let up = -value.translation.height
                            if !swipeFired, up >= Self.fullSwipe { fire(up, at: value.time) }
                        }
                        .onEnded { value in
                            let up = -value.translation.height
                            if !swipeFired, up >= Self.minSwipe, up > abs(value.translation.width) {
                                fire(up, at: value.time)
                            }
                            swipeStart = nil
                            swipeFired = false
                        }
                )
                .accessibilityElement()
                .accessibilityLabel(Text("Swing"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { onSwing(120, 0.12) }
            }
            .padding(.top, GameChrome.landscapeCorner.height)
        }
        // A thumb flicking up from the bottom edge mustn't open the home gesture mid-swing.
        .defersSystemGestures(on: .bottom)
    }

    private func fire(_ up: CGFloat, at time: Date) {
        swipeFired = true
        let duration = swipeStart.map { time.timeIntervalSince($0) } ?? 0.1
        onSwing(Double(up), max(0.016, duration))
    }

    private var heightDescription: String {
        let h = client.batHeight
        return h > 0.5 ? "high" : h < -0.5 ? "low" : "middle"
    }
}

/// A wooden-spoon knob on a track, with the strike zone's band marked.
private struct SpoonHeightTrack: View {
    let height: Double

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let limit = Baseball.batLimit
            let y = { (v: Double) in h / 2 - CGFloat(v / limit) * (h / 2 - 22) }
            ZStack {
                Color.clear
                    .frame(width: 20)
                    .hudGlass()
                // The strike zone's band, in chalk.
                Capsule()
                    .fill(KitchenPalette.chalk.color.opacity(0.7))
                    .frame(width: 12, height: y(-1) - y(1))
                    .position(x: geo.size.width / 2, y: (y(1) + y(-1)) / 2)
                // The knob: a wooden disc with a grip.
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(KitchenPalette.woodDark.color)
                    .frame(width: 40, height: 40)
                    .background(KitchenPalette.woodLight.mixed(with: KitchenPalette.woodRaw, amount: 0.35).color,
                                in: .circle)
                    .overlay { Circle().strokeBorder(KitchenPalette.woodDark.color.opacity(0.6), lineWidth: 1.5) }
                    .glazeFinish(Circle())
                    .elevation(.contact)
                    .position(x: geo.size.width / 2, y: y(height))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct SwingHint: View {
    let isLive: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.up")
                .font(.system(size: 32, weight: .bold))
                .symbolEffect(.pulse, isActive: isLive)
            Text(isLive ? "Swipe up to swing" : "Pitch coming")
                .font(.subheadline.weight(.bold))
        }
        .fontDesign(.rounded)
        .foregroundStyle(isLive ? AppTheme.Ink.primary : AppTheme.Ink.secondary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.s)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .opacity(isLive ? 1 : 0.75)
        .accessibilityHidden(true)
    }
}

// MARK: - Pitching

/// Pitching: pick a pitch on the left, tap the aim pad on the right to place the target, then press Throw when
/// the closing ring meets it. The ring's size at that moment is the accuracy (measured on this phone).
struct PitchingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    /// Seconds the pitcher had when this aim phase began.
    let aimSeconds: Double
    let onThrow: () -> Void
    @State private var thrown = 0

    var body: some View {
        GeometryReader { geo in
            let pad = min(230, geo.size.height - GameChrome.landscapeCorner.height - 76)
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    AimClock(client: client, clock: clock, total: aimSeconds)
                    ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
                        PitchKindButton(kind: kind, isSelected: client.pitchKind == kind) {
                            client.pitchKind = kind
                        }
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    AimPad(client: client, clock: clock)
                        .frame(width: pad, height: pad)
                    Button {
                        thrown += 1
                        onThrow()
                    } label: {
                        Label(client.aimTarget == nil ? "Tap the zone to aim" : "Throw", systemImage: "hand.raised.fill")
                    }
                    .buttonStyle(.bigPrimary(tint: SpoonBallColors.team(client.view?.pitchingTeam ?? 0)))
                    .frame(width: pad)
                    .disabled(client.aimTarget == nil)
                }
            }
            .padding(.top, GameChrome.landscapeCorner.height)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: thrown)
        .sensoryFeedback(.selection, trigger: client.pitchKind)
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

/// The strike zone seen from behind the plate (as the camera sees it): tap to place the target. The ring closes
/// on the target and opens again; Throw when it is smallest.
private struct AimPad: View {
    let client: BaseballClient
    let clock: SystemClock

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            TimelineView(.animation) { _ in
                Canvas { ctx, size in
                    draw(&ctx, side: side)
                }
            }
            .frame(width: side, height: side)
            .contentShape(.rect)
            .onTapGesture { location in
                let limit = Baseball.aimLimit
                let x = (Double(location.x / side) * 2 - 1) * limit
                let y = -(Double(location.y / side) * 2 - 1) * limit
                client.placeTarget(Vec2(x, y), at: clock.now())
            }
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
        let butter = KitchenPalette.butter.color
        if let start = client.ringStart {
            let size = BaseballClient.ringSize(elapsed: clock.now() - start, period: client.pitchKind.ringPeriod)
            let r = 8 + CGFloat(size) * side * 0.32
            let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
            let close = size < 0.15
            // Butter while closing, sage (and thicker, so it is not colour alone) when the throw is on.
            if close {
                ctx.stroke(ring, with: .color(KitchenPalette.chalk.color), lineWidth: 7)
                ctx.stroke(ring, with: .color(DesignTokens.Accent.sage.light.color), lineWidth: 5)
            } else {
                ctx.stroke(ring, with: .color(DesignTokens.shadowWarm.color.opacity(0.35)), lineWidth: 5)
                ctx.stroke(ring, with: .color(butter), lineWidth: 3.5)
            }
        }
        // The target: a little cherry tomato.
        let dot = Path(ellipseIn: CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16))
        ctx.toyFill(dot, colour: KitchenPalette.tomato.color,
                    deep: KitchenPalette.tomato.mixed(with: KitchenPalette.chocolate, amount: 0.35).color)
    }
}
#endif
