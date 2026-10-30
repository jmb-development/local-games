#if os(iOS)
import SwiftUI
import Observation
import AppUI
#if canImport(CoreMotion)
import CoreMotion
#endif

/// Big, simple controls for small hands: hold anywhere on the lower-left or lower-right of the screen to steer
/// (arrow glyphs show where; a finger can slide across to switch sides), a brake button in the middle (hold
/// longer to reverse), a tilt-steering toggle and a 2D / 3D view switch.
/// The car accelerates by itself.
struct RaceControls: View {
    @Binding var left: Bool
    @Binding var right: Bool
    @Binding var brake: Bool
    @Binding var tiltOn: Bool
    @Binding var is3D: Bool
    let tiltAvailable: Bool
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                ZStack(alignment: .bottom) {
                    if !tiltOn {
                        SteerPad(left: $left, right: $right, tint: tint)
                            .transition(.opacity)
                    }
                    VStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Button {
                                is3D.toggle()
                            } label: {
                                Label(is3D ? "3D" : "2D", systemImage: is3D ? "view.3d" : "view.2d")
                                    .font(.subheadline.weight(.bold))
                                    .fontDesign(.rounded)
                                    .padding(.horizontal, 6)
                            }
                            .buttonStyle(.glass)
                            .accessibilityLabel(Text(is3D ? "3D view" : "Top-down view"))
                            .accessibilityHint(Text("Switch between the 3D chase view and the top-down view"))
                            if tiltAvailable {
                                Button {
                                    tiltOn.toggle()
                                } label: {
                                    Label(tiltOn ? "Tilt on" : "Tilt", systemImage: "iphone.radiowaves.left.and.right")
                                        .font(.subheadline.weight(.bold))
                                        .fontDesign(.rounded)
                                        .padding(.horizontal, 6)
                                }
                                .buttonStyle(.glass)
                                .tint(tiltOn ? tint : nil)
                                .accessibilityHint(Text("Steer by tilting your phone like a steering wheel"))
                            }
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
    /// Resets by itself when the touches end *or are cancelled*, so a car can never get stuck steering.
    @GestureState private var touches = SteerTouches()

    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
                .overlay(alignment: .bottomLeading) {
                    SteerArrow(systemImage: "arrowshape.left.fill", label: "Steer left", isPressed: $left, tint: tint)
                }
                .overlay(alignment: .bottomTrailing) {
                    SteerArrow(systemImage: "arrowshape.right.fill", label: "Steer right", isPressed: $right, tint: tint)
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

/// A glass arrow showing where to steer; lights up while its side is held.
private struct SteerArrow: View {
    let systemImage: String
    let label: String
    @Binding var isPressed: Bool
    let tint: Color

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 36, weight: .bold))
            .foregroundStyle(isPressed ? Color.white : Color.primary)
            .frame(width: 88, height: 88)
            .glassEffect(isPressed ? Glass.regular.tint(tint) : Glass.regular, in: .circle)
            .scaleEffect(isPressed ? 0.9 : 1)
            .padding(20)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
            .sensoryFeedback(.impact(weight: .light), trigger: isPressed) { _, new in new }
            .accessibilityElement()
            .accessibilityLabel(Text(label))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { isPressed.toggle() }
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
