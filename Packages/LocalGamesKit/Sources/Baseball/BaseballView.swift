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
/// app's Leave capsule), who is up (top centre), the umpire's call in the middle, notes on the pitch and the swing
/// at the bottom, and my controls: the spoon-ring pad and swing dial when I bat, the pitch picker, aim pad and
/// wind-up gauge when I pitch.
struct SpoonBallView: View {
    let context: GameViewContext<Baseball>
    @State private var client: BaseballClient
    private let clock = SystemClock()
    /// Haptic triggers.
    @State private var contacts = 0
    @State private var whiffs = 0
    @State private var thrown = 0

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
                BattingControls(client: client, clock: clock, isLive: view.phase == .pitch,
                                onPress: { client.beginCharge(at: clock.now()) },
                                onRelease: releaseSwing,
                                onAccessibleSwing: { send(client.swing(power: 0.6, at: clock.now())) })
                    .transition(.opacity)
            } else if client.isPitching && view.phase == .aim {
                PitchingControls(client: client, clock: clock, aimSeconds: view.phaseSeconds,
                                 onPress: { client.beginWindUp(at: clock.now()) },
                                 onRelease: throwPitch,
                                 onAccessibleThrow: accessibleThrow)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(SpoonBallScene.backdrop)
        .gameOrientation(.landscape)
        .animation(.smooth(duration: 0.3), value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, at: clock.now())
            client.resetAimIfNeeded()
        }
        .task {
            // A pitch I let go by: tell the host as soon as it has passed on my screen. A wind-up held to the top
            // boils over and throws itself.
            while !Task.isCancelled {
                if let take = client.takeIfPassed(at: clock.now()) { context.send(take) }
                if let wild = client.throwIfBoiledOver(at: clock.now()) {
                    context.send(wild)
                    thrown += 1
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        // Ball contact is a light tap (heavy is kept for big moments); a miss is softer still.
        .sensoryFeedback(.impact(weight: .light, intensity: 1), trigger: contacts)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.4), trigger: whiffs)
        .sensoryFeedback(.selection, trigger: client.isBatting && view.phase == .pitch ? view.pitchNumber : 0)
        .sensoryFeedback(.impact(weight: .medium), trigger: thrown)
    }

    private func releaseSwing() {
        send(client.releaseSwing(at: clock.now()))
    }

    private func send(_ action: Baseball.Action?) {
        guard let action else { return }
        context.send(action)
        if case .swing = action {
            if client.myContact != nil { contacts += 1 } else { whiffs += 1 }
        }
    }

    private func throwPitch() {
        guard let action = client.throwPitch(at: clock.now()) else { return }
        context.send(action)
        thrown += 1
    }

    /// VoiceOver: a Good release on the current target.
    private func accessibleThrow() {
        guard client.isPitching, context.publicView.phase == .aim, let target = client.aimTarget else { return }
        let kind = client.pitchKind
        context.send(.pitch(BaseballClient.aim(kind: kind, target: target,
                                               release: kind.sweetSpot + (kind.perfectBand + kind.goodBand) / 2)))
        thrown += 1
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

/// Team colours and marks for 2D overlays (they match the figurines on the field): Tomatoes and Basils from
/// `TeamColor.spoonBall`. Text never sits in a team colour; the team shows as its mark in the deep colour.
enum SpoonBallColors {
    static func style(_ team: Int) -> TeamStyle { TeamColor.spoonBall[min(max(team, 0), 1)] }
    /// The deep team colour (fills, marks).
    static func team(_ index: Int) -> Color { style(index).deep.color }
}

/// A team's mark (circle for Tomatoes, leaf for Basils) in its deep colour: the non-colour team cue.
struct TeamMark: View {
    let team: Int
    var size: CGFloat = 12

    var body: some View {
        Image(systemName: SpoonBallColors.style(team).markSymbol)
            .font(.system(size: size * 0.62, weight: .bold))
            .foregroundStyle(SpoonBallColors.team(team))
            .frame(width: size, height: size)
            .background(KitchenPalette.chalk.color, in: .circle)
            .accessibilityHidden(true)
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
                HStack(alignment: .top, spacing: AppTheme.Spacing.s) {
                    Spacer(minLength: GameChrome.landscapeCorner.width)
                    UpNextPill(view: view, me: me, players: players)
                    Spacer(minLength: AppTheme.Spacing.s)
                    Scoreboard(view: view)
                }
                Spacer()
            }
            .padding(.top, 6)
            .padding(.horizontal, AppTheme.Spacing.s)

            VStack {
                SwingAndPitchNotes(view: view, client: client, clock: clock, me: me)
                Spacer()
            }
            .padding(.top, 64)

            switch view.phase {
            case .play:
                CallBanner(view: view, client: client, clock: clock, me: me)
            case .switchSides:
                SwitchSidesCard(view: view, me: me, players: players)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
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
        HStack(spacing: AppTheme.Spacing.s) {
            if let batter = view.batter, let player = players.first(where: { $0.id == batter }) {
                role(player, label: batter == me ? "Your swing" : "At bat", team: view.battingTeam)
            }
            Text("vs")
                .textRole(.eyebrow)
            if let pitcher = view.pitcher, let player = players.first(where: { $0.id == pitcher }) {
                role(player, label: pitcher == me ? "Your pitch" : "Pitching", team: view.pitchingTeam)
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, 6)
        .hudGlass()
        .animation(AppTheme.Motion.state, value: view.batter)
        .animation(AppTheme.Motion.state, value: view.pitcher)
    }

    private func role(_ player: PlayerInfo, label: String, team: Int) -> some View {
        HStack(spacing: 6) {
            PlayerAvatarView(player: player, size: 30, isHighlighted: player.id == me)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(player.id == me ? "You" : player.name)
                    .font(.subheadline.weight(.bold))
                    .fontDesign(.rounded)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    TeamMark(team: team, size: 11)
                    Text(label)
                        .textRole(.hudCaption)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
        }
    }
}

/// Runs, inning, count and runners at a glance.
private struct Scoreboard: View {
    let view: Baseball.PublicView

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(0..<2, id: \.self) { team in
                    HStack(spacing: 6) {
                        TeamMark(team: team, size: 14)
                        Text(Baseball.teamNames[team])
                            .textRole(.hudCaption)
                            .frame(width: 62, alignment: .leading)
                        Text("\(view.runs[team])")
                            .font(.headline.weight(.heavy).monospacedDigit())
                            .fontDesign(.rounded)
                            .contentTransition(.numericText())
                        // At bat: a butter dot (the current-turn colour).
                        Circle()
                            .fill(AppTheme.Accent.butter)
                            .overlay { Circle().strokeBorder(AppTheme.Ink.primary.opacity(0.25), lineWidth: 0.5) }
                            .frame(width: 7, height: 7)
                            .opacity(view.battingTeam == team && !view.finished ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
            }
            VStack(spacing: 2) {
                HStack(spacing: 2) {
                    Image(systemName: view.half == 0 ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                    Text("\(view.inning)")
                        .font(.headline.weight(.heavy).monospacedDigit())
                        .fontDesign(.rounded)
                }
                BasesDiamond(bases: view.bases)
                    .frame(width: 30, height: 22)
            }
            VStack(alignment: .leading, spacing: 3) {
                CountDots(label: "B", filled: view.balls, total: Baseball.ballsForWalk - 1, color: AppTheme.Accent.sage)
                CountDots(label: "S", filled: view.strikes, total: Baseball.strikesForOut - 1,
                          color: AppTheme.Accent.butter)
                CountDots(label: "O", filled: view.outs, total: Baseball.outsPerHalf - 1, color: AppTheme.Accent.tomato)
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .animation(AppTheme.Motion.state, value: view.runs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(Baseball.teamNames[0]) \(view.runs[0]), \(Baseball.teamNames[1]) \(view.runs[1]), "
                                 + (view.finished ? "" : "\(Baseball.teamNames[view.battingTeam]) at bat, ")
                                 + "inning \(view.inning), \(view.balls) and \(view.strikes), \(view.outs) out"))
    }
}

/// A count row: its letter, then filled dots (with a hairline so butter reads on light glass).
private struct CountDots: View {
    let label: String
    let filled: Int
    let total: Int
    let color: Color

    var body: some View {
        HStack(spacing: 3) {
            Text(label)
                .font(.caption2.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 10)
            ForEach(0..<total, id: \.self) { i in
                Circle()
                    .fill(i < filled ? color : AppTheme.Surface.oat)
                    .overlay { Circle().strokeBorder(AppTheme.Line.hairline, lineWidth: 1) }
                    .frame(width: 8, height: 8)
            }
        }
        .animation(AppTheme.Motion.state, value: filled)
    }
}

/// Three little bases: butter when a runner is on, oat when empty.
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
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(on ? AppTheme.Accent.butter : AppTheme.Surface.oat)
                    .overlay {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .strokeBorder(on ? AppTheme.Ink.primary.opacity(0.35) : AppTheme.Line.hairline, lineWidth: 1)
                    }
                    .frame(width: s * 0.72, height: s * 0.72)
                    .rotationEffect(.degrees(45))
                    .position(center)
            }
        }
        .animation(AppTheme.Motion.state, value: bases)
    }
}

