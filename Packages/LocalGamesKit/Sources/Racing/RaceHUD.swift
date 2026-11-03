#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Everything drawn over the track, laid out for a phone held sideways: one slim row along the top (lap / place /
/// time and my place, clear of the Leave capsule in the top-leading corner; the tilt switch and the minimap at the
/// top-trailing corner). Under that row, in one column so nothing draws over anything else: the track card and the
/// 3-2-1 numeral during the countdown, "Ava corked Ben" toasts and "what just happened" flashes while racing, and
/// coaching hints in the gap between the two thumbs' controls (`RaceControls.centreSlot`). The finish card replaces
/// that column once I have crossed the line. The how-to captions sit beside the controls (`RaceControls`).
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

    var body: some View {
        GeometryReader { geo in
            content(size: geo.size)
        }
    }

    @ViewBuilder
    private func content(size: CGSize) -> some View {
        let view = context.publicView
        let mine = view.car(context.me)
        let slot = RaceControls.centreSlot(size: size, scheme: scheme, tiltOn: tiltOn, itemsOn: view.noItems != true)
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                // The game's Leave capsule floats in the top-leading corner.
                Color.clear.frame(width: GameChrome.landscapeCorner.width - 8, height: 1)
                StatusPanel(view: view, mine: mine, isSolo: context.isSolo, bestLap: context.privateView.bestLap)
                if !context.isSolo { PlacePill(view: view, me: context.me, players: context.players) }
                Spacer(minLength: 0)
                if tiltAvailable && mine?.isFinished != true {
                    RaceTiltSwitch(tiltOn: $tiltOn, tint: tint, onTint: onTint)
                }
                if let circuit {
                    RaceMinimap(circuit: circuit, view: view, me: context.me, players: context.players, side: 84)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .frame(height: RaceControls.topBand - 8, alignment: .top)
            if mine?.isFinished == true {
                finish(view: view, mine: mine)
            } else {
                middle(view: view, mine: mine, slot: slot)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: flashID)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: hitToast?.id)
        .animation(.smooth, value: hint)
        .animation(.smooth, value: view.phase)
        .animation(.smooth, value: view.raceTime < 1)
        .animation(.smooth, value: mine?.isFinished == true)
        .onChange(of: mine?.lap ?? 0) { old, new in
            guard new > old, new < view.laps else { return }
            showFlash(new == view.laps - 1 ? "Final lap!" : "Lap \(new + 1)!")
        }
        .onChange(of: mine?.item) { old, new in
            guard old == nil, let new, view.phase == .racing else { return }
            showFlash("Got \(new.name)!")
        }
        .onChange(of: mine?.place ?? 0) { old, new in
            guard view.phase == .racing, old > 0, new > 0, new < old, !context.isSolo, mine?.isFinished == false else { return }
            showFlash("Up to \(RaceFormat.ordinal(new))!")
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

    /// Under the top row while racing or counting down, top to bottom: the track card and the big numeral (or Go),
    /// the hit toast, the flash, and the coaching hint just above the controls' gap.
    @ViewBuilder
    private func middle(view: Racing.PublicView, mine: Racing.CarView?, slot: (width: CGFloat, bottom: CGFloat)) -> some View {
        VStack(spacing: 8) {
            if view.phase == .countdown {
                if let circuit {
                    TrackCard(circuit: circuit, cup: view.cup)
                        .transition(.opacity)
                }
                CountdownNumber(seconds: Int(view.countdown.rounded(.up)))
            } else if view.phase == .racing, view.raceTime < 1, mine?.isFinished == false {
                CountdownNumeral("Go")
                    .transition(.scale(scale: 1.3).combined(with: .opacity))
            }
            if let hitToast {
                HitToast(hit: hitToast, players: context.players, me: context.me, tint: tint)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .id(hitToast.id)
            }
            if let flash {
                Text(flash)
                    .font(.title2.weight(.heavy))
                    .fontDesign(.rounded)
                    .foregroundStyle(onTint)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .hudGlass(tint: tint.opacity(0.85))
                    .transition(.scale.combined(with: .opacity))
                    .id(flashID)
            }
            Spacer(minLength: 0)
            if view.phase == .racing, let hint {
                HintBubble(hint: hint)
                    .frame(maxWidth: slot.width)
                    .padding(.bottom, slot.bottom)
                    .transition(.opacity)
                    .id(hint)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

/// "Wrong way!" / "Steer left to get back on the road" coaching bubble above the controls.
private struct HintBubble: View {
    let hint: RaceHint

    var body: some View {
        // Wrong way is the one urgent hint: tomato glass with a white label. Off-road coaching stays untinted.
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
            .hudGlass(tint: urgent ? AppTheme.Accent.tomato.opacity(0.85) : nil)
            .padding(.horizontal, AppTheme.Spacing.m)
    }
}

/// My place (big, heavy rounded), then "LAP 2 / 3" over the race time, on one glass panel. In a time trial, the
/// best lap instead of a place. A "Hurry!" ring once someone has finished.
private struct StatusPanel: View {
    let view: Racing.PublicView
    let mine: Racing.CarView?
    let isSolo: Bool
    /// My best lap so far (shown in a time trial, where there is no place to show).
    let bestLap: Double?

    var body: some View {
        HStack(spacing: AppTheme.Spacing.s) {
            if !isSolo, let mine {
                Text(RaceFormat.ordinal(mine.place))
                    .font(.largeTitle.weight(.heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: mine.place)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("Lap \(min((mine?.lap ?? 0) + 1, view.laps)) / \(view.laps)")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .textCase(.uppercase)
                    .tracking(0.6)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: mine?.lap)
                // Whole seconds, swapped plainly: hundredths ticking past are just noise while driving.
                Text(RaceFormat.clock(mine?.finishTime ?? view.raceTime))
                    .font(.title3.weight(.heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                if isSolo, let bestLap {
                    Text("Best \(RaceFormat.time(bestLap))")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Ink.secondary)
                }
            }
            if let closing = view.closing, mine?.isFinished == false {
                CountdownRing(remaining: closing, total: Double(Racing.closingSteps) * Racing.dt, size: 36,
                              tint: AppTheme.Accent.terracotta)
                    .accessibilityLabel(Text("Hurry! \(Int(closing.rounded(.up))) seconds left to finish"))
            }
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(.horizontal, AppTheme.Spacing.m)
        .padding(.vertical, AppTheme.Spacing.xxs + 2)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// "You 3rd of 4" in a glass pill; tap it to open the whole race order (place, avatar, finish time).
private struct PlacePill: View {
    let view: Racing.PublicView
    let me: PlayerID
    let players: [PlayerInfo]
    @State private var expanded = false

    var body: some View {
        let order = view.cars.sorted { $0.place < $1.place }
        Button {
            withAnimation(.snappy) { expanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    if let player = players.first(where: { $0.id == me }) {
                        PlayerAvatarView(player: player, size: 24)
                    }
                    Text(summary)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .lineLimit(1)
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
            .frame(minHeight: 44)
            .contentShape(.rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        }
        .buttonStyle(.plain)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous), interactive: true)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: order.map(\.id))
        .accessibilityLabel(Text(spokenOrder(order)))
        .accessibilityHint(Text(expanded ? "Hides the race order" : "Shows the race order"))
    }

    private var summary: String {
        guard let mine = view.car(me) else { return "\(view.cars.count) cars" }
        return "You \(RaceFormat.ordinal(mine.place)) of \(view.cars.count)"
    }

    private func row(_ car: Racing.CarView, player: PlayerInfo) -> some View {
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

    private func spokenOrder(_ order: [Racing.CarView]) -> String {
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
        .hudGlass(tint: involvesMe ? tint.opacity(0.3) : nil)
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

/// The circuit's name and how hard it is ("Toy Box Hairpins", "Medium track"), under the HUD while the lights
/// count down.
private struct TrackCard: View {
    let circuit: RaceCircuit
    /// The cup this race is part of (nil for a single race).
    var cup: Racing.CupView? = nil

    var body: some View {
        let info = circuit
        // Two lines only, so the track card, the numeral under it and the captions by the controls all fit a
        // phone held sideways.
        VStack(spacing: 2) {
            Text(eyebrow)
                .font(.caption.weight(.bold))
                .textCase(.uppercase)
                .tracking(0.6)
                .foregroundStyle(AppTheme.Ink.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Label(info.name, systemImage: info.symbol)
                .font(.title3.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .multilineTextAlignment(.center)
        .padding(.horizontal, AppTheme.Spacing.l)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudGlass(in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken))
    }
}

extension TrackCard {
    /// "Breakfast Cup · Race 2 of 4 · Medium track", or just "Medium track" for a single race.
    private var eyebrow: String {
        let track = "\(circuit.difficultyLabel) track"
        guard let cup, let name = cup.cup?.name else { return track }
        return "\(name) · Race \(cup.race + 1) of \(cup.cup?.tracks.count ?? RaceCups.racesPerCup) · \(track)"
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
