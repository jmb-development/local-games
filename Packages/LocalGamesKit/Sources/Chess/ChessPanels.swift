#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// The crockery around the board (docs/ART_DIRECTION.md 4-5): every panel is opaque (cream card, hairline, warm
// shadow), never glass, because it is content on the table rather than chrome over it.

/// The one-line "whose move" status on solid crockery: cream with ink normally, painted in my deep colour on my
/// move (tomato when I am in check), with a bounce of its symbol. No haptic of its own: every move already plays
/// one from the game's effects, and two within 80 ms would blur together.
struct ChessTurnLine: View {
    let text: String
    let isMyTurn: Bool
    let tint: Color
    let systemImage: String?

    @Environment(\.self) private var environment

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: systemImage ?? (isMyTurn ? "hand.point.down.fill" : "hourglass"))
                .symbolEffect(.bounce, value: isMyTurn)
                .contentTransition(.symbolEffect(.replace))
            SwapText(text)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .font(.headline)
        .fontDesign(.rounded)
        .foregroundStyle(isMyTurn ? Color.readableLabel(on: tint, in: environment) : AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .frame(minHeight: 40)
        .hudSolid(in: Capsule(), tint: isMyTurn ? tint : nil)
        .animation(AppTheme.Motion.state, value: isMyTurn)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// A player's card above or below the board: avatar with their mark (butter ring on their move), name, which
/// side they play with a small piece of that wood, and their tray of captured pieces with any material lead.
/// On their move the card is raised with a 2 pt outline in their deep colour, so the turn never depends on
/// colour alone.
struct ChessPlayerBar: View {
    let player: PlayerInfo?
    let name: String
    let color: PieceColor
    let isTurn: Bool
    let isMe: Bool
    /// A computer player choosing its move: shows an animated "thinking" mark.
    var isThinking = false
    /// Opponent pieces this player has taken.
    let captured: [PieceKind]
    /// Material lead in points, if ahead.
    let advantage: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let radius = AppTheme.Radius.tile

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            if let player {
                PlayerAvatarView(player: player, size: 36, isHighlighted: isTurn)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 36)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: AppTheme.Spacing.xxs) {
                    Text(name)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if isMe, let player {
                        Text("You")
                            .font(.caption2.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color(buttonPaletteIndex: player.colorIndex), in: .capsule)
                    }
                }
                HStack(spacing: AppTheme.Spacing.xxs) {
                    ChessPieceView(piece: Piece(color, .king), size: 18, shadow: false)
                    Text(sideText)
                        .font(.caption.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                    if isThinking {
                        Image(systemName: "ellipsis")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.Ink.secondary)
                            .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !reduceMotion)
                            .transition(.opacity)
                            .accessibilityHidden(true)
                    }
                }
            }
            Spacer(minLength: AppTheme.Spacing.xxs)
            CapturedTray(kinds: captured, color: color.opponent, advantage: advantage)
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .frame(maxWidth: .infinity, minHeight: 56)
        .cardSurface(radius: Self.radius, raised: isTurn, elevation: .contact)
        .selectionOutline(isTurn ? deep : nil, radius: Self.radius)
        .animation(AppTheme.Motion.state, value: isTurn)
        .animation(AppTheme.Motion.state, value: isThinking)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var deep: Color { player.map { Color(buttonPaletteIndex: $0.colorIndex) } ?? AppTheme.accent }

    private var sideText: String {
        guard isTurn else { return color.name }
        return isThinking ? "\(color.name), thinking" : "\(color.name), to move"
    }

    private var accessibilityText: String {
        var parts = ["\(isMe ? "You, \(name)" : name), \(color.name)"]
        if isTurn { parts.append(isThinking ? "thinking" : "to move") }
        if !captured.isEmpty {
            parts.append("captured " + CapturedTray.spoken(captured))
        }
        if let advantage { parts.append("ahead by \(advantage)") }
        return parts.joined(separator: ", ")
    }
}

/// A small wooden tray the taken pieces are laid in, overlapping, most valuable first, with "+N" for a material
/// lead. A new piece drops into its place with `Motion.setDown`. Empty, it is just the tray.
struct CapturedTray: View {
    let kinds: [PieceKind]
    /// Colour of the captured pieces.
    let color: PieceColor
    let advantage: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let pieceSize: CGFloat = 22

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            HStack(spacing: -Self.pieceSize * 0.5) {
                ForEach(items) { item in
                    ChessPieceView(piece: Piece(color, item.kind), size: Self.pieceSize, shadow: false)
                        .transition(reduceMotion ? AnyTransition.opacity
                                    : AnyTransition.scale(scale: 1.4).combined(with: .offset(y: -8)).combined(with: .opacity))
                }
            }
            .padding(.horizontal, AppTheme.Spacing.xxs)
            .frame(minWidth: 40, minHeight: Self.pieceSize + 6)
            .background { TrayWell() }
            if let advantage {
                Text("+\(advantage)")
                    .textRole(.badge)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .contentTransition(.numericText(value: Double(advantage)))
                    .transition(.opacity)
            }
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: kinds)
        .animation(AppTheme.Motion.state, value: advantage)
    }

    /// Stable identities ("knight 2"), so a new capture slides in where it belongs without the rest re-appearing.
    private struct Item: Identifiable {
        let id: String
        let kind: PieceKind
    }

    private var items: [Item] {
        var seen: [PieceKind: Int] = [:]
        return kinds.map { kind in
            seen[kind, default: 0] += 1
            return Item(id: "\(kind.rawValue)-\(seen[kind] ?? 0)", kind: kind)
        }
    }

    /// "2 pawns, knight".
    static func spoken(_ kinds: [PieceKind]) -> String {
        var counts: [(PieceKind, Int)] = []
        for k in kinds {
            if let i = counts.firstIndex(where: { $0.0 == k }) { counts[i].1 += 1 } else { counts.append((k, 1)) }
        }
        return counts.map { $0.1 == 1 ? $0.0.name : "\($0.1) \($0.0.name)s" }.joined(separator: ", ")
    }
}

