#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Role art: the role's emoji on a gradient disc with its SF Symbol as a corner badge.
struct RoleArt: View {
    let role: Werewolf.Role
    var size: CGFloat = 116

    var body: some View {
        let tint = Color(paletteIndex: role.paletteIndex)
        Text(role.emoji)
            .font(.system(size: size * 0.5))
            .frame(width: size, height: size)
            .background(tint.gradient, in: .circle)
            .overlay { Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: 3) }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: role.symbolName)
                    .font(.system(size: size * 0.16, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: size * 0.34, height: size * 0.34)
                    .background(Color.white, in: .circle)
                    .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
            }
            .shadow(color: tint.opacity(0.45), radius: 14, y: 6)
            .accessibilityHidden(true)
    }
}

/// The secret role card. Tap to flip it over with a 3D turn; tap again to hide it.
struct RoleCardView: View {
    let role: Werewolf.Role
    /// Names of the other werewolves (werewolves only).
    let packNames: [String]
    @Binding var isFaceUp: Bool

    private let half: TimeInterval = 0.22

    var body: some View {
        Button {
            isFaceUp.toggle()
        } label: {
            ZStack {
                // The back turns away first, then the front turns in (and the reverse when hiding).
                RoleCardBack()
                    .rotation3DEffect(.degrees(isFaceUp ? 90 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                    .animation(isFaceUp ? Animation.easeIn(duration: half) : Animation.easeOut(duration: half).delay(half), value: isFaceUp)
                RoleCardFront(role: role, packNames: packNames)
                    .rotation3DEffect(.degrees(isFaceUp ? 0 : -90), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                    .animation(isFaceUp ? Animation.easeOut(duration: half).delay(half) : Animation.easeIn(duration: half), value: isFaceUp)
            }
            .frame(width: 280, height: 390)
            .contentShape(.rect(cornerRadius: 28))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .medium), trigger: isFaceUp)
        .accessibilityLabel(Text(isFaceUp ? "Your role: \(role.name). \(role.blurb)" : "Your role card, face down"))
        .accessibilityHint(Text(isFaceUp ? "Double-tap to hide it" : "Double-tap to reveal it"))
    }
}

private struct RoleCardBack: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.06, green: 0.08, blue: 0.24), Color(red: 0.22, green: 0.14, blue: 0.42)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 2)
                    .padding(12)
            }
            .overlay {
                VStack(spacing: 14) {
                    Image(systemName: "moon.stars.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(Color(red: 1, green: 0.9, blue: 0.6).gradient)
                    Text("Tap to reveal")
                        .font(.title2.weight(.heavy))
                    Text("Keep it secret!")
                        .font(.subheadline.weight(.semibold))
                        .opacity(0.75)
                }
                .fontDesign(.rounded)
                .foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
    }
}

private struct RoleCardFront: View {
    let role: Werewolf.Role
    let packNames: [String]

    var body: some View {
        let tint = Color(paletteIndex: role.paletteIndex)
        VStack(spacing: 10) {
            RoleArt(role: role, size: 108)
            Text(role.name)
                .font(.largeTitle.weight(.heavy))
                .fontDesign(.rounded)
            Text(role.team.title)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(tint.opacity(0.2), in: .capsule)
            Text(role.blurb)
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !packNames.isEmpty {
                Text("Your pack: \(packNames.formatted(.list(type: .and)))")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.center)
            }
            Spacer(minLength: 0)
            Text(role.goal)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .minimumScaleFactor(0.8)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.background)
        }
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous).fill(tint.gradient.opacity(0.18))
                .padding(-1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(tint, lineWidth: 3)
        }
        .shadow(color: tint.opacity(0.35), radius: 18, y: 10)
    }
}

/// Role reveal: the face-down card, "keep it secret" copy and how many are ready.
struct RoleRevealStage: View {
    let context: GameViewContext<Werewolf>
    @Binding var faceUp: Bool

    var body: some View {
        let me = context.privateView
        let view = context.publicView
        VStack(spacing: 18) {
            Text("The app is your narrator tonight.")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            Text("Peek at your role, then hide it again. Don't let anyone see!")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let role = me.role {
                RoleCardView(role: role, packNames: me.fellowWolves.map { context.name($0) }, isFaceUp: $faceUp)
                    .padding(.vertical, 6)
            } else {
                SpectatorNote(text: "You're watching this game.")
            }
            if me.hasActed {
                Label("You're ready", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(Color(paletteIndex: 2))
                    .transition(.scale.combined(with: .opacity))
            }
            if let progress = Werewolf.progressText(view) {
                ProgressPill(text: progress)
            }
        }
        .animation(.snappy, value: me.hasActed)
    }
}

/// "Your role" sheet available during the game: the card (face down until tapped) plus what you've learned.
struct RoleSheet: View {
    let context: GameViewContext<Werewolf>
    @State private var faceUp = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let me = context.privateView
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    if let role = me.role {
                        RoleCardView(role: role, packNames: me.fellowWolves.map { context.name($0) }, isFaceUp: $faceUp)
                        if faceUp && role == .seer && !me.seerResults.isEmpty {
                            SeerResultsList(results: me.seerResults, context: context)
                                .transition(.opacity)
                        }
                        if faceUp && role == .doctor, let last = me.lastDoctorPick {
                            Label("Last night you protected \(context.name(last))", systemImage: "cross.case.fill")
                                .font(.callout.weight(.semibold))
                                .transition(.opacity)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .animation(.smooth, value: faceUp)
            }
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

/// Everything the Seer has learned, newest first.
struct SeerResultsList: View {
    let results: [Werewolf.SeerResult]
    let context: GameViewContext<Werewolf>

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Your visions", systemImage: "eye.fill")
                .font(.headline)
                .fontDesign(.rounded)
            ForEach(Array(results.reversed().enumerated()), id: \.offset) { _, result in
                HStack(spacing: 8) {
                    Text(result.isWerewolf ? "🐺" : "✅")
                    Text(Werewolf.seerLine(result, name: context.name(result.target)))
                        .font(.callout.weight(result.isWerewolf ? Font.Weight.bold : Font.Weight.regular))
                    Spacer(minLength: 4)
                    Text("Night \(result.night)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: .rect(cornerRadius: 20))
    }
}
#endif
