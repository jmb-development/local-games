#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Colours the HUD borrows from the table (fixed: tables do not go dark).
enum PartyColors {
    static let crumb = KitchenPalette.crust.color
    /// The golden spoon and winners: the app's butter accent.
    static let gold = DesignTokens.Accent.butter.light.color
}

/// The Golden Spoon, drawn (SF Symbols has no spoon): an oval bowl on a slim handle.
struct SpoonIcon: View {
    var size: CGFloat = 16
    var color: Color = PartyColors.gold

    var body: some View {
        ZStack(alignment: .top) {
            Capsule()
                .fill(color)
                .overlay { Capsule().strokeBorder(KitchenPalette.syrup.color.opacity(0.55), lineWidth: max(0.5, size * 0.03)) }
                .frame(width: size * 0.16, height: size * 0.62)
                .offset(y: size * 0.36)
            Ellipse()
                .fill(color)
                .overlay { Ellipse().strokeBorder(KitchenPalette.syrup.color.opacity(0.55), lineWidth: max(0.5, size * 0.03)) }
                .frame(width: size * 0.46, height: size * 0.5)
                .overlay {
                    Ellipse().fill(KitchenPalette.chalk.color.opacity(0.6)).frame(width: size * 0.14, height: size * 0.2)
                        .offset(x: -size * 0.07, y: -size * 0.06)
                }
        }
        .frame(width: size, height: size, alignment: .top)
        .rotationEffect(.degrees(30))
        .accessibilityHidden(true)
    }
}

