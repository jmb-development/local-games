#if os(iOS)
import SwiftUI
import UIKit
import Observation
import AppUI
#if canImport(CoreMotion)
import CoreMotion
#endif

/// Two-thumb controls for a phone held sideways. The left thumb steers: hold the left or right arrow (anywhere
/// over the lower-left steering pad counts, and a thumb can rock across its middle to switch sides). The right
/// thumb has the big Drift button in the corner, Brake beside it (hold longer to reverse) and, in a race with
/// items, the item button above them. The kart accelerates by itself. With tilt steering on, the steering pad goes
/// away and the left thumb is free. The tilt switch lives in the HUD by the minimap (`RaceTiltSwitch`).
struct RaceControls: View {
    @Binding var left: Bool
    @Binding var right: Bool
    @Binding var brake: Bool
    @Binding var drift: Bool
    let tiltOn: Bool
    let tint: Color
    /// Readable text colour on `tint` (black on yellow, white on blue).
    let onTint: Color
    /// Arrows to pulse as a nudge (both during the countdown, one while an off-road hint says which way).
    var pulseLeft = false
    var pulseRight = false
    /// Item boxes are out in this race (not in a time trial): show the item button.
    var itemsOn = false
    /// The item my kart is holding.
    var item: RaceItem? = nil
    /// My kart's drift right now: nil when not drifting, else its charge tier (0 still charging, then 1-3).
    var driftTier: Int? = nil
    /// Tap on the item button.
    var onUseItem: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            // Smaller buttons on short screens (an iPhone SE held sideways is 375 x 667).
            let small = geo.size.height < 340
            HStack(alignment: .bottom, spacing: 0) {
                if !tiltOn {
                    SteerPad(left: $left, right: $right, tint: tint, onTint: onTint,
                             pulseLeft: pulseLeft, pulseRight: pulseRight, arrowSize: small ? 76 : 88)
                        .frame(width: min(geo.size.width * 0.38, 300), height: min(geo.size.height * 0.62, 250))
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: small ? 8 : 12) {
                    if itemsOn {
                        ItemButton(item: item, tint: tint, onTint: onTint, action: onUseItem)
                            .transition(.scale.combined(with: .opacity))
                    }
                    HStack(alignment: .bottom, spacing: small ? 10 : 14) {
                        BrakeButton(isPressed: $brake)
                        DriftButton(isPressed: $drift, tier: driftTier, tint: tint, onTint: onTint,
                                    size: small ? 92 : 108)
                    }
                }
                .padding(.trailing, 8)
                .padding(.bottom, 8)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
        .animation(.smooth, value: tiltOn)
        .onChange(of: tiltOn) { _, on in
            if on { left = false; right = false }
        }
    }
}

/// Hold to drift: turn while holding it and the kart slides round the bend charging sparks; let go for the boost.
/// It glows in the sparks' colour (blue, orange, purple) as the charge builds, so the right moment to let go is
/// easy to see without looking away from the road for long.
private struct DriftButton: View {
    @Binding var isPressed: Bool
    /// nil when not drifting, else the charge tier (0 still charging).
    let tier: Int?
    let tint: Color
    let onTint: Color
    let size: CGFloat
    @GestureState private var touching = false

    /// Drift spark colours, the same as the sparks on the kart.
    static let sparkColors: [Color] = [
        .white, Color(red: 0.3, green: 0.65, blue: 1), Color(red: 1, green: 0.6, blue: 0.15),
        Color(red: 0.8, green: 0.4, blue: 1),
    ]

    var body: some View {
        let charged = (tier ?? 0) > 0
        let charge = Self.sparkColors[min(max(tier ?? 0, 0), 3)]
        let glass: Glass = charged ? Glass.regular.tint(charge.opacity(0.9))
            : (isPressed ? Glass.regular.tint(tint) : Glass.regular)
        let label: Color = charged ? .white : (isPressed ? onTint : .primary)
        VStack(spacing: 2) {
            Image(systemName: "tornado")
                .font(.system(size: size * 0.32, weight: .bold))
                .symbolEffect(.pulse, options: .repeating, isActive: tier != nil)
            Text("Drift")
                .font(.system(size: size * 0.15, weight: .heavy))
        }
        .fontDesign(.rounded)
        .foregroundStyle(label)
        .frame(width: size, height: size)
        .contentShape(.circle)
        .glassEffect(glass, in: .circle)
        .overlay {
            if charged {
                Circle()
                    .strokeBorder(charge, lineWidth: 4)
                    .shadow(color: charge, radius: 8)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .scaleEffect(isPressed ? 0.93 : 1)
        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
        .animation(.snappy, value: tier)
        .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, state, _ in state = true })
        .onChange(of: touching) { _, now in isPressed = now }
        .sensoryFeedback(.impact(weight: .light), trigger: isPressed) { _, new in new }
        .sensoryFeedback(.impact(weight: .heavy), trigger: tier ?? 0) { old, new in new > old }
        .accessibilityElement()
        .accessibilityLabel(Text("Drift"))
        .accessibilityHint(Text("Hold while turning to slide round the bend. Let go for a boost."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isPressed.toggle() }
    }
}

/// The one item button, above Brake and Drift: shows what my kart is holding (a gift box outline when nothing) and uses it
/// on a tap. It bounces in when a new item arrives.
private struct ItemButton: View {
    let item: RaceItem?
    let tint: Color
    let onTint: Color
    let action: () -> Void
    /// The item a tap has already been sent for: the button stays off until the host's snapshot shows the item
    /// gone (or a different one), so a quick double tap can't fire the next item too.
    @State private var usedItem: RaceItem?

