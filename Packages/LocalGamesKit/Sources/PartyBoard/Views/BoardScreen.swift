#if os(iOS)
import GameCore
import RealityKit
import SwiftUI
import AppUI

/// The board's HUD, in points, so the camera knows what it covers.
enum BoardHUD {
    static let topPadding: CGFloat = 4
    static let gap: CGFloat = 6
    /// The widest the HUD gets (an iPad; every phone is narrower).
    static let maxWidth: CGFloat = 620
    /// Clear space the camera keeps beside the HUD.
    static let air: CGFloat = 6
    /// Learn: room for the coach card that stands on the bottom bar.
    static let lessonCard: CGFloat = 160
}

/// The board: the 3D kitchen filling the screen, everyone's score along the top with what is happening under it, and
/// along the bottom whatever I can do now. Cards for a fork hang by the way they stand for.
struct BoardScreen: View {
    let context: GameViewContext<PartyBoard>
    let scene: MatchScene
    @State private var sceneFrame: CGRect = .zero
    @State private var topFrame: CGRect = .zero
    @State private var barFrame: CGRect = .zero
    @Environment(\.gameHints) private var hints

    var body: some View {
        let view = context.publicView
        ZStack(alignment: .topLeading) {
            StageView(scene: scene, input: StageInput(view), players: context.players, frame: frame)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { sceneFrame = $0 }
                .ignoresSafeArea()
            if let ask = view.ask, ask.kind == .fork, view.turn == context.me {
                ForkCards(control: scene.control, view: view, ask: ask, width: sceneFrame.width) { context.send(.pick($0, ask: ask.seq)) }
                    .ignoresSafeArea()
            }
        }
        .overlay(alignment: .top) {
            VStack(spacing: BoardHUD.gap) {
                SeatStrip(view: view, players: context.players, me: context.me)
                HappeningRow(view: view, players: context.players, me: context.me)
            }
            .frame(maxWidth: BoardHUD.maxWidth)
            .padding(.top, BoardHUD.topPadding)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { topFrame = $0 }
        }
        .safeAreaBar(edge: .bottom) {
            BoardTray(context: context, control: scene.control)
                .frame(maxWidth: BoardHUD.maxWidth)
                .gameHintSlot(.above)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.bottom, AppTheme.Spacing.xs)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barFrame = $0 }
        }
        .toolbarBackground(AppTheme.Surface.base, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
    }

    /// The scene's size and what the HUD covers of it, in whole points (a wobble in the layout doesn't move the camera).
    private var frame: StageFrame {
        guard sceneFrame.height > 0 else { return StageFrame(width: 390, height: 844, top: 170, bottom: 170) }
        let top = topFrame.height > 0 ? topFrame.maxY - sceneFrame.minY + BoardHUD.air : 0
        var bottom = barFrame.height > 0 ? sceneFrame.maxY - barFrame.minY + BoardHUD.air : 0
        if hints?.isLesson == true { bottom += BoardHUD.lessonCard }
        return StageFrame(width: Double(sceneFrame.width.rounded()), height: Double(sceneFrame.height.rounded()),
                          top: Double(top.rounded()), bottom: Double(bottom.rounded()))
    }
}

/// The RealityView the match's one `MatchScene` hangs in.
private struct StageView: View {
    let scene: MatchScene
    let input: StageInput
    let players: [PlayerInfo]
    let frame: StageFrame
    /// This view's claim on the shared scene (`MatchScene.claim`).
    @State private var owner = UUID()
    @State private var isUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let scene = self.scene, owner = self.owner, players = self.players, map = BoardMap.named(input.map), up = $isUp
        RealityView { content in
            content.camera = .virtual
            // Everyone's character built ahead, off the main thread, so the scene only clones them.
            await TinyPersonLook.prewarm(StagePerson.requests(players))
            scene.setUp(map)
            let anchor = Entity()
            anchor.name = "board"
            content.add(anchor)
            scene.mount(on: anchor, owner: owner)
            // The binding alone: this view holds the scene, and the scene mustn't hold the view.
            scene.onUp = { up.wrappedValue = true }
            scene.subscription?.cancel()
            scene.subscription = content.subscribe(to: SceneEvents.Update.self) { [weak scene] event in
                let delta = event.deltaTime
                MainActor.assumeIsolated { scene?.update(delta: delta) }
            }
        }
        .onAppear { scene.claim(owner) }
        .onDisappear { scene.release(owner: owner) }
        .onChange(of: players, initial: true) { _, new in scene.players = new }
        .onChange(of: input, initial: true) { _, new in scene.apply(new) }
        .onChange(of: frame, initial: true) { _, new in scene.set(new) }
        .onChange(of: reduceMotion, initial: true) { _, new in scene.calm = new }
        .overlay { StageCover(title: map.name, symbol: "map.fill", isUp: isUp) }
        .accessibilityElement()
        .accessibilityLabel(Text("The board"))
    }
}

