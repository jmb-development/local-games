#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Colours of the kitchen table, from the shared kitchen palette (fixed: tables do not go dark).
enum PartyColors {
    static let tableLight = KitchenPalette.woodLight.color
    static let tableDark = KitchenPalette.woodDark.color
    static let crumb = KitchenPalette.crust.color
    /// The Golden Spoon and winners: the app's butter accent.
    static let gold = DesignTokens.Accent.butter.light.color
    static let cloth = KitchenPalette.linen.color
    static let placemat = Color(paletteIndex: 6)
    static let placemat2 = Color(paletteIndex: 7)

    /// Colour of a board space.
    static func space(_ kind: SpaceKind, ingredient: Ingredient?) -> Color {
        switch kind {
        case .start: return .white
        case .crumbs, .sugarCube, .sugarBowl: return Color(paletteIndex: 2)
        case .spill: return Color(paletteIndex: 0)
        case .ingredient: return Color(paletteIndex: ingredient?.paletteIndex ?? 3)
        case .fortune: return Color(paletteIndex: 4)
        case .lazySusan: return Color(paletteIndex: 6)
        case .duel: return Color(paletteIndex: 1)
        case .toaster: return Color(paletteIndex: 5)
        case .tipJar: return gold
        }
    }

    static func tone(_ tone: PartyBoard.Tone) -> Color {
        switch tone {
        case .good: return Color(paletteIndex: 2)
        case .bad: return Color(paletteIndex: 0)
        case .neutral: return Color(paletteIndex: 1)
        case .spoon: return gold
        }
    }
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(spoons) golden \(spoons == 1 ? "spoon" : "spoons"), \(crumbs) crumbs"))
    }
}

/// The top strip: every player's character, spoons and crumbs, with a glow on whose turn it is.
struct PartyStrip: View {
    let seats: [PartyBoard.SeatView]
    let players: [PlayerInfo]
    let turn: PlayerID?
    let me: PlayerID

    var body: some View {
        let compact = seats.count > 4
        HStack(alignment: .top, spacing: compact ? 4 : 10) {
            ForEach(seats) { seat in
                let player = partyPlayer(seat.id, in: players)
                VStack(spacing: 3) {
                    PlayerAvatarView(player: player, size: compact ? 38 : 46, isHighlighted: seat.id == turn)
                        .scaleEffect(seat.id == turn ? 1.08 : 1)
                    Text(seat.id == me ? "You" : player.name)
                        .font(.caption2.weight(seat.id == turn ? .heavy : .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: compact ? 56 : 72)
                    ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: compact)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(player: player).opacity(0.18), in: .capsule)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(.snappy, value: turn)
        .animation(.snappy, value: seats)
    }
}

/// A player's info (or a stand-in for someone who left).
func partyPlayer(_ id: PlayerID, in players: [PlayerInfo]) -> PlayerInfo {
    players.first { $0.id == id } ?? PlayerInfo(id: id, name: "Player who left", colorIndex: 0)
}

/// Seconds since a minigame went live on this phone (what `Action.mark`/`.answer` report).
struct MiniClock {
    let start: Double
    static func uptime() -> Double { ProcessInfo.processInfo.systemUptime }
    func elapsed() -> Double { max(0, Self.uptime() - start) }
}

/// Throttles stick input to about 20 sends a second, numbering each send. A change that arrives inside the
/// throttle window isn't dropped: it is held and sent when the window closes (a trailing send), so the host
/// always ends up with the stick's latest position. Starting to move and coming back to rest always go at once,
/// and small changes count (`PartyStick.needsSend`), so slow, precise movement reaches the host.
@MainActor
final class StickSender {
    static let interval = 0.045
    private var seq = 0
    private var lastSent: Double = 0
    private var last: (Double, Double) = (0, 0)
    /// The newest position not yet sent (waiting out the throttle window).
    private var pending: (Double, Double)?
    private var trailing: Task<Void, Never>?
    private var out: ((PartyBoard.Action) -> Void)?

    func send(x: Double, y: Double, force: Bool = false, _ out: @escaping (PartyBoard.Action) -> Void) {
        self.out = out
        let now = MiniClock.uptime()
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
        emit(p.0, p.1, at: MiniClock.uptime())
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

/// A compact row of everyone in a minigame: each character lights up (with a tick) once that player is done,
/// so the table sees who is still thinking. `labels` adds a little progress tag under a face ("2/3").
struct DoneStrip: View {
    /// The players in the minigame, in seat order.
    let ids: [PlayerID]
    let done: Set<PlayerID>
    let players: [PlayerInfo]
    let me: PlayerID
    var labels: [PlayerID: String] = [:]

    var body: some View {
        let compact = ids.count > 4
        HStack(spacing: compact ? 6 : 10) {
            ForEach(ids, id: \.self) { id in
                let player = partyPlayer(id, in: players)
                let isDone = done.contains(id)
                VStack(spacing: 2) {
                    PlayerAvatarView(player: player, size: compact ? 28 : 32, isHighlighted: id == me && !isDone)
                        .saturation(isDone ? 1 : 0.15)
                        .opacity(isDone ? 1 : 0.55)
                        .scaleEffect(isDone ? 1 : 0.88)
                        .overlay(alignment: .bottomTrailing) {
                            if isDone {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: compact ? 12 : 14, weight: .bold))
                                    .foregroundStyle(KitchenPalette.chalk.color, AppTheme.Accent.sage)
                                    .offset(x: 3, y: 3)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                    if let label = labels[id] {
                        Text(label)
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(id == me ? "You" : player.name): \(isDone ? "done" : "still playing")"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: done)
        .fontDesign(.rounded)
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
