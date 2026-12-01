import Foundation
import RealtimeKit

#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Thumb controls for landscape: a floating stick anywhere on the left half (clear of the top-leading menu
/// capsule and the scoreboard), and context buttons in the lower right. With the ball: Shoot (hold and drag to
/// aim, release to shoot) and Pass. Without: Tackle and, when the computer runs my teammate, Switch.
struct FootballControls: View, Equatable {
    @Binding var stick: Vec2
    let hasBall: Bool
    let canSwitch: Bool
    let isEnabled: Bool
    let team: Int
    /// A Learn lesson is running: the aim pad hangs below its coach card (`FootballAimPadPlace`).
    var isLesson = false
    /// The shared slow motion is ready for me (Shoot shows a small badge when it is).
    let slowReady: Bool
    /// Tackle works now (otherwise it shows a ring running down to ready).
    let tackleReady: Bool
    /// A shot is coming my way: Tackle reads "Dive".
    let diveReady: Bool
    let charge: FootballMatchView.ChargeState?
    let chargeFraction: () -> Double
    /// 0…1 of the Tackle wait still to run.
    let tackleWait: () -> Double
    /// My sprint stamina and whether I ran dry (nil: no sprinting on this host), drawn round the stick.
    let stamina: () -> (value: Double, winded: Bool)?
    let onPass: () -> Void
    let onLob: () -> Void
    let onTackle: () -> Void
    let onSlide: () -> Void
    let onSwitch: () -> Void
    let onShootBegan: () -> Void
    let onShootMoved: (CGSize) -> Void
    let onShootEnded: () -> Void

    /// Only the drawn state counts: the closures always call through to the same match view, so a new snapshot
    /// with the same buttons doesn't redraw the controls.
    static func == (a: FootballControls, b: FootballControls) -> Bool {
        a.hasBall == b.hasBall && a.canSwitch == b.canSwitch && a.isEnabled == b.isEnabled && a.team == b.team
            && a.isLesson == b.isLesson
            && a.slowReady == b.slowReady && a.tackleReady == b.tackleReady && a.charge == b.charge
            && a.diveReady == b.diveReady
    }

