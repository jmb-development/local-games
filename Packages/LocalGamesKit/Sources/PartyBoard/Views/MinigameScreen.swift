#if os(iOS)
import GameCore
import RealityKit
import RealtimeKit
import SwiftUI
import AppUI

/// A minigame, from its card to its results: the arena fills the screen the whole time, with what to do and the 3-2-1 over
/// it first, then the clock, everyone's count and the controls, then who won what.
struct MinigameScreen: View {
    let context: GameViewContext<PartyBoard>
    let panel: PartyBoard.MiniPanel
    @State private var scene = ArenaScene()
    @State private var sceneFrame: CGRect = .zero
    @State private var topFrame: CGRect = .zero

    /// The lower part of the screen the thumbs have.
    private static let controls: CGFloat = 220

    var body: some View {
        let view = context.publicView
        let isPlaying = view.phase == .miniPlay
        ZStack {
            ArenaView(scene: scene, panel: panel, phase: view.phase, players: context.players, me: context.me, frame: frame)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { sceneFrame = $0 }
                .ignoresSafeArea()
            VStack(spacing: 0) {
                VStack(spacing: BoardHUD.gap) {
                    MiniHeader(kind: panel.kind, secs: isPlaying ? view.secs : nil)
                    if panel.kind != .noodleTug || panel.teams != nil {
                        MiniStrip(panel: panel, players: context.players, me: context.me)
                    }
                }
                .padding(.top, BoardHUD.topPadding)
                .padding(.horizontal, AppTheme.Spacing.s)
                .frame(maxWidth: BoardHUD.maxWidth)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { topFrame = $0 }
                Spacer(minLength: 0)
                Group {
                    switch view.phase {
                    case .miniIntro:
                        MiniIntroCard(kind: panel.kind, isTeams: panel.teams != nil, isSolo: isSolo(panel), secs: view.secs ?? 0)
                    case .miniResults:
                        MiniResultsCard(panel: panel, players: context.players, me: context.me)
                    default:
                        MiniControls(context: context, panel: panel, scene: scene).frame(height: Self.controls)
                    }
                }
                .frame(maxWidth: BoardHUD.maxWidth)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.bottom, AppTheme.Spacing.xs)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: view.phase)
        .toolbarBackground(AppTheme.Surface.base, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
    }

    /// Everyone is against me.
    private func isSolo(_ panel: PartyBoard.MiniPanel) -> Bool { if case let .rollingPin(v)? = panel.view { v.solo == context.me } else { false } }

    /// The same all the way through, so the arena never moves under the players as cards come and go.
    private var frame: StageFrame {
        guard sceneFrame.height > 0 else { return StageFrame(width: 390, height: 844, top: 170, bottom: 230) }
        let top = topFrame.height > 0 ? topFrame.maxY - sceneFrame.minY : 170
        return StageFrame(width: Double(sceneFrame.width.rounded()), height: Double(sceneFrame.height.rounded()),
                          top: Double(top.rounded()), bottom: Double(Self.controls))
    }
}

/// The RealityView an `ArenaScene` draws in.
private struct ArenaView: View {
    let scene: ArenaScene
    let panel: PartyBoard.MiniPanel
    let phase: PartyBoard.Phase
    let players: [PlayerInfo]
    let me: PlayerID
    let frame: StageFrame
    @State private var isUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Moment: Equatable {
        var panel: PartyBoard.MiniPanel
        var phase: PartyBoard.Phase
    }

    var body: some View {
        let scene = self.scene, players = self.players, kind = panel.kind, up = $isUp
        RealityView { content in
            content.camera = .virtual
            await TinyPersonLook.prewarm(StagePerson.requests(players))
            scene.setUp(kind)
            content.add(scene.root)
            // The binding alone: this view holds the scene, and the scene mustn't hold the view.
            scene.onUp = { up.wrappedValue = true }
            scene.subscription?.cancel()
            // Weak: the scene owns the subscription.
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated { scene?.update(delta: delta) }
            }
        }
        .onChange(of: players, initial: true) { _, new in scene.players = new }
        .onChange(of: me, initial: true) { _, new in scene.me = new }
        .onChange(of: Moment(panel: panel, phase: phase), initial: true) { _, new in scene.apply(new.panel, phase: new.phase) }
        .onChange(of: frame, initial: true) { _, new in scene.set(new) }
        .onChange(of: reduceMotion, initial: true) { _, new in scene.calm = new }
        .overlay { StageCover(title: kind.title, symbol: kind.symbol, isUp: isUp) }
        .accessibilityElement()
        .accessibilityLabel(Text(kind.title))
    }
}

