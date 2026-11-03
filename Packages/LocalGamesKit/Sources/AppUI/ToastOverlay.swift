#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Shows a session's toasts (announcements, players leaving, and rejected moves — Networking turns every
/// `actionRejected` into an error toast) as untinted Liquid Glass capsules at the top of the screen that slide 8 pt
/// and fade. Each one dismisses
/// itself after a few seconds (see `ToastQueue`) or when tapped. Raw player IDs in messages are replaced by names.
public struct ToastOverlay: View {
    private let session: any PlaySession
    private let players: [PlayerInfo]
    @State private var queue = ToastQueue()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
            }
        }
        .padding(.horizontal, AppTheme.Spacing.gutter)
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: shown)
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
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: toast.resolvedSymbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(isError ? AppTheme.Accent.tomato : AppTheme.Accent.terracotta)
            Text(text)
                .font(.subheadline.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.s)
        .frame(minHeight: 44)
        .hudGlass(interactive: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Dismiss"))
    }
}
#endif
