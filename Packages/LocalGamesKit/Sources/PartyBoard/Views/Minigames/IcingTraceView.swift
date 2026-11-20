#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Icing Trace: a round cake seen from above with the dotted line to pipe (a green dot marks a good place to
/// start). Drag one finger along it: the icing follows the finger in my colour. Lifting the finger sends the
/// stroke (resampled to at most `IcingTrace.maxPoints`); the host scores it and my best shows above the cake.
/// A tiny accidental touch doesn't use up a try.
struct IcingTraceView: View {
    let view: IcingTrace.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let send: (PartyBoard.Action) -> Void
    /// The stroke being piped (unit square).
    @State private var stroke: [Vec2] = []
    /// My finished strokes, newest last.
    @State private var piped: [[Vec2]] = []
    @State private var hint: String?

    var body: some View {
        let used = max(piped.count, mine?.picks.count ?? 0)
        let left = IcingTrace.tries - used
        let tint = Color(buttonPaletteIndex: partyPlayer(me, in: players).colorIndex)
        VStack(spacing: 14) {
            MiniHeadline(headline(left: left))
            DoneStrip(ids: view.players, done: doneSet, players: players, me: me, labels: labels)
            cake(tint: tint, left: left)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 420, maxHeight: .infinity)
            Text(hint ?? (left > 0 ? "Try \(used + 1) of \(IcingTrace.tries)" : "Your best try counts"))
                .font(.headline)
                .foregroundStyle(AppTheme.Ink.secondary)
        }
        .fontDesign(.rounded)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sensoryFeedback(.success, trigger: piped.count)
    }

    private func headline(left: Int) -> String {
        if let best = mine?.value {
            return left > 0 ? "\(Int(best.rounded()))% neat. Beat it?" : "Best: \(Int(best.rounded()))% neat"
        }
        return piped.isEmpty ? "Trace the dotted line" : "Piping\u{2026}"
    }

    private var doneSet: Set<PlayerID> {
        Set(view.players.indices.filter { view.tries[$0] >= IcingTrace.tries }.map { view.players[$0] })
    }

    private var labels: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for (i, id) in view.players.enumerated() where i < view.best.count && view.best[i] >= 0 {
            out[id] = "\(view.best[i])%"
        }
        return out
    }

    private func cake(tint: Color, left: Int) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let line = view.points
            Canvas { ctx, _ in
                func pt(_ p: Vec2) -> CGPoint { CGPoint(x: CGFloat(p.x) * side, y: CGFloat(p.y) * side) }
                func path(_ pts: [Vec2]) -> Path {
                    var p = Path()
                    for (i, v) in pts.enumerated() { if i == 0 { p.move(to: pt(v)) } else { p.addLine(to: pt(v)) } }
                    return p
                }
                let rect = CGRect(x: 0, y: 0, width: side, height: side)
                // The cake on its stand: a warm shadow, the sponge's edge, then smooth pink icing.
                ctx.toyFill(Path(ellipseIn: rect.insetBy(dx: 2, dy: 2)), colour: KitchenPalette.crust.color,
                            deep: KitchenPalette.syrup.color, lift: 2)
                ctx.fill(Path(ellipseIn: rect.insetBy(dx: side * 0.035, dy: side * 0.035)),
                         with: .color(MiniPalette.icing.color))
                ctx.fill(Path(ellipseIn: CGRect(x: side * 0.2, y: side * 0.08, width: side * 0.45, height: side * 0.16)),
                         with: .color(KitchenPalette.chalk.color.opacity(0.25)))
                // The line to follow: a soft band (inside it a stroke still earns at least half credit) and the
                // dotted guide.
                ctx.stroke(path(line), with: .color(AppTheme.Shadow.warm.opacity(0.08)),
                           style: StrokeStyle(lineWidth: side * IcingTrace.bandHalfWidth * 2, lineCap: .round, lineJoin: .round))
                ctx.stroke(path(line), with: .color(KitchenPalette.chocolate.color.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round, dash: [3, 9]))
                if let first = line.first {
                    let p = pt(first)
                    let dot = Path(ellipseIn: CGRect(x: p.x - 10, y: p.y - 10, width: 20, height: 20))
                    ctx.fill(dot, with: .color(AppTheme.Accent.sage))
                    ctx.stroke(dot, with: .color(KitchenPalette.chalk.color), lineWidth: 2.5)
                }
                // My icing: earlier tries faded, the current stroke bright.
                for (i, s) in piped.enumerated() {
                    ctx.stroke(path(s), with: .color(tint.opacity(i == piped.count - 1 && stroke.isEmpty ? 0.85 : 0.25)),
                               style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
                }
                if !stroke.isEmpty {
                    ctx.stroke(path(stroke), with: .color(tint),
                               style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
                    ctx.stroke(path(stroke), with: .color(KitchenPalette.chalk.color.opacity(0.6)),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: side, height: side)
            .contentShape(.circle)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard left > 0 else { return }
                        let p = Vec2(Double(value.location.x / side), Double(value.location.y / side))
                        if let last = stroke.last, last.distance(to: p) < 0.008 { return }
                        stroke.append(p)
                    }
                    .onEnded { _ in finish(left: left) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Cake with a dotted line to trace"))
            .accessibilityAction(named: Text("Pipe along the line")) {
                guard left > 0 else { return }
                stroke = line
                finish(left: left)
            }
        }
    }

    private func finish(left: Int) {
        let done = stroke
        stroke = []
        guard left > 0, done.count >= 2 else { return }
        var length = 0.0
        for i in 1..<done.count { length += done[i - 1].distance(to: done[i]) }
        guard length >= 0.15 else {
            hint = "Keep your finger down and trace the whole line"
            return
        }
        hint = nil
        let points = IcingTrace.resample(done, count: min(IcingTrace.maxPoints, max(2, done.count)))
        let clamped = points.map { Vec2(min(1.15, max(-0.15, $0.x)), min(1.15, max(-0.15, $0.y))) }
        piped.append(clamped)
        send(.trace(clamped.flatMap { [Int(($0.x * 100).rounded()), Int(($0.y * 100).rounded())] }))
    }
}
#endif
