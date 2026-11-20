#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Maps the real-time games' world (integer tenths of a unit, centred on 0, `half` units to each edge) onto a
/// square of `side` points.
struct ArenaMapper {
    let side: CGFloat
    let half: Double

    func point(_ x: Int, _ y: Int) -> CGPoint {
        CGPoint(x: side / 2 + CGFloat(Double(x) / 10 / half) * side / 2,
                y: side / 2 + CGFloat(Double(y) / 10 / half) * side / 2)
    }

    func length(_ units: Double) -> CGFloat { CGFloat(units / half) * side / 2 }
}

/// A player's character in an arena, gliding between 20 Hz snapshots.
struct ArenaPiece: View {
    let player: PlayerInfo
    let diameter: CGFloat
    let at: CGPoint
    var isMe = false
    var faded = false
    var flashing = false
    var label: String?

    var body: some View {
        PlayerAvatarView(player: player, size: diameter, isHighlighted: isMe)
            .padding(diameter * 0.06)
            .background(Color(buttonPaletteIndex: player.colorIndex), in: .circle)
            .elevation(.contact)
            .playerMark(colorIndex: player.colorIndex, avatarSize: diameter)
            .overlay(alignment: .top) {
                if let label {
                    Text(label)
                        .font(.caption2.weight(.bold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .padding(.horizontal, 5)
                        .background(Color(buttonPaletteIndex: player.colorIndex), in: .capsule)
                        .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: player.colorIndex))
                        .offset(y: -diameter * 0.5)
                }
            }
            .opacity(faded ? 0.3 : (flashing ? 0.55 : 1))
            .scaleEffect(faded ? 0.6 : 1)
            .position(at)
            .animation(.linear(duration: 0.06), value: at)
            .animation(.snappy, value: faded)
    }
}

/// A real-time minigame's whole screen, laid out from the real geometry (the window animates as it turns).
/// Landscape (how these games are played): the square arena centred and as tall as the screen, the stick resting
/// in the left rail (under the app's Leave capsule) and, in the right rail, the game's status pill on top and the
/// action button (if any) at the bottom. Portrait (only while turning): status, arena, then the controls strip.
struct ArenaStage<Info: View, Arena: View>: View {
    let tint: Color
    let send: (PartyBoard.Action) -> Void
    var actionTitle: String?
    var actionSymbol = "bolt.fill"
    var onAction: (() -> Void)?
    /// Stick and button dimmed and inert (I'm out).
    var controlsDisabled = false
    @ViewBuilder let info: () -> Info
    /// The arena drawn into a square of the given side.
    @ViewBuilder let arena: (CGFloat) -> Arena
    /// One sender for both layouts, so its sequence numbers keep rising if the layout flips mid-game (the host
    /// ignores a stick older than the last one).
    @State private var sender = StickSender()

    var body: some View {
        GeometryReader { geo in
            if ArenaLandscapeLayout.isWide(width: Double(geo.size.width), height: Double(geo.size.height)) {
                landscape(geo.size)
            } else {
                portrait
            }
        }
    }

    private func landscape(_ size: CGSize) -> some View {
        let layout = ArenaLandscapeLayout(width: Double(size.width), height: Double(size.height))
        let rail = CGFloat(layout.rail)
        let side = CGFloat(layout.side)
        // On an iPad the stick's zone and the Dash button also come up off the bottom edge, where the thumbs of
        // hands holding it by the sides reach (`ThumbReach`; zero on a phone). The rails already keep them in from
        // the side edges (`ArenaLandscapeLayout.railMinimum`).
        let lift = CGFloat(ThumbReach.bottomInset(width: Double(size.width), height: Double(size.height)))
        return ZStack {
            arena(side)
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                StickPad(tint: tint, sender: sender, send: send)
                    .padding(.top, GameChrome.landscapeCorner.height)
                    .padding(.bottom, lift)
                    .frame(width: rail)
                    .disabled(controlsDisabled)
                    .opacity(controlsDisabled ? 0.5 : 1)
                Spacer(minLength: 0)
                VStack(spacing: 12) {
                    info()
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: rail - 12)
                        .padding(.top, 52)   // under the minigame clock in the top-trailing corner
                    Spacer(minLength: 0)
                    if let actionTitle, let onAction {
                        ArenaActionButton(title: actionTitle, symbol: actionSymbol, tint: tint, action: onAction)
                            .disabled(controlsDisabled)
                            .padding(.bottom, 14 + lift)
                    }
                }
                .frame(width: rail)
            }
        }
    }

    private var portrait: some View {
        VStack(spacing: 12) {
            info()
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                arena(side)
                    .frame(width: side, height: side)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .padding(.horizontal, 12)
            ArenaControls(tint: tint, send: send, actionTitle: actionTitle, actionSymbol: actionSymbol,
                          onAction: onAction, sharedSender: sender)
                .disabled(controlsDisabled)
        }
    }
}

/// The floating stick, sending its pushes (a release always goes out).
private struct StickPad: View {
    let tint: Color
    let sender: StickSender
    let send: (PartyBoard.Action) -> Void

    var body: some View {
        Joystick(tint: tint) { x, y in
            sender.send(x: x, y: y, force: x == 0 && y == 0, send)
        }
    }
}

/// The big round action button (Dash): a painted disc in my deep colour (`hudControl`, solid), 108 pt.
struct ArenaActionButton: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 30, weight: .heavy))
                Text(title).font(.headline.weight(.bold))
            }
            .fontDesign(.rounded)
        }
        .buttonStyle(.hudControl(fill: tint, size: AppTheme.HUD.mainActionSize, surface: .solid))
    }
}

/// A game's status in the arena's side rail: the solid HUD pill, rounded heavy ink.
struct ArenaStatus<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) { content() }
            .font(.title3.weight(.heavy))
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xs)
            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
    }
}

/// The bottom controls of a real-time game: a floating stick filling the lower left (the whole strip when there
/// is no button), and an optional action button on the right.
struct ArenaControls: View {
    let tint: Color
    let send: (PartyBoard.Action) -> Void
    var actionTitle: String?
    var actionSymbol = "bolt.fill"
    var onAction: (() -> Void)?
    /// A sender owned by the caller (`ArenaStage`), else this view's own.
    var sharedSender: StickSender?
    @State private var ownSender = StickSender()

    var body: some View {
        let sender = sharedSender ?? ownSender
        HStack(spacing: 16) {
            Joystick(tint: tint) { x, y in
                sender.send(x: x, y: y, force: x == 0 && y == 0, send)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let actionTitle, let onAction {
                ArenaActionButton(title: actionTitle, symbol: actionSymbol, tint: tint, action: onAction)
                    .padding(.trailing, 12)
            }
        }
        .frame(height: 176)
        .padding(.bottom, 8)
    }
}
#endif
