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

/// The race screen: a full-bleed world (interpolated + predicted, redrawn every display frame) drawn either as a
/// top-down 2D `Canvas` or a 3D chase-cam RealityKit scene, the HUD on top, and big hold-to-steer zones at the
/// bottom. The view and tilt switches sit under the minimap. Both views use a chase camera, so the left button
/// always turns the car left on screen. Toasts (finishes, players leaving, rejected inputs) and the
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
    @AppStorage("racing.view3D") private var is3D = true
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
            Group {
                if is3D {
                    RaceWorld3DView(client: client, clock: clock, me: context.me, players: context.players)
                } else {
                    // Every display refresh (120 Hz on ProMotion): a 60 Hz cap on a 120 Hz screen paces frames
                    // unevenly, and the chase camera turns the whole world, so any unevenness shows as judder.
                    TimelineView(.animation) { timeline in
                        if let scene = client.frame(wall: clock.now(),
                                                    displayTime: timeline.date.timeIntervalSinceReferenceDate) {
                            RaceWorldView(scene: scene, me: context.me, players: context.players)
                        } else {
                            Color.clear
                        }
                    }
                }
            }
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel(Text(accessibilitySummary(view)))

            let hint = view.phase == .racing ? myCar.flatMap { client.hint(for: $0) } : nil
            let countingDown = view.phase == .countdown
            RaceHUD(context: context, tiltOn: $tiltOn, is3D: $is3D, tiltAvailable: tilt.isAvailable, hint: hint,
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
        .background(Color(race: RaceTracks.info(view.trackID).theme.ground))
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
