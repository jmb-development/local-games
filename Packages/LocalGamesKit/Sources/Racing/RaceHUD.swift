#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Everything drawn over the track, laid out for a phone held sideways: one slim row along the top (my place out
/// of the racers, lap and time on one panel, then the race-order button, clear of the Leave capsule in the
/// top-leading corner; the tilt switch and the minimap at the top-trailing corner). Under that row, in one column
/// so nothing draws over anything else: the track card, then the numerals, during the countdown, "Ava corked Ben"
/// toasts, "what just happened" flashes and coaching hints while racing. The column hangs from the top, so nothing covers my kart (it sits in the lower middle, between the
/// thumbs). The finish card replaces that column once I have crossed the line. The how-to captions sit beside the
/// controls (`RaceControls`).
///
/// Everything is on the solid warm HUD surface (`hudSolid`), not glass, so it stays readable over the light
/// kitchen scene. This view is rebuilt on every snapshot (30 a second); its pieces take only the few values they
/// show, so SwiftUI skips them unless one changed.
struct RaceHUD: View {
    let context: GameViewContext<Racing>
    /// The circuit being raced (nil for the moment before the first snapshot).
    let circuit: RaceCircuit?
    /// This phone's steering scheme (where the controls are, so hints stay clear of them).
    var scheme: RaceSteering = .buttons
    /// Tilt steering is on (the steer arrows are hidden).
    @Binding var tiltOn: Bool
    let tiltAvailable: Bool
    /// A coaching hint for my car (wrong way, on the grass), or `nil`.
    let hint: RaceHint?
    /// My colour, and the text colour that reads on it.
    let tint: Color
    let onTint: Color
    @State private var flash: String? = nil
    @State private var flashID = 0
    /// The latest "who hit whom" toast, and the newest hit already shown.
    @State private var hitToast: Racing.HitView?
    @State private var lastHitShown = 0

    private var closingTotal: Double { Double(Racing.closingSteps) * Racing.dt }
    /// The minimap's side (points).
    static let mapSide: CGFloat = 84
    /// Spacing between the one-line track label and the numeral under it: negative, so the label sits in the
    /// numeral's own headroom. The 88 pt rounded numeral's line box is about 105 pt with its digit tops about 22 pt
    /// below the box top; the label is about 26 pt tall (13 pt footnote line of 18 plus 4 above and below). With
    /// -18 the digits start 26 - 18 + 22 = 30 pt under the top of the middle stack (96 pt down sideways), 8 pt lower
    /// than the numeral alone sat, so the digits run from about 126 to 188 pt: still above my kart in the grid shot
    /// (its helmet shows at about 195 pt on 667 x 375 and 204 pt on 852 x 393, see `RaceFraming`), and the label's
    /// bottom edge (122 pt) stays clear of the digit tops (126 pt).
    static let trackLabelOverlap: CGFloat = -18

