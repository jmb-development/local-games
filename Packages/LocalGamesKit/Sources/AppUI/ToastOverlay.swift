#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Shows a session's toasts (announcements, players leaving, and rejected moves — Networking turns every
/// `actionRejected` into an error toast) as Liquid Glass bubbles at the top of the screen. Each one dismisses
/// itself after a few seconds (see `ToastQueue`) or when tapped. Raw player IDs in messages are replaced by names.
public struct ToastOverlay: View {
    private let session: any PlaySession
    private let players: [PlayerInfo]
    @State private var queue = ToastQueue()

    /// Creates the overlay. `players` names IDs in messages (defaults to the lobby).
    public init(session: any PlaySession, players: [PlayerInfo]? = nil) {
        self.session = session
        self.players = players ?? session.lobby.players
    }

    /// The view content.
    public var body: some View {
        let shown = Array(session.toasts.suffix(queue.maxVisible))
        VStack(spacing: AppTheme.Spacing.xs) {
            ForEach(shown) { toast in
                ToastBubble(toast: toast, text: PlayerNameResolver.replacingIDs(in: toast.message, players: players))
                    .onTapGesture { session.dismissToast(toast.id) }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: shown)
        .sensoryFeedback(trigger: latestErrorID) { old, new -> SensoryFeedback? in
            (new ?? 0) > (old ?? 0) ? SensoryFeedback.error : nil
        }
        .task(id: session.toasts) { await expireToasts() }
    }

    private var latestErrorID: Int? { session.toasts.last(where: { $0.style == .error })?.id }

    private func expireToasts() async {
        queue.sync(session.toasts, now: Date())
        while let deadline = queue.nextDeadline {
            // Always sleep a little, so a toast the session refuses to drop can never spin the main actor.
            try? await Task.sleep(for: .seconds(max(0.05, deadline.timeIntervalSinceNow)))
            if Task.isCancelled { return }
            for id in queue.expired(now: Date()) { session.dismissToast(id) }
            queue.sync(session.toasts, now: Date())
        }
    }
}

private struct ToastBubble: View {
    let toast: Toast
    let text: String

    var body: some View {
        let isError = toast.style == .error
        HStack(spacing: AppTheme.Spacing.s) {
            Image(systemName: toast.resolvedSymbol)
                .foregroundStyle(isError ? Color(paletteIndex: 0) : AppTheme.accent)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.s)
        .glassEffect(isError ? Glass.regular.tint(Color(paletteIndex: 0).opacity(0.25)) : Glass.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Dismiss"))
    }
}
#endif
