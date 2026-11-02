#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Everything drawn over the track: lap / place / time, my place (tap for the whole order), the minimap with the
/// view and tilt switches under it, the 3-2-1-GO countdown with a short how-to, "what just happened" flashes,
/// coaching hints, and the finish card.
struct RaceHUD: View {
    let context: GameViewContext<Racing>
    /// Tilt steering is on (the steer arrows are hidden), so the countdown tip says to tilt instead.
    @Binding var tiltOn: Bool
    @Binding var is3D: Bool
    let tiltAvailable: Bool
    /// A coaching hint for my car (wrong way, on the grass), or `nil`.
    let hint: RaceHint?
    /// My colour, and the text colour that reads on it.
    let tint: Color
    let onTint: Color
    @State private var flash: String? = nil
    @State private var flashID = 0

    private var closingTotal: Double { Double(Racing.closingSteps) * Racing.dt }

    /// Clears the steer arrows and Brake at the bottom of the screen (see `RaceControls`).
    private static let aboveControls: CGFloat = 140
    /// The same with the item button stacked above Brake.
    private static let aboveControlsWithItems: CGFloat = 225

    var body: some View {
        let view = context.publicView
        let mine = view.car(context.me)
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    StatusPanel(view: view, mine: mine, isSolo: context.isSolo, bestLap: context.privateView.bestLap)
                    if !context.isSolo { PlacePill(view: view, me: context.me, players: context.players) }
                }
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    RaceMinimap(view: view, me: context.me, players: context.players, side: 92)
                    RaceViewSwitches(is3D: $is3D, tiltOn: $tiltOn, tiltAvailable: tiltAvailable && mine?.isFinished != true,
                                     tint: tint, onTint: onTint)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            if view.phase == .countdown {
                TrackCard(trackID: view.trackID)
                    .transition(.opacity)
            }
            if let flash {
                Text(flash)
                    .font(.title2.weight(.heavy))
                    .fontDesign(.rounded)
                    .foregroundStyle(onTint)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .glassEffect(.regular.tint(tint.opacity(0.8)), in: .capsule)
                    .transition(.scale.combined(with: .opacity))
                    .id(flashID)
            }
            Spacer()
            if view.phase == .countdown {
                CountdownTip(tiltOn: tiltOn)
                    .padding(.bottom, view.noItems == true ? Self.aboveControls : Self.aboveControlsWithItems)
                    .transition(.opacity)
            } else if let hint {
                HintBubble(hint: hint)
                    .padding(.bottom, view.noItems == true ? Self.aboveControls : Self.aboveControlsWithItems)
                    .transition(.opacity)
                    .id(hint)
            }
        }
        .overlay { center(view: view, mine: mine) }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: flashID)
        .animation(.smooth, value: hint)
        .animation(.smooth, value: view.phase)
        .animation(.smooth, value: view.raceTime < 1)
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

    private func showFlash(_ text: String) {
        flash = text
        flashID += 1
    }

    @ViewBuilder
    private func center(view: Racing.PublicView, mine: Racing.CarView?) -> some View {
        if view.phase == .countdown {
            CountdownNumber(seconds: Int(view.countdown.rounded(.up)))
        } else if view.phase == .racing, view.raceTime < 1, mine?.isFinished == false {
            Text("GO!")
                .font(.system(size: 96, weight: .black, design: .rounded))
                .foregroundStyle(Color(paletteIndex: 2))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                .transition(.scale(scale: 1.6).combined(with: .opacity))
        } else if let mine, let time = mine.finishTime {
            let othersRacing = view.cars.contains(where: { !$0.isFinished })
            let ahead = view.cars.first { $0.place == mine.place - 1 }?.finishTime
            ZStack {
                if mine.place == 1 && !context.isSolo { ConfettiView(count: 120, seed: 3) }
                FinishCard(place: mine.place, time: time, bestLap: context.privateView.bestLap, isSolo: context.isSolo,
                           gapToCarAhead: ahead.map { time - $0 },
                           closing: othersRacing ? view.closing : nil, closingTotal: closingTotal)
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }
}

/// "Wrong way!" / "Steer left to get back on the road" coaching bubble above the controls.
private struct HintBubble: View {
    let hint: RaceHint

    var body: some View {
        let index = hint == .wrongWay ? 0 : 3
        Label(hint.text, systemImage: hint.symbol)
            .font(.headline)
            .fontDesign(.rounded)
            .foregroundStyle(Color.readableLabel(onButtonPaletteIndex: index))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(Color(buttonPaletteIndex: index).opacity(0.85)), in: .capsule)
            .padding(.horizontal, 16)
    }
}