    var body: some View {
        GeometryReader { geo in
            content(size: geo.size)
        }
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        let view = context.publicView
        let mine = view.car(context.me)
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                // The game's Leave capsule floats in the top-leading corner.
                Color.clear.frame(width: GameChrome.landscapeCorner.width - 8, height: 1)
                StatusPanel(place: context.isSolo ? nil : mine?.place, racers: view.cars.count,
                            lap: min((mine?.lap ?? 0) + 1, view.laps), laps: view.laps,
                            clock: RaceFormat.clock(mine?.finishTime ?? view.raceTime),
                            bestLap: context.isSolo ? context.privateView.bestLap : nil,
                            closing: mine?.isFinished == false ? view.closing : nil)
                    .equatable()
                if !context.isSolo {
                    RaceOrderButton(order: view.cars.sorted { $0.place < $1.place }.map {
                        RaceOrderButton.Row(id: $0.id, place: $0.place, finishTime: $0.finishTime)
                    }, myPlace: mine?.place, me: context.me, players: context.players)
                    .equatable()
                }
                Spacer(minLength: 0)
                if tiltAvailable && mine?.isFinished != true {
                    RaceTiltSwitch(tiltOn: $tiltOn, tint: tint, onTint: onTint)
                }
                if let circuit {
                    RaceMinimap(circuit: circuit,
                                dots: RaceMinimap.dots(for: view, circuit: circuit, me: context.me, side: Self.mapSide),
                                me: context.me, players: context.players, side: Self.mapSide)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .frame(height: RaceControls.topBand - 8, alignment: .top)
            if mine?.isFinished == true {
                finish(view: view, mine: mine)
            } else {
                middle(view: view, mine: mine)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // "What just happened" notes, in plain words: a small pill under the status panel (`flashPill`), never in
        // the middle of the road.
        .overlay(alignment: .topLeading) { flashPill }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: flashID)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hitToast?.id)
        .animation(.smooth, value: hint)
        .animation(.smooth, value: view.phase)
        .animation(.smooth, value: view.phase == .countdown && RaceFormat.showsTrackLabel(remaining: view.countdown))
        .animation(.smooth, value: view.raceTime < 1)
        .animation(.smooth, value: mine?.isFinished == true)
        .onChange(of: mine?.lap ?? 0) { old, new in
            guard new > old, new < view.laps else { return }
            showFlash(new == view.laps - 1 ? "Final lap" : "Lap \(new + 1) of \(view.laps)")
        }
        .onChange(of: mine?.item) { old, new in
            guard old == nil, let new, view.phase == .racing else { return }
            showFlash("Got \(new.name)")
        }
        .onChange(of: mine?.place ?? 0) { old, new in
            guard view.phase == .racing, old > 0, new > 0, new < old, !context.isSolo, mine?.isFinished == false else { return }
            showFlash("Up to \(RaceFormat.ordinal(new))")
        }
        .onAppear {
            // A race screen rebuilt mid-race doesn't replay hits it already showed.
            lastHitShown = view.hits?.map(\.id).max() ?? 0
        }
        .onChange(of: view.hits?.last?.id) { _, _ in
            guard let newest = view.hits?.filter({ $0.id > lastHitShown }).max(by: { $0.id < $1.id }) else { return }
            lastHitShown = newest.id
            hitToast = newest
        }
        .task(id: hitToast?.id) {
            guard hitToast != nil else { return }
            do {
                try await Task.sleep(for: .seconds(2.2))
                hitToast = nil
            } catch {
                // Replaced by a newer hit: leave it alone.
            }
        }
        .task(id: flashID) {
            guard flash != nil else { return }
            do {
                try await Task.sleep(for: .seconds(1.6))
                flash = nil
            } catch {
                // Replaced by a newer flash: leave it alone.
            }
        }
    }