/// "3 spoons, 12 crumbs" as two small icon counters.
struct ScorePair: View {
    let spoons: Int
    let crumbs: Int
    var compact = false
    /// Gives way when there is no room, instead of keeping its width.
    var shrinks = false

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            HStack(spacing: 2) {
                SpoonIcon(size: compact ? 11 : 14)
                Text("\(spoons)").contentTransition(.numericText())
            }
            HStack(spacing: 2) {
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.system(size: compact ? 8 : 10, weight: .bold))
                    .foregroundStyle(PartyColors.crumb)
                Text("\(crumbs)").contentTransition(.numericText())
            }
        }
        .font((compact ? Font.caption2 : Font.caption).weight(.bold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(shrinks ? 0.6 : 1)
        .fixedSize(horizontal: !shrinks, vertical: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(spoons) golden \(spoons == 1 ? "spoon" : "spoons"), \(crumbs) crumbs"))
    }
}

/// Over a 3D scene until it has been drawn: its name on the kitchen wall, so nobody looks at an empty screen.
struct StageCover: View {
    let title: String
    let symbol: String
    let isUp: Bool
    /// The name comes only when there is a wait: back from a minigame the board is there almost at once.
    @State private var isSlow = false

    var body: some View {
        ZStack {
            KitchenPalette.wall.color
            VStack(spacing: AppTheme.Spacing.xs) {
                Image(systemName: symbol).font(.system(size: 44, weight: .bold)).foregroundStyle(AppTheme.Accent.boxRed)
                Text(title).textRole(.displaySmall).multilineTextAlignment(.center).foregroundStyle(AppTheme.Ink.primary)
            }
            .padding(AppTheme.Spacing.l)
            .opacity(isSlow ? 1 : 0)
        }
        .opacity(isUp ? 0 : 1)
        .animation(.easeOut(duration: isUp ? 0.3 : PartyStage.coverSeconds), value: isUp)
        .animation(.easeIn(duration: 0.2), value: isSlow)
        .task(id: isUp) {
            // The name goes with the cover, and is off again before the next time.
            try? await Task.sleep(for: .milliseconds(isUp ? 350 : 600))
            guard !Task.isCancelled else { return }
            isSlow = !isUp
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        #if DEBUG
        .onChange(of: isUp) { _, up in if up { DebugScreens.stageIsUp() } }
        #endif
    }
}

/// Throttles stick input to about 20 sends a second, numbering each send. A change that arrives inside the
/// throttle window isn't dropped: it is held and sent when the window closes (a trailing send), so the host
/// always ends up with the stick's latest position. Starting to move and coming back to rest always go at once,
/// and small changes count (`PartyStick.needsSend`), so slow, precise movement reaches the host.
@MainActor
final class StickSender {
    static let interval = 0.045
    private static func uptime() -> Double { ProcessInfo.processInfo.systemUptime }
    private var seq = 0
    private var lastSent: Double = 0
    private var last: (Double, Double) = (0, 0)
    /// The newest position not yet sent (waiting out the throttle window).
    private var pending: (Double, Double)?
    private var trailing: Task<Void, Never>?
    private var out: ((PartyBoard.Action) -> Void)?

    func send(x: Double, y: Double, force: Bool = false, _ out: @escaping (PartyBoard.Action) -> Void) {
        self.out = out
        let now = Self.uptime()
        let changed = PartyStick.needsSend(x: x, y: y, lastX: last.0, lastY: last.1)
        guard force || changed else {
            pending = nil   // back where the host already is
            return
        }
        let urgent = PartyStick.startsOrStops(x: x, y: y, lastX: last.0, lastY: last.1)
        if force || urgent || now - lastSent >= Self.interval {
            emit(x, y, at: now)
            return
        }
        pending = (x, y)
        guard trailing == nil else { return }
        let wait = max(0.005, Self.interval - (now - lastSent))
        trailing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            self?.flushPending()
        }
    }

    private func flushPending() {
        trailing = nil
        guard let p = pending else { return }
        emit(p.0, p.1, at: Self.uptime())
    }

    private func emit(_ x: Double, _ y: Double, at now: Double) {
        pending = nil
        trailing?.cancel()
        trailing = nil
        seq += 1
        lastSent = now
        last = (x, y)
        out?(.stick(x: x, y: y, seq: seq))
    }
}

/// A floating thumb stick: the stick centres wherever the thumb lands inside its zone (the whole frame it is
/// given), keeps tracking the thumb anywhere on screen, and its centre trails the thumb past full travel. A dead
/// zone and a gentle response curve (`PartyStick`) give slow, precise steps for small pushes. The touch lives in
/// gesture state, so a cancelled touch (a call banner, a system gesture) always lets go of the stick.
struct Joystick: View {
    let tint: Color
    /// Ring diameter of the stick at rest (the hint of where to put a thumb).
    var size: CGFloat = 156
    let onMove: (Double, Double) -> Void
    @GestureState private var touch: Touch? = nil

    struct Touch: Equatable {
        var origin: CGPoint
        var location: CGPoint
    }

    var body: some View {
        GeometryReader { geo in
            let rest = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            ZStack {
                Rectangle()
                    .fill(.clear)
                    .contentShape(.rect)
                if let touch {
                    ring(origin: touch.origin, knob: knob(touch), active: true)
                } else {
                    ring(origin: rest, knob: rest, active: false)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($touch) { value, state, _ in
                        let from = state.map { Vec2($0.origin) } ?? Vec2(value.startLocation)
                        let origin = PartyStick.followedOrigin(origin: from, touch: Vec2(value.location))
                        state = Touch(origin: origin.cgPoint, location: value.location)
                    }
            )
        }
        .onChange(of: touch) { _, t in
            let v = t.map { PartyStick.vector(origin: Vec2($0.origin), touch: Vec2($0.location)) } ?? .zero
            onMove(v.x, v.y)
        }
        .defersSystemGestures(on: .bottom)
        .accessibilityElement()
        .accessibilityLabel(Text("Movement stick"))
        .accessibilityHint(Text("Drag anywhere in the lower part of the screen to move"))
    }

    private func knob(_ t: Touch) -> CGPoint {
        let offset = (Vec2(t.location) - Vec2(t.origin)).clamped(length: PartyStick.travel)
        return (Vec2(t.origin) + offset).cgPoint
    }

    /// The shared stick visual (`JoystickRing`): faint at rest where a thumb can land, solid in my colour while held.
    private func ring(origin: CGPoint, knob: CGPoint, active: Bool) -> some View {
        JoystickRing(origin: origin, knob: active ? knob : nil, isActive: active, tint: tint,
                     travel: CGFloat(PartyStick.travel), knobSize: 60)
    }
}

/// The countdown chip: solid cream (readable over any table), turning tomato for the last three seconds.
struct SecondsChip: View {
    let seconds: Int
    @Environment(\.self) private var environment

    init(seconds: Int) { self.seconds = seconds }

    var body: some View {
        let fill: Color? = seconds <= 3 ? AppTheme.Accent.tomato : nil
        Label("\(seconds)", systemImage: "timer")
            .font(.headline.weight(.heavy))
            .fontDesign(.rounded)
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .foregroundStyle(fill.map { Color.readableLabel(on: $0, in: environment) } ?? AppTheme.Ink.primary)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .hudSolid(tint: fill)
            .animation(.snappy, value: seconds)
            .accessibilityLabel(Text("\(seconds) seconds left"))
    }
}
#endif
