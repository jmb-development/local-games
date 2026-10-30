import Foundation

/// A turn action sent to the host that hasn't been answered yet, so the screen can react on the tap instead of
/// waiting for the host's view to come back (and so an impatient second tap doesn't earn a "not your turn"
/// toast). A joining phone sees its own move only after a network round trip.
///
/// The action is remembered together with a *token*: any value that changes once the host has applied it
/// (a move counter, the player's private view…). It counts as pending only while the current token still
/// equals the one it was sent at, so it ends by itself when the answer arrives. Unrelated updates that leave
/// the token alone don't end it early. A refusal or a timeout ends it with `clear()` (see
/// `View.releasesPending(_:error:)`).
///
///     @State private var pending = PendingAction<Int>()
///     …
///     guard pending.begin(at: view.moveNumber) else { return }
///     context.send(.draw)
///     …
///     .disabled(pending.isPending(at: view.moveNumber))
public struct PendingAction<Token: Equatable>: Equatable {
    /// The token the unanswered action was sent at, or `nil` when nothing is waiting.
    public private(set) var sentAt: Token?

    /// Nothing waiting.
    public init() {}

    /// True while an action sent at `current` has not been answered.
    public func isPending(at current: Token) -> Bool {
        sentAt == current
    }

    /// Records an action sent at `current`. Returns false (and changes nothing) when one is already waiting,
    /// so the caller can drop a double tap.
    @discardableResult
    public mutating func begin(at current: Token) -> Bool {
        guard !isPending(at: current) else { return false }
        sentAt = current
        return true
    }

    /// Forgets the waiting action (the host refused it, or never answered).
    public mutating func clear() { sentAt = nil }
}

#if os(iOS)
import SwiftUI

public extension View {
    /// Ends `pending` when the host refuses an action (`error` becomes non-nil; the session already toasts
    /// why) or when no answer arrives within `timeout`, so the controls never stay locked.
    func releasesPending<Token: Equatable>(_ pending: Binding<PendingAction<Token>>, error: String?,
                                           timeout: Duration = .seconds(1.5)) -> some View {
        modifier(PendingRelease(pending: pending, error: error, timeout: timeout))
    }
}

private struct PendingRelease<Token: Equatable>: ViewModifier {
    @Binding var pending: PendingAction<Token>
    let error: String?
    let timeout: Duration

    func body(content: Content) -> some View {
        content
            .onChange(of: error) { _, error in
                if error != nil { pending.clear() }
            }
            .task(id: pending) {
                // Restarts for every new send; an answered action just clears late, which changes nothing.
                guard pending.sentAt != nil else { return }
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                pending.clear()
            }
    }
}
#endif
