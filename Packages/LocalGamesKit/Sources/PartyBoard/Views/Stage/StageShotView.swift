#if os(iOS) && DEBUG
import GameCore
import RealityKit
import SwiftUI
import simd
import AppUI

extension StageShot {
    /// The still asked for at launch: `-LGDebugScreen play:party-board:turn` or `...:map` (docs/SCREENSHOTS.md).
    static let requested: StageShot? = DebugScreens.variant.flatMap { StageShot(rawValue: $0) }
}

/// The new board as a still with its HUD drawn over it, made-up scores and all, so its look can be judged before its rules
/// are in. Test builds only; it goes when the match is built on `MapStage`.
struct StageShotView: View {
    let shot: StageShot
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        // Me first: whoever is first stands at the fork.
        let table = players.filter { $0.id == me } + players.filter { $0.id != me }
        GeometryReader { proxy in
            let size = proxy.size
            let aspect = Float(size.width / max(size.height, 1))
            ZStack(alignment: .topLeading) {
                RealityView { content in
                    content.camera = .virtual
                    await ToyFigureLook.prewarm(StageShot.requests(table))
                    content.add(shot.build(table, aspect: aspect))
                }
                if shot == .turn { ways(size: size, aspect: aspect) }
            }
        }
        .ignoresSafeArea()
        .background(KitchenPalette.wall.color)
        .overlay(alignment: .top) {
            BoardSeatStrip(seats: seats(table), players: players, turn: me, me: me, round: 4, totalRounds: 10)
                .frame(maxWidth: BoardHUD.maxWidth)
                .padding(.top, BoardHUD.topPadding)
        }
        .overlay(alignment: .bottom) {
            if shot == .turn { tray.frame(maxWidth: 560).padding(AppTheme.Spacing.s) }
        }
        .toolbarBackground(AppTheme.Surface.base, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
    }

    private func seats(_ table: [PlayerInfo]) -> [PartyBoard.SeatView] {
        let scores = [(1, 14), (1, 7), (2, 21), (0, 9), (1, 3), (0, 12)]
        return zip(table, scores).map { PartyBoard.SeatView(id: $0.id, space: 0, crumbs: $1.1, spoons: $1.0, recipe: 0) }
    }

    // MARK: The fork

    /// What each way leads to, on a card by its arrow.
    private func ways(size: CGSize, aspect: Float) -> some View {
        let map = BoardMap.counter, fork = map[9], goal = map.spoonStops[0].space
        return ForEach(fork.exits, id: \.to) { exit in
            let short = map[exit.to].isRisky
            let at = SIMD3<Float>(fork.position), way = SIMD3<Float>(map[exit.to].position)
            let point = project(at + (way - at) * 0.85, size: size, aspect: aspect)
            VStack(spacing: 0) {
                Text(short ? "Bridge" : "Long way").textRole(.cardTitle)
                Text(short ? "Grab an item" : "\(map.hops(from: fork.id, by: exit, to: goal) ?? 0) to the spoon")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, AppTheme.Spacing.xs)
            .cardSurface()
            .position(x: min(max(point.x + (short ? -34 : 26), 74), size.width - 78), y: point.y + 46)
        }
    }

    /// Where a point of the scene lands on the screen.
    private func project(_ p: SIMD3<Float>, size: CGSize, aspect: Float) -> CGPoint {
        let camera = shot.camera(aspect: aspect)
        let forward = simd_normalize(camera.target - camera.eye)
        let right = simd_normalize(simd_cross(forward, [0, 1, 0])), up = simd_cross(right, forward)
        let d = p - camera.eye, depth = max(simd_dot(d, forward), 0.1)
        let half = tan(camera.fov / 2 * .pi / 180)
        let x = simd_dot(d, right) / (depth * half * aspect), y = simd_dot(d, up) / (depth * half)
        return CGPoint(x: CGFloat(x + 1) / 2 * size.width, y: CGFloat(1 - y) / 2 * size.height)
    }

    // MARK: The bottom

    private var tray: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            HStack(spacing: AppTheme.Spacing.s) {
                Image(systemName: "die.face.6.fill").font(.largeTitle).foregroundStyle(AppTheme.Accent.boxRed)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Your turn: which way?").textRole(.cardTitle)
                    Text("You rolled a 6, with 3 hops left").font(.subheadline).foregroundStyle(AppTheme.Ink.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(AppTheme.Spacing.s)
            .cardSurface()
            HStack(spacing: AppTheme.Spacing.xs) {
                item("Double dice", symbol: "dice.fill")
                item("Jam trap", symbol: "drop.fill")
                Text("Empty")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(AppTheme.Surface.base, in: .rect(cornerRadius: AppTheme.Radius.card))
                    .overlay { RoundedRectangle(cornerRadius: AppTheme.Radius.card).strokeBorder(AppTheme.Line.ink, style: .init(lineWidth: 1.5, dash: [5, 4])) }
            }
        }
    }

    private func item(_ name: String, symbol: String) -> some View {
        VStack(spacing: AppTheme.Spacing.xxs) {
            Image(systemName: symbol).font(.title2).foregroundStyle(AppTheme.Accent.boxRed)
            Text(name).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 68)
        .cardSurface()
    }
}
#endif
