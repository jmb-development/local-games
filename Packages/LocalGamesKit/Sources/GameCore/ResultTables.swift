import Foundation

/// A small table a game adds to its results screen under the standings, such as a box score. Plain strings, so
/// the results screen draws any game's table the same way and an older phone simply leaves it out.
public struct ResultTable: Hashable, Codable, Sendable {
    public struct Row: Hashable, Codable, Sendable {
        /// The row's name: a team, "Total", or a player's raw id when `playerID` is set (the screen shows the
        /// player's name instead).
        public var label: String
        public var playerID: PlayerID?
        /// One value per column.
        public var cells: [String]
        /// A totals row, drawn bold.
        public var isTotal: Bool
        /// What VoiceOver reads for the row; nil reads the label and each column's header and value.
        public var spoken: String?

        public init(label: String, playerID: PlayerID? = nil, cells: [String], isTotal: Bool = false,
                    spoken: String? = nil) {
            self.label = label
            self.playerID = playerID
            self.cells = cells
            self.isTotal = isTotal
            self.spoken = spoken
        }

        enum CodingKeys: String, CodingKey { case label, playerID, cells, isTotal, spoken }

        /// Decodes a row; a player row's label may be left out (it is the player's id), and `isTotal` when false.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            playerID = try c.decodeIfPresent(PlayerID.self, forKey: .playerID)
            guard let label = try c.decodeIfPresent(String.self, forKey: .label) ?? playerID?.rawValue else {
                throw DecodingError.keyNotFound(CodingKeys.label, .init(codingPath: c.codingPath,
                                                                        debugDescription: "A row needs a label"))
            }
            self.label = label
            cells = try c.decode([String].self, forKey: .cells)
            isTotal = try c.decodeIfPresent(Bool.self, forKey: .isTotal) ?? false
            spoken = try c.decodeIfPresent(String.self, forKey: .spoken)
        }

        /// Encodes only what a row needs: no label when it is the player's id, no `isTotal` when false.
        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            if label != playerID?.rawValue { try c.encode(label, forKey: .label) }
            try c.encodeIfPresent(playerID, forKey: .playerID)
            try c.encode(cells, forKey: .cells)
            if isTotal { try c.encode(isTotal, forKey: .isTotal) }
            try c.encodeIfPresent(spoken, forKey: .spoken)
        }
    }

    /// Heading over the table, e.g. "Runs by inning".
    public var title: String
    /// Short column headers, one per cell, e.g. ["1", "2", "3", "R", "H"].
    public var columns: [String]
    /// What each header means in words, for VoiceOver (same count as `columns`; empty: the headers themselves).
    public var spokenColumns: [String]
    public var rows: [Row]

    public init(title: String, columns: [String], spokenColumns: [String] = [], rows: [Row]) {
        self.title = title
        self.columns = columns
        self.spokenColumns = spokenColumns
        self.rows = rows
    }

    /// What VoiceOver reads for `row`: its own line, or the label and every column in words.
    public func spoken(_ row: Row, label: String) -> String {
        if let spoken = row.spoken { return spoken }
        let names = spokenColumns.count == columns.count ? spokenColumns : columns
        let parts = zip(names, row.cells).map { "\($0) \($1)" }
        return ([label] + parts).joined(separator: ", ")
    }
}

/// One player singled out on the results screen with a short reason, e.g. "Player of the game: 2 hits and a home
/// run".
public struct ResultSpotlight: Hashable, Codable, Sendable {
    /// e.g. "Player of the game".
    public var title: String
    public var playerID: PlayerID
    /// A short plain phrase, e.g. "2 hits, a home run and 3 RBIs".
    public var reason: String

    public init(title: String, playerID: PlayerID, reason: String) {
        self.title = title
        self.playerID = playerID
        self.reason = reason
    }
}
