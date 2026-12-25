#if os(iOS)
import SwiftUI
import GameCore

// The shell's small pieces of "table": a code-drawn wooden board that a game's saucer, a winner or a lobby's players
// are set down on, the contact shadow that makes something sit on it, the "get KTG" invite share, and the shared
// entrance used when a screen's pieces land (docs/ART_DIRECTION.md 1, 4, 7). The board is set dressing (wood), so
// it never competes with player or game colours; it stays wood in dark mode, a little dimmed, like a real board
// under a lamp.

// MARK: - Wood board

/// A chopping board drawn in code: light wood with soft grain lines, an end-grain rim and a top highlight. Use it as
/// the "table" under a game's saucer (featured cards, the lobby, results). Deterministic per `seed`, so a card's
/// grain never changes between renders. Decorative: hidden from accessibility.
///
///     SaucerTile(...).frame(maxWidth: .infinity).frame(height: 120).background { WoodBoard(seed: 3) }
struct WoodBoard: View {
    /// Varies the grain.
    var seed: Int = 0
    /// Corner radius (inner shapes are concentric: outer radius minus padding).
    var cornerRadius: CGFloat = AppTheme.Radius.small
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let showGrain = contrast != .increased
        let s = seed
        Canvas { context, size in
            let top = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodRaw, amount: 0.38)
            let bottom = KitchenPalette.woodLight.mixed(with: KitchenPalette.woodRaw, amount: 0.12)
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [top.color, bottom.color]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            guard showGrain, size.width > 0, size.height > 0 else { return }
            // Long, gently waving grain lines running across the board.
            let spacing: CGFloat = 6.5
            let count = Int(size.height / spacing) + 2
            for i in 0..<count {
                let r1 = WoodBoard.hash(s, i, 1), r2 = WoodBoard.hash(s, i, 2), r3 = WoodBoard.hash(s, i, 3)
                let y = CGFloat(i) * spacing + CGFloat(r1) * 3 - 1.5
                let amp = 1.2 + CGFloat(r2) * 2.4
                let phase = CGFloat(r3) * .pi * 2
                var path = Path()
                let steps = 24
                for k in 0...steps {
                    let x = size.width * CGFloat(k) / CGFloat(steps)
                    let yy = y + sin(x / size.width * .pi * 2.2 + phase) * amp
                    if k == 0 { path.move(to: CGPoint(x: x, y: yy)) } else { path.addLine(to: CGPoint(x: x, y: yy)) }
                }
                let alpha = 0.07 + r2 * 0.09
                context.stroke(path, with: .color(KitchenPalette.woodDark.color.opacity(alpha)),
                               style: StrokeStyle(lineWidth: 0.6 + CGFloat(r1) * 0.9, lineCap: .round))
            }
            // One or two knots, low contrast.
            for k in 0..<2 {
                let rx = WoodBoard.hash(s, 100 + k, 4), ry = WoodBoard.hash(s, 100 + k, 5)
                guard WoodBoard.hash(s, 100 + k, 6) > 0.35 else { continue }
                let c = CGPoint(x: size.width * (0.12 + 0.76 * rx), y: size.height * (0.2 + 0.6 * ry))
                for ring in 0..<3 {
                    let r = CGFloat(ring)
                    let w = 10 + r * 6, h = 4 + r * 2.5
                    context.stroke(Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)),
                                   with: .color(KitchenPalette.woodDark.color.opacity(0.12 - Double(ring) * 0.03)),
                                   lineWidth: 0.9)
                }
            }
        }
        .clipShape(shape)
        // Top highlight (the board's front lip catching the window light) and an end-grain rim.
        .overlay {
            shape.inset(by: 0.75)
                .stroke(LinearGradient(stops: [.init(color: .white.opacity(0.55), location: 0),
                                               .init(color: .white.opacity(0), location: 0.3)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1.5)
        }
        .overlay { shape.strokeBorder(KitchenPalette.woodDark.color.opacity(0.45), lineWidth: 1) }
        .overlay {
            // Same board, lamp on: dim a touch so it doesn't glare on a walnut screen.
            if colorScheme == .dark { shape.fill(KitchenPalette.contact.color.opacity(0.22)) }
        }
        .accessibilityHidden(true)
    }

    /// A stable 0...1 value for (seed, i, salt).
    static func hash(_ seed: Int, _ i: Int, _ salt: Int) -> Double {
        var x = UInt64(bitPattern: Int64(seed &* 73_856_093 ^ i &* 19_349_663 ^ salt &* 83_492_791))
        x ^= x >> 33
        x = x &* 0xff51afd7ed558ccd
        x ^= x >> 33
        x = x &* 0xc4ceb9fe1a85ec53
        x ^= x >> 33
        return Double(x % 10_000) / 10_000
    }
}

extension GameInfo {
    /// A stable grain seed for this game's wooden board, so its card, detail sheet and lobby share one board.
    var boardSeed: Int { id.unicodeScalars.reduce(7) { $0 &* 31 &+ Int($1.value) } }
}