// MARK: - The top

/// The round, and everyone's character, spoons, crumbs and items; whose turn it is sits on butter.
private struct SeatStrip: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        // Everyone the same way: pictures beside the numbers where there is room (an iPad, a table of two or three), else
        // over them.
        ViewThatFits(in: .horizontal) {
            if view.seats.count <= 4 { row(stacked: false) }
            row(stacked: true)
            row(stacked: true, shrinks: true)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(AppTheme.Spacing.xxs)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .padding(.horizontal, AppTheme.Spacing.s)
        .animation(.snappy, value: view.turn)
        .animation(.snappy, value: view.seats)
    }

    private func row(stacked: Bool, shrinks: Bool = false) -> some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            VStack(spacing: 0) {
                Text("Round").textRole(.hudCaption)
                Text("\(view.round)/\(view.totalRounds)")
                    .font(.subheadline.weight(.heavy))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .fixedSize()
            .padding(.horizontal, AppTheme.Spacing.xxs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Round \(view.round) of \(view.totalRounds)"))
            ForEach(view.seats) { seat in
                SeatCell(seat: seat, player: partyPlayer(seat.id, in: players), isMe: seat.id == me, isTurn: seat.id == view.turn,
                         stacked: stacked, shrinks: shrinks)
            }
        }
    }
}

private struct SeatCell: View {
    let seat: PartyBoard.SeatView
    let player: PlayerInfo
    let isMe: Bool
    let isTurn: Bool
    let stacked: Bool
    let shrinks: Bool

    var body: some View {
        let name = isMe ? "You" : player.name
        VStack(spacing: 2) {
            if stacked {
                PlayerAvatarView(player: player, size: 24)
                ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true, shrinks: shrinks)
            } else {
                HStack(spacing: 4) {
                    PlayerAvatarView(player: player, size: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        // Never wider than the numbers under it need.
                        Text(name).font(.caption2.weight(.bold)).lineLimit(1).frame(idealWidth: 46, alignment: .leading)
                        ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true)
                    }
                }
            }
            // What they hold, in the open: three small slots.
            HStack(spacing: 2) {
                ForEach(0..<PartyBoard.maxItems, id: \.self) { k in
                    if k < seat.items.count {
                        ItemIcon(item: seat.items[k], size: 14)
                    } else {
                        Circle().fill(AppTheme.Surface.oat).frame(width: 5, height: 5).frame(width: 14, height: 14)
                    }
                }
            }
        }
        .fontDesign(.rounded)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity)
        .background {
            if isTurn {
                RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous).fill(AppTheme.Accent.butter.opacity(0.6))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken(name)))
    }

    private func spoken(_ name: String) -> String {
        let items = seat.items.isEmpty ? "no items" : seat.items.map(\.title).joined(separator: ", ")
        return "\(name): \(seat.spoons) golden \(seat.spoons == 1 ? "spoon" : "spoons"), \(seat.crumbs) crumbs, \(items)\(isTurn ? ", their turn" : "")"
    }
}

/// What is happening, in a line: whose turn, or what just happened to whom. When it is about me it is painted.
private struct HappeningRow: View {
    let view: PartyBoard.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    @Environment(\.self) private var environment

