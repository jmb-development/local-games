import GameCore
import AppUI
import RealtimeKit

extension Baseball: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Baseball>) -> some View {
        // One view (and one client, whose arrival clock belongs to this match) per match.
        SpoonBallView(context: context)
            .id(ObjectIdentifier(context))
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The whole match in landscape: the 3D tabletop diamond full-bleed, the scoreboard (top-trailing, clear of the
/// app's Leave capsule), who is up (top centre), the umpire's call in the middle, and my controls: the spoon slider
/// and swing pad when I bat, the pitch picker and aim pad when I pitch.
struct SpoonBallView: View {
    let context: GameViewContext<Baseball>
    @State private var client: BaseballClient
    private let clock = SystemClock()
    /// Haptic triggers.
    @State private var contacts = 0
    @State private var whiffs = 0

    init(context: GameViewContext<Baseball>) {
        self.context = context
        _client = State(initialValue: BaseballClient(me: context.me))
    }

    var body: some View {
        let view = context.publicView
        ZStack {
            BaseballWorld3DView(client: client, clock: clock, players: context.players)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(Text(accessibilitySummary(view)))

            SpoonBallHUD(view: view, client: client, clock: clock, me: context.me, players: context.players)

            if client.isBatting && (view.phase == .aim || view.phase == .pitch) {
                BattingControls(client: client, isLive: view.phase == .pitch, onSwing: swing)
                    .transition(.opacity)
            } else if client.isPitching && view.phase == .aim {
                PitchingControls(client: client, clock: clock, aimSeconds: view.phaseSeconds, onThrow: throwPitch)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(SpoonBallScene.Palette.backdrop)
        .gameOrientation(.landscape)
        .animation(.smooth(duration: 0.3), value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, at: clock.now())
            client.resetAimIfNeeded()
        }
        .task {
            // A pitch I let go by: tell the host as soon as it has passed on my screen.
            while !Task.isCancelled {
                if let take = client.takeIfPassed(at: clock.now()) { context.send(take) }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        .sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: contacts)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: whiffs)
        .sensoryFeedback(.selection, trigger: client.isBatting && view.phase == .pitch ? view.pitchNumber : 0)
    }

    private func swing(length: Double, duration: Double) {
        guard let action = client.swing(length: length, duration: duration, at: clock.now()) else { return }
        context.send(action)
        if client.myContact != nil { contacts += 1 } else { whiffs += 1 }
    }

    private func throwPitch() {
        guard let action = client.throwPitch(at: clock.now()) else { return }
        context.send(action)
    }

    private func accessibilitySummary(_ view: Baseball.PublicView) -> String {
        let halfName = view.half == 0 ? "Top" : "Bottom"
        var parts = ["\(halfName) of inning \(view.inning)",
                     "\(Baseball.teamNames[0]) \(view.runs[0]), \(Baseball.teamNames[1]) \(view.runs[1])",
                     "\(view.balls) balls, \(view.strikes) strikes, \(view.outs) outs"]
        if let batter = view.batter { parts.append("\(context.name(batter)) at bat") }
        if let pitcher = view.pitcher { parts.append("\(context.name(pitcher)) pitching") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - HUD

/// Team colours for 2D overlays (they match the figures on the field).
enum SpoonBallColors {
    static func team(_ index: Int) -> Color {
        index == 0 ? Color(red: 0.93, green: 0.36, blue: 0.18) : Color(red: 0.16, green: 0.56, blue: 0.34)
    }
}

struct SpoonBallHUD: View {
    let view: Baseball.PublicView
    let client: BaseballClient
    let clock: SystemClock
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        ZStack {
            VStack {
                HStack(alignment: .top, spacing: 12) {
                    Spacer(minLength: GameChrome.landscapeCorner.width)
                    UpNextPill(view: view, me: me, players: players)
                    Spacer(minLength: 12)
                    Scoreboard(view: view)
                }
                Spacer()
            }
            .padding(.top, 6)
            .padding(.horizontal, 12)

            switch view.phase {
            case .play:
                CallBanner(view: view, client: client, clock: clock, me: me)
            case .switchSides:
                SwitchSidesCard(view: view, me: me, players: players)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            default:
                EmptyView()
            }
        }
    }
}

/// Who is batting and who is pitching, with my role called out.
private struct UpNextPill: View {
    let view: Baseball.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        HStack(spacing: 10) {
            if let batter = view.batter, let player = players.first(where: { $0.id == batter }) {
                role(player, label: batter == me ? "Your swing" : "At bat", team: view.battingTeam)
            }
            Text("vs")
                .font(.caption.weight(.heavy))
                .foregroundStyle(.secondary)
            if let pitcher = view.pitcher, let player = players.first(where: { $0.id == pitcher }) {
                role(player, label: pitcher == me ? "Your pitch" : "Pitching", team: view.pitchingTeam)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
        .animation(.smooth, value: view.batter)
        .animation(.smooth, value: view.pitcher)
    }

    private func role(_ player: PlayerInfo, label: String, team: Int) -> some View {
        HStack(spacing: 6) {
            PlayerAvatarView(player: player, size: 30, isHighlighted: player.id == me)
            VStack(alignment: .leading, spacing: 0) {
                Text(player.id == me ? "You" : player.name)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SpoonBallColors.team(team))
            }
        }
        .fontDesign(.rounded)
    }
}

/// Runs, inning, count and runners at a glance.
private struct Scoreboard: View {
    let view: Baseball.PublicView

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(0..<2, id: \.self) { team in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(SpoonBallColors.team(team))
                            .frame(width: 10, height: 10)
                        Text(Baseball.teamNames[team])
                            .font(.caption.weight(.bold))
                            .frame(width: 62, alignment: .leading)
                        Text("\(view.runs[team])")
                            .font(.headline.weight(.heavy).monospacedDigit())
                            .contentTransition(.numericText())
                        if view.battingTeam == team && !view.finished {
                            Image(systemName: "fork.knife")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(SpoonBallColors.team(team))
                                .accessibilityLabel(Text("at bat"))
                        }
                    }
                }
            }
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    Image(systemName: view.half == 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text("\(view.inning)")
                        .font(.headline.weight(.heavy).monospacedDigit())
                }
                BasesDiamond(bases: view.bases)
                    .frame(width: 30, height: 22)
            }
            VStack(alignment: .leading, spacing: 3) {
                CountDots(label: "B", filled: view.balls, total: Baseball.ballsForWalk - 1, color: Color(paletteIndex: 2))
                CountDots(label: "S", filled: view.strikes, total: Baseball.strikesForOut - 1, color: Color(paletteIndex: 3))
                CountDots(label: "O", filled: view.outs, total: Baseball.outsPerHalf - 1, color: Color(paletteIndex: 0))
            }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .animation(.snappy, value: view.runs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(Baseball.teamNames[0]) \(view.runs[0]), \(Baseball.teamNames[1]) \(view.runs[1]), "
                                 + "inning \(view.inning), \(view.balls) and \(view.strikes), \(view.outs) out"))
    }
}

