#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The tabletop: placemats, the loop of spaces, the cutlery bridge, the sugar bowl, the toaster, and every
/// player's vinyl character standing on their space. Pieces hop along `PublicView.path` one space at a time
/// after the die has tumbled; space events pop up as a toast card.
struct BoardScreen: View {
    let context: GameViewContext<PartyBoard>
    /// Where a piece is drawn while it hops (players not hopping stand on their real space).
    @State private var hopAt: [PlayerID: Int] = [:]
    @State private var animatedRoll = 0
    @State private var dieFace = 1
    @State private var tumbling = false
    @State private var toast: PartyBoard.Note?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        GeometryReader { geo in
            let box = fit(geo.size)
            let unit = box.width
            ZStack {
                TableCanvas()
                ForEach(Board.spaces) { space in
                    SpaceDot(space: space, unit: unit, isOption: isOption(space.id, view),
                             onTap: { choose(space.id, view) })
                        .position(point(space.id, box))
                }
                ForEach(view.seats) { seat in
                    let player = partyPlayer(seat.id, in: context.players)
                    let space = hopAt[seat.id] ?? seat.space
                    PlayerAvatarView(player: player, size: unit * 0.1, isHighlighted: seat.id == view.turn)
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
                        .position(piecePoint(seat.id, on: space, view: view, box: box))
                        .zIndex(seat.id == view.turn ? 2 : 1)
                        .animation(.spring(response: 0.28, dampingFraction: 0.62), value: space)
                }
                if view.die != nil, view.turn != nil, [.moving, .fork, .duel, .event].contains(view.phase) {
                    DieView(face: tumbling ? dieFace : (view.die ?? 1), size: unit * 0.16, tumbling: tumbling)
                        .position(x: box.width * 0.5, y: box.height * 0.53)
                        .transition(.scale.combined(with: .opacity))
                }
                JarBadge(crumbs: view.jar)
                    .position(point(24, box).applying(.init(translationX: 0, y: -unit * 0.11)))
            }
            .frame(width: box.width, height: box.height)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .padding(.horizontal, 8)
        .overlay(alignment: .top) {
            if let toast {
                NoteToast(note: toast, mine: context.privateView.note, players: context.players, me: context.me)
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(toast.seq)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: toast?.seq)
        .task(id: view.rollSeq) { await tumble() }
        .task(id: view.pathSeq) { await hop() }
        .task(id: view.note?.seq) { await showToast() }
    }

    // MARK: Geometry

    /// The board box (width 1 × `Board.aspect`) fitted into `size`.
    private func fit(_ size: CGSize) -> CGSize {
        let w = min(size.width, size.height / Board.aspect)
        return CGSize(width: max(w, 1), height: max(w, 1) * Board.aspect)
    }

    private func point(_ id: Int, _ box: CGSize) -> CGPoint {
        let s = Board.space(id)
        return CGPoint(x: s.x * box.width, y: s.y / Board.aspect * box.height)
    }

    /// Players sharing a space stand in a little ring around it.
    private func piecePoint(_ id: PlayerID, on space: Int, view: PartyBoard.PublicView, box: CGSize) -> CGPoint {
        let here = view.seats.filter { (hopAt[$0.id] ?? $0.space) == space }.map(\.id)
        let base = point(space, box)
        guard here.count > 1, let i = here.firstIndex(of: id) else {
            return base.applying(.init(translationX: 0, y: -box.width * 0.035))
        }
        let angle = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(here.count)
        let r = box.width * 0.045
        return CGPoint(x: base.x + CGFloat(cos(angle)) * r, y: base.y + CGFloat(sin(angle)) * r - box.width * 0.02)
    }

    private func isOption(_ id: Int, _ view: PartyBoard.PublicView) -> Bool {
        view.phase == .fork && view.turn == context.me && (view.forkOptions ?? []).contains(id)
    }

    private func choose(_ id: Int, _ view: PartyBoard.PublicView) {
        guard isOption(id, view), let index = view.forkOptions?.firstIndex(of: id) else { return }
        context.send(.path(index))
    }

    // MARK: Animation

    private func tumble() async {
        let view = context.publicView
        guard view.rollSeq > 0, view.die != nil, view.phase == .moving else { return }
        tumbling = true
        if !reduceMotion {
            for i in 0..<8 {
                dieFace = (view.rollSeq * 7 + i * 5) % 6 + 1
                try? await Task.sleep(for: .milliseconds(80))
                if Task.isCancelled { break }
            }
        }
        tumbling = false
    }

    private func hop() async {
        let view = context.publicView
        guard let mover = view.turn, view.path.count > 1 else {
            hopAt = [:]
            return
        }
        let freshRoll = animatedRoll != view.rollSeq && view.phase == .moving
        animatedRoll = view.rollSeq
        hopAt[mover] = view.path[0]
        if freshRoll { try? await Task.sleep(for: .seconds(PartyBoard.rollShow)) }
        for space in view.path.dropFirst() {
            if Task.isCancelled { return }
            hopAt[mover] = space
            try? await Task.sleep(for: .seconds(PartyBoard.stepTime))
        }
        hopAt[mover] = nil
    }

    private func showToast() async {
        // Only fresh events (the board screen also reappears after a minigame with the last note still set).
        guard let note = context.publicView.note, note.seq > 0, context.publicView.phase == .event else { return }
        // Wait until the piece has arrived.
        try? await Task.sleep(for: .milliseconds(150))
        toast = note
        try? await Task.sleep(for: .seconds(PartyBoard.eventShow + 1.2))
        if toast?.seq == note.seq { toast = nil }
    }
}

/// The table, drawn once: wood, two placemats, a plate, the ribbon of the loop, the cutlery bridge, the sugar
/// bowl and the toaster.
struct TableCanvas: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            func p(_ id: Int) -> CGPoint {
                let s = Board.space(id)
                return CGPoint(x: s.x * w, y: s.y / Board.aspect * h)
            }
            // Wood.
            let table = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: w * 0.06)
            ctx.fill(table, with: .linearGradient(Gradient(colors: [PartyColors.tableLight, PartyColors.tableDark]),
                                                  startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            for i in 0..<14 {
                let y = h * (CGFloat(i) + 0.5) / 14
                var grain = Path()
                grain.move(to: CGPoint(x: 0, y: y))
                grain.addCurve(to: CGPoint(x: w, y: y + h * 0.01), control1: CGPoint(x: w * 0.3, y: y - h * 0.012),
                               control2: CGPoint(x: w * 0.7, y: y + h * 0.02))
                ctx.stroke(grain, with: .color(.black.opacity(0.05)), lineWidth: 1.5)
            }
            // Placemats under the two long sides.
            for (rect, color) in [(CGRect(x: w * 0.02, y: h * 0.18, width: w * 0.2, height: h * 0.64), PartyColors.placemat),
                                  (CGRect(x: w * 0.78, y: h * 0.18, width: w * 0.2, height: h * 0.64), PartyColors.placemat2)] {
                let mat = Path(roundedRect: rect, cornerRadius: w * 0.03)
                ctx.fill(mat, with: .color(color.opacity(0.45)))
                ctx.stroke(Path(roundedRect: rect.insetBy(dx: 5, dy: 5), cornerRadius: w * 0.025),
                           with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            // The plate in the middle.
            let plate = CGRect(x: w * 0.36, y: h * 0.58, width: w * 0.3, height: w * 0.3)
            ctx.fill(Path(ellipseIn: plate), with: .color(.white.opacity(0.9)))
            ctx.stroke(Path(ellipseIn: plate.insetBy(dx: w * 0.03, dy: w * 0.03)), with: .color(.black.opacity(0.08)),
                       lineWidth: 2)
            // The loop as a ribbon behind the spaces.
            var loop = Path()
            loop.move(to: p(0))
            for i in 1..<Board.loopCount { loop.addLine(to: p(i)) }
            loop.closeSubpath()
            ctx.stroke(loop, with: .color(PartyColors.cloth.opacity(0.75)),
                       style: StrokeStyle(lineWidth: w * 0.05, lineCap: .round, lineJoin: .round))
            // Cutlery bridge: a broad silver knife from the fork to the exit.
            var bridge = Path()
            bridge.move(to: p(Board.bridgeFork))
            for id in [26, 27, 28, Board.bridgeExit] { bridge.addLine(to: p(id)) }
            ctx.stroke(bridge, with: .linearGradient(Gradient(colors: [Color(white: 0.92), Color(white: 0.62)]),
                                                     startPoint: p(Board.bridgeFork), endPoint: p(Board.bridgeExit)),
                       style: StrokeStyle(lineWidth: w * 0.055, lineCap: .round))
            ctx.stroke(bridge, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            // Fork prongs at the bridge's entry.
            let a = p(Board.bridgeFork), b = p(26)
            let dir = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let len = max(1, (dir.x * dir.x + dir.y * dir.y).squareRoot())
            let n = CGPoint(x: -dir.y / len, y: dir.x / len)
            for k in [-1.0, 0, 1.0] {
                var prong = Path()
                let o = CGFloat(k) * w * 0.016
                prong.move(to: CGPoint(x: a.x + n.x * o, y: a.y + n.y * o))
                prong.addLine(to: CGPoint(x: a.x + n.x * o + dir.x / len * w * 0.05, y: a.y + n.y * o + dir.y / len * w * 0.05))
                ctx.stroke(prong, with: .color(Color(white: 0.7)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            // Sugar bowl shortcut.
            var sugar = Path()
            sugar.move(to: p(Board.sugarFork))
            sugar.addLine(to: p(Board.sugarBowlSpace))
            sugar.addLine(to: p(0))
            ctx.stroke(sugar, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 6]))
            let bowl = p(Board.sugarBowlSpace)
            ctx.fill(Path(ellipseIn: CGRect(x: bowl.x - w * 0.075, y: bowl.y - w * 0.06, width: w * 0.15, height: w * 0.12)),
                     with: .color(Color(paletteIndex: 1).opacity(0.35)))
            // Toaster beside its space, with the launch arc to the target.
            let t = p(Board.toasterSpace), target = p(Board.toasterTarget)
            let toaster = CGRect(x: t.x - w * 0.16, y: t.y - w * 0.05, width: w * 0.1, height: w * 0.09)
            ctx.fill(Path(roundedRect: toaster, cornerRadius: w * 0.02), with: .color(Color(white: 0.8)))
            for k in 0..<2 {
                let slot = CGRect(x: toaster.minX + toaster.width * (0.2 + 0.35 * CGFloat(k)), y: toaster.minY + 3,
                                  width: toaster.width * 0.22, height: 4)
                ctx.fill(Path(roundedRect: slot, cornerRadius: 2), with: .color(.black.opacity(0.5)))
            }
            var arc = Path()
            arc.move(to: t)
            arc.addQuadCurve(to: target, control: CGPoint(x: (t.x + target.x) / 2 - w * 0.25, y: (t.y + target.y) / 2))
            ctx.stroke(arc, with: .color(Color(paletteIndex: 5).opacity(0.7)), style: StrokeStyle(lineWidth: 2.5, dash: [3, 6]))
        }
        .accessibilityHidden(true)
    }
}

/// One space: a coloured disc with its symbol. Fork options glow and can be tapped.
struct SpaceDot: View {
    let space: Space
    let unit: CGFloat
    let isOption: Bool
    let onTap: () -> Void
    @State private var pulse = false

    var body: some View {
        let d = unit * (space.kind == .start ? 0.1 : 0.074)
        let color = PartyColors.space(space.kind, ingredient: space.ingredient)
        ZStack {
            Circle()
                .fill(color.gradient)
                .overlay { Circle().strokeBorder(.white.opacity(0.9), lineWidth: max(1.5, d * 0.08)) }
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            Image(systemName: space.ingredient?.symbol ?? space.kind.symbol)
                .font(.system(size: d * 0.46, weight: .bold))
                .foregroundStyle(space.kind == .start ? Color.black.opacity(0.7) : .white)
        }
        .frame(width: d, height: d)
        .overlay {
            if isOption {
                Circle()
                    .strokeBorder(Color.white, lineWidth: 3)
                    .padding(-6)
                    .scaleEffect(pulse ? 1.25 : 1)
                    .opacity(pulse ? 0.4 : 1)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true }
                    }
            }
        }
        .contentShape(Circle().inset(by: -10))
        .onTapGesture { if isOption { onTap() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(space.ingredient?.title ?? space.kind.title))
        .accessibilityAddTraits(isOption ? AccessibilityTraits.isButton : AccessibilityTraits())
    }
}

/// The die: SF Symbols die faces, tumbling while it rolls.
struct DieView: View {
    let face: Int
    let size: CGFloat
    let tumbling: Bool

    var body: some View {
        Image(systemName: "die.face.\(min(max(face, 1), 6)).fill")
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(.white, Color(paletteIndex: 0))
            .rotationEffect(.degrees(tumbling ? Double(face * 47) : 0))
            .scaleEffect(tumbling ? 0.9 : 1.05)
            .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
            .animation(.spring(response: 0.2, dampingFraction: 0.5), value: face)
            .animation(.spring(response: 0.3, dampingFraction: 0.5), value: tumbling)
            .accessibilityLabel(Text(tumbling ? "Rolling" : "Rolled \(face)"))
    }
}

/// How many crumbs wait in the Tip Jar.
struct JarBadge: View {
    let crumbs: Int

    var body: some View {
        Label("\(crumbs)", systemImage: "cup.and.saucer.fill")
            .font(.caption.weight(.heavy))
            .monospacedDigit()
            .contentTransition(.numericText())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .glassEffect(.regular.tint(PartyColors.gold.opacity(0.6)), in: .capsule)
            .accessibilityLabel(Text("Tip Jar: \(crumbs) crumbs"))
    }
}

/// What just happened on a space, phrased for this phone: "You" for my own events, names for everyone else's,
/// and my secret lines (which ingredient) only on my phone.
struct NoteToast: View {
    let note: PartyBoard.Note
    /// My private copy of the note (with secret lines), if the host sent one.
    var mine: PartyBoard.Note?
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let source = mine?.seq == note.seq ? (mine ?? note) : note
        let text = source.phrased(for: me) { id in players.first { $0.id == id }?.name }
        let tint = PartyColors.tone(note.tone)
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                if note.tone == .spoon {
                    SpoonIcon(size: 34)
                } else {
                    Image(systemName: note.symbol)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 40, height: 40)
            .symbolEffect(.bounce, value: note.seq)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let p = note.player {
                        PlayerAvatarView(player: partyPlayer(p, in: players), size: 22)
                    }
                    Text(text.title)
                        .font(.headline.weight(.heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                ForEach(Array(text.lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .fontDesign(.rounded)
        .padding(14)
        .frame(maxWidth: 520)
        .glassEffect(.regular.tint(tint.opacity(0.35)), in: .rect(cornerRadius: AppTheme.Radius.card))
        .accessibilityElement(children: .combine)
    }
}
#endif