// MARK: - The top

private struct MiniHeader: View {
    let kind: MinigameKind
    let secs: Int?

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: kind.symbol).font(.title3.weight(.bold)).foregroundStyle(Color(buttonPaletteIndex: kind.paletteIndex))
            Text(kind.title).textRole(.cardTitle).lineLimit(1)
            Spacer(minLength: 0)
            if let secs { SecondsChip(seconds: secs) }
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.s)
        .frame(minHeight: 44)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
    }
}

/// Everyone's count (crumbs, hearts), or the two teams.
private struct MiniStrip: View {
    let panel: PartyBoard.MiniPanel
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let frame = panel.view.flatMap(MiniFrame.init)
        HStack(spacing: AppTheme.Spacing.xs) {
            if case let .kickOff(v)? = panel.view {
                // My side on the left, like it is nearest on the board.
                let near = v.team(of: me) ?? 0
                side(v, near, frame)
                Text("\(v.score[near]) – \(v.score[1 - near])")
                    .font(.title2.weight(.black)).monospacedDigit().contentTransition(.numericText()).fixedSize()
                    .animation(.snappy, value: v.score)
                    .accessibilityLabel(Text("\(v.score[near]) to \(v.score[1 - near])"))
                side(v, 1 - near, frame)
            } else if let teams = panel.teams {
                ForEach(Array(teams.enumerated()), id: \.offset) { k, team in
                    HStack(spacing: 4) {
                        ForEach(team, id: \.self) { id in cell(id, frame?.body(id)) }
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background((k == 0 ? DesignTokens.Accent.tomato : DesignTokens.Accent.duckEgg).light.color.opacity(0.35), in: .rect(cornerRadius: AppTheme.Radius.small))
                    if k == 0 { Text("vs").font(.caption.weight(.heavy)).foregroundStyle(AppTheme.Ink.secondary) }
                }
            } else {
                ForEach(frame?.bodies ?? [], id: \.id) { body in cell(body.id, body).frame(maxWidth: .infinity) }
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(AppTheme.Spacing.xxs)
        .frame(maxWidth: .infinity)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
    }

    private var mostHearts: Int { if case let .rollingPin(v)? = panel.view { v.most } else { PeaDodge.lives } }

    private func side(_ v: KickOff.View, _ team: Int, _ frame: MiniFrame?) -> some View {
        HStack(spacing: 4) {
            ForEach(v.teams[team], id: \.self) { id in cell(id, frame?.body(id)) }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 36)
        .background((team == 0 ? DesignTokens.Accent.tomato : DesignTokens.Accent.duckEgg).light.color.opacity(0.35), in: .rect(cornerRadius: AppTheme.Radius.small))
    }

    private func cell(_ id: PlayerID, _ body: MiniFrame.Body?) -> some View {
        let player = partyPlayer(id, in: players), isOut = body.map { $0.out && ($0.count ?? 0) <= 0 } ?? false
        // One over the other when the table is full.
        let layout = players.count > 4 || panel.kind == .rollingPin ? AnyLayout(VStackLayout(spacing: 1)) : AnyLayout(HStackLayout(spacing: 3))
        return layout {
            PlayerAvatarView(player: player, size: 28, isHighlighted: id == me)
                .saturation(isOut ? 0.1 : 1)
                .opacity(isOut ? 0.5 : 1)
            if panel.kind == .cakeClimb {
                if let body {
                    Text(body.place > 0 ? StandingsFormatter.ordinal(body.place) : "\(Int(CakeClimb.height(body.p.y) * 100))%")
                        .font(.subheadline.weight(.heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
            } else if panel.kind == .lapDash {
                if let body {
                    Text(body.place > 0 ? StandingsFormatter.ordinal(body.place) : "\(body.count ?? 1)/\(LapDash.laps)")
                        .font(.subheadline.weight(.heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
            } else if panel.kind == .icingSplat {
                Text("\(body?.count ?? 0)%").font(.subheadline.weight(.heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            } else if panel.kind == .peaDodge || panel.kind == .plateShove || panel.kind == .rollingPin, body?.count != nil {
                HStack(spacing: 1) {
                    ForEach(0..<(panel.kind == .rollingPin ? mostHearts : PeaDodge.lives), id: \.self) { k in
                        Image(systemName: k < (body?.count ?? 0) ? "heart.fill" : "heart")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(AppTheme.Accent.tomato)
                    }
                }
            } else if let count = body?.count {
                Text("\(count)").font(.headline.weight(.heavy)).monospacedDigit().contentTransition(.numericText())
            } else if isOut {
                Text("Out").font(.caption.weight(.bold)).foregroundStyle(AppTheme.Ink.secondary)
            }
        }
        .animation(.snappy, value: body?.count)
        .animation(.snappy, value: isOut)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(id == me ? "You" : player.name): \(spoken(body, isOut: isOut))"))
    }

    private func spoken(_ body: MiniFrame.Body?, isOut: Bool) -> String {
        guard let body else { return "playing" }
        if panel.kind == .cakeClimb {
            return body.place > 0 ? "\(StandingsFormatter.ordinal(body.place)) to the top" : "\(Int(CakeClimb.height(body.p.y) * 100)) percent of the way up"
        }
        if panel.kind == .lapDash { return body.place > 0 ? "\(StandingsFormatter.ordinal(body.place)) home" : "on lap \(body.count ?? 1)" }
        if panel.kind == .icingSplat { return "\(body.count ?? 0) percent of the biscuit" }
        return isOut ? "out" : body.count.map(String.init) ?? "playing"
    }
}

// MARK: - The bottom

/// What to do, in the space the thumbs are about to have, and the 3-2-1.
private struct MiniIntroCard: View {
    let kind: MinigameKind
    let isTeams: Bool
    let isSolo: Bool
    let secs: Int

    var body: some View {
        HStack(spacing: AppTheme.Spacing.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isTeams && kind != .noodleTug && kind != .rollingPin ? "\(kind.title) in teams" : kind.title).textRole(.displaySmall)
                Text(isSolo ? kind.soloHowTo : isTeams ? kind.teamHowTo : kind.howTo)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(max(secs, 1))")
                .font(.system(size: 64, weight: .black, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .foregroundStyle(AppTheme.Accent.boxRed)
                .frame(minWidth: 56)
                .opacity(secs <= 3 ? 1 : 0)
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(AppTheme.Spacing.m)
        .cardSurface(radius: AppTheme.Radius.card)
        .animation(.snappy, value: secs)
        .sensoryFeedback(.selection, trigger: secs)
        .accessibilityElement(children: .combine)
    }
}

private struct MiniControls: View {
    let context: GameViewContext<PartyBoard>
    let panel: PartyBoard.MiniPanel
    let scene: ArenaScene
    @State private var sender = StickSender()
    @State private var dashes = 0
    @State private var recovering = false

    var body: some View {
        let tint = Color(buttonPaletteIndex: partyPlayer(context.me, in: context.players).colorIndex)
        if panel.kind == .noodleTug {
            TugPad(context: context, scene: scene, tint: tint)
        } else if context.privateView.mini?.done == true {
            Text(panel.kind == .cakeClimb ? "You're up! Watch the others." : panel.kind == .lapDash ? "You're home! Watch the others." : "You're out. Watch how it ends.")
                .font(.headline.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.m)
                .frame(minHeight: 46)
                .hudSolid()
                .frame(maxHeight: .infinity, alignment: .center)
        } else {
            HStack(spacing: 0) {
                Joystick(tint: tint) { x, y in
                    scene.stick = Vec2(x, y)
                    let way = scene.onFloor(scene.stick)
                    sender.send(x: way.x, y: way.y, force: x == 0 && y == 0) { context.send($0) }
                }
                if let button = isSolo ? panel.kind.soloButton : panel.kind.button {
                    Button { press(button) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: button.symbol).font(.system(size: 30, weight: .heavy))
                            Text(button.title).font(.headline.weight(.bold))
                        }
                        .fontDesign(.rounded)
                    }
                    .buttonStyle(.hudControl(fill: tint, size: AppTheme.HUD.mainActionSize, surface: .solid))
                    .opacity(recovering || !isReady ? 0.5 : 1)
                    .frame(maxWidth: .infinity)
                }
            }
            .sensoryFeedback(.impact(weight: .heavy), trigger: dashes)
            .onDisappear { scene.stick = Vec2(0, 0) }
        }
    }

    private var isSolo: Bool { if case let .rollingPin(v)? = panel.view { v.solo == context.me } else { false } }

    /// The pin is lying there to be sent off. Everyone else's button only has its own rest.
    private var isReady: Bool { if case let .rollingPin(v)? = panel.view, v.solo == context.me { v.ready } else { true } }

    private func press(_ button: MinigameKind.Button) {
        guard isReady, scene.dash() else { return }
        dashes += 1
        context.send(.dash)
        withAnimation(.easeOut(duration: 0.1)) { recovering = true }
        Task {
            try? await Task.sleep(for: .seconds(button.cooldown))
            withAnimation(.snappy) { recovering = false }
        }
    }
}

/// Noodle Tug's big button. Taps are counted here and sent as a running total, a few times a second.
private struct TugPad: View {
    let context: GameViewContext<PartyBoard>
    let scene: ArenaScene
    let tint: Color
    @State private var taps = 0
    @GestureState private var touches: Set<SpatialEventCollection.Event.ID> = []
    @Environment(\.self) private var environment

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
        VStack(spacing: 4) {
            Image(systemName: "hand.tap.fill").font(.system(size: 40, weight: .bold))
            Text("Tap to pull").textRole(.bigButton)
        }
        .foregroundStyle(Color.readableLabel(on: tint, in: environment))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(tint, in: shape)
        .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.ink) }
        .scaleEffect(touches.isEmpty ? 1 : 0.97)
        .animation(.spring(response: 0.15, dampingFraction: 0.5), value: touches.isEmpty)
        .contentShape(.rect)
        // Every finger counts, the moment it lands.
        .gesture(
            SpatialEventGesture()
                .updating($touches) { events, touches, _ in
                    for event in events {
                        if event.phase == .active { touches.insert(event.id) } else { touches.remove(event.id) }
                    }
                }
        )
        .onChange(of: touches) { old, new in
            let landed = new.subtracting(old).count
            if landed > 0 { pull(landed) }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .task {
            // Back in the middle of it: on from what the host has counted.
            taps = max(taps, Int(context.privateView.mini?.value ?? 0))
            scene.taps = taps
            var sent = taps
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(NoodleTug.batchInterval))
                if taps != sent {
                    sent = taps
                    context.send(.taps(taps))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("Pull"))
        .accessibilityAction { pull(1) }
    }

    private func pull(_ count: Int) {
        guard (context.publicView.secs ?? 1) > 0 else { return }
        taps += count
        scene.taps = taps
    }
}

/// Places and crumbs won, set down over the winner's cheers.
private struct MiniResultsCard: View {
    let panel: PartyBoard.MiniPanel
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        VStack(spacing: 6) {
            Text(headline).textRole(.displaySmall).lineLimit(1).minimumScaleFactor(0.7)
            ForEach(panel.results) { line in
                HStack(spacing: AppTheme.Spacing.xs) {
                    Text(StandingsFormatter.ordinal(line.place)).font(.subheadline.weight(.heavy)).frame(width: 34, alignment: .leading)
                        .foregroundStyle(AppTheme.Ink.secondary)
                    PlayerAvatarView(player: partyPlayer(line.player, in: players), size: 28)
                    Text(line.player == me ? "You" : partyPlayer(line.player, in: players).name).font(.headline.weight(.bold)).lineLimit(1)
                    Text(line.detail).font(.caption).foregroundStyle(AppTheme.Ink.secondary).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    if line.spoon == true { SpoonIcon(size: 26) }
                    Text("+\(line.crumbs)").font(.headline.weight(.heavy)).monospacedDigit()
                    Image(systemName: "circle.grid.2x2.fill").font(.caption).foregroundStyle(PartyColors.crumb)
                }
                .padding(.horizontal, AppTheme.Spacing.xs)
                .frame(minHeight: 34)
                .background {
                    if line.place == 1 { RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous).fill(AppTheme.Accent.butter.opacity(0.45)) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(StandingsFormatter.ordinal(line.place)), \(line.player == me ? "you" : partyPlayer(line.player, in: players).name), \(line.detail), \(line.crumbs) crumbs\(line.spoon == true ? " and a golden spoon" : "")"))
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: AppTheme.Radius.card)
    }

    private var headline: String {
        let winners = panel.results.filter { $0.place == 1 }.map(\.player)
        if panel.teams != nil, Set(panel.results.map(\.place)).count == 1 { return "It's a draw" }
        if winners.isEmpty { return "Nobody scored" }
        if winners.contains(me) { return winners.count > 1 && panel.teams != nil ? "Your team won!" : winners.count > 1 ? "You shared the win" : "You won!" }
        if panel.teams != nil, winners.count > 1 { return panel.kind == .rollingPin ? "The others won" : "The other team won" }
        guard winners.count == 1, let first = winners.first else { return "Shared by \(winners.count) players" }
        return "\(partyPlayer(first, in: players).name) won"
    }
}
#endif
