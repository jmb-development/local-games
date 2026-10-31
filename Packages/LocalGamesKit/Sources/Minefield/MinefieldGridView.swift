#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The field: square tiles sized to fit the space given. Shows dug tiles, live pointers (a ring in the pointing
/// sweeper's colour), pencil flags, and, for the Planter, their own mines and treasure.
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

    private let spacing: CGFloat = 4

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

    private func tile(_ index: Int, side: CGFloat) -> some View {
        let t = view.tiles[index]
        let pointers = view.pointers.filter { $0.tile == index }.compactMap { player($0.player) }
        let flags = view.marks.filter { $0.tile == index }.compactMap { player($0.player) }
        let hitter = view.hits.first { $0.tile == index }.flatMap { player($0.player) }
        let enabled = isEnabled(index)
        return Button {
            onTap(index)
        } label: {
            MinefieldTileView(tile: t, side: side, isPlannedMine: plannedMines.contains(index),
                              isPlannedTreasure: plannedTreasure == index, isLanding: view.landing == index,
                              pointers: pointers, flags: flags, hitter: hitter,
                              currentSweeper: view.currentSweeper)
        }
        .buttonStyle(.plain)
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

/// One square of the field.
struct MinefieldTileView: View {
    let tile: Minefield.Tile
    let side: CGFloat
    let isPlannedMine: Bool
    let isPlannedTreasure: Bool
    let isLanding: Bool
    let pointers: [PlayerInfo]
    let flags: [PlayerInfo]
    let hitter: PlayerInfo?
    let currentSweeper: PlayerID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var radius: CGFloat { max(4, side * 0.2) }
    static let gold = Color(red: 0.98, green: 0.76, blue: 0.18)
    static let danger = Color(paletteIndex: 0)

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(background)
            content
            if let pointer = pointers.first {
                let isTurn = pointers.contains { $0.id == currentSweeper }
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Color(player: pointer), lineWidth: isTurn ? max(3, side * 0.1) : 2)
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: -3) {
                            ForEach(pointers.prefix(3)) { p in
                                Circle().fill(Color(player: p)).frame(width: max(6, side * 0.22))
                                    .overlay(Circle().stroke(.white.opacity(0.8), lineWidth: 1))
                            }
                        }
                        .padding(2)
                    }
            }
            if let flag = flags.first, tile.isHidden {
                Image(systemName: "flag.fill")
                    .font(.system(size: side * 0.26, weight: .bold))
                    .foregroundStyle(Color(player: flag))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(max(2, side * 0.06))
            }
        }
        .frame(width: side, height: side)
        .animation(.snappy, value: tile)
        .animation(.snappy, value: pointers.map(\.id))
    }

    private var background: Color {
        switch tile {
        case .hidden:
            return isPlannedMine ? Self.danger.opacity(0.28) : isPlannedTreasure ? Self.gold.opacity(0.35) : Color.secondary.opacity(0.22)
        case let .safe(_, sparkle):
            return sparkle ? Self.gold.opacity(0.22) : Color.primary.opacity(0.05)
        case let .mine(exposed):
            return exposed ? Self.danger.opacity(0.18) : Self.danger.opacity(0.75)
        case let .treasure(exposed):
            return exposed ? Self.gold.opacity(0.35) : Self.gold.opacity(0.85)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch tile {
        case .hidden:
            if isPlannedMine {
                Image(systemName: "burst.fill").font(.system(size: side * 0.42)).foregroundStyle(Self.danger.opacity(0.85))
            } else if isPlannedTreasure {
                Image(systemName: "diamond.fill").font(.system(size: side * 0.42)).foregroundStyle(Self.gold)
            }
        case let .safe(count, sparkle):
            ZStack {
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: side * 0.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(Self.numberColor(count))
                }
                if sparkle {
                    Image(systemName: "sparkles")
                        .font(.system(size: side * 0.26, weight: .bold))
                        .foregroundStyle(Self.gold)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(max(2, side * 0.06))
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                }
                if isLanding && count == 0 && !sparkle {
                    Image(systemName: "figure.stand").font(.system(size: side * 0.32)).foregroundStyle(.tertiary)
                }
            }
        case let .mine(exposed):
            Image(systemName: "burst.fill")
                .font(.system(size: side * 0.5, weight: .bold))
                .foregroundStyle(exposed ? Self.danger : Color.white)
                .overlay(alignment: .bottomTrailing) {
                    if let hitter, !exposed {
                        Circle().fill(Color(player: hitter)).frame(width: max(6, side * 0.22))
                            .overlay(Circle().stroke(.white, lineWidth: 1))
                            .offset(x: side * 0.18, y: side * 0.18)
                    }
                }
        case let .treasure(exposed):
            Image(systemName: "diamond.fill")
                .font(.system(size: side * 0.5, weight: .bold))
                .foregroundStyle(exposed ? Self.gold : Color.white)
                .symbolEffect(.bounce, value: exposed)
        }
    }

    /// Classic distinct colours for 1...8, readable in light and dark mode.
    static func numberColor(_ count: Int) -> Color {
        switch count {
        case 1: return Color(paletteIndex: 1)
        case 2: return Color(paletteIndex: 2)
        case 3: return Color(paletteIndex: 0)
        case 4: return Color(paletteIndex: 4)
        case 5: return Color(paletteIndex: 5)
        default: return Color(paletteIndex: 6)
        }
    }
}
#endif
