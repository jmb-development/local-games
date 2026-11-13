#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// The secret role card: a real card on the table, cream card stock with a printed terracotta back.
//
// It reveals deliberately. Press and hold and it lifts and turns over; let go and it turns back and is set down.
// A quick tap shows it for 2.5 seconds, then it turns back by itself, so it is never left face up. Every role's face
// is the same cream with ink: a peek seen from across the table shows a card, not a colour. The card is a physical
// object, so it keeps its card-stock colours in dark mode and at night.

private enum RoleCardColour {
    static let stock = KitchenPalette.cardStock.color
    static let ink = AppTheme.Ink.onFill
    static let inkSoft = DesignTokens.Ink.secondary.light.color
    static let edge = DesignTokens.Line.hairline.light.color
    static let well = DesignTokens.Surface.oat.light.color
    static let print = DesignTokens.Accent.terracotta.light.color
}

/// The role card. `isFaceUp` is true while it is turned over (held, or for 2.5 s after a tap).
struct RoleCardView: View {
    let role: Werewolf.Role
    /// Names of the other werewolves (werewolves only).
    let packNames: [String]
    @Binding var isFaceUp: Bool
    /// Card height in points; the width follows a playing card's proportions.
    var height: CGFloat = 340

    @GestureState private var pressing = false
    @State private var pressStart = Date.distantPast
    /// Bumped by a quick tap: restarts the "turn back over" timer.
    @State private var tapHide = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let half: TimeInterval = 0.2
    static let aspect: CGFloat = 0.7
    static func radius(height: CGFloat) -> CGFloat { max(AppTheme.Radius.small, height * 0.06) }

    var body: some View {
        let width = (height * Self.aspect).rounded()
        let radius = Self.radius(height: height)
        ZStack {
            RoleCardBack(height: height)
                .rotation3DEffect(.degrees(reduceMotion ? 0 : (isFaceUp ? 90 : 0)), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .opacity(reduceMotion && isFaceUp ? 0 : 1)
                .animation(isFaceUp ? Animation.easeIn(duration: half) : Animation.easeOut(duration: half).delay(half), value: isFaceUp)
            RoleCardFront(role: role, packNames: packNames, height: height)
                .rotation3DEffect(.degrees(reduceMotion ? 0 : (isFaceUp ? 0 : -90)), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                .opacity(reduceMotion && !isFaceUp ? 0 : 1)
                .animation(isFaceUp ? Animation.easeOut(duration: half).delay(half) : Animation.easeIn(duration: half), value: isFaceUp)
        }
        .frame(width: width, height: height)
        // Lifted while held, set down on release.
        .scaleEffect(pressing && !reduceMotion ? 1.03 : 1)
        .offset(y: pressing && !reduceMotion ? -4 : 0)
        .elevation(pressing || isFaceUp ? .lifted : .resting)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: pressing)
        .contentShape(.rect(cornerRadius: radius))
        .gesture(DragGesture(minimumDistance: 0).updating($pressing) { _, state, _ in state = true })
        .onChange(of: pressing) { _, now in
            if now {
                pressStart = .now
                isFaceUp = true
            } else if Date.now.timeIntervalSince(pressStart) < 0.35 {
                tapHide += 1          // a tap: show it for a moment
            } else {
                isFaceUp = false      // a hold: hide as soon as the finger lifts
            }
        }
        .task(id: tapHide) {
            guard tapHide > 0 else { return }
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, !pressing else { return }
            isFaceUp = false
        }
        .sensoryFeedback(.impact(weight: .light), trigger: isFaceUp) { _, new in new }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(isFaceUp ? "Your role: \(role.name). \(role.blurb)" : "Your role card, face down"))
        .accessibilityHint(Text(isFaceUp ? "Double-tap to turn it face down" : "Double-tap to turn it over"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isFaceUp.toggle() }
    }
}

/// The back: cream card stock round a printed terracotta panel with a fine lattice, a cream medallion with the
/// game's moon, and "Hold to look" on a cream label.
private struct RoleCardBack: View {
    let height: CGFloat

    var body: some View {
        let radius = RoleCardView.radius(height: height)
        let border = max(8, height * 0.035)
        let outer = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let inner = RoundedRectangle(cornerRadius: max(4, radius - border * 0.6), style: .continuous)
        ZStack {
            outer.fill(RoleCardColour.stock)
            ZStack {
                inner.fill(RoleCardColour.print)
                Canvas { ctx, size in
                    // A printed lattice, both diagonals.
                    let step: CGFloat = 14
                    var lattice = Path()
                    var x = -size.height
                    while x < size.width + size.height {
                        lattice.move(to: CGPoint(x: x, y: 0))
                        lattice.addLine(to: CGPoint(x: x + size.height, y: size.height))
                        lattice.move(to: CGPoint(x: x + size.height, y: 0))
                        lattice.addLine(to: CGPoint(x: x, y: size.height))
                        x += step
                    }
                    ctx.stroke(lattice, with: .color(KitchenPalette.chalk.color.opacity(0.18)), lineWidth: 1.4)
                }
                VStack(spacing: height * 0.05) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: height * 0.12, weight: .semibold))
                        .foregroundStyle(RoleCardColour.print)
                        .frame(width: height * 0.28, height: height * 0.28)
                        .background(RoleCardColour.stock, in: .circle)
                        .overlay { Circle().strokeBorder(RoleCardColour.print.opacity(0.35), lineWidth: 2).padding(4) }
                    Label("Hold to look", systemImage: "hand.tap.fill")
                        .font(.subheadline.weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(RoleCardColour.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .padding(.vertical, AppTheme.Spacing.xxs + 2)
                        .background(RoleCardColour.stock, in: .capsule)
                }
            }
            .clipShape(inner)
            .overlay { inner.strokeBorder(RoleCardColour.stock.opacity(0.5), lineWidth: 1) }
            .padding(border)
        }
        .overlay { outer.strokeBorder(RoleCardColour.edge, lineWidth: AppTheme.Stroke.hairline) }
    }
}