// MARK: - Contact shadow

public extension View {
    /// A soft warm ellipse under the view, as if it were set down on a board or table: wider than tall, offset a
    /// little down. Drawn in both colour schemes (on a wood board the shadow is part of the object, not elevation).
    /// `lifted` (0...1) shrinks and fades it, for a piece that is still dropping.
    func contactShadow(width: CGFloat, lifted: CGFloat = 0) -> some View {
        background(alignment: .bottom) {
            Ellipse()
                .fill(KitchenPalette.contact.color.opacity(0.26 * (1 - 0.7 * lifted)))
                .frame(width: width * (1 - 0.3 * lifted), height: width * 0.22 * (1 - 0.3 * lifted))
                .blur(radius: 4)
                .offset(y: width * 0.08)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Set-down entrance

private struct SetDownEntrance: ViewModifier {
    let index: Int
    let delay: Double
    var isEnabled = true
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(shown || !isEnabled ? 1 : 0)
            .offset(y: shown || !isEnabled || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
            .onAppear {
                guard isEnabled, !shown else { return }
                let step = Double(min(index, AppTheme.Motion.entranceStaggerCap)) * AppTheme.Motion.entranceStagger
                let animation = reduceMotion ? AppTheme.Motion.reduced : AppTheme.Motion.setDown.delay(delay + step)
                withAnimation(animation) { shown = true }
            }
    }
}

extension View {
    /// The shared entrance (docs/ART_DIRECTION.md 7): a 12 pt rise and fade with the `setDown` spring, 40 ms apart
    /// per `index` (capped at 6), after `delay` seconds. Under Reduce Motion it is a short fade. `isEnabled: false`
    /// shows the view in place at once (it must not change while the view is on screen).
    func setDownEntrance(index: Int = 0, delay: Double = 0, isEnabled: Bool = true) -> some View {
        modifier(SetDownEntrance(index: index, delay: delay, isEnabled: isEnabled))
    }
}

// MARK: - Invite ("get KTG so we can play")

/// Where to send someone who doesn't have KTG yet: the App Store page (KTG's Apple ID in App Store Connect).
enum KTGLinks {
    /// The app's App Store page.
    static let download: URL? = URL(string: "https://apps.apple.com/app/id6829124821")

    /// The invite text: plain, no exclamation marks, with the link when there is one.
    static var inviteMessage: String {
        let base = "Get Kitchen Table Games (KTG) on your iPhone or iPad so we can play games together on a call. It's free, with no account."
        guard let download else { return base }
        return base + "\n" + download.absoluteString
    }
}

/// The "send someone KTG" share: a share sheet with `KTGLinks.inviteMessage` (Messages, Mail, AirDrop). A capsule
/// inside content (opaque, never glass).
///
///     InviteShareButton()                       // "Send KTG to someone"
///     InviteShareButton(title: "Send them KTG", fullWidth: true)
struct InviteShareButton: View {
    var title = "Send KTG to someone"
    var fullWidth = false

    var body: some View {
        ShareLink(item: KTGLinks.inviteMessage, subject: Text("Kitchen Table Games")) {
            Label(title, systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.capsuleSecondary)
        .frame(maxWidth: fullWidth ? .infinity : nil)
        .accessibilityHint(Text("Shares a message with how to get KTG"))
    }
}

// MARK: - Seat pips

/// The seat tray's colours: the punched cardboard insert of a game box (a darker kraft in light mode, a deeper navy
/// in dark), with the slots pressed into it.
enum SeatTray {
    /// The tray.
    static let fill = DesignTokens.Surface.tray.color
    /// A punched slot, darker than the tray.
    static let slot = DesignTokens.Surface.traySlot.color
}

/// Who's here as tokens sitting in the tray's punched slots, then the empty slots still needed (dashed). Tokens
/// overlap a little when there are many.
struct SeatPips: View {
    let players: [PlayerInfo]
    /// Empty seats to draw after the players.
    let openSeats: Int
    var size: CGFloat = 32

    var body: some View {
        HStack(spacing: players.count + openSeats > 5 ? -size * 0.12 : AppTheme.Spacing.xxs) {
            ForEach(players) { player in
                slot {
                    PlayerAvatarView(player: player, size: size)
                        .overlay { Circle().strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.inkFine) }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            ForEach(0..<max(0, openSeats), id: \.self) { _ in
                slot {
                    Circle()
                        .strokeBorder(AppTheme.Ink.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        .frame(width: size * 0.8, height: size * 0.8)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(openSeats > 0 ? "\(players.count) here, \(openSeats) more needed"
                                               : "\(players.count) here"))
    }

    /// A punched slot: a darker circle with its top edge in shadow, the token sitting in it.
    private func slot<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(width: size + 6, height: size + 6)
            .background {
                Circle()
                    .fill(SeatTray.slot)
                    .overlay {
                        Circle().stroke(Color.black.opacity(0.25), lineWidth: 2).blur(radius: 1).offset(y: 1)
                            .clipShape(Circle())
                    }
            }
    }
}
#endif