    var body: some View {
        GeometryReader { geo in
            // On an iPad the buttons and the stick's resting hint move in from the edges and up off the bottom,
            // where the thumbs reach holding it by its sides (`ThumbReach`: zero on a phone). The stick zone itself
            // still runs to the edges, so a thumb anywhere on the left half steers. Sizes stay fixed in points.
            let reachSide = ThumbReach.sideInset(width: Double(geo.size.width), height: Double(geo.size.height))
            let reachBottom = ThumbReach.bottomInset(width: Double(geo.size.width), height: Double(geo.size.height))
            ZStack(alignment: .bottomTrailing) {
                HStack(spacing: 0) {
                    FootballStickZone(stick: $stick, tint: FootballColors.teamsDeep[team], isEnabled: isEnabled,
                                      reachSide: reachSide, reachBottom: reachBottom, stamina: stamina)
                        .frame(width: geo.size.width * 0.5)
                        .padding(.top, AppChromeClearance.top)
                    Spacer(minLength: 0)
                }
                if let charge {
                    // Centred over the board, clear of the stick (left) and the buttons (right) on every phone.
                    let place = FootballAimPadPlace(height: Double(geo.size.height), clearance: Double(AppChromeClearance.top),
                                        isLesson: isLesson)
                    AimPad(team: team, u: charge.u, v: charge.v, charge: chargeFraction)
                        .frame(width: CGFloat(place.side), height: CGFloat(place.side) + 26)
                        .position(x: geo.size.width * 0.5, y: CGFloat(place.top + (place.side + 26) / 2))
                        .transition(.scale(scale: 0.7).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
                buttons
                    .padding(.trailing, FootballButtonsLayout.trailing + CGFloat(reachSide))
                    .padding(.bottom, FootballButtonsLayout.bottom + CGFloat(reachBottom))
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hasBall)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: charge != nil)
        .defersSystemGestures(on: .all)
    }

    /// The big and small buttons swap (Tackle for Shoot, Switch for Pass) without ever showing both: the old one
    /// fades out in 0.08 s, and only then does the new one scale up into its place.
    private static var swap: AnyTransition {
        .asymmetric(insertion: AnyTransition.scale(scale: 0.7).combined(with: .opacity)
                        .animation(.spring(response: 0.22, dampingFraction: 0.8).delay(0.09)),
                    removal: AnyTransition.opacity.animation(.easeOut(duration: 0.08)))
    }

    /// The third button, up and to the left of the big one in the usual arc: Lob with the ball, Slide without.
    @ViewBuilder
    private var topButton: some View {
        ZStack {
            if hasBall {
                ActionButton(title: "Lob", symbol: "arrow.up.forward", size: FootballButtonsLayout.smallSize,
                             team: team, isEnabled: isEnabled && charge == nil, action: onLob)
                    .transition(Self.swap)
            } else {
                ActionButton(title: "Slide", symbol: "figure.soccer", size: FootballButtonsLayout.smallSize,
                             team: team, isEnabled: isEnabled, isReady: tackleReady, wait: tackleWait,
                             action: onSlide)
                    .transition(Self.swap)
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        ZStack(alignment: .bottomTrailing) {
            pairButtons
            topButton
                .padding(.trailing, FootballButtonsLayout.topTrailing)
                .padding(.bottom, FootballButtonsLayout.topBottom)
        }
    }

    @ViewBuilder
    private var pairButtons: some View {
        HStack(alignment: .bottom, spacing: FootballButtonsLayout.spacing) {
            // The small button is one view that changes in place (Pass with the ball, Switch without), so the two
            // are never on screen together.
            VStack {
                if hasBall || canSwitch {
                    ActionButton(title: hasBall ? "Pass" : "Switch",
                                 symbol: hasBall ? "arrow.turn.up.right" : "arrow.left.arrow.right",
                                 size: FootballButtonsLayout.smallSize, team: team,
                                 isEnabled: hasBall ? isEnabled && charge == nil : isEnabled,
                                 action: hasBall ? onPass : onSwitch)
                        .transition(Self.swap)
                }
            }
            .padding(.bottom, FootballButtonsLayout.smallLift)
            ZStack {
                if hasBall {
                    ShootButton(team: team, isEnabled: isEnabled, slowReady: slowReady,
                                isCharging: charge != nil, charge: chargeFraction,
                                onBegan: onShootBegan, onMoved: onShootMoved, onEnded: onShootEnded)
                        .transition(Self.swap)
                } else {
                    ActionButton(title: diveReady ? "Dive" : "Tackle", symbol: diveReady ? "figure.fall" : "shoeprints.fill",
                                 size: FootballButtonsLayout.tackleSize, team: team, isEnabled: isEnabled,
                                 isReady: tackleReady, wait: tackleWait,
                                 action: onTackle)
                        .transition(Self.swap)
                }
            }
        }
    }
}

/// Space kept free at the top for the menu capsule (`GameChrome.landscapeCorner`) and the scoreboard.
enum AppChromeClearance {
    static let top: CGFloat = max(GameChrome.landscapeCorner.height, 64)
}

/// Where the thumb went down (the stick's centre, trailing the thumb past full travel) and where it is now.
private struct StickTouch: Equatable {
    var origin: CGPoint
    var location: CGPoint
}

/// The left half: drag anywhere. The gesture state resets by itself when the touch ends or is cancelled, so the
/// figurine never keeps running on its own.
private struct FootballStickZone: View {
    @Binding var stick: Vec2
    let tint: Color
    let isEnabled: Bool
    /// How far the resting hint moves in and up on an iPad (`ThumbReach`; zero on a phone).
    var reachSide: Double = 0
    var reachBottom: Double = 0
    let stamina: () -> (value: Double, winded: Bool)?
    @GestureState private var touch: StickTouch? = nil

    var body: some View {
        GeometryReader { geo in
            let hint = FootballStickHint.center(zoneHeight: geo.size.height, reachSide: reachSide,
                                                reachBottom: reachBottom)
            ZStack {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                // Two branches (not one view whose origin changes), so the ring appears under the thumb instead
                // of sliding over from its resting spot. At rest only a small faint hint sits low in the corner:
                // the full ring at rest covered pieces and the left goal mouth.
                if let touch {
                    StickVisual(origin: touch.origin, knob: knob(touch), tint: tint, isActive: true, stamina: stamina)
                } else {
                    RestingStickHint(stamina: stamina, tint: tint)
                        .position(x: hint.x, y: hint.y)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touch) { value, state, _ in
                        let start = state?.origin ?? value.startLocation
                        let origin = FootballStick.followedOrigin(origin: Vec2(start), touch: Vec2(value.location))
                        state = StickTouch(origin: origin.cgPoint, location: value.location)
                    }
            )
        }
        .opacity(isEnabled ? 1 : 0.55)
        .onChange(of: touch) { _, now in
            let v = now.map { FootballStick.vector(origin: Vec2($0.origin), touch: Vec2($0.location)) } ?? .zero
            if v != stick { stick = v }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Run stick"))
        .accessibilityHint(Text("Drag anywhere on the left half of the screen to run that way. Drag right out to the edge to sprint"))
    }

    private func knob(_ t: StickTouch) -> CGPoint {
        let offset = (Vec2(t.location) - Vec2(t.origin)).clamped(length: FootballStick.travel)
        return (Vec2(t.origin) + offset).cgPoint
    }
}

/// The stick at rest: a small faint knob with the four-way arrows, low in the corner of the stick's half
/// (`FootballStickHint`), and while my sprint refills, a thin stamina arc round it. Says "the stick lives here"
/// without covering the board; the full ring only appears under the thumb.
private struct RestingStickHint: View {
    let stamina: () -> (value: Double, winded: Bool)?
    let tint: Color

    var body: some View {
        let size = CGFloat(FootballStickHint.size)
        ZStack {
            Circle()
                .fill(AppTheme.Surface.card)
                .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: AppTheme.Stroke.hairline) }
                .overlay {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: size * 0.36, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
                .frame(width: size, height: size)
                .opacity(FootballStickHint.opacity)
            // Only while refilling (hidden when full), as on the live ring.
            TimelineView(.animation(minimumInterval: 1.0 / 10)) { _ in
                if let st = stamina(), st.value <= 0.995 || st.winded {
                    Circle()
                        .trim(from: 0, to: max(0.001, st.value))
                        .stroke(st.winded ? FootballColors.tomato : tint,
                                style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: st.winded ? [3, 3] : []))
                        .rotationEffect(.degrees(-90))
                        .frame(width: size + 8, height: size + 8)
                        .opacity(0.6)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The stick as drawn under the thumb: the shared `JoystickRing` (solid, with a team-coloured knob), and the sprint
/// stamina arc round it. At rest `RestingStickHint` is drawn instead. No glass: a glass ring over the live 3D board
/// re-sampled the scene every frame.
private struct StickVisual: View {
    let origin: CGPoint
    let knob: CGPoint?
    let tint: Color
    let isActive: Bool
    let stamina: () -> (value: Double, winded: Bool)?

    static let knobSize: CGFloat = 56

    var body: some View {
        let ring = CGFloat(FootballStick.travel) * 2 + Self.knobSize * 0.5
        ZStack {
            JoystickRing(origin: origin, knob: knob, isActive: isActive, tint: tint,
                         travel: CGFloat(FootballStick.travel), knobSize: Self.knobSize, idle: .faint)
            // Sprint stamina round the rim: the team colour draining as I sprint, a dashed tomato arc while I get
            // my breath back (shape as well as colour). Hidden at rest while full; faint at rest while refilling.
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { _ in
                if let st = stamina() {
                    let full = st.value > 0.995 && !st.winded
                    ZStack {
                        Circle()
                            .stroke(AppTheme.Ink.secondary.opacity(0.25), lineWidth: 5)
                        Circle()
                            .trim(from: 0, to: max(0.001, st.value))
                            .stroke(st.winded ? FootballColors.tomato : tint,
                                    style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: st.winded ? [5, 5] : []))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: ring + 10, height: ring + 10)
                    .opacity(isActive ? (full ? 0.45 : 1) : (full ? 0 : 0.5))
                    .position(origin)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A round glass button that fires on touch-down (fast enough for a lunge).
private struct ActionButton: View {
    let title: String
    let symbol: String
    let size: CGFloat
    let team: Int
    let isEnabled: Bool
    /// False while cooling down: the button dims and a ring runs down to ready (it still takes presses; the
    /// host ignores early ones).
    var isReady = true
    var wait: () -> Double = { 0 }
    let action: () -> Void
    @GestureState private var pressed = false

    var body: some View {
        let live = isEnabled && isReady
        VStack(spacing: 2) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.28, weight: .bold))
            Text(title)
                .font(.system(size: size * 0.16, weight: .bold, design: .rounded))
        }
        .foregroundStyle(live ? FootballColors.onDeep[team] : AppTheme.Ink.secondary)
        .frame(width: size, height: size)
        // Solid warm crockery, not glass: readable over the light board and nothing to re-sample per frame.
        .hudSolid(in: Circle(), tint: live ? FootballColors.teamsDeep[team] : AppTheme.Surface.oat)
        .overlay {
            if !isReady {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                    Circle()
                        .trim(from: 0, to: wait())
                        .stroke(KitchenPalette.chalk.color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(-4)
                }
                .allowsHitTesting(false)
            }
        }
        .scaleEffect(pressed ? AppTheme.Motion.pressScale : 1)
        .opacity(isEnabled ? (isReady ? 1 : 0.75) : 0.55)
        .contentShape(.circle)
        .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
        .onChange(of: pressed) { _, now in
            if now && isEnabled { action() }
        }
        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: pressed)
        .accessibilityElement()
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(isReady ? "" : "Not ready yet"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if isEnabled { action() } }
    }
}

/// Shoot: hold to charge (slow motion when ready), drag to aim, release to shoot. A ring fills with power.
private struct ShootButton: View {
    let team: Int
    let isEnabled: Bool
    let slowReady: Bool
    let isCharging: Bool
    let charge: () -> Double
    let onBegan: () -> Void
    let onMoved: (CGSize) -> Void
    let onEnded: () -> Void
    @State private var began = false
    /// True while a finger is down. It resets by itself when iOS cancels the touch (no `onEnded` then), which
    /// ends the charge too, so a cancelled hold can't swallow the next press.
    @GestureState private var isDown = false

    private let size: CGFloat = FootballButtonsLayout.shootSize

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isCharging)) { _ in
            let power = isCharging ? charge() : 0
            ZStack {
                VStack(spacing: 2) {
                    Image(systemName: "scope")
                        .font(.system(size: 32, weight: .bold))
                    Text(isCharging ? "Aim" : "Shoot")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                }
                .foregroundStyle(isEnabled ? FootballColors.onDeep[team] : AppTheme.Ink.secondary)
                .frame(width: size, height: size)
                .hudSolid(in: Circle(), tint: isEnabled ? FootballColors.teamsDeep[team] : AppTheme.Surface.oat)
                Circle()
                    .trim(from: 0, to: power)
                    .stroke(KitchenPalette.chalk.color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .shadow(color: AppTheme.Shadow.warm.opacity(0.3), radius: 2, y: 1)
                    .rotationEffect(.degrees(-90))
                    .frame(width: size + 12, height: size + 12)
                    .opacity(isCharging ? 1 : 0)
                if slowReady && !isCharging {
                    Image(systemName: "tortoise.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.onFill)
                        .padding(6)
                        .background(KitchenPalette.chalk.color, in: .circle)
                        .overlay { Circle().strokeBorder(KitchenPalette.butter.color, lineWidth: 1.5) }
                        .offset(x: size * 0.36, y: -size * 0.36)
                        .accessibilityHidden(true)
                }
            }
            .scaleEffect(isCharging ? 0.94 : 1)
        }
        .opacity(isEnabled ? 1 : 0.55)
        .contentShape(.circle)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($isDown) { _, state, _ in state = true }
                .onChanged { value in
                    guard isEnabled else { return }
                    if !began {
                        began = true
                        onBegan()
                    }
                    onMoved(value.translation)
                }
                .onEnded { _ in
                    if began { onEnded() }
                    began = false
                }
        )
        .onChange(of: isDown) { _, down in
            if !down && began {
                began = false
                onEnded()
            }
        }
        .onDisappear {
            if began { onEnded() }
            began = false
        }
        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isCharging)
        .accessibilityElement()
        .accessibilityLabel(Text("Shoot"))
        .accessibilityHint(Text("Hold to slow time and aim by dragging, then let go to shoot"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            onBegan()
            onEnded()
        }
    }
}

/// The goal's mouth as the shooter sees it: the rim in the defending team's colour, the dark net inside, the board
/// cutting across the bottom, and the reticle where the shot is aimed (a solid chalk ring when on target, a dashed
/// tomato ring when wide, so the shape changes too).
struct AimPad: View {
    let team: Int
    let u: Double
    let v: Double
    let charge: () -> Double

    var body: some View {
        let onTarget = FootballAimPad.isOnTarget(u: u, v: v)
        VStack(spacing: 4) {
            mouth
            // Words as well as colour: on target or wide, and the power so far.
            TimelineView(.animation(minimumInterval: 1.0 / 15)) { _ in
                HStack(spacing: 6) {
                    Image(systemName: onTarget ? "checkmark.circle.fill" : "xmark.circle")
                    Text(onTarget ? "On target" : "Wide")
                    Spacer(minLength: 4)
                    Text("Power \(Int((charge() * 100).rounded()))%")
                        .monospacedDigit()
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(onTarget ? AppTheme.Ink.primary : FootballColors.tomato)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .frame(height: 18)
            .padding(.horizontal, 4)
        }
        .padding(AppTheme.Spacing.xs)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(Text(onTarget ? "Aiming at the goal" : "Aiming wide"))
    }

    private var mouth: some View {
        GeometryReader { geo in
            // The fry basket's mouth as the shooter sees it: a wide, low rectangle. Aim u = ±1 at the posts, v = -1
            // along the board and 1 under the bar (less the ball), so the reticle's spot is where the ball goes.
            let wide = FootballPhysics.mouthHalfWidth + Football.ballRadius
            let tall = Football.goalHeight
            let scale = min(geo.size.width * 0.84 / (2 * wide), (geo.size.height - 14) * 0.86 / tall)
            let w = CGFloat(2 * wide * scale), h = CGFloat(tall * scale)
            let floorY = geo.size.height - 14
            let mouthRect = CGRect(x: geo.size.width / 2 - w / 2, y: floorY - h, width: w, height: h)
            let ru = CGFloat(FootballPhysics.mouthHalfWidth * scale)
            let rv = CGFloat(FootballPhysics.mouthTop * scale) / 2
            let centreY = floorY - CGFloat(Football.ballRadius * scale) - rv
            let reticle = CGPoint(x: geo.size.width / 2 + CGFloat(u) * ru, y: centreY - CGFloat(v) * rv)
            let onTarget = FootballAimPad.isOnTarget(u: u, v: v)
            ZStack {
                Rectangle()
                    .fill(FootballColors.netShade)
                    .overlay {
                        // The basket's wire mesh.
                        Canvas { ctx, size in
                            let step: CGFloat = 9
                            var mesh = Path()
                            var x: CGFloat = 0
                            while x <= size.width {
                                mesh.move(to: CGPoint(x: x, y: 0)); mesh.addLine(to: CGPoint(x: x, y: size.height))
                                x += step
                            }
                            var y: CGFloat = 0
                            while y <= size.height {
                                mesh.move(to: CGPoint(x: 0, y: y)); mesh.addLine(to: CGPoint(x: size.width, y: y))
                                y += step
                            }
                            ctx.stroke(mesh, with: .color(FootballColors.netWire.opacity(0.35)), lineWidth: 1)
                        }
                    }
                    .frame(width: mouthRect.width, height: mouthRect.height)
                    .position(x: mouthRect.midX, y: mouthRect.midY)
                // The frame: two posts and the bar in the defending team's enamel.
                Path { p in
                    p.move(to: CGPoint(x: mouthRect.minX, y: floorY))
                    p.addLine(to: CGPoint(x: mouthRect.minX, y: mouthRect.minY))
                    p.addLine(to: CGPoint(x: mouthRect.maxX, y: mouthRect.minY))
                    p.addLine(to: CGPoint(x: mouthRect.maxX, y: floorY))
                }
                .stroke(FootballColors.teams[1 - team], style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                Rectangle()
                    .fill(FootballLook.tileLight.color)
                    .frame(width: geo.size.width, height: max(0, geo.size.height - floorY))
                    .position(x: geo.size.width / 2, y: floorY + max(0, geo.size.height - floorY) / 2)
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                    ZStack {
                        Circle()
                            .stroke(onTarget ? KitchenPalette.chalk.color : FootballColors.tomato,
                                    style: StrokeStyle(lineWidth: 3, dash: onTarget ? [] : [4, 3]))
                            .frame(width: 26, height: 26)
                        Circle()
                            .trim(from: 0, to: charge())
                            .stroke(onTarget ? KitchenPalette.chalk.color : FootballColors.tomato,
                                    style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 38, height: 38)
                        Circle()
                            .fill(FootballColors.tomato)
                            .overlay { Circle().strokeBorder(KitchenPalette.chalk.color, lineWidth: 1.5) }
                            .frame(width: 12, height: 12)
                    }
                    .position(reticle)
                }
            }
            .clipShape(.rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        }
    }
}
#endif

/// Where the buttons sit, so HUD notes about them ("Dizzy") can sit just above and the camera can keep the ball out
/// from under them (`FootballFraming`). They are laid out bottom-trailing inside the safe area with these paddings:
/// the big button (Tackle `tackleSize`, Shoot `shootSize`) in the corner, the small one (Pass or Switch) to its
/// leading side, `spacing` away and lifted `smallLift` off the same bottom line.
///
/// Their rectangles (points, from the screen's top-left): 667 x 375 (no insets): Shoot x 535...647, y 245...357;
/// Pass x 443...521, y 225...303. 852 x 393 (59 each side, 21 at the bottom): Shoot x 661...773, y 242...354; Pass
/// x 569...647, y 222...300.
enum FootballButtonsLayout {
    static let trailing: CGFloat = 20
    static let bottom: CGFloat = 18
    static let tackleSize: CGFloat = 108
    static let shootSize: CGFloat = 112
    static let smallSize: CGFloat = 78
    static let spacing: CGFloat = 14
    static let smallLift: CGFloat = 54
    /// The third button (Lob or Slide): up and to the left of the big one, completing the arc round the thumb.
    /// Its trailing edge sits `topTrailing` in from the big button's trailing edge, and its bottom `topBottom` up
    /// from the big button's bottom.
    /// On a 667 x 375 phone: x 525...603, y 143...221 (Pass is x 443...521, y 225...303; Shoot y 245...357).
    static let topTrailing: CGFloat = 44
    static let topBottom: CGFloat = max(shootSize, tackleSize) + 24

    /// A screen rectangle (points, from the top-left).
    struct Rect: Equatable {
        var minX: Double, minY: Double, maxX: Double, maxY: Double

        func contains(x: Double, y: Double, margin: Double = 0) -> Bool {
            x > minX - margin && x < maxX + margin && y > minY - margin && y < maxY + margin
        }
    }

    /// The big button's rectangle (the larger of Shoot and Tackle), then Pass or Switch's, then Lob or Slide's, on a `width` x `height` landscape
    /// screen with the given trailing and bottom safe-area insets.
    static func rects(width: Double, height: Double, trailingInset: Double, bottomInset: Double) -> [Rect] {
        let right = width - trailingInset - Double(trailing), bottomEdge = height - bottomInset - Double(bottom)
        let big = Double(max(shootSize, tackleSize)), small = Double(smallSize)
        let smallRight = right - big - Double(spacing), smallBottom = bottomEdge - Double(smallLift)
        let topRight = right - Double(topTrailing), topBottomEdge = bottomEdge - Double(topBottom)
        return [Rect(minX: right - big, minY: bottomEdge - big, maxX: right, maxY: bottomEdge),
                Rect(minX: smallRight - small, minY: smallBottom - small, maxX: smallRight, maxY: smallBottom),
                Rect(minX: topRight - small, minY: topBottomEdge - small, maxX: topRight, maxY: topBottomEdge)]
    }
}

/// The follow camera's framing as pure maths (`Football3DScene` draws with it; `FootballFramingTests` checks it):
/// where the eye sits, what it follows, and where a point on the board lands on screen.
///
/// The camera stays on the near sideline at the tabletop angle (always looking the same way, so the stick's
/// directions never change) and glides after my own figurine, leaning `ballPull` of the way toward the ball so
/// the play stays in view. Two limits keep the ball readable wherever I am: it never sits more than `rightLead` to
/// the right of the centre or `nearLead` nearer than it (so it stays left of and above the buttons in the near
/// right corner), nor more than `leftLead` to the left or `farLead` further back. On a phone the ball and a mill
/// standing on it then never land under a button, and my figurine stays on screen whenever it is within about
/// 300 of the ball. Spectators (no figurine of their own) follow the ball.
enum FootballFraming {
    static let cameraHeight: Double = 330
    /// How far toward the camera from the point it looks at the eye sits (the look is about 35 degrees down).
    static let eyeOut: Double = 470
    /// Vertical field of view (degrees) in normal play.
    static let baseFOV: Double = 34
    /// How much of the way from my figurine toward the ball the camera looks.
    static let ballPull: Double = 0.35
    /// The furthest the ball may sit from the camera's centre: to the right, to the left, nearer and further.
    static let rightLead: Double = 70
    static let leftLead: Double = 150
    static let nearLead: Double = 120
    static let farLead: Double = 220
    /// Furthest the camera slides from the middle along the board, and where across it the look stays.
    static let cameraTravel: Double = 360
    static let minFocusZ: Double = -130
    static let maxFocusZ: Double = 110

    /// The narrowest screen shape (width / height) the vertical field of view was tuned for: a phone held sideways
    /// is 1.775:1 (an SE in Display Zoom, 568 x 320) or wider; 1.75 leaves every phone untouched. An iPad's game frame is squarer (4:3 to about 1.52:1), and with a vertical
    /// field of view a squarer screen sees less of the board's length, so there `fittedFOV` opens the vertical
    /// angle until the screen shows as much of the board across as a 1.75:1 screen does (about a 16:9 phone). Phones are never narrower,
    /// so they keep the tuned angles exactly.
    static let narrowestAspect: Double = 1.75

    /// The vertical field of view (degrees) to draw `fov` with on a screen `aspect` wide (width / height): `fov`
    /// itself at 1.75:1 or wider (every phone); on a narrower screen (an iPad) the wider vertical angle whose
    /// horizontal angle equals what `fov` gives at 1.75:1, so the board is never cut off at the sides. The camera
    /// only ever pulls back (more of the wall above and the worktop below show), never in.
    static func fittedFOV(_ fov: Double, aspect: Double) -> Double {
        guard aspect.isFinite, aspect > 0, aspect < narrowestAspect, fov > 0, fov < 180 else { return fov }
        let halfTan = tan(fov / 2 * .pi / 180) * narrowestAspect / aspect
        return 2 * atan(halfTan) * 180 / .pi
    }

    /// The point on the board the camera wants to look at (x along, z across): my figurine at `me` leaning toward
    /// the `ball`, or the ball itself for a spectator, within the ball leads and the travel limits.
    static func focus(me: Vec2?, ball: Vec2) -> (x: Double, z: Double) {
        guard ball.isFinite else { return (0, 0) }
        let base = (me?.isFinite ?? false) ? me! : ball
        let want = base + (ball - base) * ballPull
        var x = min(max(want.x, ball.x - rightLead), ball.x + leftLead)
        x = min(max(x, -cameraTravel), cameraTravel)
        var z = min(max(want.y, ball.y - nearLead), ball.y + farLead)
        z = min(max(z, minFocusZ), maxFocusZ)
        return (x, z)
    }

    /// Where to show the "you're over here" arrow when my figurine at `me` is off screen (or within `margin` of
    /// the edge, as a share of the screen's height) with the camera looking at (`cameraX`, `focusZ`) on a screen
    /// `aspect` wide: the furthest point on the board from the look-at point toward me that is still inside that
    /// margin. Nil while I'm comfortably on screen, or for nonsense input.
    /// The bottom keeps a wider margin, so the arrow stays above the thumbs and the buttons.
    static func edgeMarker(me: Vec2, cameraX: Double, focusZ: Double, fov: Double = baseFOV, aspect: Double,
                           margin: Double = 0.09, bottomMargin: Double = 0.17) -> Vec2? {
        guard me.isFinite, cameraX.isFinite, focusZ.isFinite, aspect.isFinite, aspect > 0.5, fov > 1, fov < 170 else {
            return nil
        }
        let h = 1000.0, w = aspect * h, m = margin * h, bottom = max(margin, bottomMargin) * h
        func inside(_ p: Vec2) -> Bool {
            guard let q = project(x: p.x, height: 0, y: p.y, cameraX: cameraX, focusZ: focusZ, fov: fov,
                                  width: w, screenHeight: h) else { return false }
            return q.x > m && q.x < w - m && q.y > m && q.y < h - bottom
        }
        if inside(me) { return nil }
        let from = Vec2(cameraX, focusZ)
        guard inside(from) else { return nil }
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if inside(from + (me - from) * mid) { lo = mid } else { hi = mid }
        }
        return from + (me - from) * lo
    }

    /// Where board point (`x` along, `height` up, `y` across, +y toward the camera) lands on a `width` x
    /// `screenHeight` screen with the camera looking at (`cameraX`, `focusZ`), or nil behind the camera.
    static func project(x: Double, height: Double, y: Double, cameraX: Double, focusZ: Double, fov: Double = baseFOV,
                        width: Double, screenHeight: Double) -> (x: Double, y: Double)? {
        let eye = (x: cameraX, y: cameraHeight, z: focusZ + eyeOut)
        var f = (x: 0.0, y: -eye.y, z: focusZ - eye.z)
        let n = (f.y * f.y + f.z * f.z).squareRoot()
        f = (0, f.y / n, f.z / n)
        // Screen right is world +x; up = right x forward.
        let up = (y: -f.z, z: f.y)
        let v = (x: x - eye.x, y: height - eye.y, z: y - eye.z)
        let depth = v.y * f.y + v.z * f.z
        guard depth > 1 else { return nil }
        let k = (screenHeight / 2) / tan(fov / 2 * .pi / 180)
        let upward = v.y * up.y + v.z * up.z
        return (width / 2 + v.x / depth * k, screenHeight / 2 - upward / depth * k)
    }
}

/// The stick's resting hint: a small faint knob low in the corner of the stick's half of the screen (the stick zone:
/// the left half of the safe area, below `AppChromeClearance.top`), in place of the full 172 pt ring that used to sit
/// at rest over the left goal mouth and the pieces near it. The full ring appears only under the thumb.
///
/// Where it lands (the zone starts 64 pt down; landscape safe areas: none on a 667 x 375 phone, 59 pt each side
/// and 21 pt at the bottom on an 852 x 393 one):
/// - 667 x 375: zone 333 x 311, hint centre (34, 277) in the zone, so on screen x 14...54, y 321...361.
/// - 852 x 393: zone 367 x 308, hint centre (34, 274), so on screen x 73...113, y 318...358.
/// Both are under the board's near-left corner, well below the left goal, and far
/// from the menu corner and the scoreboard.
enum FootballStickHint {
    /// The hint's diameter in points (a 44 pt touch is still anywhere in the zone; this is only a picture).
    static let size: Double = 40
    /// Gap from the zone's leading and bottom edges.
    static let margin: Double = 14
    /// How strongly it shows.
    static let opacity: Double = 0.45

    /// The hint's centre in the stick zone's coordinates, for a zone `zoneHeight` tall. On an iPad the hint also
    /// moves `reachSide` in from the leading edge and `reachBottom` up from the bottom (`ThumbReach`, zero on a
    /// phone), where the left thumb rests while the hands hold the iPad by its sides.
    static func center(zoneHeight: Double, reachSide: Double = 0, reachBottom: Double = 0) -> (x: Double, y: Double) {
        (margin + size / 2 + reachSide, max(size / 2 + margin, zoneHeight - margin - size / 2 - reachBottom))
    }
}

/// Where the shot's aim pad goes (points from the top of the controls): centred over the board under the top
/// chrome, 170 pt across at most. In a Learn lesson the coach card hangs under the scoreboard there
/// (`FootballHUD`'s hint slot), so the pad goes below it (`lessonCardRoom`) and is smaller where it must be.
struct FootballAimPadPlace: Equatable {
    /// The pad's width (its picture is square; the power bar under it adds `captionHeight`).
    var side: Double
    var top: Double

    static let largest: Double = 170
    static let captionHeight: Double = 26
    /// Room kept for the coach card (its three or four lines and the gaps round it) during a lesson.
    static let lessonCardRoom: Double = 124

    init(height: Double, clearance: Double, isLesson: Bool) {
        top = clearance + 4 + (isLesson ? Self.lessonCardRoom : 0)
        // Ordinarily as it always was (`height - clearance - 24`); in a lesson it ends 6 pt above the bottom.
        let room = isLesson ? height - top - Self.captionHeight - 6 : height - clearance - 24
        side = max(min(Self.largest, room), 60)
    }
}