    /// Something to use, and not already used.
    private var canUse: Bool { item != nil && usedItem == nil }

    var body: some View {
        Button {
            guard canUse else { return }
            usedItem = item
            action()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item?.symbol ?? "gift")
                    .font(.system(size: 28, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(item?.name ?? "No item")
                    .font(.caption2.weight(.heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .fontDesign(.rounded)
            .foregroundStyle(canUse ? onTint : Color.secondary)
            .frame(width: 112, height: 64)
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .glassEffect(canUse ? Glass.regular.tint(tint).interactive() : Glass.regular, in: .rect(cornerRadius: 24))
        .disabled(!canUse)
        .onChange(of: item) { _, _ in usedItem = nil }
        .task(id: usedItem) {
            // Safety net: if the snapshot showing the item gone was lost and the same kind came straight back
            // from a box, `item` never changed; the press itself always gets through, so wake up again.
            guard usedItem != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { usedItem = nil }
        }
        .symbolEffect(.bounce, value: item)
        .sensoryFeedback(.impact(weight: .medium), trigger: item) { old, new in old != nil && new == nil }
        .animation(.snappy, value: item)
        .accessibilityLabel(Text(item.map { "Use \($0.name)" } ?? "No item"))
        .accessibilityHint(Text(item?.blurb ?? "Drive through a gift box to get an item"))
    }
}

/// A 44 pt glass circle beside the minimap that turns tilt steering on or off.
struct RaceTiltSwitch: View {
    @Binding var tiltOn: Bool
    let tint: Color
    /// Readable text colour on `tint`.
    let onTint: Color

    var body: some View {
        Button {
            tiltOn.toggle()
        } label: {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(tiltOn ? onTint : Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(tiltOn ? Glass.regular.tint(tint).interactive() : Glass.regular.interactive(), in: .circle)
        .accessibilityLabel(Text("Tilt to steer"))
        .accessibilityValue(Text(tiltOn ? "On" : "Off"))
        .accessibilityHint(Text("Steer by tilting your phone like a steering wheel"))
        .accessibilityAddTraits(tiltOn ? .isSelected : [])
        .animation(.snappy, value: tiltOn)
    }
}

/// Which halves of the steering pad have a finger on them.
private struct SteerTouches: Equatable {
    var left = false
    var right = false
}

/// The steering pad under the left thumb: one invisible touch layer with a glass arrow at each end of its bottom
/// edge. Every finger counts by where it is *now* (left or right of the pad's middle), so rocking a thumb across
/// switches direction without lifting it.
private struct SteerPad: View {
    @Binding var left: Bool
    @Binding var right: Bool
    let tint: Color
    let onTint: Color
    let pulseLeft: Bool
    let pulseRight: Bool
    var arrowSize: CGFloat = 88
    /// Resets by itself when the touches end *or are cancelled*, so a car can never get stuck steering.
    @GestureState private var touches = SteerTouches()

    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
                .overlay(alignment: .bottomLeading) {
                    SteerArrow(systemImage: "arrowshape.left.fill", label: "Steer left", isPressed: $left, tint: tint,
                               onTint: onTint, isPulsing: pulseLeft, size: arrowSize)
                }
                .overlay(alignment: .bottomTrailing) {
                    SteerArrow(systemImage: "arrowshape.right.fill", label: "Steer right", isPressed: $right, tint: tint,
                               onTint: onTint, isPulsing: pulseRight, size: arrowSize)
                }
                .gesture(
                    SpatialEventGesture()
                        .updating($touches) { events, state, _ in
                            let down = events.filter { $0.phase == .active }
                            state = SteerTouches(left: down.contains { $0.location.x < mid },
                                                 right: down.contains { $0.location.x >= mid })
                        }
                )
        }
        .onChange(of: touches) { _, now in
            if left != now.left { left = now.left }
            if right != now.right { right = now.right }
        }
    }
}

/// A glass arrow showing where to steer; lights up while its side is held, and pulses a ring when `isPulsing`
/// (a steady ring with Reduce Motion on).
private struct SteerArrow: View {
    let systemImage: String
    let label: String
    @Binding var isPressed: Bool
    let tint: Color
    let onTint: Color
    let isPulsing: Bool
    var size: CGFloat = 88

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.41, weight: .bold))
            .foregroundStyle(isPressed ? onTint : Color.primary)
            .frame(width: size, height: size)
            .glassEffect(isPressed ? Glass.regular.tint(tint) : Glass.regular, in: .circle)
            .overlay {
                if isPulsing && !isPressed {
                    PulseRing(color: tint)
                        .transition(.opacity)
                }
            }
            .scaleEffect(isPressed ? 0.9 : 1)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
            .animation(.snappy, value: isPulsing)
            .sensoryFeedback(.impact(weight: .light), trigger: isPressed) { _, new in new }
            .accessibilityElement()
            .accessibilityLabel(Text(label))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isPressed.toggle() }
    }
}

/// A ring that swells and fades on repeat, drawing the eye to a control. Holds still with Reduce Motion on.
private struct PulseRing: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false