/// The tray itself: a recessed wooden well (the board's walnut-stained oak), darker along its top inside edge
/// where the rim shades it and lit along the bottom.
private struct TrayWell: View {
    var body: some View {
        let shape = Capsule()
        shape
            .fill(LinearGradient(colors: [ChessLook.darkSquare.mixed(with: KitchenPalette.woodDark, amount: 0.35).color,
                                          ChessLook.darkSquare.color],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [KitchenPalette.contact.color.opacity(0.45),
                                                           KitchenPalette.chalk.color.opacity(0.35)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1.5)
            }
            .accessibilityHidden(true)
    }
}

/// The moves in SAN as numbered pairs on a cream card, the newest on a butter chip (the same butter as the
/// last-move squares on the board) and scrolled into view.
struct ChessMoveList: View {
    let san: [String]
    /// Vertical list (landscape side column) or a single scrolling row (portrait).
    let vertical: Bool

    var body: some View {
        let pairs = ChessPresentation.movePairs(san)
        Group {
            if pairs.isEmpty {
                Text("No moves yet")
                    .textRole(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: vertical ? .infinity : nil)
                    .padding(.vertical, AppTheme.Spacing.xs)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(vertical ? .vertical : .horizontal) {
                        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                              : AnyLayout(HStackLayout(spacing: 14))
                        layout {
                            ForEach(pairs) { pair in row(pair).id(pair.id) }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, AppTheme.Spacing.xs)
                        .frame(maxWidth: vertical ? .infinity : nil, alignment: .leading)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(pairs.last?.id, anchor: vertical ? .bottom : .trailing) }
                    .onChange(of: san.count) { _, _ in
                        withAnimation(AppTheme.Motion.state) {
                            proxy.scrollTo(pairs.last?.id, anchor: vertical ? .bottom : .trailing)
                        }
                    }
                }
            }
        }
        .cardSurface(radius: AppTheme.Radius.tile, glaze: false, elevation: .contact)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Moves"))
        .accessibilityValue(Text(spokenMoves(pairs)))
    }

    private func row(_ pair: ChessPresentation.MovePair) -> some View {
        HStack(spacing: 6) {
            Text("\(pair.number).")
                .foregroundStyle(AppTheme.Ink.secondary)
                .monospacedDigit()
            moveText(pair.white, isLast: pair.whiteIndex == san.count - 1)
            if let black = pair.black {
                moveText(black, isLast: pair.whiteIndex + 1 == san.count - 1)
            }
        }
        .font(.subheadline.weight(.medium))
        .fontDesign(.rounded)
    }

    private func moveText(_ text: String, isLast: Bool) -> some View {
        Text(text)
            .fontWeight(isLast ? .bold : .medium)
            .foregroundStyle(isLast ? AppTheme.Label.onButter : AppTheme.Ink.primary)
            .padding(.horizontal, isLast ? 6 : 0)
            .padding(.vertical, isLast ? 2 : 0)
            .background(isLast ? AppTheme.Accent.butter : Color.clear, in: .capsule)
    }

    private func spokenMoves(_ pairs: [ChessPresentation.MovePair]) -> String {
        guard !pairs.isEmpty else { return "No moves yet" }
        return pairs.suffix(3).map { "\($0.number). \($0.white)\($0.black.map { " \($0)" } ?? "")" }.joined(separator: ", ")
    }
}

/// Choose the piece a pawn becomes: a cream card with the four pieces on maple tiles. Dims the screen with a
/// warm shade; tapping outside cancels.
struct PromotionPicker: View {
    let color: PieceColor
    let onPick: (PieceKind) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            AppTheme.Shadow.warm.opacity(0.3)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)
                .accessibilityHidden(true)
            VStack(spacing: AppTheme.Spacing.m) {
                Text("Promote to")
                    .textRole(.cardTitle)
                    .foregroundStyle(AppTheme.Ink.primary)
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(PieceKind.promotionChoices, id: \.self) { kind in
                        Button { onPick(kind) } label: {
                            ChessPieceView(piece: Piece(color, kind), size: 56)
                                .frame(width: 64, height: 64)
                                .background(ChessLook.lightSquare.color,
                                            in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                                        .strokeBorder(AppTheme.Shadow.warm.opacity(0.25), lineWidth: AppTheme.Stroke.hairline)
                                }
                                .elevation(.contact)
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(Text(kind.name.capitalized))
                    }
                }
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(.capsuleSecondary)
            }
            .padding(AppTheme.Spacing.l)
            .cardSurface(radius: AppTheme.Radius.sheet, raised: true, elevation: .lifted)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}
#endif
