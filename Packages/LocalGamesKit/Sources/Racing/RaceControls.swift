#if os(iOS)
import SwiftUI
import Observation
import AppUI
#if canImport(CoreMotion)
import CoreMotion
#endif

/// Big, simple controls for small hands: hold anywhere on the lower-left or lower-right of the screen to steer
/// (arrow glyphs show where; a finger can slide across to switch sides) and a brake button in the middle (hold
/// longer to reverse), with the item button above it in a race with items. The kart accelerates by itself. The view
/// and tilt switches live in the HUD by the minimap
/// (`RaceViewSwitches`), so the bottom of the screen is only for driving.
struct RaceControls: View {
    @Binding var left: Bool
    @Binding var right: Bool
    @Binding var brake: Bool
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
    /// Tap on the item button.
    var onUseItem: () -> Void = {}

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                ZStack(alignment: .bottom) {
                    if !tiltOn {
                        SteerPad(left: $left, right: $right, tint: tint, onTint: onTint,
                                 pulseLeft: pulseLeft, pulseRight: pulseRight)
                            .transition(.opacity)
                    }
                    VStack(spacing: 12) {
                        if itemsOn {
                            ItemButton(item: item, tint: tint, onTint: onTint, action: onUseItem)
                                .transition(.scale.combined(with: .opacity))
                        }
                        BrakeButton(isPressed: $brake)
                    }
                    .padding(.bottom, 20)
                }
                .frame(height: max(220, geo.size.height * 0.42))
            }
        }
        .animation(.smooth, value: tiltOn)
        .onChange(of: tiltOn) { _, on in
            if on { left = false; right = false }
        }
    }
}

/// The one item button, above Brake: shows what my kart is holding (a gift box outline when nothing) and uses it
/// on a tap. It bounces in when a new item arrives.
private struct ItemButton: View {
    let item: RaceItem?
    let tint: Color
    let onTint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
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
            .foregroundStyle(item != nil ? onTint : Color.secondary)
            .frame(width: 104, height: 72)
            .contentShape(.rect(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .glassEffect(item != nil ? Glass.regular.tint(tint).interactive() : Glass.regular, in: .rect(cornerRadius: 24))
        .disabled(item == nil)
        .symbolEffect(.bounce, value: item)
        .sensoryFeedback(.impact(weight: .medium), trigger: item) { old, new in old != nil && new == nil }
        .animation(.snappy, value: item)
        .accessibilityLabel(Text(item.map { "Use \($0.name)" } ?? "No item"))
        .accessibilityHint(Text(item?.blurb ?? "Drive through a gift box to get an item"))
    }
}

/// Two 44 pt glass circles under the minimap: switch between the 3D and top-down views (the icon shows the view a
/// tap switches *to*), and tilt steering on or off.
struct RaceViewSwitches: View {
    @Binding var is3D: Bool
    @Binding var tiltOn: Bool
    let tiltAvailable: Bool
    let tint: Color
    /// Readable text colour on `tint`.
    let onTint: Color

    var body: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    is3D.toggle()
                } label: {
                    Image(systemName: is3D ? "view.2d" : "view.3d")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel(Text(is3D ? "Switch to top-down view" : "Switch to 3D view"))
                if tiltAvailable {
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
                }
            }
        }
        .animation(.snappy, value: is3D)
        .animation(.snappy, value: tiltOn)
    }
}

/// Which halves of the steering pad have a finger on them.
private struct SteerTouches: Equatable {
    var left = false
    var right = false
}

/// The steering area: one invisible full-width touch layer with a glass arrow in each bottom corner. Every finger
/// counts by where it is *now*, so rocking a thumb across the middle switches direction without lifting it.
private struct SteerPad: View {
    @Binding var left: Bool
    @Binding var right: Bool
    let tint: Color
    let onTint: Color
    let pulseLeft: Bool
    let pulseRight: Bool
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
                               onTint: onTint, isPulsing: pulseLeft)
                }
                .overlay(alignment: .bottomTrailing) {
                    SteerArrow(systemImage: "arrowshape.right.fill", label: "Steer right", isPressed: $right, tint: tint,
                               onTint: onTint, isPulsing: pulseRight)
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

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 36, weight: .bold))
            .foregroundStyle(isPressed ? onTint : Color.primary)
            .frame(width: 88, height: 88)
            .glassEffect(isPressed ? Glass.regular.tint(tint) : Glass.regular, in: .circle)
            .overlay {
                if isPulsing && !isPressed {
                    PulseRing(color: tint)
                        .transition(.opacity)
                }
            }
            .scaleEffect(isPressed ? 0.9 : 1)
            .padding(20)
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
            .frame(width: 128, height: 60)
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

/// Optional tilt steering from the device's gravity vector: tilt the phone right (like a wheel) to steer right.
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
            guard let x = motion?.gravity.x else { return }
            MainActor.assumeIsolated { self?.update(gravityX: x) }
        }
        #endif
    }

    func stop() {
        #if canImport(CoreMotion)
        MotionSource.manager.stopDeviceMotionUpdates()
        #endif
        steer = 0
    }

    private func update(gravityX: Double) {
        let magnitude = max(0, abs(gravityX) - deadZone) / (fullLock - deadZone)
        let value = (gravityX < 0 ? -1 : 1) * min(magnitude, 1)
        // Quantise a little so tiny wobbles don't flood the network with "changed" inputs.
        let quantised = (value * 20).rounded() / 20
        if quantised != steer { steer = quantised }
    }
}
#endif