private struct CountDots: View {
    let label: String
    let filled: Int
    let total: Int
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption2.weight(.heavy))
                .frame(width: 10)
            ForEach(0..<total, id: \.self) { i in
                Circle()
                    .fill(i < filled ? color : Color.secondary.opacity(0.25))
                    .frame(width: 8, height: 8)
            }
        }
    }
}

/// Three little bases: filled when a runner is on.
private struct BasesDiamond: View {
    let bases: Int

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let s: CGFloat = min(w, h) * 0.42
            ForEach(1...3, id: \.self) { base in
                let on = bases & (1 << (base - 1)) != 0
                let center: CGPoint = base == 1 ? CGPoint(x: w - s / 2 - 1, y: h - s / 2 - 1)
                    : base == 2 ? CGPoint(x: w / 2, y: s / 2 + 1) : CGPoint(x: s / 2 + 1, y: h - s / 2 - 1)
                RoundedRectangle(cornerRadius: 2)
                    .fill(on ? Color(paletteIndex: 3) : Color.secondary.opacity(0.25))
                    .frame(width: s * 0.72, height: s * 0.72)
                    .rotationEffect(.degrees(45))
                    .position(center)
            }
        }
        .animation(.snappy, value: bases)
    }
}

/// The call in big friendly letters. A ball in play waits until it lands (or is caught) to say what it was.
private struct CallBanner: View {
    let view: Baseball.PublicView
    let client: BaseballClient
    let clock: SystemClock
    let me: PlayerID

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let t = client.playTime(at: clock.now())
            let (text, sub, color) = content
            let reveal = revealTime
            if t >= reveal, !text.isEmpty {
                let pop = min(1, (t - reveal) / 0.18)
                VStack(spacing: 4) {
                    Text(text)
                        .font(.system(size: isBig ? 64 : 46, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: color.opacity(0.9), radius: 0, x: 0, y: 4)
                        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    if let sub {
                        Text(sub)
                            .font(.headline.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(color, in: .capsule)
                    }
                }
                .scaleEffect(0.6 + 0.4 * pop + (isBig ? 0.08 * sin(t * 8) : 0))
                .opacity(pop)
                .allowsHitTesting(false)
            }
        }
    }