/// The face: the same cream and ink for every role. A corner index like a playing card, the role's symbol in an
/// oat well, its name as the card's one serif moment, the team, what it does, the pack, and how it wins.
private struct RoleCardFront: View {
    let role: Werewolf.Role
    let packNames: [String]
    let height: CGFloat

    var body: some View {
        let radius = RoleCardView.radius(height: height)
        let outer = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let art = height * 0.22
        VStack(spacing: height * 0.022) {
            Spacer(minLength: 0)
            Image(systemName: role.symbolName)
                .font(.system(size: art * 0.44, weight: .semibold))
                .foregroundStyle(RoleCardColour.ink)
                .frame(width: art, height: art)
                .background(RoleCardColour.well, in: .circle)
                .overlay { Circle().strokeBorder(RoleCardColour.edge, lineWidth: AppTheme.Stroke.hairline) }
            Text(role.name)
                .font(.system(.title, design: .serif).weight(.semibold))
                .foregroundStyle(RoleCardColour.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(role.team.title.uppercased())
                .font(.caption2.weight(.semibold))
                .tracking(0.6)
                .foregroundStyle(RoleCardColour.inkSoft)
            Text(role.blurb)
                .font(.subheadline)
                .foregroundStyle(RoleCardColour.ink)
                .multilineTextAlignment(.center)
                .lineLimit(4)
                .minimumScaleFactor(0.7)
                .padding(.top, 2)
            if !packNames.isEmpty {
                Text("Your pack: \(Werewolf.listed(packNames))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RoleCardColour.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            Text(role.goal)
                .font(.caption.weight(.semibold))
                .foregroundStyle(RoleCardColour.inkSoft)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, height * 0.06)
        .padding(.vertical, height * 0.06)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoleCardColour.stock, in: outer)
        .overlay(alignment: .topLeading) { cornerIndex }
        .overlay(alignment: .bottomTrailing) { cornerIndex.rotationEffect(.degrees(180)) }
        .overlay {
            // A printed rule inside the edge, like a playing card's border.
            RoundedRectangle(cornerRadius: max(4, radius - 6), style: .continuous)
                .strokeBorder(RoleCardColour.edge, lineWidth: AppTheme.Stroke.hairline)
                .padding(6)
        }
        .overlay { outer.strokeBorder(RoleCardColour.edge, lineWidth: AppTheme.Stroke.hairline) }
    }

    private var cornerIndex: some View {
        Image(systemName: role.symbolName)
            .font(.system(size: max(11, height * 0.04), weight: .bold))
            .foregroundStyle(RoleCardColour.ink)
            .padding(height * 0.04)
            .accessibilityHidden(true)
    }
}

/// Role reveal: just the face-down card on the table, as large as the table allows.
struct RoleRevealStage: View {
    let context: GameViewContext<Werewolf>
    @Binding var faceUp: Bool
    var cardHeight: CGFloat = 340

    var body: some View {
        let me = context.privateView
        VStack(spacing: AppTheme.Spacing.m) {
            if let role = me.role {
                RoleCardView(role: role, packNames: me.fellowWolves.map { context.name($0) }, isFaceUp: $faceUp,
                             height: cardHeight)
                    .settleIn()
            } else {
                SpectatorNote(text: "You're watching this game.")
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// "Your role" sheet during the game: the card (face down until held) and your notes.
struct RoleSheet: View {
    let context: GameViewContext<Werewolf>
    @State private var faceUp = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let me = context.privateView
        NavigationStack {
            ScrollView {
                VStack(spacing: AppTheme.Spacing.l) {
                    if let role = me.role {
                        RoleCardView(role: role, packNames: me.fellowWolves.map { context.name($0) }, isFaceUp: $faceUp)
                            .padding(.top, AppTheme.Spacing.xs)
                        Text("Hold the card to look. Let go to hide it.")
                            .textRole(.secondary)
                            .multilineTextAlignment(.center)
                        NotesCard(context: context)
                    }
                }
                .padding(AppTheme.Spacing.l)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background { AppBackground() }
            .navigationTitle("Your role")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}
#endif
