#if os(iOS)
import SwiftUI
import AppUI

/// One of this phone's feel haptics (`SpoonBallFeel.Haptic`), numbered so the same tap twice still fires.
struct SpoonBallFeelTap: Equatable {
    var serial: Int
    var haptic: SpoonBallFeel.Haptic

    /// The tap as the phone plays it.
    var feedback: SensoryFeedback {
        switch haptic.weight {
        case .light: return .impact(weight: .light, intensity: haptic.intensity)
        case .medium: return .impact(weight: .medium, intensity: haptic.intensity)
        case .heavy: return .impact(weight: .heavy, intensity: haptic.intensity)
        case .soft: return .impact(flexibility: .soft, intensity: haptic.intensity)
        }
    }
}

/// The Out and Safe calls over the field (`SpoonBallFeel.Call`): a small cream chip with the word and its symbol
/// (a cross for Out, a tick for Safe, so the colour is never the only cue), floating over the bag, the runner or
/// the glove, projected through this frame's camera like the throw markers, at the display's rate so it stays on
/// its spot while the camera moves. Set down with a small pop (a fade
/// only under Reduce Motion) and gone in under a second. Only drawn while there is a call (`callIDs`), so it costs
/// nothing between plays. Never touchable; VoiceOver hears the call in the HUD's call slot.
struct SpoonBallFieldCalls: View {
    let feel: SpoonBallFeelWatch
    let client: BaseballClient
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How high over the spot the chip floats (world units: a little over a figure's head).
    static let lift = SpoonBallFraming.figureHeight * 1.35

    var body: some View {
        Group {
            if !feel.callIDs.isEmpty {
                GeometryReader { geo in
                    TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
                        // Read here, once a frame (not in a closure SwiftUI may run later, or not again).
                        let shot = client.cameraShot
                        ZStack {
                            ForEach(feel.calls) { call in
                                if let p = shot?.project(call.at + SIMD3<Float>(0, Self.lift, 0),
                                                         width: Float(geo.size.width), height: Float(geo.size.height)) {
                                    SpoonBallFieldCall(out: call.out)
                                        .scaleEffect(call.scale(still: reduceMotion))
                                        .opacity(call.opacity)
                                        .position(x: CGFloat(p.x), y: CGFloat(p.y))
                                }
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One call: "Out" with a cross in tomato, or "Safe" with a tick in sage, on the HUD's solid cream chip.
private struct SpoonBallFieldCall: View {
    let out: Bool

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xxs) {
            Image(systemName: out ? "xmark.circle.fill" : "checkmark.circle.fill")
                .foregroundStyle(out ? AppTheme.Accent.tomato : AppTheme.Accent.sage)
            Text(out ? "Out" : "Safe")
                .foregroundStyle(AppTheme.Ink.primary)
        }
        .font(.title3.weight(.heavy))
        .fontDesign(.rounded)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xxs)
        .hudSolid(in: Capsule())
    }
}
#endif