/// Lap, place and race time in a glass panel. "Hurry!" ring once someone has finished.
private struct StatusPanel: View {
    let view: Racing.PublicView
    let mine: Racing.CarView?
    let isSolo: Bool
    /// My best lap so far (shown in a time trial, where there is no place to show).
    let bestLap: Double?

    var body: some View {
        HStack(spacing: 12) {
            stat("LAP", "\(min((mine?.lap ?? 0) + 1, view.laps))/\(view.laps)", rolls: true)
            if !isSolo, let mine { stat("PLACE", RaceFormat.ordinal(mine.place), rolls: true) }
            // Whole seconds, swapped plainly: hundredths ticking past are just noise while driving.
            stat("TIME", RaceFormat.clock(mine?.finishTime ?? view.raceTime), rolls: false)
            if isSolo, let bestLap { stat("BEST", RaceFormat.time(bestLap), rolls: false) }
            if let closing = view.closing, mine?.isFinished == false {
                CountdownRing(remaining: closing, total: Double(Racing.closingSteps) * Racing.dt, size: 36,
                              tint: Color(paletteIndex: 5))
                    .accessibilityLabel(Text("Hurry! \(Int(closing.rounded(.up))) seconds left to finish"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .accessibilityElement(children: .combine)
    }

    private func stat(_ title: String, _ value: String, rolls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption2.weight(.heavy))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(rolls ? .numericText() : .identity)
                .animation(rolls ? .snappy : nil, value: value)
        }
        .fontDesign(.rounded)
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
                        .foregroundStyle(.secondary)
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
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(.rect(cornerRadius: AppTheme.Radius.card))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: AppTheme.Radius.card))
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

/// The circuit's name and how hard it is ("Toy Box Hairpins", "Medium track"), under the HUD while the lights
/// count down.
private struct TrackCard: View {
    let trackID: RaceTrackID

    var body: some View {
        let info = RaceTracks.info(trackID)
        VStack(spacing: 2) {
            Label(info.name, systemImage: info.symbol)
                .font(.title3.weight(.heavy))
            Text("\(info.stats.difficultyLabel) track")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .fontDesign(.rounded)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(info.name), \(info.stats.difficultyLabel.lowercased()) track"))
    }
}

/// The big "3", "2", "1" in the middle of the screen.
private struct CountdownNumber: View {
    let seconds: Int

    var body: some View {
        Text("\(max(1, seconds))")
            .font(.system(size: 120, weight: .black, design: .rounded))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
            .contentTransition(.numericText(countsDown: true))
            .animation(.snappy, value: seconds)
            .accessibilityLabel(Text("Starting in \(max(1, seconds))"))
    }
}

/// How to drive, in two short lines just above the controls (clear of my car, which sits mid-screen).
private struct CountdownTip: View {
    let tiltOn: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(tiltOn ? "Tilt your phone to steer" : "Hold the arrows to steer")
                .font(.headline)
            Text("Kart drives itself — hold Brake to slow down")
                .font(.subheadline.weight(.semibold))
            Text("Hold Brake now and let go at GO for a rocket start!")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .fontDesign(.rounded)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }
}

/// Shown once my car has crossed the line for the last time.
private struct FinishCard: View {
    let place: Int
    let time: Double
    let bestLap: Double?
    let isSolo: Bool
    /// Seconds behind the car that finished just ahead of me.
    let gapToCarAhead: Double?
    let closing: Double?
    let closingTotal: Double

    var body: some View {
        VStack(spacing: 12) {
            icon
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(RaceFormat.finishTitle(place: place, isSolo: isSolo))
                    .font(.title.weight(.heavy))
                if let cheer = RaceFormat.finishCheer(place: place, isSolo: isSolo, gapToCarAhead: gapToCarAhead) {
                    Text(cheer)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
            Text("Time \(RaceFormat.time(time))")
                .font(.title3.weight(.bold).monospacedDigit())
            if let bestLap {
                Text("Best lap \(RaceFormat.time(bestLap))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let closing {
                HStack(spacing: 12) {
                    CountdownRing(remaining: closing, total: closingTotal, size: 40)
                    Text("Waiting for the others…")
                        .font(.subheadline.weight(.semibold))
                }
                .padding(.top, 4)
            }
        }
        .fontDesign(.rounded)
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: 320)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var icon: some View {
        if isSolo {
            Image(systemName: "stopwatch.fill").font(.system(size: 52, weight: .semibold))
        } else if place == 1 {
            Image(systemName: "trophy.fill")
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(Color(red: 0.96, green: 0.75, blue: 0.16))
        } else if let medal = Medal(rawValue: place) {
            MedalView(medal, size: 52)
        } else {
            Image(systemName: "flag.checkered").font(.system(size: 52, weight: .semibold))
        }
    }
}
#endif