/// The call, set down in the middle: big ink letters with a chalk edge, and a small capsule (team or accent fill)
/// for the count or the runs. A ball in play waits until it lands (or is caught) to say what it was.
private struct CallBanner: View {
    let view: Baseball.PublicView
    let client: BaseballClient
    let clock: SystemClock
    let me: PlayerID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
            let t = client.playTime(at: clock.now())
            let (text, sub, fill) = content
            let reveal = revealTime
            if t >= reveal, !text.isEmpty {
                let pop = min(1, (t - reveal) / 0.22)
                VStack(spacing: AppTheme.Spacing.xs) {
                    ChalkEdgedText(text: text, size: isBig ? 60 : 44)
                    if let sub {
                        Text(sub)
                            .textRole(.cardTitle)
                            .foregroundStyle(DesignTokens.label(on: fill).color)
                            .padding(.horizontal, AppTheme.Spacing.s)
                            .padding(.vertical, AppTheme.Spacing.xxs)
                            .background(fill.color, in: .capsule)
                            .elevation(.contact)
                    }
                }
                .scaleEffect(reduceMotion ? 1 : Self.setDown(pop))
                .opacity(pop)
                .allowsHitTesting(false)
            }
        }
    }

    /// A set-down curve: rises to 1 with one small overshoot.
    private static func setDown(_ p: Double) -> Double {
        let c = 1.6
        let x = p - 1
        return 0.82 + 0.18 * (1 + (c + 1) * x * x * x + c * x * x)
    }

    private var isBig: Bool { view.hit?.kind == .homeRun || view.call == .strikeout || view.call == .walk }

    /// Seconds after the play arrived before the banner shows.
    private var revealTime: Double {
        guard let hit = view.hit else { return 0.25 }
        return hit.kind.isHit ? max(0.5, min(hit.hang, hit.fieldTime)) : max(0.5, hit.hang > 0 ? hit.hang : hit.fieldTime)
    }

    private var content: (String, String?, HexColor) {
        let batting = SpoonBallColors.style(view.battingTeam).deep
        let pitching = SpoonBallColors.style(view.pitchingTeam).deep
        var quality: String?
        if let contact = view.contact {
            if contact >= 90 { quality = "Sweet spot" } else if contact >= 70 { quality = "Solid contact" }
        }
        let count = "\(view.balls) and \(view.strikes)"
        switch view.call {
        case .ball: return ("Ball", count, DesignTokens.Accent.sage.light)
        case .strike: return ("Strike", count, pitching)
        case .whiff: return ("Swing and a miss", count, pitching)
        case .foul: return ("Foul ball", count, DesignTokens.Accent.terracotta.light)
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

/// Short notes under the top pill: how the pitch came out of the wind-up (from the throw on, for everyone; the
/// pitcher sees it at once) and, after a swing, how it was timed and where the spoon was (at once on the batter's
/// phone, for everyone once the call is in).
private struct SwingAndPitchNotes: View {
    let view: Baseball.PublicView
    let client: BaseballClient
    let clock: SystemClock
    let me: PlayerID

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            if let pitch = view.pitch, let grade = pitch.grade, view.phase == .pitch || view.phase == .play {
                Note(icon: pitch.kind.symbol, text: "\(pitch.kind.title): \(grade.title)", fill: fill(for: grade))
            }
            if let report {
                Note(icon: report.hit ? "checkmark.circle.fill" : "xmark.circle.fill", text: report.line,
                     fill: report.timing.isOnTime && report.spot == .onIt ? DesignTokens.Accent.sage.light : nil)
            }
        }
        .animation(AppTheme.Motion.state, value: view.pitch?.number)
        .animation(AppTheme.Motion.state, value: report)
        .allowsHitTesting(false)
    }

    private var report: Baseball.SwingReport? {
        if view.batter == me, view.phase == .pitch || view.phase == .play, let mine = client.myReport { return mine }
        guard view.phase == .play, let pitch = view.pitch, let swing = view.swing else { return nil }
        return Baseball.swingReport(pitch: pitch, swing: swing)
    }

    /// Perfect is sage, Good butter, a miss plain glass (the words carry it too).
    private func fill(for grade: Baseball.PitchGrade) -> HexColor? {
        switch grade {
        case .perfect: return DesignTokens.Accent.sage.light
        case .good: return DesignTokens.Accent.butter.light
        case .hanging, .wild: return nil
        }
    }

    private struct Note: View {
        let icon: String
        let text: String
        let fill: HexColor?

        var body: some View {
            let label = Label(text, systemImage: icon)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, 6)
            Group {
                if let fill {
                    label
                        .foregroundStyle(DesignTokens.label(on: fill).color)
                        .background(fill.color, in: .capsule)
                        .elevation(.contact)
                } else {
                    label
                        .foregroundStyle(AppTheme.Ink.primary)
                        .hudGlass()
                }
            }
            .frame(maxWidth: 300)
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }
}