    var body: some View {
        ZStack {
            Circle().strokeBorder(color, lineWidth: 4)
            if !reduceMotion {
                Circle()
                    .strokeBorder(color, lineWidth: 4)
                    .scaleEffect(expanded ? 1.35 : 1)
                    .opacity(expanded ? 0 : 0.9)
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1).repeatForever(autoreverses: false)) { expanded = true }
        }
    }
}

/// Hold to brake; keep holding to reverse.
private struct BrakeButton: View {
    @Binding var isPressed: Bool
    @GestureState private var touching = false

    var body: some View {
        Label("Brake", systemImage: "hand.raised.fill")
            .font(.headline.weight(.heavy))
            .fontDesign(.rounded)
            .foregroundStyle(isPressed ? Color.white : Color.primary)
            .frame(width: 112, height: 60)
            .contentShape(.capsule)
            .glassEffect(isPressed ? Glass.regular.tint(Color(paletteIndex: 0)) : Glass.regular, in: .capsule)
            .scaleEffect(isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
            .gesture(DragGesture(minimumDistance: 0).updating($touching) { _, state, _ in state = true })
            .onChange(of: touching) { _, now in isPressed = now }
            .sensoryFeedback(.impact(weight: .medium), trigger: isPressed) { _, new in new }
            .accessibilityElement()
            .accessibilityLabel(Text("Brake"))
            .accessibilityHint(Text("Hold to slow down. Keep holding to back up."))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isPressed.toggle() }
    }
}

/// The app's single `CMMotionManager` (Apple asks for one per app). Kept outside the `@Observable` class so a
/// `TiltSteering` created by every `RacingView` init doesn't allocate a manager each time.
@MainActor
private enum MotionSource {
    #if canImport(CoreMotion)
    static let manager = CMMotionManager()
    static var isAvailable: Bool { manager.isDeviceMotionAvailable }
    #else
    static var isAvailable: Bool { false }
    #endif
}

/// Optional tilt steering from the device's gravity vector: turn the phone clockwise (like a wheel) to steer right.
/// The race is held sideways, so the wheel's axis is the screen's horizontal one, which is the device's y axis in
/// landscape (pointing right or left depending on which way round the phone is held) and its x axis in portrait.
@MainActor
@Observable
final class TiltSteering {
    /// -1 (full left) … +1 (full right).
    private(set) var steer: Double = 0
    /// Tilt (in g along the screen's x axis) that gives full lock.
    private let fullLock = 0.45
    private let deadZone = 0.06

    /// True on devices with a motion sensor.
    var isAvailable: Bool { MotionSource.isAvailable }

    init() {}

    func start() {
        #if canImport(CoreMotion)
        let manager = MotionSource.manager
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            let x = gravity.x, y = gravity.y
            MainActor.assumeIsolated { self?.update(gravityX: x, gravityY: y) }
        }
        #endif
    }

    func stop() {
        #if canImport(CoreMotion)
        MotionSource.manager.stopDeviceMotionUpdates()
        #endif
        steer = 0
    }

    private func update(gravityX: Double, gravityY: Double) {
        // Gravity along the screen's rightward axis: positive when the phone is turned clockwise.
        let along = Self.screenRight(gravityX: gravityX, gravityY: gravityY, orientation: Self.interfaceOrientation())
        let magnitude = max(0, abs(along) - deadZone) / (fullLock - deadZone)
        let value = (along < 0 ? -1 : 1) * min(magnitude, 1)
        // Quantise a little so tiny wobbles don't flood the network with "changed" inputs.
        let quantised = (value * 20).rounded() / 20
        if quantised != steer { steer = quantised }
    }

    /// The component of gravity along the screen's rightward axis for `orientation`. Landscape left (home side on
    /// the left) has the device's +y pointing right; landscape right has it pointing left.
    static func screenRight(gravityX: Double, gravityY: Double, orientation: UIInterfaceOrientation) -> Double {
        switch orientation {
        case .landscapeLeft: return gravityY
        case .landscapeRight: return -gravityY
        case .portraitUpsideDown: return -gravityX
        default: return gravityX
        }
    }

    /// The foreground window scene's interface orientation (portrait when unknown).
    private static func interfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.effectiveGeometry.interfaceOrientation ?? .portrait
    }
}
#endif
