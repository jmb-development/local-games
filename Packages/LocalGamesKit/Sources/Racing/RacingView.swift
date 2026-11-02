import GameCore
import AppUI
import RealtimeKit

extension Racing: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<Racing>) -> some View {
        RacingView(context: context)
    }
    #endif
}

#if os(iOS)
import SwiftUI

/// The race screen: a full-bleed 3D chase-cam RealityKit world (interpolated + predicted, redrawn every display
/// frame), the HUD on top with a north-up minimap in the corner, and big hold-to-steer zones at the bottom. The
/// tilt switch sits under the minimap. The chase camera keeps my kart pointing up the screen, so the left button
/// always turns it left on screen. Toasts (finishes, players leaving, rejected inputs) and the host's haptics are
/// shown globally by the app shell; item hits get their own toast with both avatars (`RaceHUD`).
struct RacingView: View {
    let context: GameViewContext<Racing>
    /// Snapshot buffer, prediction and camera. A plain class: mutated every frame without invalidating the view.
    @State private var client: RaceClient
    @State private var tilt = TiltSteering()
    @State private var leftHeld = false
    @State private var rightHeld = false
    @State private var brakeHeld = false
    @State private var tiltOn = false
    private let clock = SystemClock()

    init(context: GameViewContext<Racing>) {
        self.context = context
        _client = State(initialValue: RaceClient(me: context.me))
    }

    var body: some View {
        let view = context.publicView
        let myCar = view.car(context.me)
        let canDrive = view.phase != .finished && (myCar.map { !$0.isFinished } ?? false)
        let circuit = client.circuit
        ZStack {
            RaceWorld3DView(client: client, clock: clock, me: context.me, players: context.players)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(Text(accessibilitySummary(view)))

            let hint = view.phase == .racing ? myCar.flatMap { client.hint(for: $0) } : nil
            let countingDown = view.phase == .countdown
            RaceHUD(context: context, circuit: circuit, tiltOn: $tiltOn, tiltAvailable: tilt.isAvailable, hint: hint,
                    tint: myTint, onTint: myTintText)

            if canDrive {
                RaceControls(left: $leftHeld, right: $rightHeld, brake: $brakeHeld, tiltOn: tiltOn,
                             tint: myTint, onTint: myTintText,
                             pulseLeft: countingDown || hint?.steerSide == -1,
                             pulseRight: countingDown || hint?.steerSide == 1,
                             itemsOn: view.noItems != true, item: myCar?.item,
                             onUseItem: useItem)
                    .transition(.opacity)
            }
        }
        .background(Color(race: (circuit ?? RaceCircuit.local(view.trackID)).theme.ground))
        .animation(.smooth, value: canDrive)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, context.privateView, at: clock.now())
        }
        .onChange(of: leftHeld) { _, _ in pushInput() }
        .onChange(of: rightHeld) { _, _ in pushInput() }
        .onChange(of: brakeHeld) { _, _ in pushInput() }
        .onChange(of: tiltOn) { _, on in
            if on { tilt.start() } else { tilt.stop() }
            pushInput()
        }
        .onChange(of: tilt.steer) { _, _ in if tiltOn { pushInput() } }
        .task {
            // Controls go out on every change (above) and at least every 100 ms (the host drops silent inputs).
            while !Task.isCancelled {
                pushInput()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
        .onDisappear { tilt.stop() }
        .sensoryFeedback(.selection, trigger: countdownNumber(view))
    }

    private var myTint: Color {
        Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
    }

    /// Black or white, whichever reads on `myTint`.
    private var myTintText: Color {
        Color.readableLabel(onButtonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
    }

    /// Steering from the held zones (eased in, see `SteerRamp`) or tilt, automatic throttle, brake/reverse while
    /// the brake is held.
    private func currentInput(at now: Double) -> CarInput {
        let held: Double = (rightHeld ? 1 : 0) - (leftHeld ? 1 : 0)
        let ramped = client.rampedSteer(target: tiltOn ? 0 : held, at: now)
        return CarInput(steer: tiltOn ? tilt.steer : ramped, throttle: brakeHeld ? -1 : 1)
    }

    /// The item button: count the tap (it rides on every input from now on, so it can't get lost) and send at once.
    private func useItem() {
        client.useItem()
        pushInput()
    }

    private func pushInput() {
        let view = context.publicView
        guard view.phase != .finished, let mine = view.car(context.me), !mine.isFinished else { return }
        let now = clock.now()
        if let action = client.action(for: currentInput(at: now), at: now) {
            context.send(action)
        }
    }

    private func countdownNumber(_ view: Racing.PublicView) -> Int {
        view.phase == .countdown ? Int(view.countdown.rounded(.up)) : 0
    }

    private func accessibilitySummary(_ view: Racing.PublicView) -> String {
        guard let mine = view.car(context.me) else { return "Race track" }
        let lap = min(mine.lap + 1, view.laps)
        return "Race track. Lap \(lap) of \(view.laps), \(RaceFormat.ordinal(mine.place)) place."
    }
}
#endif
