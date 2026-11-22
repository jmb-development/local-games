#if os(iOS)
import Foundation
import SwiftUI
import AppUI
import RealtimeKit

// MARK: - Pitching: two modes, one layout

/// The pitcher's controls, built from the control kit (`SpoonBallKit`), in either of this phone's pitching modes
/// (`SpoonBallPitchMode`, picked in the lobby under "How I pitch"; Easy defaults to hold, Pro to draw). Both
/// end in the same `.pitch(Aim)` the host judges.
///
/// The left thumb is the same in both modes:
/// - a floating aim stick, resting where the batting stick rests: put the thumb down anywhere on the left half
///   and push, and the target (and the pitch's dotted preview) moves over the zone that way, as fast as it is
///   pushed, the batting stick's feel (`BaseballClient.pitchStickMoved`). The target starts down the middle.
/// - three round pitch chips beside it (Sizzler, Swirl, Simmer); the hint names the one picked.
///
/// Under the right thumb, anywhere on the right half:
/// - **hold**: hold the Throw disc, and the knob runs along the meter card top-right under the scoreboard (the old
///   wind-up gauge as a bar: the same needle and bands), where the thumb doesn't cover it; let go on the gold for a
///   Perfect pitch, on the blue for a Good one. Too early hangs, too late goes wild, held to the top throws itself.
/// - **draw**: draw the pitch's shape (`SpoonBallDrawPitch`). The plate shows the shape; where the thumb lands
///   the shape is laid under it as a dashed guide with a target ring at its end, and the trail follows the thumb.
///   Lifting throws, scored on the shape, the pace and the finish. A tap throws nothing.
///
/// VoiceOver: the chips are buttons; the left half is the target (swipe up or down to move it, actions to move
/// it sideways or back to the middle); the right half is a Throw button (a Good pitch at the target, no timing
/// or drawing needed) whose value is the time left, announced once at 5 seconds.
///
/// One pitch an aim (`BaseballClient.pitchSent`): a wind-up that boiled over under a thumb still down can't wind
/// up again until it lifts, and a pause drops a stroke being drawn.
///
/// Places: `SpoonBallPitchingLayout` (tested against the pitching shot's keep-clear corners). The mode-specific
/// parts sit in the same spot, so the right thumb rests in one place either way.
struct PitchingControls: View {
    let client: BaseballClient
    let clock: SystemClock
    let view: Baseball.PublicView
    let tint: HexColor
    /// The pitcher's camera is behind the mound (`SpoonBallFraming.isMirrored`): the stick's left and right are
    /// flipped onto the zone so a push right moves the target right on screen.
    let mirrored: Bool
    /// Hold mode: the thumb went down (wind up) and lifted (throw).
    let onWindUp: () -> Void
    let onLetGo: () -> Void
    /// Draw mode: a finished stroke, to score and throw (a tap or a smudge throws nothing).
    let onDrawn: ([SpoonBallDrawPitch.Sample]) -> Void
    /// VoiceOver: a Good pitch at the target.
    let onAccessibleThrow: () -> Void

    /// This phone's pick for the match's level (`SpoonBallPitchMode.storageKey(for:)`), set in the lobby.
    @AppStorage private var storedMode: String

    init(client: BaseballClient, clock: SystemClock, view: Baseball.PublicView, tint: HexColor, mirrored: Bool,
         onWindUp: @escaping () -> Void, onLetGo: @escaping () -> Void,
         onDrawn: @escaping ([SpoonBallDrawPitch.Sample]) -> Void, onAccessibleThrow: @escaping () -> Void) {
        self.client = client
        self.clock = clock
        self.view = view
        self.tint = tint
        self.mirrored = mirrored
        self.onWindUp = onWindUp
        self.onLetGo = onLetGo
        self.onDrawn = onDrawn
        self.onAccessibleThrow = onAccessibleThrow
        _storedMode = AppStorage(wrappedValue: SpoonBallPitchMode.defaultMode(for: view.level).rawValue,
                                 SpoonBallPitchMode.storageKey(for: view.level))
    }

    private var mode: SpoonBallPitchMode { SpoonBallPitchMode(stored: storedMode, level: view.level) }

