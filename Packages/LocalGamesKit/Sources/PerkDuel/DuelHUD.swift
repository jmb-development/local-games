#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Top-centre: one solid crockery capsule with everyone's round wins (avatar with shape mark, pips toward the
/// target), and a short status line under it while something needs saying (the circle, being out). Solid rather
/// than glass: the cloth under it is light, and glass over a light scene washes out.
///
/// Equatable on what it shows, so a snapshot that only moved figures and peas (30 a second) skips it.
struct DuelScoreBar: View, Equatable {
    let view: PerkDuel.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    static func == (a: DuelScoreBar, b: DuelScoreBar) -> Bool {
        guard a.me == b.me, a.players == b.players, a.view.winsToTake == b.view.winsToTake,
              a.view.fighters.count == b.view.fighters.count, a.statusLine?.text == b.statusLine?.text else { return false }
        for (x, y) in zip(a.view.fighters, b.view.fighters)
        where x.id != y.id || x.wins != y.wins || x.alive != y.alive { return false }
        return true
    }

    var body: some View {
        let status = statusLine
        VStack(spacing: AppTheme.Spacing.xxs) {
            HStack(spacing: AppTheme.Spacing.s) {
                ForEach(view.fighters) { f in
                    ScoreChip(fighter: f, player: players.first(where: { $0.id == f.id }),
                              winsToTake: view.winsToTake, isMe: f.id == me)
                }
            }
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, AppTheme.Spacing.xxs + 2)
            .hudSolid()
            if let status {
                Label {
                    Text(status.text)
                } icon: {
                    Image(systemName: status.symbol)
                        .foregroundStyle(status.urgent ? AppTheme.Accent.tomato : AppTheme.Ink.secondary)
                }
                .font(.caption.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xxs)
                .hudSolid()
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(AppTheme.Motion.state, value: status?.text)
        .animation(AppTheme.Motion.state, value: view.fighters.map(\.wins))
    }

    /// What the line under the scores says, if anything (combat only: the countdown and the cards say the rest).
    private var statusLine: (text: String, symbol: String, urgent: Bool)? {
        switch view.phase {
        case .combat:
            if let mine = view.fighter(me), !mine.alive { return ("You're out. Watch the others finish.", "eye", false) }
            if view.roundTime >= PerkDuel.Tuning.zoneEnd { return ("Everyone is wilting", "exclamationmark.triangle.fill", true) }
            if view.zone != nil { return ("Stay inside the circle", "circle.dashed", true) }
            return nil
        default:
            return nil
        }
    }
}

/// The auto-flick switch: flick at the nearest rival in sight while moving with one thumb.
struct AutoFlickToggle: View {
    @Binding var autoFlick: Bool

