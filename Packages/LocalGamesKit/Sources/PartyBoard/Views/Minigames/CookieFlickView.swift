#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Cookie Flick: the table seen from above (my end at the bottom), the plate with its scoring rings, and my
/// cookie waiting at the near edge. Drag anywhere on the table to pull back like a slingshot (an arrow shows the
/// direction and strength) and let go to flick. The landing is worked out with the host's own formula
/// (`CookieFlick.landing`), so the cookie slides to exactly where the host scores it. Everyone's cookies stay on
/// the table, ringed in their colour.
struct CookieFlickView: View {
    let view: CookieFlick.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    /// My flicks' landing spots, in order, with when each was flicked (for the slide animation).
    @State private var shots: [(at: Vec2, time: Double)] = []
    /// The current pull (table units, pointing where the cookie will go), while dragging.
    @State private var pull: Vec2?

    /// A pull of this many table units is a full-strength flick.
    private let fullPull = 45.0
    private let slideTime = 0.55

    var body: some View {
        let thrown = max(shots.count, view.thrown(me))
        let left = CookieFlick.cookies - thrown
        let points = shots.isEmpty ? view.points(me) : shots.map { CookieFlick.points($0.at, target: target) }.reduce(0, +)
        VStack(spacing: 12) {
            MiniHeadline(left > 0 ? "Pull back and let go" : "All flicked: \(points) points")
            DoneStrip(ids: view.players, done: doneSet, players: players, me: me, labels: labels)
            HStack(spacing: 6) {
                ForEach(0..<CookieFlick.cookies, id: \.self) { i in
                    CookieShape(tint: Color(buttonPaletteIndex: partyPlayer(me, in: players).colorIndex))
                        .frame(width: 26, height: 26)
                        .opacity(i < left ? 1 : 0.25)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(left) cookies left"))
            table(left: left)
                .aspectRatio(CGFloat(CookieFlick.halfWidth * 2 / CookieFlick.length), contentMode: .fit)
                // At most a big phone's table on an iPad (as Icing Trace's cake): the flick is read in table
                // units, so it scores the same anywhere, and a phone-sized table keeps the pull a thumb's length
                // rather than a long drag down a tall iPad (every phone is narrower, so no change there).
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fontDesign(.rounded)
        .padding(16)
        .sensoryFeedback(.impact(weight: .medium), trigger: shots.count)
    }

    private var target: Vec2 { Vec2(Double(view.tx) / 10, Double(view.ty) / 10) }

    private var doneSet: Set<PlayerID> {
        Set(view.players.filter { $0 == me ? max(shots.count, view.thrown($0)) >= CookieFlick.cookies
                                           : view.thrown($0) >= CookieFlick.cookies })
    }

    private var labels: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for id in view.players { out[id] = "\(view.points(id)) pts" }
        return out
    }

    private func table(left: Int) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let map = { (p: Vec2) -> CGPoint in
                CGPoint(x: CGFloat((p.x + CookieFlick.halfWidth) / (CookieFlick.halfWidth * 2)) * size.width,
                        y: size.height - CGFloat(p.y / CookieFlick.length) * size.height)
            }
            let unit = size.width / CGFloat(CookieFlick.halfWidth * 2)
            TimelineView(.animation) { _ in
                let now = clock.elapsed()
                Canvas { ctx, _ in
                    // The target: a linen placemat ring, a plate on it and a saucer in the middle.
                    let c = map(target)
                    let ringColors: [Color] = [PartyColors.gold, KitchenPalette.ceramic.color, KitchenPalette.linen.color]
                    for (i, zone) in CookieFlick.zones.enumerated().reversed() {
                        let r = CGFloat(zone.radius) * unit
                        let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                        if i == CookieFlick.zones.count - 1 {
                            ctx.toyFill(disc, colour: ringColors[min(i, ringColors.count - 1)],
                                        deep: AppTheme.Accent.terracotta.opacity(0.6), lift: 1)
                        } else {
                            ctx.fill(disc, with: .color(ringColors[min(i, ringColors.count - 1)]))
                            ctx.stroke(disc, with: .color(AppTheme.Shadow.warm.opacity(0.2)), lineWidth: 1.5)
                        }
                    }
                    for (i, zone) in CookieFlick.zones.enumerated() {
                        let inner = i == 0 ? 0 : CookieFlick.zones[i - 1].radius
                        let y = c.y - CGFloat((zone.radius + inner) / 2) * unit
                        ctx.draw(Text("\(zone.points)").font(.system(.caption, design: .rounded).weight(.heavy))
                                    .foregroundStyle(DesignTokens.Ink.secondary.light.color),
                                 at: CGPoint(x: c.x, y: i == 0 ? c.y : y))
                    }
                    // The aim arrow while pulling (direction true, length a hint, not the landing spot).
                    if let pull, left > 0 {
                        let from = map(CookieFlick.start)
                        let reach = min(1, pull.length / fullPull) * CookieFlick.maxTravel * 0.45
                        let dir = pull.normalized
                        let to = map(CookieFlick.start + dir * reach)
                        var arrow = Path()
                        arrow.move(to: from)
                        arrow.addLine(to: to)
                        ctx.stroke(arrow, with: .color(KitchenPalette.chalk.color.opacity(0.95)),
                                   style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [2, 10]))
                    }
                }
                .overlay {
                    ZStack {
                        ForEach(Array(view.cookies.enumerated()), id: \.offset) { _, cookie in
                            if cookie.player != me || shots.isEmpty {
                                CookieShape(tint: Color(buttonPaletteIndex: partyPlayer(cookie.player, in: players).colorIndex))
                                    .frame(width: unit * 9, height: unit * 9)
                                    .position(map(Vec2(Double(cookie.x) / 10, Double(cookie.y) / 10)))
                            }
                        }
                        ForEach(shots.indices, id: \.self) { i in
                            let k = min(1, max(0, (now - shots[i].time) / slideTime))
                            let eased = 1 - (1 - k) * (1 - k)
                            let p = CookieFlick.start.lerp(to: shots[i].at, eased)
                            CookieShape(tint: Color(buttonPaletteIndex: partyPlayer(me, in: players).colorIndex))
                                .frame(width: unit * 9, height: unit * 9)
                                .rotationEffect(.degrees(eased * 540))
                                .opacity(k >= 1 && !CookieFlick.onTable(shots[i].at) ? 0 : 1)
                                .position(map(p))
                        }
                        if left > 0 {
                            CookieShape(tint: Color(buttonPaletteIndex: partyPlayer(me, in: players).colorIndex))
                                .frame(width: unit * 10, height: unit * 10)
                                .scaleEffect(pull == nil ? 1 : 1.12)
                                .position(map(CookieFlick.start))
                        }
                    }
                }
            }
            .background(WoodSurface(cornerRadius: AppTheme.Radius.card))
            .clipShape(.rect(cornerRadius: AppTheme.Radius.card))
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        guard left > 0 else { return }
                        // Pulling down sends the cookie up the table (and pulling right sends it left).
                        let dx = -Double(value.translation.width / unit)
                        let dy = Double(value.translation.height / unit)
                        pull = Vec2(dx, dy)
                    }
                    .onEnded { _ in
                        defer { pull = nil }
                        guard left > 0, let pull else { return }
                        let flick = (pull / fullPull).clamped(length: 1)
                        guard flick.length >= 0.06 else { return }
                        let index = max(shots.count, view.thrown(me))
                        shots.append((at: CookieFlick.landing(flick), time: clock.elapsed()))
                        send(.fling(index, x: flick.x, y: flick.y))
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Table. Drag down from anywhere and let go to flick your cookie toward the plate."))
            .accessibilityAction(named: Text("Flick at the plate")) {
                guard left > 0 else { return }
                let flick = ((target - CookieFlick.start) / CookieFlick.maxTravel).clamped(length: 1)
                let index = max(shots.count, view.thrown(me))
                shots.append((at: CookieFlick.landing(flick), time: clock.elapsed()))
                send(.fling(index, x: flick.x, y: flick.y))
            }
        }
    }
}

/// A round cookie with chocolate chips, ringed in its owner's colour.
struct CookieShape: View {
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill(KitchenPalette.cookie.color)
                Circle().strokeBorder(tint, lineWidth: max(2, d * 0.12))
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .fill(KitchenPalette.chocolate.color)
                        .frame(width: d * 0.14, height: d * 0.14)
                        .offset(x: d * [0.15, -0.18, 0.05, -0.04][i], y: d * [-0.12, -0.02, 0.17, -0.2][i])
                }
            }
            .frame(width: d, height: d)
            .elevation(.contact)
        }
        .accessibilityHidden(true)
    }
}
#endif
