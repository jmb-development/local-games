import Foundation

// MARK: - The perk catalogue (spec 5.3)

extension PerkDuel {
    /// One entry per perk a family has listed, sorted by raw value. Built once from every package's `rows`.
    public static let catalogue: [PerkDef] = perkPackages.flatMap { $0.rows }.map(PerkDef.init).sorted { $0.perk < $1.perk }

    /// Raw value to index into `catalogue` (-1 = not listed yet).
    private static let catalogueIndex: [Int] = {
        var index = Array(repeating: -1, count: Perk.idLimit)
        // The first row for a perk wins, so a doubled row cannot move the rest.
        for (k, d) in catalogue.enumerated() where index[d.perk.rawValue] < 0 { index[d.perk.rawValue] = k }
        return index
    }()

    /// Stand-ins for perks no family has listed, by raw value.
    private static let unlisted: [Int: PerkDef] = {
        var out: [Int: PerkDef] = [:]
        for p in Perk.allCases where catalogueIndex[p.rawValue] < 0 { out[p.rawValue] = PerkDef(unlisted: p) }
        return out
    }()

    static func def(_ perk: Perk) -> PerkDef {
        let k = catalogueIndex[perk.rawValue]
        return k >= 0 ? catalogue[k] : (unlisted[perk.rawValue] ?? PerkDef(unlisted: perk))
    }

    static func isListed(_ perk: Perk) -> Bool { catalogueIndex[perk.rawValue] >= 0 }

    /// Every listed perk in id order (what offers draw from).
    static let allPerks: [Perk] = catalogue.map(\.perk)
}