    private var isBig: Bool { view.hit?.kind == .homeRun || view.call == .strikeout || view.call == .walk }

    /// Seconds after the play arrived before the banner shows.
    private var revealTime: Double {
        guard let hit = view.hit else { return 0.25 }
        return hit.kind.isHit ? max(0.5, min(hit.hang, hit.fieldTime)) : max(0.5, hit.hang > 0 ? hit.hang : hit.fieldTime)
    }

    private var content: (String, String?, Color) {
        let batting = SpoonBallColors.team(view.battingTeam)
        let pitching = SpoonBallColors.team(view.pitchingTeam)
        var quality: String?
        if let contact = view.contact {
            if contact >= 90 { quality = "Sweet spot!" } else if contact >= 70 { quality = "Solid contact" }
        }
        switch view.call {
        case .ball: return ("Ball", "\(view.balls) and \(view.strikes)", Color(paletteIndex: 2))
        case .strike: return ("Strike", "\(view.balls) and \(view.strikes)", pitching)
        case .whiff: return ("Swing and a miss", "\(view.balls) and \(view.strikes)", pitching)
        case .foul: return ("Foul ball", "\(view.balls) and \(view.strikes)", Color(paletteIndex: 5))
        case .walk: return ("Walk", "Take your base", batting)
        case .strikeout: return ("Strikeout", nil, pitching)
        case .inPlay:
            guard let hit = view.hit else { return ("", nil, batting) }
            var sub = quality
            if hit.runs > 0 { sub = hit.runs == 1 ? "1 run scores" : "\(hit.runs) runs score" }
            return (hit.kind.title, sub, hit.kind.isHit ? batting : pitching)
        case nil: return ("", nil, batting)
        }
    }
}

/// Between half-innings: who bats now, with the line score.
private struct SwitchSidesCard: View {
    let view: Baseball.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        VStack(spacing: 10) {
            Text("Switch sides")
                .font(.title.weight(.black))
            HStack(spacing: 8) {
                Circle().fill(SpoonBallColors.team(view.battingTeam)).frame(width: 14, height: 14)
                Text("\(Baseball.teamNames[view.battingTeam]) bat")
                    .font(.headline.weight(.bold))
                if view.team(of: me) == view.battingTeam {
                    Text("Your turn to swing")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                } else if view.team(of: me) != nil {
                    Text("Your turn to pitch")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            LineScore(view: view)
        }
        .fontDesign(.rounded)
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
    }
}

private struct LineScore: View {
    let view: Baseball.PublicView

    var body: some View {
        let innings = max(Baseball.innings, (view.line.count + 1) / 2)
        Grid(horizontalSpacing: 10, verticalSpacing: 4) {
            GridRow {
                Text("")
                ForEach(1...innings, id: \.self) { i in
                    Text("\(i)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                Text("R").font(.caption.weight(.heavy))
            }
            ForEach(0..<2, id: \.self) { team in
                GridRow {
                    Text(Baseball.teamNames[team])
                        .font(.caption.weight(.bold))
                        .foregroundStyle(SpoonBallColors.team(team))
                        .gridColumnAlignment(.leading)
                    ForEach(1...innings, id: \.self) { i in
                        let index = 2 * (i - 1) + team
                        Text(index < view.line.count ? "\(view.line[index])" : "-")
                            .font(.callout.monospacedDigit())
                    }
                    Text("\(view.runs[team])")
                        .font(.callout.weight(.heavy).monospacedDigit())
                }
            }
        }
    }
}
#endif