    var body: some View {
        let mine = view.turn == me && (view.phase == .roll || view.phase == .ask)
        let fill: Color? = mine ? AppTheme.Accent.boxRed : nil
        let ink = fill.map { Color.readableLabel(on: $0, in: environment) } ?? AppTheme.Ink.primary
        let words = view.happening(for: me) { id in players.first { $0.id == id }?.name }
        HStack(spacing: AppTheme.Spacing.xs) {
            if let id = view.note.flatMap({ view.showsNote ? $0.player : nil }) ?? view.turn {
                PlayerAvatarView(player: partyPlayer(id, in: players), size: 26)
                    .transition(.scale.combined(with: .opacity))
                    .id(id)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(words.title).font(.headline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                if let detail = words.detail {
                    Text(detail).font(.caption.weight(.semibold)).opacity(0.8).lineLimit(2).minimumScaleFactor(0.8)
                }
            }
            .contentTransition(.opacity)
            Spacer(minLength: 0)
            if view.trickSet {
                Label(view.words.trickSoon, systemImage: view.words.trickSymbol)
                    .labelStyle(.iconOnly)
                    .font(.headline)
                    .foregroundStyle((view.words.trickSymbol == "flame.fill" ? DesignTokens.Accent.tomato : DesignTokens.Accent.duckEgg).light.color)
                    .symbolEffect(.pulse)
            }
            if let s = view.secs, view.turn == me { SecondsChip(seconds: s) }
        }
        .fontDesign(.rounded)
        .foregroundStyle(ink)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xxs)
        .frame(maxWidth: .infinity, minHeight: 44)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous), tint: fill)
        .padding(.horizontal, AppTheme.Spacing.s)
        .animation(.snappy, value: view.note?.seq)
        .animation(.snappy, value: view.turn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - The fork

/// A card at the start of each way, saying what is down it. The card is the button.
private struct ForkCards: View {
    let control: StageControl
    let view: PartyBoard.PublicView
    let ask: PartyBoard.Ask
    let width: CGFloat
    let pick: (Int) -> Void

    var body: some View {
        let spots = Self.apart(control.ways, width: width)
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(spots.enumerated()), id: \.offset) { k, point in
                if ask.options.indices.contains(k), let to = ask.options[k].to {
                    let way = view.way(to: to)
                    Button { pick(k) } label: {
                        VStack(spacing: 1) {
                            Label(way.title, systemImage: way.symbol).textRole(.cardTitle)
                            HStack(spacing: 3) {
                                if view.isSearching { Image(systemName: "questionmark").font(.caption.weight(.heavy)) } else { SpoonIcon(size: 14) }
                                Text(way.hops == 1 ? "1 hop" : "\(way.hops) hops").font(.caption.weight(.bold)).monospacedDigit()
                            }
                            .foregroundStyle(AppTheme.Ink.secondary)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, AppTheme.Spacing.xs)
                        .padding(.vertical, AppTheme.Spacing.xs)
                        .frame(width: Self.cardWidth)
                        .cardSurface()
                    }
                    .buttonStyle(.pressable)
                    .position(x: point.x, y: point.y)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
                    .accessibilityLabel(Text("\(way.title), \(way.hops) hops to the \(view.isSearching ? "nearest flowerpot" : "golden spoon")"))
                }
            }
        }
        .animation(.snappy, value: control.ways.isEmpty)
    }

    private static let cardWidth: CGFloat = 168

    /// Where the cards go: by their ways, on the screen and clear of each other.
    private static func apart(_ ways: [SIMD2<Double>], width: CGFloat) -> [CGPoint] {
        let half = cardWidth / 2 + 8, right = max(width - half, half)
        var spots = ways.map { CGPoint(x: min(max(CGFloat($0.x), half), right), y: CGFloat($0.y)) }
        guard spots.count == 2, abs(spots[0].x - spots[1].x) < cardWidth + 10, abs(spots[0].y - spots[1].y) < 66 else { return spots }
        let left = spots[0].x <= spots[1].x ? 0 : 1, need = (cardWidth + 10) / 2
        let middle = min(max((spots[0].x + spots[1].x) / 2, half + need), max(width - half - need, half + need))
        spots[left].x = middle - need
        spots[1 - left].x = middle + need
        return spots
    }
}
#endif
