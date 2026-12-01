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
/// along the top with a north-up minimap in the corner, and the controls in this phone's steering scheme
/// (`RaceSteering`: hold the left or right half of the screen, or the arrows plus Drift, Brake and item buttons). The chase camera keeps my kart pointing up the screen, so the left button always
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
    /// This phone's steering scheme (`RaceSteering`), chosen in the garage.
    @AppStorage(RaceSteering.storageKey) private var steeringRaw = RaceSteering.defaultScheme.rawValue
    /// The halves scheme's state machine (a class, so input ticks don't redraw the view).
    @State private var halves = HalvesBox()
    /// What the halves ask for right now (drawn on the corner badges); only set when it changes.
    @State private var halvesOut = HalvesSteering.Output()
    /// This phone's kart, remembered between races and matches (`KartBuild.code`).
    @AppStorage(RaceGarage.storageKey) private var savedBuild = 0
    private let clock = SystemClock()
    /// First-time hints (drift, items), on this phone's first match only. Steering is taught in the countdown.
    @Environment(\.gameHints) private var hints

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
                RaceHUD(context: context, circuit: circuit, scheme: scheme, tiltOn: $tiltOn,
                        tiltAvailable: tilt.isAvailable && scheme == .buttons, hint: hint,
                        tint: myTint, onTint: myTintText)
            }

            if canDrive {
                RaceControls(scheme: scheme, left: $leftHeld, right: $rightHeld, brake: $brakeHeld, drift: $driftHeld,
                             tiltOn: tiltOn, tint: myTint, onTint: myTintText,
                             pulseLeft: countingDown || hint?.steerSide == -1,
                             pulseRight: countingDown || hint?.steerSide == 1,
                             itemsOn: view.noItems != true, item: myCar?.item,
                             driftTier: myCar.flatMap { $0.kart.driftSide != 0 ? $0.kart.driftTier : nil },
                             halvesBraking: halvesOut.brake, coaching: countingDown,
                             onUseItem: useItem)
                    // Redrawn only when something it shows changes, not on every snapshot.
                    .equatable()
                    .transition(.opacity)
            }
        }
        // The kitchen wall, the same as the 3D view's backdrop (docs/ART_DIRECTION.md 8d), so a rotation or a
        // letterboxed edge never flashes the circuit's old grass colour.
        .background(KitchenPalette.wall.color)
        .animation(.smooth, value: canDrive)
        .onChange(of: canDrive) { _, can in
            // The controls went away (finished, or the race is over) mid-press: nothing stays held into the next
            // race. (Countdown to racing keeps them, so a held Brake still fires a rocket start.)
            guard !can else { return }
            releaseAll()
        }
        .onChange(of: steeringRaw) { _, _ in
            // Switched scheme (in the garage between cup races): nothing stays held, and tilt belongs to the
            // buttons scheme only.
            releaseAll()
            if scheme == .halves { tiltOn = false }
        }
        .animation(.smooth, value: view.phase)
        .onChange(of: context.updateCount, initial: true) { _, _ in
            client.receive(context.publicView, context.privateView, at: clock.now())
            if hints?.isLesson == true { reportLessonFromSnapshot() }
        }
        // Learn: brake and drift have a pair of steps per steering scheme; pass over the pair this phone doesn't use.
        .onChange(of: "\(hints?.lessonStep?.id ?? "")|\(steeringRaw)", initial: true) { _, _ in
            skipLessonStepForOtherScheme()
        }
        .onChange(of: leftHeld) { _, _ in pushInput() }
        .onChange(of: rightHeld) { _, _ in pushInput() }
        .onChange(of: brakeHeld) { _, _ in pushInput() }
        .onChange(of: driftHeld) { _, held in
            pushInput()
            if held { hints?.complete(GameHintCatalog.ID.drift) }
        }
        // First-time hints: the drift hint for this phone's scheme once the race is on, the item hint with an
        // item in hand.
        .onChange(of: scheme, initial: true) { _, scheme in
            hints?.complete(scheme == .halves ? GameHintCatalog.ID.drift : GameHintCatalog.ID.driftHalves)
        }
        .onChange(of: view.phase == .racing && canDrive, initial: true) { _, racing in
            hints?.cue(GameHintCatalog.ID.drift, racing)
            hints?.cue(GameHintCatalog.ID.driftHalves, racing)
        }
        .onChange(of: view.phase == .racing && canDrive && view.noItems != true && myCar?.item != nil,
                  initial: true) { _, holding in
            hints?.cue(GameHintCatalog.ID.item, holding)
        }
        .onChange(of: tiltOn) { _, on in
            if on && scheme == .buttons { tilt.start() } else { tilt.stop() }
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

    private var scheme: RaceSteering { RaceSteering(stored: steeringRaw) }

    private func releaseAll() {
        leftHeld = false
        rightHeld = false
        brakeHeld = false
        driftHeld = false
        halves.machine.reset()
        if halvesOut != HalvesSteering.Output() { halvesOut = HalvesSteering.Output() }
    }

    private var myTint: Color {
        Color(buttonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
    }

    /// Black or white, whichever reads on `myTint`.
    private var myTintText: Color {
        Color.readableLabel(onButtonPaletteIndex: context.player(context.me)?.colorIndex ?? 1)
    }

    /// The controls to send now, and whether Drift is held. Buttons: steering from the held arrows (eased in, see
    /// `SteerRamp`) or tilt, automatic throttle, brake/reverse while Brake is held. Halves: the same input built by
    /// `HalvesSteering` from the two halves' touches (steer, brake, drift), so the host sees no difference.
    private func currentControls(at now: Double) -> (input: CarInput, drift: Bool) {
        if scheme == .halves {
            let out = halves.machine.update(left: leftHeld, right: rightHeld, at: now,
                                           starting: context.publicView.phase == .countdown)
            if out != halvesOut {
                halvesOut = out
                if out.drift { hints?.complete(GameHintCatalog.ID.driftHalves) }
            }
            let ramped = client.rampedSteer(target: Double(out.steer), at: now)
            return (CarInput(steer: ramped, throttle: out.brake ? -1 : 1), out.drift)
        }
        let useTilt = tiltOn && scheme == .buttons
        let held: Double = (rightHeld ? 1 : 0) - (leftHeld ? 1 : 0)
        let ramped = client.rampedSteer(target: useTilt ? 0 : held, at: now)
        return (CarInput(steer: useTilt ? tilt.steer : ramped, throttle: brakeHeld ? -1 : 1), driftHeld)
    }

    /// The item button: count the tap (it rides on every input from now on, so it can't get lost) and send at once.
    private func useItem() {
        hints?.complete(GameHintCatalog.ID.item)
        hints?.complete(LessonCatalog.RacingStep.useItem)
        client.useItem()
        pushInput()
    }

    private func pushInput() {
        let view = context.publicView
        guard view.phase == .countdown || view.phase == .racing, let mine = view.car(context.me), !mine.isFinished
        else { return }
        let now = clock.now()
        let controls = currentControls(at: now)
        if let action = client.action(for: controls.input, drift: controls.drift, at: now) {
            context.send(action)
        }
        if view.phase == .racing, let hints, hints.isLesson { reportLessonControls(controls.input, to: hints) }
    }

    // MARK: Learn

    /// Learn: steering both ways, and braking, as the controls go out.
    private func reportLessonControls(_ input: CarInput, to hints: GameHints) {
        if abs(input.steer) > 0.3 { halves.lessonSides.insert(input.steer < 0 ? -1 : 1) }
        if halves.lessonSides.count == 2 { hints.complete(LessonCatalog.RacingStep.steer) }
        if input.throttle < 0 {
            hints.complete(scheme == .halves ? LessonCatalog.RacingStep.brakeHalves
                                             : LessonCatalog.RacingStep.brakeButton)
        }
    }

    /// Learn: a drift under way, and an item in hand, from the host's snapshot.
    private func reportLessonFromSnapshot() {
        let view = context.publicView
        guard view.phase == .racing, let mine = view.car(context.me), !mine.isFinished else { return }
        if mine.kart.driftSide != 0 {
            hints?.complete(scheme == .halves ? LessonCatalog.RacingStep.driftHalves
                                              : LessonCatalog.RacingStep.driftButton)
        }
        if mine.item != nil { hints?.complete(LessonCatalog.RacingStep.getItem) }
    }

    /// Learn: a step for the other steering scheme goes by unseen (done and on to the next at once).
    private func skipLessonStepForOtherScheme() {
        guard let hints, let id = hints.lessonStep?.id else { return }
        let other = scheme == .halves ? LessonCatalog.RacingStep.buttonsOnly : LessonCatalog.RacingStep.halvesOnly
        guard other.contains(id) else { return }
        hints.complete(id)
        hints.advanceLesson()
    }

    private func countdownNumber(_ view: Racing.PublicView) -> Int {
        view.phase == .countdown ? Int(view.countdown.rounded(.up)) : 0
    }

    private func accessibilitySummary(_ view: Racing.PublicView) -> String {
        guard let mine = view.car(context.me) else { return "Race track" }
        let lap = min(mine.lap + 1, view.laps)
        // A time trial has no place (the HUD shows none either).
        guard !context.isSolo else { return "Race track. Lap \(lap) of \(view.laps)." }
        return "Race track. Lap \(lap) of \(view.laps), \(RaceFormat.spokenPlace(mine.place, of: view.cars.count))."
    }
}
/// Holds the halves scheme's state machine by reference, so the 30 Hz input ticks can advance it without
/// invalidating `RacingView`.
@MainActor
private final class HalvesBox {
    var machine = HalvesSteering()
    /// Learn: the ways (-1 left, +1 right) this phone has steered during the race.
    var lessonSides: Set<Int> = []
}
#endif
