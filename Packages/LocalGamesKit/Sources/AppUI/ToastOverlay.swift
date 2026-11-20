#if os(iOS)
import SwiftUI
import GameCore
import Networking

/// Shows a session's toasts (announcements, players leaving, and rejected moves — Networking turns every
/// `actionRejected` into an error toast) as untinted Liquid Glass capsules at the top of the screen that slide 8 pt
/// and fade. Each one dismisses
/// itself after a few seconds (see `ToastQueue`) or when tapped. Raw player IDs in messages are replaced by names.
///
/// When the game declares a top banner slot (`sessionToastSlot()`, passed in as `slot`, in this view's
/// coordinates), toasts go there instead, one at a time on one line: the newest replaces the one before at once
/// (`ToastQueue` with one visible), and the game steps its own banner in the slot aside (`\.sessionToastShowing`),
/// so nothing at the top draws over anything else. While the game holds its slot (`slotHeld`, its own banner such as
/// a home run has it), toasts wait unshown, their clocks stopped, and show once it ends. A toast in the slot is at
/// least `ToastQueue.slotToastHeight` (44 pt) tall, a full touch target.
public struct ToastOverlay: View {
    private let session: any PlaySession
    private let players: [PlayerInfo]
    private let slot: CGRect?
    private let slotHeld: Bool
    @State private var queue = ToastQueue()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Creates the overlay. `players` names IDs in messages (defaults to the lobby); `slot` is the game's top
    /// banner slot, if it declared one, and `slotHeld` whether the game's own banner holds it now.
    public init(session: any PlaySession, players: [PlayerInfo]? = nil, slot: CGRect? = nil, slotHeld: Bool = false) {
        self.session = session
        self.players = players ?? session.lobby.players
        self.slot = slot
        self.slotHeld = slot != nil && slotHeld
    }

    /// How many toasts show at once: one in a game's slot, else the queue's usual few.
    private var maxVisible: Int { slot == nil ? ToastQueue().maxVisible : 1 }

    /// The view content.
    public var body: some View {
        let shown = slotHeld ? [] : Array(session.toasts.suffix(maxVisible))
        Group {
            if let slot {
                ZStack {
                    ForEach(shown) { toast in
                        ToastBubble(toast: toast, text: text(of: toast), singleLine: true,
                                    height: max(slot.height, ToastQueue.slotToastHeight))
                            .frame(maxWidth: slot.width)
                            .onTapGesture { session.dismissToast(toast.id) }
                            .transition(.opacity)
                    }
                }
                .frame(width: slot.width, height: max(slot.height, ToastQueue.slotToastHeight))
                .position(x: slot.midX, y: slot.midY)
            } else {
                VStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(shown) { toast in
                        ToastBubble(toast: toast, text: text(of: toast))
                            .onTapGesture { session.dismissToast(toast.id) }
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -8)))
                    }
                }
                // A long message wraps at a readable width on an iPad instead of running across the window.
                // Phones are narrower than this, so nothing changes there.
                .frame(maxWidth: CGFloat(ScreenLayout.sheetWidth))
                .padding(.horizontal, AppTheme.Spacing.gutter)
                .padding(.top, 4)
                .frame(maxWidth: .infinity)
            }
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: shown)
        .sensoryFeedback(trigger: latestErrorID) { old, new -> SensoryFeedback? in
            (new ?? 0) > (old ?? 0) ? SensoryFeedback.error : nil
        }
        .task(id: TaskKey(toasts: session.toasts, slotted: slot != nil, held: slotHeld)) { await expireToasts() }
    }

    private var latestErrorID: Int? { session.toasts.last(where: { $0.style == .error })?.id }

    /// Restarts the expiry loop when the toasts change or the game's slot comes or goes.
    private struct TaskKey: Equatable {
        let toasts: [Toast]
        let slotted: Bool
        let held: Bool
    }

    private func text(of toast: Toast) -> String {
        PlayerNameResolver.replacingIDs(in: toast.message, players: players)
    }

    private func expireToasts() async {
        // In a slot the newest toast replaces the one before at once (`ToastQueue.expired`: a toast pushed out of
        // the visible ones goes at once).
        queue.maxVisible = maxVisible
        queue.sync(session.toasts, now: Date(), held: slotHeld)
        while let deadline = queue.nextDeadline {
            // Always sleep a little, so a toast the session refuses to drop can never spin the main actor.
            try? await Task.sleep(for: .seconds(max(0.05, deadline.timeIntervalSinceNow)))
            if Task.isCancelled { return }
            for id in queue.expired(now: Date()) { session.dismissToast(id) }
            queue.sync(session.toasts, now: Date(), held: slotHeld)
        }
    }
}

private struct ToastBubble: View {
    let toast: Toast
    let text: String
    /// In a game's slot: one line (shrinking a little, then truncated) at the slot's height.
    var singleLine = false
    var height: CGFloat = 44

    var body: some View {
        let isError = toast.style == .error
        HStack(spacing: AppTheme.Spacing.xs) {
            Image(systemName: toast.resolvedSymbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(isError ? AppTheme.Accent.tomato : AppTheme.Accent.terracotta)
            if singleLine {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .truncationMode(.tail)
            } else {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(AppTheme.Ink.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, singleLine ? 0 : AppTheme.Spacing.s)
        .frame(minHeight: height)
        .hudGlass(interactive: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text("Dismiss"))
    }
}
#endif
