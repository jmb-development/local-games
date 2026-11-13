#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The field: square tiles in a wooden tray (`MinefieldTray`), sized to fit the space given. Shows dug squares,
/// live pointers (a ring and the pointing sweeper's shape mark), pencil flags, and, for the Planter, their own
/// mines and treasure. Each tile is `.equatable()`, so a pointer moving or a dig redraws the squares it touched,
/// not the whole field. Squares never move, so the index is a stable identity.
struct MinefieldGridView: View {
    let view: Minefield.PublicView
    let players: [PlayerInfo]
    let me: PlayerID
    let plannedMines: Set<Int>
    let plannedTreasure: Int?
    /// Tiles that react to taps.
    let isEnabled: (Int) -> Bool
    let onTap: (Int) -> Void
    /// VoiceOver custom action for a pencil mark (sweepers only).
    let onMark: ((Int) -> Void)?

    /// The grout line between tiles.
    private let spacing: CGFloat = AppTheme.Spacing.xxs

    var body: some View {
        GeometryReader { geo in
            let side = CGFloat(MinefieldPresentation.tileSide(width: Double(geo.size.width), height: Double(geo.size.height),
                                                              columns: view.columns, rows: view.rows,
                                                              spacing: Double(spacing)))
            if side > 0 {
                let items = Array(repeating: GridItem(.fixed(side), spacing: spacing), count: max(1, view.columns))
                LazyVGrid(columns: items, spacing: spacing) {
                    ForEach(view.tiles.indices, id: \.self) { index in
                        tile(index, side: side)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private func player(_ id: PlayerID) -> PlayerInfo? { players.first { $0.id == id } }
    private func name(_ id: PlayerID) -> String { player(id)?.name ?? "A player" }
    private func colorIndex(_ id: PlayerID?) -> Int? { id.flatMap { player($0)?.colorIndex } }

    private func tile(_ index: Int, side: CGFloat) -> some View {
        let t = view.tiles[index]
        let marks = MinefieldPresentation.marks(view, tile: index)
        let enabled = isEnabled(index)
        return Button {
            onTap(index)
        } label: {
            MinefieldTileView(tile: t, side: side, isPlannedMine: plannedMines.contains(index),
                              isPlannedTreasure: plannedTreasure == index, isLanding: view.landing == index,
                              pointers: marks.pointers.compactMap { colorIndex($0) },
                              diggerPointing: marks.diggerPointing, flag: colorIndex(marks.flaggedBy),
                              hitter: colorIndex(marks.hitBy),
                              revealDelay: MinefieldPresentation.revealDelay(view, tile: index))
                .equatable()
        }
        .buttonStyle(MinefieldTileButtonStyle())
        // Not `.disabled`: that would dim the numbers on dug tiles, the very thing everyone is reading.
        .allowsHitTesting(enabled)
        .accessibilityLabel(Text(MinefieldPresentation.tileLabel(view, tile: index, me: me, plannedMines: plannedMines,
                                                                 plannedTreasure: plannedTreasure, name: name)))
        .accessibilityAddTraits(enabled ? [] : .isStaticText)
        .accessibilityActions {
            if let onMark, t.isHidden {
                Button("Toggle pencil mark") { onMark(index) }
            }
        }
    }
}

/// A tile pressed under a finger: a small dip, the shared press timing.
private struct MinefieldTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? AppTheme.Motion.pressScale : 1)
            .animation(AppTheme.Motion.press, value: configuration.isPressed)
    }
}

/// One square of the field: the clay bed with whatever was under it, and, while it is hidden, the raised glazed
/// tile on top. Digging lifts the tile off (it rises, grows a little and fades) and sets the number down; a mine
/// or the treasure found also sends one ring out from the square. Equatable on everything it draws.
struct MinefieldTileView: View, Equatable {
    let tile: Minefield.Tile
    let side: CGFloat
    let isPlannedMine: Bool
    let isPlannedTreasure: Bool
    let isLanding: Bool
    /// Palette indices of the sweepers pointing here (at most three).
    let pointers: [Int]
    /// The sweeper whose turn it is is pointing here: the tile lifts a little, ready to be dug.
    let diggerPointing: Bool
    /// Palette index of the sweeper whose pencil flag is on it.
    let flag: Int?
    /// Palette index of the sweeper who dug up this mine.
    let hitter: Int?
    /// The end-of-round wave: how long this tile waits before it lifts off.
    let revealDelay: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0 none, 1 a ring at the square's edge, 2 spread out and faded.
    @State private var ringPhase = 0

    static func == (a: MinefieldTileView, b: MinefieldTileView) -> Bool {
        a.tile == b.tile && a.side == b.side && a.isPlannedMine == b.isPlannedMine
            && a.isPlannedTreasure == b.isPlannedTreasure && a.isLanding == b.isLanding && a.pointers == b.pointers
            && a.diggerPointing == b.diggerPointing && a.flag == b.flag && a.hitter == b.hitter
            && a.revealDelay == b.revealDelay
    }

    private var radius: CGFloat { MinefieldLook.corner(side: side) }
    private var lip: CGFloat { min(4, max(1.5, (side * 0.08).rounded())) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    var body: some View {
        ZStack(alignment: .top) {
            bed
            if tile.isHidden {
                raisedTile
                    .transition(reduceMotion ? .opacity
                                : .asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity),
                                              removal: .scale(scale: 1.18).combined(with: .opacity)
                                                  .combined(with: .offset(y: -side * 0.18))))
            }
            pointerRing
            ringBurst
        }
        .frame(width: side, height: side)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion).delay(revealDelay),
                   value: tile)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: pointers)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: diggerPointing)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: flag)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: isPlannedMine)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: isPlannedTreasure)
        .onChange(of: tile) { old, new in
            // Only a find in play rings out; the end-of-round reveal shows mines and treasure quietly.
            guard old.isHidden, new == .mine(exposed: false) || new == .treasure(exposed: false) else { return }
            playRing()
        }
    }

    // MARK: Bed

    /// The clay bed and what lies on it, recessed: a little shade along its top edge.
    private var bed: some View {
        shape
            .fill(bedColor)
            .overlay {
                shape.fill(LinearGradient(stops: [.init(color: AppTheme.Shadow.warm.opacity(0.22), location: 0),
                                                  .init(color: AppTheme.Shadow.warm.opacity(0), location: 0.3)],
                                          startPoint: .top, endPoint: .bottom))
            }
            .overlay { bedContent }
            .overlay(alignment: .bottomTrailing) {
                if let hitter, tile == .mine(exposed: false) {
                    PlayerMarkBadge(colorIndex: hitter, size: max(9, min(14, side * 0.32)))
                        .padding(1)
                        .accessibilityHidden(true)
                }
            }
    }

    private var bedColor: Color {
        switch tile {
        case .hidden: return MinefieldLook.bed.color
        case let .safe(_, sparkle):
            return sparkle ? MinefieldLook.bed.mixed(with: MinefieldLook.treasure, amount: 0.45).color : MinefieldLook.bed.color
        case let .mine(exposed):
            return exposed ? MinefieldLook.bedShade.color : MinefieldLook.mine.color
        case let .treasure(exposed):
            return exposed ? MinefieldLook.treasure.mixed(with: MinefieldLook.bed, amount: 0.5).color : MinefieldLook.treasure.color
        }
    }

    @ViewBuilder private var bedContent: some View {
        switch tile {
        case .hidden:
            EmptyView()
        case let .safe(count, sparkle):
            ZStack {
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: side * 0.52, weight: .heavy, design: .rounded))
                        .foregroundStyle(MinefieldLook.numberColor(count))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                if sparkle {
                    Image(systemName: "sparkles")
                        .font(.system(size: side * 0.26, weight: .bold))
                        .foregroundStyle(MinefieldLook.treasureInk.color)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(max(2, side * 0.06))
                        .symbolEffect(.bounce, value: sparkle)
                }
                if isLanding && count == 0 && !sparkle {
                    Image(systemName: "figure.stand")
                        .font(.system(size: side * 0.32))
                        .foregroundStyle(MinefieldLook.ink.opacity(0.4))
                }
            }
        case let .mine(exposed):
            Image(systemName: "burst.fill")
                .font(.system(size: side * 0.5, weight: .bold))
                .foregroundStyle(exposed ? MinefieldLook.mine.color : KitchenPalette.chalk.color)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        case let .treasure(exposed):
            Image(systemName: "diamond.fill")
                .font(.system(size: side * 0.5, weight: .bold))
                .foregroundStyle(MinefieldLook.treasureInk.color.opacity(exposed ? 0.7 : 1))
                .symbolEffect(.bounce, value: exposed)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    // MARK: Raised tile

    /// The glazed tile sitting on the bed: its fired lip below, a soft contact shadow, the glaze and sheen on
    /// top, and the Planter's own mines and treasure or a pencil flag on it.
    private var raisedTile: some View {
        let lifted = diggerPointing && !reduceMotion
        return ZStack {
            shape
                .fill(MinefieldLook.tileEdge.color)
                .offset(y: lip)
            ZStack {
                shape.fill(isPlannedTreasure ? MinefieldLook.tile.mixed(with: MinefieldLook.treasure, amount: 0.55).color
                                             : MinefieldLook.tile.color)
                shape.fill(LinearGradient(stops: [.init(color: .white.opacity(0.6), location: 0),
                                                  .init(color: .white.opacity(0), location: 0.45)],
                                          startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(AppTheme.Shadow.warm.opacity(0.14), lineWidth: 0.75)
                planned
            }
            .overlay(alignment: .topTrailing) {
                if let flag {
                    Image(systemName: "flag.fill")
                        .font(.system(size: max(8, side * 0.28), weight: .bold))
                        .foregroundStyle(Color(paletteIndex: flag, shade: .deep))
                        .padding(max(1.5, side * 0.06))
                        .transition(.scale(scale: 0.5, anchor: .bottomLeading).combined(with: .opacity))
                }
            }
        }
        .frame(width: side, height: side - lip)
        .compositingGroup()
        .shadow(color: AppTheme.Shadow.warm.opacity(lifted ? 0.32 : 0.26), radius: lifted ? 3 : 1, y: lifted ? 3 : 1)
        .scaleEffect(lifted ? 1.05 : 1)
        .offset(y: lifted ? -lip : 0)
    }

    @ViewBuilder private var planned: some View {
        if isPlannedMine {
            Image(systemName: "burst.fill")
                .font(.system(size: side * 0.42, weight: .bold))
                .foregroundStyle(MinefieldLook.mine.color)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        } else if isPlannedTreasure {
            Image(systemName: "diamond.fill")
                .font(.system(size: side * 0.42, weight: .bold))
                .foregroundStyle(MinefieldLook.treasureInk.color)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
    }

    // MARK: Pointers and moments

    /// Who is looking here: a ring in the first pointer's deep colour (thicker for the sweeper whose turn it is)
    /// and each pointer's shape mark in the corner, so colour is never the only cue.
    @ViewBuilder private var pointerRing: some View {
        if let first = pointers.first {
            shape
                .strokeBorder(Color(paletteIndex: first, shade: .deep),
                              lineWidth: diggerPointing ? max(2.5, side * 0.09) : 2)
                .overlay(alignment: .topLeading) {
                    if side >= 22 {
                        HStack(spacing: -3) {
                            ForEach(pointers, id: \.self) { index in
                                PlayerMarkBadge(colorIndex: index, size: max(9, min(14, side * 0.3)))
                            }
                        }
                        .padding(1)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
        }
    }

    /// One ring out from a square that has just been dug into a mine (sharp, red) or the treasure (butter).
    @ViewBuilder private var ringBurst: some View {
        if ringPhase > 0 {
            shape
                .strokeBorder(tile.isMine ? MinefieldLook.mine.color : AppTheme.Accent.butter,
                              lineWidth: max(2, side * 0.08))
                .scaleEffect(ringPhase == 2 ? 1.7 : 1)
                .opacity(ringPhase == 1 ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func playRing() {
        guard !reduceMotion else { return }
        Task { @MainActor in
            withAnimation(.easeOut(duration: 0.06)) { ringPhase = 1 }
            try? await Task.sleep(for: .seconds(0.08))
            withAnimation(.easeOut(duration: 0.5)) { ringPhase = 2 }
            try? await Task.sleep(for: .seconds(0.55))
            ringPhase = 0
        }
    }
}
#endif
