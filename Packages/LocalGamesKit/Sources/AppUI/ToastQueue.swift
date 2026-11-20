import Foundation
import Networking

/// Decides which session toasts are on screen and when each one should go away.
///
/// Sessions keep a short list of toasts (`PlaySession.toasts`) but never dismiss them; the overlay feeds that list
/// to `sync(_:now:)`, shows `visible`, and calls `dismissToast` for every ID that `expired(now:)` returns.
/// Each toast's clock starts when the queue first sees it, so a burst of toasts doesn't all vanish at once.
public struct ToastQueue: Equatable, Sendable {
    /// At most this many toasts are shown at once (the newest ones).
    public var maxVisible: Int
    /// Minimum time an info toast stays up.
    public var infoDuration: TimeInterval
    /// Minimum time an error toast stays up (errors are read more carefully).
    public var errorDuration: TimeInterval
    /// Extra reading time per character beyond the first 30.
    public var perCharacter: TimeInterval
    /// Upper bound for any single toast.
    public var maxDuration: TimeInterval

    /// Toasts currently tracked, oldest first.
    public private(set) var toasts: [Toast] = []
    /// When each tracked toast was first seen (while `held`, the clock hasn't started: it starts when the hold ends).
    public private(set) var firstSeen: [Toast.ID: Date] = [:]
    /// The game's slot is busy with its own banner (`sessionToastSlot(holding:)`, a home run): nothing shows and no
    /// clock runs; the toasts wait, and each gets its full time once the hold ends.
    public private(set) var held = false

    /// The least height of a toast drawn in a game's slot: a full touch target (it dismisses on tap).
    public static let slotToastHeight: CGFloat = 44

    /// Creates a queue with sensible defaults (3 visible, info 2.5 s, error 4 s).
    public init(maxVisible: Int = 3, infoDuration: TimeInterval = 2.5, errorDuration: TimeInterval = 4,
                perCharacter: TimeInterval = 0.04, maxDuration: TimeInterval = 7) {
        self.maxVisible = max(1, maxVisible)
        self.infoDuration = infoDuration
        self.errorDuration = errorDuration
        self.perCharacter = perCharacter
        self.maxDuration = maxDuration
    }

    /// How long `toast` stays on screen once shown.
    public func duration(for toast: Toast) -> TimeInterval {
        let base = toast.style == .error ? errorDuration : infoDuration
        let extra = Double(max(0, toast.message.count - 30)) * perCharacter
        return min(maxDuration, base + extra)
    }

    /// Adopts the session's current list: new toasts start their clock at `now`, removed ones are forgotten.
    /// `held`: the slot is busy (`held`); while it is, every clock restarts at `now`, so the toasts waiting get their
    /// full time from the moment the hold ends.
    public mutating func sync(_ current: [Toast], now: Date, held: Bool = false) {
        toasts = current
        let ids = Set(current.map(\.id))
        firstSeen = firstSeen.filter { ids.contains($0.key) }
        for t in current where firstSeen[t.id] == nil { firstSeen[t.id] = now }
        if held || self.held {
            for id in firstSeen.keys { firstSeen[id] = now }
        }
        self.held = held
    }

    /// The newest `maxVisible` toasts: the ones on screen unless the slot is held.
    private var newest: [Toast] { Array(toasts.suffix(maxVisible)) }

    /// The toasts to draw, oldest first (only the newest `maxVisible`; none while `held`).
    public var visible: [Toast] { held ? [] : newest }

    /// When `toast` should be dismissed, if tracked. Toasts hidden behind newer ones expire on the same schedule.
    public func deadline(for toast: Toast) -> Date? {
        firstSeen[toast.id].map { $0.addingTimeInterval(duration(for: toast)) }
    }

    /// IDs whose time is up at `now`. Toasts pushed out of the newest `maxVisible` by newer ones expire
    /// immediately; while `held` nothing else does.
    public func expired(now: Date) -> [Toast.ID] {
        let shown = Set(newest.map(\.id))
        return toasts.filter { t in
            guard shown.contains(t.id) else { return true }
            guard !held, let d = deadline(for: t) else { return false }
            return d <= now
        }.map(\.id)
    }

    /// The earliest moment something expires, or `nil` when nothing is tracked (or, while `held`, nothing is due).
    public var nextDeadline: Date? {
        let shown = Set(newest.map(\.id))
        if toasts.contains(where: { !shown.contains($0.id) }) { return firstSeen.values.min() ?? Date.distantPast }
        if held { return nil }
        return toasts.compactMap { deadline(for: $0) }.min()
    }
}
