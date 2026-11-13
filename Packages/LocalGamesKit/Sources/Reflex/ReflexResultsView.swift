#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Between rounds, on the board: the answer, a photo finish that replays the round (a chalk line sweeps along a
/// ruler and each player's token drops onto the board when the line reaches their time, so a slow tap lands
/// visibly, comically late), one or two plain lines about the gaps, who missed out, and the leaderboard with this
/// round's points. The last round's results double as the final leaderboard, with paper confetti in the winner's
/// colour.
struct ReflexResultsView: View {
    let view: Reflex.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        let finish = ReflexText.photoFinish(view.results, game: view.game)
        let gaps = ReflexText.gapLines(view.results, game: view.game) { reflexPlayer($0, in: players).name }
        let missed = view.results.filter { line in line.place == nil || !(finish?.marks.contains { $0.player == line.player } ?? false) }
        ScrollView {
            VStack(spacing: AppTheme.Spacing.s) {
                if let reveal = ReflexText.reveal(view.challenge) {
                    ReflexTag(text: reveal, systemImage: view.game.symbol)
                }
                if let finish {
                    ReflexPhotoFinish(marks: finish.marks, scaleEnd: finish.scaleEnd, game: view.game,
                                      players: players, me: me)
                }
                if !gaps.isEmpty || !missed.isEmpty {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                        ForEach(gaps, id: \.self) { line in
                            Text(line)
                                .font(.headline)
                                .fontDesign(.rounded)
                                .foregroundStyle(AppTheme.Ink.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(missed) { line in
                            ReflexMissedRow(line: line, player: reflexPlayer(line.player, in: players),
                                            isMe: line.player == me)
                        }
                    }
                    .padding(AppTheme.Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardSurface(radius: AppTheme.Radius.tile)
                }
                ReflexLeaderboard(scoreboard: view.scoreboard, roundPoints: roundPoints, players: players, me: me,
                                  title: view.isFinalRound ? "Final scores" : "Leaderboard")
            }
            .padding(.vertical, AppTheme.Spacing.xxs)
        }
        .scrollIndicators(.hidden)
        .clipShape(.rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .overlay {
            if view.isFinalRound {
                ConfettiView(count: 24, seed: UInt64(clamping: view.stage), colors: confettiColors)
                    .ignoresSafeArea()
            }
        }
    }

    /// Points each player won this round.
    private var roundPoints: [PlayerID: Int] {
        Dictionary(view.results.map { ($0.player, $0.points) }, uniquingKeysWith: { a, _ in a })
    }

    /// The winner's colour, butter and cream (art direction 5, results).
    private var confettiColors: [Color] {
        let leader = ReflexText.ranked(view.scoreboard).first.map { reflexPlayer($0.line.player, in: players) }
        return [Color(paletteIndex: leader?.colorIndex ?? 3), AppTheme.Accent.butter, KitchenPalette.chalk.color]
    }
}

// MARK: - Photo finish

/// The replay: one lane per placed player on the bare wood, a chalk start line and an ink ruler underneath. A chalk
/// sweep line runs from 0 to the end of the ruler in `sweep` seconds; each token drops (set down, small squash)
/// when the line reaches it, with its gap to the winner beside it. Under Reduce Motion everything is simply there.
private struct ReflexPhotoFinish: View {
    let marks: [ReflexText.FinishMark]
    let scaleEnd: Double
    let game: Reflex.MicroGame
    let players: [PlayerInfo]
    let me: PlayerID

    static let sweep: Double = 1.2
    static let lane: CGFloat = 40
    static let token: CGFloat = 30
    static let inset: CGFloat = 22

    @State private var swept = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ticks = ReflexText.rulerTicks(scaleEnd: scaleEnd, game: game)
        let ordered = marks.sorted { $0.place == $1.place ? $0.value < $1.value : $0.place < $1.place }
        VStack(spacing: AppTheme.Spacing.xxs) {
            GeometryReader { geo in
                let track = max(1, geo.size.width - Self.inset * 2)
                ZStack(alignment: .topLeading) {
                    // Lanes: faint chalk lines.
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { row, _ in
                        Capsule()
                            .fill(KitchenPalette.chalk.color.opacity(0.35))
                            .frame(width: track, height: 2)
                            .offset(x: Self.inset, y: CGFloat(row) * Self.lane + Self.lane / 2 - 1)
                    }
                    // The start line.
                    Capsule()
                        .fill(KitchenPalette.chalk.color.opacity(0.9))
                        .frame(width: 3, height: CGFloat(ordered.count) * Self.lane)
                        .offset(x: Self.inset - 1.5)
                    // The sweep.
                    Capsule()
                        .fill(KitchenPalette.chalk.color)
                        .frame(width: 2, height: CGFloat(ordered.count) * Self.lane)
                        .shadow(color: ReflexLook.contact.color.opacity(0.25), radius: 1, y: 1)
                        .offset(x: Self.inset - 1 + (swept ? track : 0))
                        .opacity(swept || reduceMotion ? 0 : 1)
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { row, mark in
                        FinishToken(mark: mark, player: reflexPlayer(mark.player, in: players),
                                    isMe: mark.player == me, size: Self.token,
                                    delay: reduceMotion ? 0 : mark.position * Self.sweep, animate: !reduceMotion)
                            .offset(x: Self.inset + CGFloat(mark.position) * track - Self.token / 2,
                                    y: CGFloat(row) * Self.lane + (Self.lane - Self.token) / 2)
                    }
                }
            }
            .frame(height: CGFloat(ordered.count) * Self.lane)
            ruler(ticks: ticks)
        }
        .padding(.vertical, AppTheme.Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken(ordered)))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: Self.sweep)) { swept = true }
        }
    }

    /// Ink ticks and labels under the lanes (ink on the light wood reads at about 5:1).
    private func ruler(ticks: [Double]) -> some View {
        GeometryReader { geo in
            let track = max(1, geo.size.width - Self.inset * 2)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(AppTheme.Ink.onFill.opacity(0.45))
                    .frame(width: track, height: 1.5)
                    .offset(x: Self.inset)
                ForEach(ticks, id: \.self) { tick in
                    let x = Self.inset + CGFloat(tick / max(scaleEnd, 0.001)) * track
                    Rectangle()
                        .fill(AppTheme.Ink.onFill.opacity(0.45))
                        .frame(width: 1.5, height: 6)
                        .offset(x: x - 0.75)
                    Text(ReflexText.tickLabel(tick, game: game))
                        .font(.caption2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Ink.onFill.opacity(0.8))
                        .fixedSize()
                        .frame(width: 44)
                        .offset(x: x - 22, y: 8)
                }
            }
        }
        .frame(height: 24)
        .accessibilityHidden(true)
    }

    private func spoken(_ ordered: [ReflexText.FinishMark]) -> String {
        ordered.map { mark in
            let name = reflexPlayer(mark.player, in: players).name
            let value = game == .tapFrenzy ? "\(Int(mark.value)) taps" : Reflex.timeText(mark.value)
            return "\(StandingsFormatter.ordinal(mark.place)), \(name), \(value)" + (mark.gap.map { ", \($0) behind" } ?? "")
        }.joined(separator: ". ")
    }
}

