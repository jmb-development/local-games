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

/// The race screen, held sideways for the whole match (the vote and garage, every race, the cup standings): a
/// full-bleed 3D chase-cam RealityKit world (interpolated + predicted, redrawn every display frame), a slim HUD
/// along the top with a north-up minimap in the corner, the steering arrows under the left thumb and Drift, Brake
/// and the item under the right. The chase camera keeps my kart pointing up the screen, so the left button always
/// turns it left on screen. Toasts (finishes, players leaving, rejected inputs) and the host's haptics are
/// shown globally by the app shell; item hits get their own toast with both avatars (`RaceHUD`).
struct RacingView: View {
    let context: GameViewContext<Racing>
    /// Snapshot buffer, prediction and camera. A plain class: mutated every frame without invalidating the view.
    @State private var client: RaceClient
    @State private var tilt = TiltSteering()
    @State private var leftHeld = false
    @State private var rightHeld = false
    @State private var brakeHeld = false
    @State private var driftHeld = false
    @State private var tiltOn = false
    /// This phone's kart, remembered between races and matches (`KartBuild.code`).
    @AppStorage(RaceGarage.storageKey) private var savedBuild = 0
    private let clock = SystemClock()

    init(context: GameViewContext<Racing>) {
        self.context = context
        _client = State(initialValue: RaceClient(me: context.me))
    }

    var body: some View {
        Group {
            if context.publicView.phase == .setup {
                RaceSetupView(context: context)
                    .transition(.opacity)
            } else {
                race
            }
        }
        .gameOrientation(.landscape)
        .onAppear(perform: syncBuild)
        .onChange(of: context.publicView.phase) { _, _ in syncBuild() }
    }

    /// Makes sure the host has this phone's kart (the one saved here) whenever parts may be swapped: on a fresh
    /// or rebuilt screen, and at every phase change. Sent only when it differs, and never mid-race.
    private func syncBuild() {
        let view = context.publicView
        guard [Racing.Phase.setup, .countdown, .standings].contains(view.phase), let mine = view.car(context.me),
              let saved = KartBuild(code: savedBuild), saved != mine.kartBuild else { return }
        context.send(.build(saved.code))
    }

    /// The race itself (and, in a cup, the standings between races over the last race's track).
    @ViewBuilder
    private var race: some View {
        let view = context.publicView
        let myCar = view.car(context.me)
        let driving = view.phase == .countdown || view.phase == .racing
        let canDrive = driving && (myCar.map { !$0.isFinished } ?? false)
        let circuit = client.circuit
        ZStack {
            RaceWorld3DView(client: client, clock: clock, me: context.me, players: context.players)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(Text(accessibilitySummary(view)))

            let hint = view.phase == .racing ? myCar.flatMap { client.hint(for: $0) } : nil
            let countingDown = view.phase == .countdown
            if view.phase == .standings, let cup = view.cup {
                AppTheme.Shadow.warm.opacity(0.3)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                ScrollView {
                    CupStandingsCard(context: context, cup: cup)
                        .padding(.vertical, AppTheme.Spacing.m)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .contentMargins(.top, GameChrome.landscapeCorner.height, for: .scrollContent)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            } else {
                RaceHUD(context: context, circuit: circuit, tiltOn: $tiltOn, tiltAvailable: tilt.isAvailable, hint: hint,
                        tint: myTint, onTint: myTintText)
            }

            if canDrive {
                RaceControls(left: $leftHeld, right: $rightHeld, brake: $brakeHeld, drift: $driftHeld, tiltOn: tiltOn,
                             tint: myTint, onTint: myTintText,
                             pulseLeft: countingDown || hint?.steerSide == -1,
                             pulseRight: countingDown || hint?.steerSide == 1,
                             itemsOn: view.noItems != true, item: myCar?.item,
                             driftTier: myCar.flatMap { $0.kart.driftSide != 0 ? $0.kart.driftTier : nil },
                             onUseItem: useItem)
                    .transition(.opacity)
            }
        }
        .background(Color(race: (circuit ?? RaceCircuit.local(view.trackID)).theme.ground))
        .animation(.smooth, value: canDrive)
        .onChange(of: canDrive) { _, can in
            // The controls went away (finished, or the race is over) mid-press: nothing stays held into the next
            // race. (Countdown to racing keeps them, so a held Brake still fires a rocket start.)
            guard !can else { return }
            leftHeld = false
            rightHeld = false
            brakeHeld = false
            driftHeld = false
        }
        .animation(.smooth, value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, context.privateView, at: clock.now())
        }
        .onChange(of: leftHeld) { _, _ in pushInput() }
        .onChange(of: rightHeld) { _, _ in pushInput() }
        .onChange(of: brakeHeld) { _, _ in pushInput() }
        .onChange(of: driftHeld) { _, _ in pushInput() }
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
        guard view.phase == .countdown || view.phase == .racing, let mine = view.car(context.me), !mine.isFinished
        else { return }
        let now = clock.now()
        if let action = client.action(for: currentInput(at: now), drift: driftHeld, at: now) {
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
