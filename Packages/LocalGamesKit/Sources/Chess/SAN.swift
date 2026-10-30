import Foundation

public extension Position {
    /// Standard Algebraic Notation for a legal `move` in this position, e.g. "Nbd7", "exd6", "e8=Q+", "O-O-O#".
    /// Returns nil when `move` is not legal.
    func san(for move: Move) -> String? {
        let legal = legalMoves()
        guard legal.contains(move), let piece = piece(at: move.from) else { return nil }
        var text: String
        if piece.kind == .king && abs(move.to.file - move.from.file) == 2 {
            text = move.to.file == 6 ? "O-O" : "O-O-O"
        } else {
            let isCapture = self.piece(at: move.to) != nil || (piece.kind == .pawn && move.from.file != move.to.file)
            text = ""
            if piece.kind == .pawn {
                if isCapture { text.append(Square.fileNames[move.from.file]) }
            } else {
                text.append(piece.kind.letter)
                // Disambiguate between identical pieces that could reach the same square.
                let rivals = legal.filter { other in
                    other.to == move.to && other.from != move.from && self.piece(at: other.from) == piece
                }
                if !rivals.isEmpty {
                    let sameFile = rivals.contains { $0.from.file == move.from.file }
                    let sameRank = rivals.contains { $0.from.rank == move.from.rank }
                    if !sameFile {
                        text.append(Square.fileNames[move.from.file])
                    } else if !sameRank {
                        text += String(move.from.rank + 1)
                    } else {
                        text += move.from.name
                    }
                }
            }
            if isCapture { text += "x" }
            text += move.to.name
            if let promo = move.promotion { text += "=" + String(promo.letter) }
        }
        var after = self
        after.play(move)
        if after.isInCheck { text += after.hasLegalMove ? "+" : "#" }
        return text
    }

    /// The legal move written as `san` (check marks, annotations and "0-0" style castling are accepted).
    func move(fromSAN san: String) -> Move? {
        let clean = san.replacingOccurrences(of: "0", with: "O")
            .trimmingCharacters(in: CharacterSet(charactersIn: "+#!? "))
        for m in legalMoves() {
            guard let s = self.san(for: m) else { continue }
            if s.trimmingCharacters(in: CharacterSet(charactersIn: "+#")) == clean { return m }
        }
        return nil
    }
}