/// A player's token on the photo finish: avatar with mark (and a 2 pt ring in my deep colour if it's me) and a
/// chalk tag with the gap to the winner (a butter "1st" tag on the winner). It drops in when the sweep reaches it: a short fall, a small
/// squash, then `setDown`.
private struct FinishToken: View {
    let mark: ReflexText.FinishMark
    let player: PlayerInfo
    let isMe: Bool
    let size: CGFloat
    let delay: Double
    let animate: Bool
    @State private var landed = false

    /// Past the middle of the track the tag goes on the token's left, so it never runs off the board.
    private var tagOnLeft: Bool { mark.position > 0.55 }

    @ViewBuilder
    private var tag: some View {
        let text = mark.gap ?? (mark.place == 1 ? "1st" : "")
        if !text.isEmpty {
            Text(text)
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(AppTheme.Ink.onFill)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(mark.place == 1 ? AppTheme.Accent.butter : KitchenPalette.chalk.color, in: .capsule)
        }
    }

    var body: some View {
        PlayerAvatarView(player: player, size: size)
            .playerMark(colorIndex: player.colorIndex, avatarSize: size)
            .overlay {
                if isMe {
                    Circle()
                        .strokeBorder(Color(buttonPaletteIndex: player.colorIndex), lineWidth: AppTheme.Stroke.selected)
                        .padding(-(AppTheme.Stroke.selectedOffset + AppTheme.Stroke.selected))
                }
            }
            .shadow(color: ReflexLook.contact.color.opacity(landed ? 0.3 : 0.12), radius: landed ? 2 : 6, y: landed ? 2 : 8)
            // The tag sits on whichever side of the token has room on the track.
            .overlay(alignment: tagOnLeft ? Alignment.leading : Alignment.trailing) {
                tag.alignmentGuide(tagOnLeft ? HorizontalAlignment.leading : HorizontalAlignment.trailing) { d in
                    tagOnLeft ? d[.trailing] + AppTheme.Spacing.xs : d[.leading] - AppTheme.Spacing.xs
                }
            }
            .frame(width: size, height: size)
            .scaleEffect(x: 1, y: landed ? 1 : 1.05, anchor: .bottom)
            .offset(y: landed ? 0 : -14)
            .opacity(landed ? 1 : 0)
            .onAppear {
                guard animate else {
                    landed = true
                    return
                }
                withAnimation(AppTheme.Motion.setDown.delay(delay)) { landed = true }
            }
    }
}

