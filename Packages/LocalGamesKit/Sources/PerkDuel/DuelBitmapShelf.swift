/// Which maps' bitmaps are kept, being built or no longer wanted: `DuelAssets`' bookkeeping, apart from the bitmaps
/// themselves so it is tested everywhere. Values only; `DuelAssets` guards it with its lock.
///
/// The bitmaps are kept while an arena is on screen (`appeared`, `disappeared`) and let go when the last one leaves:
/// a rematch's arena may appear before or after the old one disappears.
struct DuelBitmapShelf<Key: Hashable, Built> {
    private(set) var built: [Key: Built] = [:]
    private(set) var building: Set<Key> = []
    /// Being built for an arena that has since gone: thrown away when done, unless asked for again meanwhile.
    private var abandoned: Set<Key> = []
    private var arenas: Set<ObjectIdentifier> = []

    /// Asks for `key`, letting go of the built ones `keep` says no to. True when the caller is to build it now (it is
    /// neither built nor being built).
    mutating func want(_ key: Key, keeping keep: (Key) -> Bool) -> Bool {
        abandoned.remove(key)
        guard built[key] == nil, !building.contains(key) else { return false }
        building.insert(key)
        built = built.filter { keep($0.key) }
        return true
    }

    /// `key`'s build is done.
    mutating func finish(_ key: Key, _ value: Built) {
        building.remove(key)
        if abandoned.remove(key) == nil { built[key] = value }
    }

    mutating func appeared(_ arena: ObjectIdentifier) {
        arenas.insert(arena)
    }

    /// An arena left the screen. After the last one, everything built (or still being built) is let go.
    mutating func disappeared(_ arena: ObjectIdentifier) {
        arenas.remove(arena)
        guard arenas.isEmpty else { return }
        built.removeAll()
        abandoned = building
    }
}