    /// Under the top row while racing or counting down, top to bottom: the coaching hint, the track card or (after
    /// it) the big numeral, or Go, the hit toast and the flash. All of it hangs from the top, clear of my kart.
    @ViewBuilder
    private func middle(view: Racing.PublicView, mine: Racing.CarView?) -> some View {
        VStack(spacing: 8) {
            if view.phase == .racing, let hint {
                HintBubble(hint: hint)
                    .frame(maxWidth: 420)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(hint)
            }
            if view.phase == .countdown {
                // "3", "2", "1" in the three seconds the countdown has always had. The track's name rides above
                // the "3" as a small one-line label; its slot is kept (invisible) for "2", "1" and Go so the
                // numeral never jumps.
                VStack(spacing: Self.trackLabelOverlap) {
                    trackLabel(view: view)
                        .opacity(RaceFormat.showsTrackLabel(remaining: view.countdown) ? 1 : 0)
                        .accessibilityHidden(!RaceFormat.showsTrackLabel(remaining: view.countdown))
                    CountdownNumber(seconds: RaceFormat.countdownNumeral(remaining: view.countdown))
                }
                .transition(.opacity)
            } else if view.phase == .racing, view.raceTime < 1, mine?.isFinished == false {
                VStack(spacing: Self.trackLabelOverlap) {
                    trackLabel(view: view).hidden()
                    CountdownNumeral("Go")
                }
                .transition(.scale(scale: 1.3).combined(with: .opacity))
            }
            if let hitToast {
                HitToast(hit: hitToast, players: context.players, me: context.me, tint: tint)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(hitToast.id)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // First-time hints hang at the head of this column, under the top row and over the road ahead, waiting
        // while the column has something of its own (the countdown and Go, a coaching hint, a hit toast).
        .overlay(alignment: .top) {
            Color.clear
                .frame(maxWidth: 420)
                .frame(height: 0)
                .gameHintSlot(.below, busy: view.phase != .racing || view.raceTime < 1.5 || hint != nil
                                              || hitToast != nil)
        }
    }

    /// The small track label over the "3" (an empty slot of the same height when the circuit is not known yet).
    @ViewBuilder
    private func trackLabel(view: Racing.PublicView) -> some View {
        if let circuit {
            TrackLabel(circuit: circuit, cup: view.cup)
        } else {
            TrackLabel.placeholder
        }
    }

    /// The latest flash ("Lap 2 of 3", "Up to 2nd", "Got Cork Shot"): a small pill in my colour tucked under the
    /// status panel at the leading edge, clear of the road ahead, my kart and the controls.
    @ViewBuilder
    private var flashPill: some View {
        if let flash, context.publicView.phase == .racing {
            Text(flash)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(onTint)
                .lineLimit(1)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xxs + 2)
                .hudSolid(tint: tint)
                .padding(.leading, GameChrome.landscapeCorner.width)
                .padding(.top, RaceControls.topBand - 6)
                .transition(.move(edge: .leading).combined(with: .opacity))
                .id(flashID)
                .allowsHitTesting(false)
        }
    }

    private func showFlash(_ text: String) {
        flash = text
        flashID += 1
    }

    /// The finish card, in the space under the top row (scrolling on a short screen), with confetti for a win.
    @ViewBuilder
    private func finish(view: Racing.PublicView, mine: Racing.CarView?) -> some View {
        if let mine, let time = mine.finishTime {
            let othersRacing = view.cars.contains(where: { !$0.isFinished })
            let ahead = view.cars.first { $0.place == mine.place - 1 }?.finishTime
            let finishers: [FinishCard.Finisher] = context.isSolo ? [] : view.cars
                .compactMap { car -> FinishCard.Finisher? in
                    guard let t = car.finishTime, let player = context.player(car.id) else { return nil }
                    return FinishCard.Finisher(player: player, time: t, isMe: car.id == context.me)
                }
                .sorted { $0.time < $1.time }
            GeometryReader { geo in
                ZStack {
                    if mine.place == 1 && !context.isSolo { ConfettiView(count: 120, seed: 3) }
                    ScrollView {
                        FinishCard(place: mine.place, time: time, bestLap: context.privateView.bestLap,
                                   isSolo: context.isSolo, gapToCarAhead: ahead.map { time - $0 },
                                   closing: othersRacing ? view.closing : nil, closingTotal: closingTotal,
                                   finishers: finishers)
                            .padding(.bottom, 8)
                            .frame(maxWidth: .infinity, minHeight: geo.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                }
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        } else {
            Spacer(minLength: 0)
        }
    }
}

/// "Wrong way" / "Steer left to get back on the road" coaching bubble, under the top row.
private struct HintBubble: View {
    let hint: RaceHint

    var body: some View {
        // Wrong way is the one urgent hint: a tomato fill with a white label. Off-road coaching stays cream.
        let urgent = hint == .wrongWay
        Label {
            Text(hint.text)
        } icon: {
            Image(systemName: hint.symbol)
                .foregroundStyle(urgent ? AppTheme.Label.onTomato : AppTheme.Accent.terracotta)
        }
            .font(.headline)
            .fontDesign(.rounded)
            .foregroundStyle(urgent ? AppTheme.Label.onTomato : AppTheme.Ink.primary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, AppTheme.Spacing.m)
            .padding(.vertical, AppTheme.Spacing.xs)
            .hudSolid(tint: urgent ? AppTheme.Accent.tomato : nil)
            .padding(.horizontal, AppTheme.Spacing.m)
    }
}

/// My place (big, heavy rounded) with the racer count beside it ("2nd / 4"), then "LAP 2 / 3" over the race time,
/// on one solid panel: the HUD's one place readout (docs/ART_DIRECTION.md 9). In a time trial, the best lap
/// instead of a place. A "hurry" ring once someone has finished. Takes only what it shows, so it redraws
/// when one of those changes (about once a second), not on every snapshot.
private struct StatusPanel: View, Equatable {
    /// My place (nil in a time trial).
    let place: Int?
    /// How many karts are racing (shown beside my place).
    let racers: Int
    let lap: Int
    let laps: Int
    /// The race time, whole seconds ("1:07").
    let clock: String
    /// My best lap so far (shown in a time trial, where there is no place to show).
    let bestLap: Double?
    /// Seconds left to finish once someone has (nil otherwise, or once I have finished).
    let closing: Double?

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            if let place {
                HStack(alignment: .firstTextBaseline, spacing: AppTheme.Spacing.xxs) {
                    Text(RaceFormat.ordinal(place))
                        .font(.largeTitle.weight(.heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: place)
                    Text(RaceFormat.racerCount(racers))
                        .font(.title3.weight(.heavy))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
                // Read as "2nd of 4", not "2nd, slash 4".
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(RaceFormat.spokenPlace(place, of: racers)))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Lap \(lap) / \(laps)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: lap)
                // Whole seconds, swapped plainly: hundredths ticking past are just noise while driving.
                Text(clock)
                    .font(.title3.weight(.heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                if let bestLap {
                    Text("Best \(RaceFormat.time(bestLap))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            if let closing {
                CountdownRing(remaining: closing, total: Double(Racing.closingSteps) * Racing.dt, size: 36,
                              tint: AppTheme.Accent.terracotta)
                    .accessibilityLabel(Text("Hurry, \(Int(closing.rounded(.up))) seconds left to finish"))
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xxs + 2)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A small solid button beside the status panel (a numbered-list symbol and a chevron); tap it to open the whole
/// race order (place, avatar, finish time). It does not repeat my place: the status panel is the one place
/// readout. Takes only the race order, so it redraws when a place or a finish changes, not on every snapshot.
private struct RaceOrderButton: View, Equatable {
    /// One kart in the race order.
    struct Row: Equatable, Identifiable {
        let id: PlayerID
        let place: Int
        let finishTime: Double?
    }

    /// Every kart, first place first.
    let order: [Row]
    /// My place (nil when I'm not racing).
    let myPlace: Int?
    let me: PlayerID
    let players: [PlayerInfo]
    @State private var expanded = false

    static func == (a: RaceOrderButton, b: RaceOrderButton) -> Bool {
        a.order == b.order && a.myPlace == b.myPlace && a.me == b.me && a.players == b.players
    }

    var body: some View {
        Button {
            withAnimation(.snappy) { expanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "list.number")
                        .font(.subheadline.weight(.bold))
                        .frame(minWidth: 24, minHeight: 24)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                if expanded {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(order) { car in
                            if let player = players.first(where: { $0.id == car.id }) {
                                row(car, player: player)
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, AppTheme.Spacing.xs)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.plain)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: order.map(\.id))
        .accessibilityLabel(Text(spokenOrder(order)))
        .accessibilityHint(Text(expanded ? "Hides the race order" : "Shows the race order"))
    }

    /// The first thing VoiceOver reads (not drawn: the status panel shows my place).
    private var summary: String {
        guard let myPlace else { return "Race order, \(order.count) cars" }
        return "Race order. You are \(RaceFormat.spokenPlace(myPlace, of: order.count))"
    }

    private func row(_ car: Row, player: PlayerInfo) -> some View {
        HStack(spacing: 8) {
            Text("\(car.place)")
                .font(.caption.weight(.heavy).monospacedDigit())
                .frame(width: 14)
            PlayerAvatarView(player: player, size: 24, isHighlighted: car.id == me)
            Text(car.id == me ? "You" : player.name)
                .font(.caption.weight(car.id == me ? .bold : .medium))
                .lineLimit(1)
                .frame(maxWidth: 72, alignment: .leading)
            if let time = car.finishTime {
                Label(RaceFormat.time(time), systemImage: "flag.checkered")
                    .labelStyle(.titleAndIcon)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
            }
        }
    }

    private func spokenOrder(_ order: [Row]) -> String {
        let places = order.compactMap { car -> String? in
            guard let player = players.first(where: { $0.id == car.id }) else { return nil }
            let who = car.id == me ? "you" : player.name
            guard let time = car.finishTime else { return "\(RaceFormat.ordinal(car.place)): \(who)" }
            return "\(RaceFormat.ordinal(car.place)): \(who), finished in \(RaceFormat.time(time))"
        }
        return ([summary] + places).joined(separator: ". ")
    }
}

/// "Ava corked Ben" with both avatars, slid in under the HUD for a couple of seconds on every phone.
private struct HitToast: View {
    let hit: Racing.HitView
    let players: [PlayerInfo]
    let me: PlayerID
    /// My deep colour: the toast is tinted with it (lightly) only when the hit is about me.
    let tint: Color

    var body: some View {
        let text = Racing.hitText(hit) { id in players.first(where: { $0.id == id })?.name }
        let involvesMe = hit.to == me || hit.by == me
        HStack(spacing: 10) {
            if let by = hit.by, by != hit.to, let shooter = players.first(where: { $0.id == by }) {
                PlayerAvatarView(player: shooter, size: 30)
                Image(systemName: symbol)
                    .font(.footnote.weight(.heavy))
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            if let victim = players.first(where: { $0.id == hit.to }) {
                PlayerAvatarView(player: victim, size: 30)
            }
            Text(text)
                .font(.subheadline.weight(.bold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.leading, AppTheme.Spacing.xs)
        .padding(.trailing, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xxs + 2)
        .hudSolid()
        .overlay {
            // About me: ringed in my colour (the fill stays cream so the text keeps its contrast).
            if involvesMe { Capsule().strokeBorder(tint, lineWidth: 2.5) }
        }
        .padding(.horizontal, AppTheme.Spacing.m)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }

    /// What flew, between the two avatars.
    private var symbol: String {
        switch hit.hitKind {
        case .cork?: return RaceItem.corkShot.symbol
        case .syrup?: return RaceItem.syrupStorm.symbol
        case .marble?: return RaceItem.marbleDrop.symbol
        case .rocket?: return RaceItem.toasterRocket.symbol
        case nil: return "arrow.right"
        }
    }
}

/// The circuit's name on one small line ("Toy Box Hairpins · Medium track", or "· Race 2 of 4" in a cup), over the
/// "3" while the first lamp lights.
private struct TrackLabel: View {
    let circuit: RaceCircuit
    /// The cup this race is part of (nil for a single race).
    var cup: Racing.CupView? = nil

    /// An invisible stand-in of the same height.
    static var placeholder: some View {
        Text(" ").font(.footnote.weight(.bold)).padding(.vertical, 4).hidden()
    }

    var body: some View {
        Label(text, systemImage: circuit.symbol)
            .font(.footnote.weight(.bold))
            .fontDesign(.rounded)
            .foregroundStyle(AppTheme.Ink.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, AppTheme.Spacing.s)
            .padding(.vertical, 4)
            .hudSolid(in: Capsule())
            .padding(.horizontal, 16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(spoken))
    }

    private var text: String {
        guard let cup, cup.cup != nil else {
            return RaceFormat.trackLabel(name: circuit.name, difficulty: circuit.difficultyLabel)
        }
        return RaceFormat.trackLabel(name: circuit.name, difficulty: circuit.difficultyLabel, cupRace: cup.race,
                                     cupRaces: cup.cup?.tracks.count ?? RaceCups.racesPerCup)
    }

    private var spoken: String {
        let track = "\(circuit.name), \(circuit.difficultyLabel.lowercased()) track"
        guard let cup, let name = cup.cup?.name else { return track }
        return "\(name), race \(cup.race + 1) of \(cup.cup?.tracks.count ?? RaceCups.racesPerCup). \(track)"
    }
}

/// The big "3", "2", "1" in the middle of the screen.
private struct CountdownNumber: View {
    let seconds: Int

    var body: some View {
        CountdownNumeral("\(max(1, seconds))")
            .animation(AppTheme.Motion.state, value: seconds)
            .accessibilityLabel(Text("Starting in \(max(1, seconds))"))
    }
}

/// Shown once my car has crossed the line for the last time, with everyone who has finished so far.
private struct FinishCard: View {
    /// A kart that has crossed the line.
    struct Finisher: Identifiable {
        let player: PlayerInfo
        let time: Double
        let isMe: Bool
        var id: PlayerID { player.id }
    }

    let place: Int
    let time: Double
    let bestLap: Double?
    let isSolo: Bool
    /// Seconds behind the car that finished just ahead of me.
    let gapToCarAhead: Double?
    let closing: Double?
    let closingTotal: Double
    /// Everyone home so far, fastest first (empty in a time trial).
    var finishers: [Finisher] = []

    var body: some View {
        // Side by side, so it fits a phone held sideways: my result on the left, everyone home so far on the right.
        HStack(alignment: .center, spacing: 20) {
            summary
            if finishers.count > 1 {
                VStack(spacing: 6) {
                    ForEach(Array(finishers.enumerated()), id: \.element.id) { index, finisher in
                        finisherRow(finisher, place: index + 1)
                    }
                }
                .frame(width: 220)
                .animation(.snappy, value: finishers.map(\.id))
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .multilineTextAlignment(.center)
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: 560)
        // A result pop-up is content, not chrome: an opaque cream card, lifted off the table.
        .cardSurface(radius: AppTheme.Radius.sheet, elevation: .lifted)
        .padding(.horizontal, AppTheme.Spacing.m)
        .accessibilityElement(children: .combine)
    }

    private var summary: some View {
        VStack(spacing: 10) {
            icon
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                // The one serif moment on screen.
                Text(RaceFormat.finishTitle(place: place, isSolo: isSolo))
                    .textRole(.display)
                if let cheer = RaceFormat.finishCheer(place: place, isSolo: isSolo, gapToCarAhead: gapToCarAhead) {
                    Text(cheer)
                        .font(.headline)
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            Text("Time \(RaceFormat.time(time))")
                .font(.title3.weight(.bold).monospacedDigit())
            if let bestLap {
                Text("Best lap \(RaceFormat.time(bestLap))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(AppTheme.Ink.secondary)
            }
            if let closing {
                HStack(spacing: AppTheme.Spacing.s) {
                    CountdownRing(remaining: closing, total: closingTotal, size: 40, tint: AppTheme.Accent.terracotta)
                    Text("Waiting for the others…")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.top, 4)
            }
        }
        .frame(minWidth: 200)
    }

    private func finisherRow(_ finisher: Finisher, place: Int) -> some View {
        HStack(spacing: 8) {
            Text("\(place)")
                .textRole(.badge)
                .foregroundStyle(AppTheme.Ink.secondary)
                .frame(width: 16)
            PlayerAvatarView(player: finisher.player, size: 26, isHighlighted: finisher.isMe)
            Text(finisher.isMe ? "You" : finisher.player.name)
                .font(.subheadline.weight(finisher.isMe ? .bold : .medium))
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(RaceFormat.time(finisher.time))
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(RaceFormat.ordinal(place)): \(finisher.isMe ? "you" : finisher.player.name), \(RaceFormat.time(finisher.time))"))
    }

    @ViewBuilder
    private var icon: some View {
        if isSolo {
            Image(systemName: "stopwatch.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(AppTheme.Accent.terracotta)
                .symbolEffect(.bounce, value: time)
        } else if place == 1 {
            Image(systemName: "trophy.fill")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(AppTheme.Accent.butter)
                .symbolEffect(.bounce, value: time)
        } else if let medal = Medal(rawValue: place) {
            MedalView(medal, size: 36)
        } else {
            Image(systemName: "flag.checkered")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(AppTheme.Ink.secondary)
        }
    }
}
#endif