// MARK: - Missed out

/// A player who didn't place this round: small avatar, name and why ("Too early", "Wrong answer", "Too slow").
private struct ReflexMissedRow: View {
    let line: Reflex.ResultLine
    let player: PlayerInfo
    let isMe: Bool

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            PlayerAvatarView(player: player, size: 26)
            Text(isMe ? "\(player.name) (you)" : player.name)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
            Spacer(minLength: AppTheme.Spacing.xs)
            Text(line.detail)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Leaderboard

/// Everyone still playing, ranked by points (ties share a place), with a bar showing the gap to the leader and the
/// points won this round on a sage chip. Rows land last place first, the leader last.
struct ReflexLeaderboard: View {
    let scoreboard: [Reflex.ScoreLine]
    var roundPoints: [PlayerID: Int] = [:]
    let players: [PlayerInfo]
    let me: PlayerID
    let title: String

    var body: some View {
        let rows = ReflexText.ranked(scoreboard)
        let top = max(1, rows.map(\.line.points).max() ?? 1)
        VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
            Text(title)
                .textRole(.eyebrow)
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(rows.enumerated()), id: \.element.line.id) { index, row in
                LeaderRow(rank: row.rank, line: row.line, player: reflexPlayer(row.line.player, in: players),
                          isMe: row.line.player == me, won: roundPoints[row.line.player] ?? 0, top: top,
                          delay: Double(min(rows.count - 1 - index, AppTheme.Motion.entranceStaggerCap - 1))
                              * AppTheme.Motion.standingsGap)
            }
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface(radius: AppTheme.Radius.card)
        .animation(AppTheme.Motion.screen, value: scoreboard)
    }
}

private struct LeaderRow: View {
    let rank: Int
    let line: Reflex.ScoreLine
    let player: PlayerInfo
    let isMe: Bool
    let won: Int
    let top: Int
    let delay: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            Group {
                if line.points > 0, let medal = StandingsFormatter.medal(forRank: rank) {
                    MedalView(medal, size: 20)
                } else {
                    Text(StandingsFormatter.ordinal(rank))
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            .frame(width: 32, alignment: .leading)
            PlayerAvatarView(player: player, size: 32, isHighlighted: rank == 1 && line.points > 0)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(isMe ? "\(player.name) (you)" : player.name)
                    .font(.subheadline.weight(isMe ? .bold : .semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(AppTheme.Surface.oat)
                        Capsule()
                            .fill(Color(adaptivePaletteIndex: player.colorIndex))
                            .frame(width: max(6, proxy.size.width * CGFloat(line.points) / CGFloat(top)))
                    }
                }
                .frame(height: 6)
            }
            if won > 0 {
                Text("+\(won)")
                    .textRole(.badge)
                    .foregroundStyle(AppTheme.Label.onSage)
                    .padding(.horizontal, AppTheme.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(AppTheme.Accent.sage, in: .capsule)
            }
            Text("\(line.points)")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(AppTheme.Ink.primary)
                .contentTransition(.numericText())
                .frame(minWidth: 28, alignment: .trailing)
        }
        .opacity(shown ? 1 : 0)
        .offset(y: shown || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
        .onAppear {
            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                .delay(reduceMotion ? 0 : delay)) { shown = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(StandingsFormatter.ordinal(rank)), \(isMe ? "\(player.name), you" : player.name), "
                                 + "\(line.points) point\(line.points == 1 ? "" : "s")"
                                 + (won > 0 ? ", plus \(won) this round" : "")))
    }
}

/// Shown if the session lingers on the finished match before the standings screen: the final leaderboard under a
/// trophy saucer.
struct ReflexFinalView: View {
    let view: Reflex.PublicView
    let players: [PlayerInfo]
    let me: PlayerID

    var body: some View {
        ScrollView {
            VStack(spacing: AppTheme.Spacing.m) {
                SaucerTile(systemImage: "trophy.fill", tint: AppTheme.Accent.butter, size: 72)
                ReflexLeaderboard(scoreboard: view.scoreboard, players: players, me: me, title: "Final scores")
            }
            .padding(.vertical, AppTheme.Spacing.xs)
        }
        .scrollIndicators(.hidden)
        .clipShape(.rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
    }
}
#endif
