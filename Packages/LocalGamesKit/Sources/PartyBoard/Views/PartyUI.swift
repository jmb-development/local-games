#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Colours of the kitchen table.
enum PartyColors {
    static let tableLight = Color(red: 0.87, green: 0.68, blue: 0.46)
    static let tableDark = Color(red: 0.70, green: 0.50, blue: 0.31)
    static let crumb = Color(red: 0.76, green: 0.55, blue: 0.30)
    static let gold = Color(red: 0.98, green: 0.78, blue: 0.22)
    static let cloth = Color(red: 0.93, green: 0.95, blue: 0.97)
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
                .fill(color.gradient)
                .frame(width: size * 0.16, height: size * 0.62)
                .offset(y: size * 0.36)
            Ellipse()
                .fill(color.gradient)
                .frame(width: size * 0.46, height: size * 0.5)
                .overlay {
                    Ellipse().fill(.white.opacity(0.45)).frame(width: size * 0.14, height: size * 0.2)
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
/// always ends up with the stick's latest position.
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
        let changed = abs(x - last.0) > 0.04 || abs(y - last.1) > 0.04
        guard force || changed else {
            pending = nil   // back where the host already is
            return
        }
        if force || now - lastSent >= Self.interval {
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
                                    .foregroundStyle(.white, Color(paletteIndex: 2))
                                    .offset(x: 3, y: 3)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                    if let label = labels[id] {
                        Text(label)
                            .font(.caption2.weight(.heavy))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(id == me ? "You" : player.name): \(isDone ? "done" : "still playing")"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: done)
        .fontDesign(.rounded)
    }
}

/// A thumb stick: drag anywhere inside the pad; the knob follows (clamped to the rim) and springs back.
struct Joystick: View {
    let tint: Color
    var size: CGFloat = 156
    let onMove: (Double, Double) -> Void
    @State private var knob: CGSize = .zero

    var body: some View {
        let radius = size / 2
        ZStack {
            Circle()
                .strokeBorder(tint.opacity(0.35), lineWidth: 3)
                .padding(10)
            Circle()
                .fill(tint.gradient)
                .frame(width: size * 0.42, height: size * 0.42)
                .shadow(color: tint.opacity(0.5), radius: 8, y: 3)
                .offset(knob)
        }
        .frame(width: size, height: size)
        .glassEffect(.regular, in: .circle)
        .contentShape(.circle)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    var dx = value.location.x - radius
                    var dy = value.location.y - radius
                    let length = (dx * dx + dy * dy).squareRoot()
                    let limit = radius * 0.62
                    if length > limit {
                        dx *= limit / length
                        dy *= limit / length
                    }
                    knob = CGSize(width: dx, height: dy)
                    onMove(Double(dx / limit), Double(dy / limit))
                }
                .onEnded { _ in
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { knob = .zero }
                    onMove(0, 0)
                }
        )
        .accessibilityLabel(Text("Movement stick"))
    }
}

/// A big glass countdown chip.
struct SecondsChip: View {
    let seconds: Int
    var tint: Color = AppTheme.accent

    var body: some View {
        Label("\(seconds)", systemImage: "timer")
            .font(.headline.weight(.heavy))
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(seconds <= 3 ? Glass.regular.tint(Color(paletteIndex: 0)) : Glass.regular, in: .capsule)
            .animation(.snappy, value: seconds)
            .accessibilityLabel(Text("\(seconds) seconds left"))
    }
}
#endif
