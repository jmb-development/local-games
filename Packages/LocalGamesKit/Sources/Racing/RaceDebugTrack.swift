import Foundation

#if DEBUG
extension RaceTracks {
    /// DEBUG only, for checking one track: the launch argument `-LGDebugRaceTrack <track>` makes a match against
    /// the computer (`-LGDebugScreen play:racing`, or any quick start) race on that track instead of a random one.
    /// `<track>` is a slot index 0 to 15 (`RaceTracks.all`: the scene tracks in the slots they have taken, the
    /// Bake Sale Cup's in 12 to 15), a track's name in any case with or without spaces and apostrophes
    /// (`GardenGames`, `"Garden Games"`, `grills-on`), or `gen:<seed>` for a generated circuit. Read once; unknown
    /// values are ignored.
    static let debugQuickStart: RaceTrackID? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-LGDebugRaceTrack"), i + 1 < args.count else { return nil }
        return debugTrack(named: args[i + 1])
    }()

    /// The track `value` names (see `debugQuickStart`), or nil.
    static func debugTrack(named value: String) -> RaceTrackID? {
        if let slot = Int(value), RaceTracks.all.indices.contains(slot) { return .classic(slot) }
        if value.lowercased().hasPrefix("gen:"), let seed = UInt32(value.dropFirst(4)) { return .generated(seed: seed) }
        func plain(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        let wanted = plain(value)
        guard !wanted.isEmpty, let slot = RaceTracks.all.firstIndex(where: { plain($0.name) == wanted }) else { return nil }
        return .classic(slot)
    }
}
#endif
