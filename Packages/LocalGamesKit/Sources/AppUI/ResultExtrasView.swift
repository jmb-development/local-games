#if os(iOS)
import SwiftUI
import GameCore

/// A game's spotlight under the standings (`GameResult.spotlight`, e.g. Spoon Ball's player of the game): the
/// player's piece, the title as an eyebrow, their name and the reason, on a lobby-row tile with a butter star on an
/// ink disc (the host crown's treatment), so it never rests on colour alone.
struct ResultSpotlightCard: View {
    let spotlight: ResultSpotlight
    /// The player, if they are in the roster (otherwise just the raw id is shown).
    let player: PlayerInfo?
    let me: PlayerID

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            if let player {
                PlayerAvatarView(player: player, size: 44)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(spotlight.title)
                    .textRole(.eyebrow)
                Text(name)
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                if !spotlight.reason.isEmpty {
                    Text(spotlight.reason)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "star.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(AppTheme.Accent.butter)
                .frame(width: 26, height: 26)
                .background(AppTheme.Ink.onFill, in: .circle)
                .accessibilityHidden(true)
        }
        .padding(AppTheme.Spacing.s)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
        .padding(.horizontal, AppTheme.Spacing.xxs)
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        guard let player else { return spotlight.playerID.rawValue }
        return player.id == me ? "\(player.name) (you)" : player.name
    }
}

/// A game's tables under the standings (`GameResult.tables`, e.g. Spoon Ball's box score): one tile per table, its
/// title, then a grid with the row names on the left and right-aligned numbers in rounded monospaced digits. A
/// table too wide for the screen (large Dynamic Type) scrolls sideways inside its tile. VoiceOver reads each row as
/// one line ("Ava, at bats 3, hits 2, ...", or the game's own line).
struct ResultTablesView: View {
    let tables: [ResultTable]
    /// For player rows' names.
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            ForEach(Array(tables.enumerated()), id: \.offset) { _, table in
                tile(table)
            }
        }
    }

    private func tile(_ table: ResultTable) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
            Text(table.title)
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                grid(table)
                ScrollView(.horizontal, showsIndicators: false) { grid(table) }
            }
        }
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: AppTheme.Radius.tile, elevation: nil)
        .padding(.horizontal, AppTheme.Spacing.xxs)
    }

    private func grid(_ table: ResultTable) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: AppTheme.Spacing.s, verticalSpacing: 6) {
            GridRow {
                Text(" ")
                    .gridColumnAlignment(.leading)
                    .accessibilityHidden(true)
                ForEach(Array(table.columns.enumerated()), id: \.offset) { _, column in
                    Text(column)
                        .textRole(.eyebrow)
                        .accessibilityHidden(true)
                }
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                let label = name(for: row)
                GridRow {
                    Text(label)
                        .font(.subheadline.weight(row.isTotal ? .bold : .semibold))
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .frame(maxWidth: 160, alignment: .leading)
                        .accessibilityLabel(Text(table.spoken(row, label: label)))
                    ForEach(Array(row.cells.enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(.subheadline.weight(row.isTotal ? .bold : .regular))
                            .fontDesign(.rounded)
                            .monospacedDigit()
                            .foregroundStyle(AppTheme.Ink.primary)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
    }

    private func name(for row: ResultTable.Row) -> String {
        guard let id = row.playerID, let player = players.first(where: { $0.id == id }) else { return row.label }
        return player.id == me ? "\(player.name) (you)" : player.name
    }
}
#endif