/// Heavy rounded ink with a 1 pt chalk edge and a warm shadow (the countdown look, at any size), so it reads over
/// the cloth, the board and the sky.
private struct ChalkEdgedText: View {
    let text: String
    let size: CGFloat

    var body: some View {
        let font = Font.system(size: size, weight: .heavy, design: .rounded)
        ZStack {
            ForEach(0..<8, id: \.self) { k in
                let a = Double(k) * .pi / 4
                Text(text).font(font).foregroundStyle(KitchenPalette.chalk.color)
                    .offset(x: 1.5 * cos(a), y: 1.5 * sin(a))
            }
            Text(text).font(font).foregroundStyle(AppTheme.Ink.onFill)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .compositingGroup()
        .shadow(color: AppTheme.Shadow.warm.opacity(0.4), radius: 4, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}

/// Between half-innings: who bats now, with the line score, on a cream card.
private struct SwitchSidesCard: View {
    let view: Baseball.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        VStack(spacing: AppTheme.Spacing.s) {
            Text("Switch sides")
                .textRole(.display)
                .foregroundStyle(AppTheme.Ink.primary)
            HStack(spacing: AppTheme.Spacing.xs) {
                TeamMark(team: view.battingTeam, size: 18)
                Text("\(Baseball.teamNames[view.battingTeam]) bat")
                    .textRole(.cardTitle)
                if let mine = view.team(of: me) {
                    Text(mine == view.battingTeam ? "Your turn to swing" : "Your turn to pitch")
                        .textRole(.secondary)
                }
            }
            .foregroundStyle(AppTheme.Ink.primary)
            LineScore(view: view)
        }
        .padding(AppTheme.Spacing.l)
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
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
                    Text("\(i)").textRole(.badge).foregroundStyle(AppTheme.Ink.secondary)
                }
                Text("R").textRole(.badge).foregroundStyle(AppTheme.Ink.secondary)
            }
            ForEach(0..<2, id: \.self) { team in
                GridRow {
                    HStack(spacing: 4) {
                        TeamMark(team: team, size: 12)
                        Text(Baseball.teamNames[team]).textRole(.badge)
                    }
                    .gridColumnAlignment(.leading)
                    ForEach(1...innings, id: \.self) { i in
                        let index = 2 * (i - 1) + team
                        Text(index < view.line.count ? "\(view.line[index])" : "-")
                            .font(.callout.monospacedDigit())
                            .fontDesign(.rounded)
                    }
                    Text("\(view.runs[team])")
                        .font(.callout.weight(.heavy).monospacedDigit())
                        .fontDesign(.rounded)
                }
            }
        }
        .foregroundStyle(AppTheme.Ink.primary)
    }
}
#endif