    typealias L = SpoonBallPitchingLayout

    /// Where the left thumb landed on its half and where it is now, while it is down.
    @State private var stickOrigin: CGPoint?
    @State private var stickPoint: CGPoint?
    /// A thumb is on the right half (holding, or drawing).
    @State private var throwing = false
    /// Draw mode: the stroke so far (guide units, timed on the match clock; the client scores its pace in real
    /// seconds, `BaseballClient.throwDrawn`), its trail on screen, and where its guide was laid.
    @State private var stroke: [SpoonBallDrawPitch.Sample] = []
    @State private var trail: [SpoonBallKit.GestureTrail.Point] = []
    @State private var anchor: CGPoint?
    /// Draw mode: where the thumb landed (the stroke is measured from here, `SpoonBallDrawPitch.unit(_:touchStart:)`).
    @State private var touchStart: CGPoint?
    /// Draw mode: the last stroke was too short to throw (the hint says to draw it bigger).
    @State private var tooShort = false
    /// A pause dropped the stroke under the thumb: nothing more is drawn until that thumb lifts.
    @State private var waitsForLift = false
    /// Whole seconds left to throw (the hint's countdown and VoiceOver's value), and whether VoiceOver was told
    /// that time is short.
    @State private var secondsLeft = 0
    @State private var announcedHurry = false
    /// The touches' own state: the system resets these when it cancels a touch (`onEnded` does not run then).
    @GestureState private var aimTouching = false
    @GestureState private var throwTouching = false
    /// An app toast is in the top slot: the countdown steps aside for it (`SpoonBallTopSlot`).
    @Environment(\.sessionToastShowing) private var toastShowing

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                aimSurface
                    .frame(width: geo.size.width / 2)
                throwSurface
            }
        }
        .overlay(alignment: .bottomLeading) { leftCluster }
        .overlay(alignment: .bottomTrailing) { rightCluster }
        // Hold mode's meter where the thumb isn't: top-right, right under the scoreboard.
        .overlay(alignment: .topTrailing) {
            timingCard
                .padding(.top, SpoonBallLayout.meterCardTop)
                .padding(.trailing, SpoonBallLayout.sideMargin)
        }
        // The countdown where no thumb covers it: in the top slot, between the app's circles and the scoreboard.
        .overlay(alignment: .top) { countdown }
        .defersSystemGestures(on: .bottom)
        .sensoryFeedback(.selection, trigger: client.pitchKind)
        .sensoryFeedback(.impact(weight: .light), trigger: client.windStart != nil) { _, winding in winding }
        // The wind-up ended without the thumb's lift reaching us: the next press starts anew. Not while the thumb
        // is still down (it boiled over and threw itself): it must lift first, so a jiggle can't wind up again.
        .onChange(of: client.windStart == nil) { _, idle in
            if idle && mode == .hold && !throwTouching { throwing = false }
        }
        // Paused (`BaseballClient.releaseHeldInputs`): a stroke being drawn is dropped, unthrown, and the thumb
        // under it draws nothing more until it lifts (its time would count the pause).
        .onChange(of: client.heldInputsReleased) { _, _ in dropStroke() }
        // The mode changed under the thumb: a stroke is dropped, and a wind-up is let go unthrown (it would
        // otherwise boil over into a pitch the player never threw); either way the thumb waits to lift.
        .onChange(of: mode) { _, _ in
            dropStroke()
            if client.cancelWindUp() {
                throwing = false
                if throwTouching { waitsForLift = true }
            }
            tooShort = false
        }
        // The countdown: the hint shows it once it is short, VoiceOver reads it as the Throw button's value and
        // hears it once at 5.
        .task {
            while !Task.isCancelled {
                tickCountdown()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        // Paused (`BaseballClient.releaseHeldInputs` let the stick go): stop drawing it under the thumb.
        .onChange(of: client.pitchStick == nil) { _, up in
            if up {
                stickOrigin = nil
                stickPoint = nil
            }
        }
        .onChange(of: client.pitchKind) { _, _ in tooShort = false }
        .onDisappear {
            // The controls went under a held thumb: the stick lets go, the target stays where it is.
            stickOrigin = nil
            stickPoint = nil
            if client.pitchStick != nil { client.pitchStickReleased(at: clock.now()) }
        }
    }

    // MARK: Left thumb: aim and pick

    /// The resting stick, the "Aim" label while the target is still in the middle, and the chips.
    private var leftCluster: some View {
        HStack(alignment: .bottom, spacing: L.stickToChips) {
            VStack(alignment: .leading, spacing: L.aimHintGap) {
                SpoonBallKit.HintPill(text: "Aim", systemImage: "scope", tint: tint.color)
                    .frame(height: L.aimHintSize.height)
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .opacity(showsAimHint ? 1 : 0)
                    .accessibilityHidden(true)
                SpoonBallKit.ThumbStickFace(value: .zero, isActive: false, tint: tint.color,
                                            diameter: SpoonBallLayout.padSide)
                    .opacity(stickOrigin == nil ? 1 : 0)
                    .accessibilityHidden(true)
            }
            // Drawn only: a thumb landing on it lands on the aim half under it.
            .allowsHitTesting(false)
            VStack(spacing: L.chipGap) {
                ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
                    SpoonBallKit.PitchChip(kind.title, subtitle: kind.blurb, systemImage: kind.symbol,
                                           isSelected: client.pitchKind == kind, tint: tint.color,
                                           compact: L.chipSide) {
                        guard !busy else { return }
                        client.pitchKind = kind
                    }
                    .disabled(busy)
                }
            }
        }
        .padding(.leading, SpoonBallLayout.sideMargin)
        .padding(.bottom, SpoonBallLayout.padBottom)
        .animation(AppTheme.Motion.state, value: showsAimHint)
        .animation(AppTheme.Motion.state, value: stickOrigin == nil)
        .spoonBallThumbReach(.bottomLeading)
    }

    /// The "Aim" label shows until the target has left the middle (or a thumb is on the stick).
    private var showsAimHint: Bool { client.aimTarget == .zero && client.pitchStick == nil && stickOrigin == nil }

    /// Winding up or drawing: the pitch can't change now.
    private var busy: Bool { client.windStart != nil || !stroke.isEmpty }

    /// The left half: the floating aim stick. It appears where the thumb lands and moves the target the way it is
    /// pushed; the view's loop moves the target on between touches (`BaseballClient.stepPitchAim`).
    private var aimSurface: some View {
        Rectangle()
            .fill(.clear)
            .contentShape(.rect)
            .overlay(alignment: .topLeading) { floatingStick }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($aimTouching) { _, down, _ in down = true }
                    .onChanged { value in
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        let origin = stickOrigin ?? value.startLocation
                        stickOrigin = origin
                        stickPoint = value.location
                        let push = SpoonBallAimStick.vector(from: Vec2(origin), to: Vec2(value.location))
                        client.pitchStickMoved(push, mirrored: mirrored, at: clock.now())
                    }
                    .onEnded { _ in releaseStick() }
            )
            // Lifted or cancelled by the system: the stick lets go either way.
            .onChange(of: aimTouching) { _, down in
                if !down { releaseStick() }
            }
            .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
            .accessibilityElement()
            .accessibilityLabel(Text("Target"))
            .accessibilityValue(Text(targetDescription))
            .accessibilityHint(Text("Swipe up or down to aim higher or lower. "
                                    + "Use the actions to aim left, right, or back to the middle."))
            .accessibilityAdjustableAction { direction in
                client.nudgeTarget(Vec2(0, direction == .increment ? 0.25 : -0.25), mirrored: mirrored,
                                   at: clock.now())
            }
            .accessibilityAction(named: Text("Aim left")) {
                client.nudgeTarget(Vec2(-0.25, 0), mirrored: mirrored, at: clock.now())
            }
            .accessibilityAction(named: Text("Aim right")) {
                client.nudgeTarget(Vec2(0.25, 0), mirrored: mirrored, at: clock.now())
            }
            .accessibilityAction(named: Text("Back to the middle")) { client.placeTarget(.zero, at: clock.now()) }
    }

    private func releaseStick() {
        guard stickOrigin != nil else { return }
        stickOrigin = nil
        stickPoint = nil
        client.pitchStickReleased(at: clock.now())
    }

    /// The stick under the thumb: the kit's stick face where the thumb landed, its knob toward the thumb.
    @ViewBuilder private var floatingStick: some View {
        if let origin = stickOrigin, let point = stickPoint {
            let radius = CGFloat(SpoonBallAimStick.radius)
            let knob = SpoonBallAimStick.knob(from: Vec2(origin), to: Vec2(point))
            SpoonBallKit.ThumbStickFace(value: CGPoint(x: (CGFloat(knob.x) - origin.x) / radius,
                                                       y: (CGFloat(knob.y) - origin.y) / radius),
                                        isActive: true, tint: tint.color, diameter: SpoonBallLayout.padSide)
                .position(origin)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Where the target is, in words, as the pitcher sees it.
    private var targetDescription: String {
        let a = client.aimTarget ?? .zero
        let height = a.y > 1 ? "above the zone" : a.y > 0.33 ? "high" : a.y < -1 ? "below the zone"
            : a.y < -0.33 ? "low" : "middle"
        let x = mirrored ? -a.x : a.x
        let side = x > 1 ? ", off the right edge" : x > 0.33 ? ", right" : x < -1 ? ", off the left edge"
            : x < -0.33 ? ", left" : ""
        return height + side
    }

    // MARK: Right thumb: throw

    /// The hint over the right thumb and, under it, the Throw disc in its meter (hold) or the picture plate
    /// (draw), in the same spot.
    private var rightCluster: some View {
        VStack(alignment: .trailing, spacing: L.hintGap - L.meterPad) {
            hint
            ZStack {
                switch mode {
                case .hold: holdPiece
                case .draw: drawPiece
                }
            }
            .frame(width: L.meterWidth, height: L.clusterHeight)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .padding(.trailing, SpoonBallLayout.sideMargin)
        .padding(.bottom, SpoonBallLayout.padBottom)
        .spoonBallThumbReach(.bottomTrailing)
    }

    /// One short line over the right thumb: the pitch and what to do. (How long is left goes up top, `countdown`:
    /// here, under the thumb, John never saw it.)
    private var hint: some View {
        SpoonBallKit.HintPill(text: hintText, systemImage: client.pitchKind.symbol, tint: tint.color)
            .frame(height: L.hintSize.height)
            .frame(maxWidth: L.hintSize.width, alignment: .trailing)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// How long is left once it gets short ("Throw it! 5"), in the top slot (`SpoonBallLayout.topSlot`), where the
    /// pitcher's eyes are on the zone and no thumb covers it. It steps aside for an app toast (one banner in the
    /// slot at a time, `SpoonBallTopSlot`) and while a thumb holds or draws.
    private var countdown: some View {
        let urgent = secondsLeft <= 5 && secondsLeft > 0 && !throwing && !toastShowing
        return ZStack {
            if urgent {
                SpoonBallKit.HintPill(text: "Throw it! \(secondsLeft)", systemImage: "timer", tint: tint.color)
                    .contentTransition(.numericText())
                    .transition(.opacity)
            }
        }
        .frame(height: SpoonBallLayout.scoreboardSize.height)
        .frame(maxWidth: .infinity)
        .padding(.top, SpoonBallLayout.topMargin)
        // Between the app's circles and the scoreboard, as the top slot is.
        .padding(.leading, SpoonBallLayout.chromeSize.width + SpoonBallTopSlot.gap)
        .padding(.trailing, SpoonBallLayout.sideMargin + SpoonBallLayout.scoreboardSize.width + SpoonBallTopSlot.gap)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .animation(AppTheme.Motion.state, value: secondsLeft)
        .animation(AppTheme.Motion.state, value: urgent)
        .allowsHitTesting(false)
        // VoiceOver hears the time as the Throw button's value instead (`tickCountdown`).
        .accessibilityHidden(true)
    }

    /// Whole real seconds left to throw (`BaseballClient.aimClock`: a person's own seconds, whatever the game's
    /// pace), 0 once it is up.
    private func currentSecondsLeft() -> Int {
        guard let phase = client.view, phase.phase == .aim else { return 0 }
        let left = client.aimClock(total: phase.phaseSeconds, at: clock.now()).left
        return max(0, Int(left.rounded(.up)))
    }

    /// Moves the countdown on, and tells VoiceOver once when 5 seconds are left (unless the pitch is on its way).
    private func tickCountdown() {
        let left = currentSecondsLeft()
        if left != secondsLeft { secondsLeft = left }
        if left > 0, left <= 5, !announcedHurry, !client.pitchSent {
            announcedHurry = true
            AccessibilityNotification.Announcement(Self.timeLeftText(left)).post()
        }
    }

    /// "5 seconds to throw", "1 second to throw".
    static func timeLeftText(_ seconds: Int) -> String {
        seconds == 1 ? "1 second to throw" : "\(seconds) seconds to throw"
    }

    private var hintText: String {
        let kind = client.pitchKind
        switch mode {
        case .hold:
            return client.windStart != nil ? "Let go on the gold!" : "Hold the \(kind.title)"
        case .draw:
            if tooShort { return "Draw it bigger!" }
            switch kind {
            case .sizzler: return "Sizzler: flick up"
            case .swirl: return "Swirl: draw a curl"
            case .simmer: return "Simmer: a rainbow"
            }
        }
    }

    /// Hold mode: the Throw disc under the thumb. The meter is not round it any more (the thumb hid it): it is the
    /// meter card top-right (`timingCard`). The disc keeps a small cue of its own: its word ("Hold", then "Now!"
    /// in the gold) and its press.
    private var holdPiece: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: client.windStart == nil)) { _ in
            let needle = client.needle(at: clock.now()) ?? 0
            let zone = SpoonBallKit.HoldMeter.Zones.pitch(client.pitchKind).zone(of: needle)
            SpoonBallKit.ActionButton(client.windStart == nil ? "Throw" : zone == .perfect ? "Now!" : "Hold",
                                      systemImage: client.pitchKind.symbol, tint: tint.color,
                                      size: L.throwSide, showsPressed: client.windStart != nil,
                                      onPress: {}, onRelease: {})
                .padding(.top, L.throwTop)
                .frame(width: L.meterWidth, height: L.clusterHeight, alignment: .top)
        }
    }

    /// Hold mode's timing meter, top-right under the scoreboard (`SpoonBallPitchingLayout.timingMeter`, 176 x 128),
    /// where no thumb covers it and nothing the pitcher watches is: the kit's big meter card, the zone in one big
    /// word over a fat bar (30 pt) with the same needle and bands (blue for Good, gold with a chalk edge for
    /// Perfect, plum past the top), a gold arrow pointing at the gold, and a tall needle that never hides it. Up
    /// only while the Throw half is held.
    private var timingCard: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: client.windStart == nil)) { _ in
            let holding = client.windStart != nil
            let needle = client.needle(at: clock.now()) ?? 0
            let zones = SpoonBallKit.HoldMeter.Zones.pitch(client.pitchKind)
            let caption: String = {
                switch zones.zone(of: needle) {
                case .building: return "Hold"
                case .good: return "Good"
                case .perfect: return "Now!"
                case .over: return "Wild!"
                }
            }()
            SpoonBallKit.MeterCard(caption: caption, systemImage: client.pitchKind.symbol,
                                   size: SpoonBallPitchingLayout.timingMeterSize) {
                SpoonBallKit.HoldMeter(value: needle, zones: zones, style: .bar, isHolding: holding,
                                       trackWidth: SpoonBallPitchingLayout.timingTrack, pointer: true)
            }
            // Up at once as the thumb goes down (it faded in over the start of the hold, while the needle was
            // already running); it fades out once the pitch is thrown.
            .opacity(holding && mode == .hold ? 1 : 0)
            .animation(holding ? nil : AppTheme.Motion.state, value: holding)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Draw mode: the plate with the picked pitch's shape on it (its start dot, the dashed guide, the target ring),
    /// faded while a stroke is being drawn (the guide is then under the thumb).
    private var drawPiece: some View {
        let side = L.clusterHeight - L.meterPad
        let kind = client.pitchKind
        let scale = side / 2 * 0.62
        let centre = CGPoint(x: side / 2, y: side / 2)
        // The guide's middle sits at the plate's middle.
        let path = SpoonBallDrawPitch.guide(kind)
        let mid = SpoonBallDrawPitch.footprint(kind, anchor: .zero, scale: scale)
        let anchorOnPlate = CGPoint(x: centre.x - mid.midX, y: centre.y - mid.midY)
        let points = path.map { SpoonBallDrawPitch.point($0, anchor: anchorOnPlate, kind: kind, scale: scale) }
        return ZStack {
            Circle().fill(.clear).spoonBallPlate(in: Circle())
            SpoonBallKit.GestureTrail(points: [], now: 0, tint: tint.color, guide: points,
                                      target: points.last, targetRadius: CGFloat(SpoonBallDrawPitch.targetRadius) * scale)
            // Where to start.
            startDot.position(points.first ?? centre)
        }
        .frame(width: side, height: side)
        .opacity(stroke.isEmpty ? 1 : 0.35)
        .animation(AppTheme.Motion.state, value: stroke.isEmpty)
        .frame(width: L.meterWidth, height: L.clusterHeight, alignment: .bottom)
    }

    /// The right half: holding winds up and lifting throws (hold), or the stroke is drawn on it (draw).
    private var throwSurface: some View {
        GeometryReader { geo in
            let bounds = CGRect(origin: .zero, size: geo.size).insetBy(dx: 6, dy: 6)
            Rectangle()
                .fill(.clear)
                .contentShape(.rect)
                .overlay(alignment: .topLeading) { liveGuide }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($throwTouching) { _, down, _ in down = true }
                        .onChanged { value in
                            guard !clock.isPaused else {   // paused: touches don't count, and a stroke is dropped
                                dropStroke()
                                return
                            }
                            switch mode {
                            case .hold: holdChanged()
                            case .draw: drawChanged(value, bounds: bounds)
                            }
                        }
                        .onEnded { _ in finishThrow(cancelled: false) }
                )
                // Cancelled by the system (`onEnded` never ran): a hold still lets go (it throws what it has, as
                // the kit's hold button does); a stroke is dropped, unthrown. Deferred a turn so a normal lift's
                // `onEnded` always goes first.
                .onChange(of: throwTouching) { _, down in
                    if !down { DispatchQueue.main.async { finishThrow(cancelled: true) } }
                }
        }
        .padding(.top, GameChrome.landscapeCorner.height + AppTheme.Spacing.l)
        .accessibilityElement()
        .accessibilityLabel(Text("Throw the \(client.pitchKind.title)"))
        .accessibilityValue(Text(secondsLeft > 0 ? Self.timeLeftText(secondsLeft) : ""))
        .accessibilityHint(Text(mode == .hold
                                ? "Hold and let go on the gold. Double tap throws a good pitch at the target."
                                : "Draw the pitch's shape. Double tap throws a good pitch at the target."))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onAccessibleThrow() }
    }

    private func holdChanged() {
        // A thumb whose stroke or wind-up was dropped (a pause, or the mode changed under it) does nothing until
        // it lifts.
        guard !throwing, !waitsForLift else { return }
        throwing = true
        onWindUp()
    }

    private func drawChanged(_ value: DragGesture.Value, bounds: CGRect) {
        guard !waitsForLift else { return }
        let now = clock.now()
        if anchor == nil {
            guard client.isPitching, view.phase == .aim, !client.pitchSent else { return }
            throwing = true
            tooShort = false
            touchStart = value.startLocation
            anchor = SpoonBallDrawPitch.anchor(for: value.startLocation, kind: client.pitchKind, in: bounds)
            stroke = []
            trail = []
        }
        guard let anchor, let touchStart else { return }
        // Measured from where the thumb landed, so the stroke starts at the guide's start even where the guide is
        // drawn slid in from an edge.
        stroke.append(.init(SpoonBallDrawPitch.unit(value.location, touchStart: touchStart, anchor: anchor,
                                                    kind: client.pitchKind), time: now))
        trail.append(.init(value.location, time: now))
    }

    /// Drops the stroke being drawn, unthrown (a pause, or the mode changed); the thumb draws nothing more until
    /// it lifts.
    private func dropStroke() {
        guard anchor != nil else { return }
        anchor = nil
        touchStart = nil
        stroke = []
        trail = []
        throwing = false
        if throwTouching { waitsForLift = true }
    }

    /// The thumb left the right half (lifted, or the touch cancelled).
    private func finishThrow(cancelled: Bool) {
        waitsForLift = false
        switch mode {
        case .hold:
            guard throwing else { return }
            throwing = false
            onLetGo()
        case .draw:
            guard anchor != nil else { return }
            let drawn = stroke
            anchor = nil
            touchStart = nil
            stroke = []
            trail = []
            throwing = false
            guard !cancelled, !clock.isPaused else { return }
            if SpoonBallDrawPitch.score(drawn, kind: client.pitchKind, level: view.level,
                                        clockRate: Baseball.clockRate(view)) == nil {
                tooShort = drawn.count > 0
            } else {
                onDrawn(drawn)
            }
        }
    }

    /// Draw mode, while the thumb is down: the guide laid from where it landed, the target ring at its end, the
    /// start dot under the thumb and the fading trail. The guide and ring are drawn as the stroke is measured
    /// (`SpoonBallDrawPitch.drawnGuide`), so tracing the guide on screen is tracing the scored one.
    @ViewBuilder private var liveGuide: some View {
        if mode == .draw, let anchor, let touchStart {
            let kind = client.pitchKind
            let guide = SpoonBallDrawPitch.drawnGuide(kind, touchStart: touchStart, anchor: anchor)
            TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
                ZStack(alignment: .topLeading) {
                    SpoonBallKit.GestureTrail(points: trail, now: clock.now(), tint: tint.color, fade: 0.9,
                                              guide: guide, target: guide.last,
                                              targetRadius: CGFloat(SpoonBallDrawPitch.targetRadius)
                                                  * SpoonBallDrawPitch.drawScale)
                    startDot.position(touchStart)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// Where a stroke starts: a small dot in the team colour with a chalk edge.
    private var startDot: some View {
        Circle()
            .fill(tint.color)
            .overlay(Circle().strokeBorder(KitchenPalette.chalk.color, lineWidth: 2))
            .frame(width: 14, height: 14)
    }
}

// MARK: - The "nice!" moment

/// A pitch that went out well, for the pop over the right thumb: Perfect or Good, and whether a drawn stroke
/// ended on its target ring. Misses don't pop (the field shows how they went).
struct SpoonBallPitchPop: Equatable {
    let grade: Baseball.PitchGrade
    let onTarget: Bool
    let id: Int

    init?(grade: Baseball.PitchGrade, onTarget: Bool, id: Int) {
        guard grade == .perfect || grade == .good else { return nil }
        self.grade = grade
        self.onTarget = onTarget
        self.id = id
    }
}

/// The pop, in the hint's spot as the controls fade: a ring that turns gold (a Perfect, or a stroke that ended on
/// the target; sky blue for a Good one) springing open beside "Perfect!" or "Good!". A moment's decoration on the
/// pitch that just went, so it is hidden from VoiceOver and takes no touches.
struct SpoonBallPitchPopView: View {
    let pop: SpoonBallPitchPop
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let perfect = pop.grade == .perfect
        let ring = perfect || pop.onTarget ? SpoonBallKit.Palette.perfect : SpoonBallKit.Palette.good
        HStack(spacing: 8) {
            ZStack {
                // Gold always has a chalk edge (`SpoonBallKit.Palette.perfect`).
                Circle().strokeBorder(SpoonBallKit.Palette.chalk, lineWidth: 8)
                Circle().strokeBorder(ring, lineWidth: 5).padding(1.5)
                Image(systemName: perfect ? "star.fill" : "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(SpoonBallKit.Palette.ink)
            }
            .frame(width: 28, height: 28)
            .scaleEffect(shown || reduceMotion ? 1 : 0.4)
            Text(perfect ? "Perfect!" : "Good!")
                .font(.headline.weight(.heavy))
                .fontDesign(.rounded)
                .foregroundStyle(SpoonBallKit.Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 14)
        .frame(height: SpoonBallPitchingLayout.hintSize.height)
        .spoonBallPlate(in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .scaleEffect(shown || reduceMotion ? 1 : 0.85)
        .onAppear {
            withAnimation(SpoonBallKit.spring(reduceMotion: reduceMotion)) { shown = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif
