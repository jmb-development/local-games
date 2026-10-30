#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// A player's capsule above or below the board: avatar (glowing on their move), name, colour, the pieces they
/// have captured and their material lead.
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

    var body: some View {
        HStack(spacing: 10) {
            if let player {
                PlayerAvatarView(player: player, size: 32, isHighlighted: isTurn)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(isMe ? "\(name) (you)" : name)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Circle()
                        .fill(color == .white ? Color.white : Color.black)
                        .overlay { Circle().strokeBorder(Color.secondary, lineWidth: 1) }
                        .frame(width: 9, height: 9)
                    Text(color.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if isThinking {
                        Image(systemName: "ellipsis")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                            .transition(.opacity)
                            .accessibilityHidden(true)
                    }
                }
            }
            .fontDesign(.rounded)
            Spacer(minLength: 4)
            CapturedPiecesView(kinds: captured, color: color.opponent, advantage: advantage)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .glassEffect(isTurn ? Glass.regular.tint(tintColor.opacity(0.35)) : Glass.regular, in: .capsule)
        .animation(.snappy, value: isTurn)
        .animation(.snappy, value: isThinking)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var tintColor: Color { player.map { Color(player: $0) } ?? AppTheme.accent }

    private var accessibilityText: String {
        var parts = ["\(isMe ? "You, \(name)" : name), \(color.name)"]
        if isTurn { parts.append(isThinking ? "thinking" : "to move") }
        if !captured.isEmpty {
            parts.append("captured " + CapturedPiecesView.spoken(captured))
        }
        if let advantage { parts.append("ahead by \(advantage)") }
        return parts.joined(separator: ", ")
    }
}

/// Small overlapping glyphs of captured pieces with "+N" for a material lead.
struct CapturedPiecesView: View {
    let kinds: [PieceKind]
    /// Colour of the captured pieces.
    let color: PieceColor
    let advantage: Int?

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: -9) {
                ForEach(Array(kinds.enumerated()), id: \.offset) { _, kind in
                    ChessPieceView(piece: Piece(color, kind), size: 20)
                }
            }
            if let advantage {
                Text("+\(advantage)")
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .animation(.snappy, value: kinds)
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

/// The moves in SAN as numbered pairs, newest highlighted and scrolled into view.
struct ChessMoveList: View {
    let san: [String]
    /// Vertical list (landscape side column) or a single scrolling row (portrait).
    let vertical: Bool

    var body: some View {
        let pairs = ChessPresentation.movePairs(san)
        Group {
            if pairs.isEmpty {
                Text("No moves yet")
                    .font(.subheadline)
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: vertical ? .infinity : nil)
                    .padding(.vertical, 8)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(vertical ? .vertical : .horizontal) {
                        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                                              : AnyLayout(HStackLayout(spacing: 14))
                        layout {
                            ForEach(pairs) { pair in row(pair).id(pair.id) }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frame(maxWidth: vertical ? .infinity : nil, alignment: .leading)
                    }
                    .scrollIndicators(.hidden)
                    .onAppear { proxy.scrollTo(pairs.last?.id, anchor: vertical ? .bottom : .trailing) }
                    .onChange(of: san.count) { _, _ in
                        withAnimation(.snappy) { proxy.scrollTo(pairs.last?.id, anchor: vertical ? .bottom : .trailing) }
                    }
                }
            }
        }
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Moves"))
        .accessibilityValue(Text(spokenMoves(pairs)))
    }

    private func row(_ pair: ChessPresentation.MovePair) -> some View {
        HStack(spacing: 6) {
            Text("\(pair.number).")
                .foregroundStyle(.secondary)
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
            .padding(.horizontal, isLast ? 6 : 0)
            .padding(.vertical, isLast ? 2 : 0)
            .background(isLast ? AppTheme.accent.opacity(0.2) : Color.clear, in: .capsule)
    }

    private func spokenMoves(_ pairs: [ChessPresentation.MovePair]) -> String {
        guard !pairs.isEmpty else { return "No moves yet" }
        return pairs.suffix(3).map { "\($0.number). \($0.white)\($0.black.map { " \($0)" } ?? "")" }.joined(separator: ", ")
    }
}

/// Choose the piece a pawn becomes. Dims the screen; tapping outside cancels.
struct PromotionPicker: View {
    let color: PieceColor
    let onPick: (PieceKind) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)
                .accessibilityHidden(true)
            VStack(spacing: 14) {
                Text("Promote to")
                    .font(.headline)
                    .fontDesign(.rounded)
                HStack(spacing: 10) {
                    ForEach(PieceKind.promotionChoices, id: \.self) { kind in
                        Button { onPick(kind) } label: {
                            ChessPieceView(piece: Piece(color, kind), size: 56)
                                .frame(width: 64, height: 64)
                                .background(ChessBoardTheme.light, in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(kind.name.capitalized))
                    }
                }
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(.glass)
            }
            .padding(20)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
    }
}
#endif
