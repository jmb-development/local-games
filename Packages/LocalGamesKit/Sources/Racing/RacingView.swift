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

/// The race screen: a full-bleed `Canvas` world (interpolated + predicted, redrawn every display frame), the HUD
/// on top, and big hold-to-steer zones at the bottom. Toasts (finishes, players leaving, rejected inputs) and the
/// host's haptics are shown globally by the app shell.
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
        ZStack {
            TimelineView(.animation) { _ in
                if let scene = client.frame(at: clock.now()) {
                    RaceWorldView(scene: scene, me: context.me, players: context.players)
                } else {
                    Color.clear
                }
            }
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel(Text(accessibilitySummary(view)))

            RaceHUD(context: context, hint: view.phase == .racing ? myCar.flatMap { client.hint(for: $0) } : nil)

            if canDrive {
                RaceControls(left: $leftHeld, right: $rightHeld, brake: $brakeHeld, tiltOn: $tiltOn,
                             tiltAvailable: tilt.isAvailable, tint: myTint)
                    .transition(.opacity)
            }
        }
        .background(RaceColors.grass)
        .animation(.smooth, value: canDrive)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            let now = clock.now()
            client.receive(context.publicView, at: now)
            client.receive(context.privateView, at: now)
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
        context.player(context.me).map { Color(player: $0) } ?? AppTheme.accent
    }

    /// Steering from the held zones (or tilt), automatic throttle, brake/reverse while the brake is held.
    private var currentInput: CarInput {
        let held: Double = (rightHeld ? 1 : 0) - (leftHeld ? 1 : 0)
        let steer = tiltOn ? tilt.steer : held
        return CarInput(steer: steer, throttle: brakeHeld ? -1 : 1)
    }

    private func pushInput() {
        let view = context.publicView
        guard view.phase != .finished, let mine = view.car(context.me), !mine.isFinished else { return }
        if let action = client.action(for: currentInput, at: clock.now()) {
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