    var body: some View {
        Button {
            autoFlick.toggle()
        } label: {
            Image(systemName: autoFlick ? "scope" : "hand.tap")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(autoFlick ? AppTheme.Label.onSage : AppTheme.Ink.primary)
                .frame(width: 44, height: 44)
                .contentTransition(.symbolEffect(.replace.downUp))
                .hudSolid(in: Circle(), tint: autoFlick ? AppTheme.Accent.sage : nil)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text("Auto-flick"))
        .accessibilityValue(Text(autoFlick ? "On" : "Off"))
        .accessibilityHint(Text("Flick at the nearest rival you can see while you move with one thumb"))
    }
}

/// The whole table in the top-trailing corner: the cloth in its theme colour, clutter as soft silhouettes, the
/// safe circle, every figure as its player's shape mark in their colour (me with a ring), and a frame for what my
/// screen shows. Redrawn a dozen times a second from the frame the table last drew (cheap: a few dozen shapes).
struct DuelMinimap: View {
    let client: DuelClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]
    var width: CGFloat = 132

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 12)) { _ in
            let frame = client.lastDrawn ?? client.frame(at: clock.now())
            let arena = frame?.arena ?? PerkDuel.Arena.standard
            let height = width * CGFloat(arena.height / arena.width)
            Canvas { ctx, size in
                guard let view = frame else { return }
                draw(&ctx, size: size, view: view)
            } symbols: {
                ForEach(players) { p in
                    Image(systemName: PlayerTint.markSymbol(forIndex: p.colorIndex))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DuelPalette.playerMarkOnCloth(index: p.colorIndex).color)
                        .tag(p.id)
                }
            }
            .frame(width: width, height: height)
            .clipShape(.rect(cornerRadius: AppTheme.Radius.tiny, style: .continuous))
            .padding(AppTheme.Spacing.xxs + 1)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, view: PerkDuel.PublicView) {
        let arena = view.arena
        let s = Double(size.width) / arena.width
        let theme = PerkDuel.Arena.theme(layout: view.layout)
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(TablePaint.cloth(theme).base))
        if theme != .party {
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(TablePaint.cloth(theme).check.opacity(0.08)))
        }
        var clutter = Path()
        for o in view.obstacles {
            let c = o.center * s
            if o.isCircle {
                let r = max(o.radius * s, 1.5)
                clutter.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            } else {
                clutter.addRect(CGRect(x: c.x - o.half.x * s, y: c.y - o.half.y * s, width: o.half.x * 2 * s,
                                       height: o.half.y * 2 * s))
            }
        }
        ctx.fill(clutter, with: .color(KitchenPalette.contact.color.opacity(0.35)))
        if let zone = view.zone {
            let c = arena.center * s, r = zone * s
            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                       with: .color(KitchenPalette.tomato.color.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        }
        if let camera = client.camera, let screenSize = client.cameraScreen {
            let r = camera.visibleRect(screen: screenSize)
            let rect = CGRect(x: r.min.x * s, y: r.min.y * s, width: (r.max.x - r.min.x) * s, height: (r.max.y - r.min.y) * s)
            ctx.stroke(Path(roundedRect: rect, cornerRadius: 2), with: .color(KitchenPalette.contact.color.opacity(0.55)),
                       lineWidth: 1)
        }
        for f in view.fighters where f.alive && (f.id == me || !f.isHidden) {
            let p = f.position * s
            if f.id == me {
                // A chalk disc with an ink rim (chalk alone vanishes on the linen cloth).
                let disc = CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)
                ctx.fill(Path(ellipseIn: disc), with: .color(KitchenPalette.chalk.color))
                ctx.stroke(Path(ellipseIn: disc), with: .color(DuelPalette.tableInk.color.opacity(0.8)), lineWidth: 1)
            }
            if let mark = ctx.resolveSymbol(id: f.id) {
                ctx.draw(mark, at: p.cgPoint, anchor: .center)
            }
        }
    }
}

/// A player's avatar (with their shape mark, so colour is never the only cue) and a pip per round win needed.
struct ScoreChip: View {
    let fighter: PerkDuel.FighterView
    let player: PlayerInfo?
    let winsToTake: Int
    let isMe: Bool

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs + 1) {
            if let player {
                PlayerAvatarView(player: player, size: 24)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 24)
                    .opacity(fighter.alive ? 1 : 0.45)
                    .overlay {
                        if isMe {
                            Circle().strokeBorder(DuelPalette.playerMarkColor(index: player.colorIndex), lineWidth: 2)
                                .padding(-3)
                        }
                    }
            }
            WinPips(wins: fighter.wins, target: winsToTake,
                    color: player.map { DuelPalette.playerMarkColor(index: $0.colorIndex) } ?? AppTheme.Ink.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(isMe ? "You" : (player?.name ?? "Player")): \(fighter.wins) of \(winsToTake) round wins"))
    }
}

/// Dots toward the win target: a filled dot per win in the player's mark colour, a hollow ink ring per win still
/// needed (readable on light and dark glass, and not by colour alone).
struct WinPips: View {
    let wins: Int
    let target: Int
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<max(target, 1), id: \.self) { i in
                Circle()
                    .fill(i < wins ? color : Color.clear)
                    .overlay {
                        if i >= wins { Circle().strokeBorder(AppTheme.Ink.secondary, lineWidth: 1.25) }
                    }
                    .frame(width: size, height: size)
            }
        }
        .animation(AppTheme.Motion.setDown, value: wins)
    }
}

/// My health (and soap bubbles) as a compact solid chip.
struct HealthChip: View {
    let hp: Int
    let maxHP: Int
    let shields: Int

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            Image(systemName: "heart.fill")
                .foregroundStyle(AppTheme.Accent.tomato)
            Text("\(hp)")
                .textRole(.hudNumeral)
                .contentTransition(.numericText(value: Double(hp)))
            if shields > 0 {
                Image(systemName: "circle.circle")
                    .foregroundStyle(DuelPalette.bubble.color)
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudSolid()
        .animation(AppTheme.Motion.state, value: hp)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Health \(hp) of \(maxHP)"))
    }
}
#endif
