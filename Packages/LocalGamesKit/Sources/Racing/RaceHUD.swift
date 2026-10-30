#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Everything drawn over the track: lap / place / time, the live leaderboard, the minimap, the 3-2-1-GO
/// countdown, short "what just happened" flashes, and the finish card.
struct RaceHUD: View {
    let context: GameViewContext<Racing>
    /// Tilt steering is on (the steer arrows are hidden), so the countdown tip says to tilt instead.
    let tiltOn: Bool
    /// A coaching hint for my car (wrong way, on the grass), or `nil`.
    let hint: RaceHint?
    @State private var flash: String? = nil
    @State private var flashID = 0

    private var closingTotal: Double { Double(Racing.closingSteps) * Racing.dt }

    var body: some View {
        let view = context.publicView
        let mine = view.car(context.me)
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    StatusPanel(view: view, mine: mine, isSolo: context.isSolo, bestLap: context.privateView.bestLap)
                    if !context.isSolo { Leaderboard(view: view, me: context.me, players: context.players) }
                }
                Spacer(minLength: 0)
                RaceMinimap(view: view, me: context.me, players: context.players, side: 92)
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            if let flash {
                Text(flash)
                    .font(.title2.weight(.heavy))
                    .fontDesign(.rounded)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .glassEffect(.regular.tint(myTint.opacity(0.6)), in: .capsule)
                    .transition(.scale.combined(with: .opacity))
                    .id(flashID)
            }
            Spacer()
            if let hint {
                HintBubble(hint: hint)
                    .padding(.bottom, 170)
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

    private var myTint: Color { context.player(context.me).map { Color(player: $0) } ?? AppTheme.accent }

    private func showFlash(_ text: String) {
        flash = text
        flashID += 1
    }

    @ViewBuilder
    private func center(view: Racing.PublicView, mine: Racing.CarView?) -> some View {
        if view.phase == .countdown {
            CountdownBanner(seconds: Int(view.countdown.rounded(.up)), trackID: view.trackID, tiltOn: tiltOn)
        } else if view.phase == .racing, view.raceTime < 1, mine?.isFinished == false {
            Text("GO!")
                .font(.system(size: 96, weight: .black, design: .rounded))
                .foregroundStyle(Color(paletteIndex: 2))
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
                .transition(.scale(scale: 1.6).combined(with: .opacity))
        } else if let mine, let time = mine.finishTime {
            let othersRacing = view.cars.contains(where: { !$0.isFinished })
            ZStack {
                if mine.place == 1 && !context.isSolo { ConfettiView(count: 120, seed: 3) }
                FinishCard(place: mine.place, time: time, bestLap: context.privateView.bestLap, isSolo: context.isSolo,
                           closing: othersRacing ? view.closing : nil, closingTotal: closingTotal)
            }
            .transition(.scale(scale: 0.8).combined(with: .opacity))
        }
    }
}

/// "Wrong way!" / "Back onto the road!" coaching bubble above the controls.
private struct HintBubble: View {
    let hint: RaceHint

    var body: some View {
        Label(hint.text, systemImage: hint.symbol)
            .font(.headline)
            .fontDesign(.rounded)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(Color(paletteIndex: hint == .wrongWay ? 0 : 3).opacity(0.7)), in: .capsule)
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
            stat("LAP", "\(min((mine?.lap ?? 0) + 1, view.laps))/\(view.laps)")
            if !isSolo, let mine { stat("PLACE", RaceFormat.ordinal(mine.place)) }
            stat("TIME", RaceFormat.time(mine?.finishTime ?? view.raceTime))
            if isSolo, let bestLap { stat("BEST", RaceFormat.time(bestLap)) }
            if let closing = view.closing, mine?.isFinished == false {
                CountdownRing(remaining: closing, total: Double(Racing.closingSteps) * Racing.dt, size: 36,
                              tint: Color(paletteIndex: 5))
                    .accessibilityLabel(Text("Hurry! \(Int(closing.rounded(.up))) seconds left to finish"))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption2.weight(.heavy))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
        }
        .fontDesign(.rounded)
    }
}

/// Live race order: place, avatar, and a flag once finished. Reorders with a spring.
private struct Leaderboard: View {
    let view: Racing.PublicView
    let me: PlayerID
    let players: [PlayerInfo]

    var body: some View {
        let order = view.cars.sorted { $0.place < $1.place }
        VStack(alignment: .leading, spacing: 4) {
            ForEach(order) { car in
                if let player = players.first(where: { $0.id == car.id }) {
                    HStack(spacing: 6) {
                        Text("\(car.place)")
                            .font(.caption.weight(.heavy).monospacedDigit())
                            .frame(width: 14)
                        PlayerAvatarView(player: player, size: 24, isHighlighted: car.id == me)
                        Text(car.id == me ? "You" : player.name)
                            .font(.caption.weight(car.id == me ? .bold : .medium))
                            .lineLimit(1)
                            .frame(maxWidth: 64, alignment: .leading)
                        if let time = car.finishTime {
                            Label(RaceFormat.time(time), systemImage: "flag.checkered")
                                .labelStyle(.titleAndIcon)
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .lineLimit(1)
                        }
                    }
                    .fontDesign(.rounded)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(accessibilityText(car, player: player)))
                }
            }
        }
        .padding(8)
        .glassEffect(.regular, in: .rect(cornerRadius: 16))
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: order.map(\.id))
    }

    private func accessibilityText(_ car: Racing.CarView, player: PlayerInfo) -> String {
        let who = car.id == me ? "you" : player.name
        guard let time = car.finishTime else { return "\(RaceFormat.ordinal(car.place)): \(who)" }
        return "\(RaceFormat.ordinal(car.place)): \(who), finished in \(RaceFormat.time(time))"
    }
}

/// "3", "2", "1" with the track name and a one-line how-to.
private struct CountdownBanner: View {
    let seconds: Int
    let trackID: RaceTrackID
    let tiltOn: Bool

    var body: some View {
        let info = RaceTracks.info(trackID)
        VStack(spacing: 12) {
            VStack(spacing: 2) {
                Label(info.name, systemImage: info.symbol)
                    .font(.headline)
                Text(info.stats.summary)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .rect(cornerRadius: 18))
            Text("\(max(1, seconds))")
                .font(.system(size: 120, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: seconds)
            Text(tiltOn ? "Tilt your phone to steer · hold Brake to slow down"
                        : "Hold the arrows to steer · hold Brake to slow down")
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
    }
}

/// Shown once my car has crossed the line for the last time.
private struct FinishCard: View {
    let place: Int
    let time: Double
    let bestLap: Double?
    let isSolo: Bool
    let closing: Double?
    let closingTotal: Double

    private var title: String {
        if isSolo { return "Finished!" }
        return place == 1 ? "You win!" : "You came \(RaceFormat.ordinal(place))!"
    }

    private var icon: String { isSolo ? "stopwatch.fill" : (place == 1 ? "trophy.fill" : "flag.checkered") }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(place == 1 && !isSolo ? Color(red: 0.96, green: 0.75, blue: 0.16) : Color.primary)
                .accessibilityHidden(true)
            Text(title)
                .font(.title.weight(.heavy))
            Text("Time \(RaceFormat.time(time))")
                .font(.title3.weight(.bold).monospacedDigit())
            if let bestLap {
                Text("Best lap \(RaceFormat.time(bestLap))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if let closing {
                HStack(spacing: 10) {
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
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .accessibilityElement(children: .combine)
    }
}
#endif
