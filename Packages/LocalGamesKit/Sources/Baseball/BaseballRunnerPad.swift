#if os(iOS)
import SwiftUI
import AppUI
import GameCore
import RealtimeKit

/// The runner controls (base running, `Baseball.baseRunning`) for the player running the batting side's runners
/// (`RunPlay.by`), built from the control kit (`SpoonBallKit`), one job per thumb:
///
/// - **Left thumb**: the kit's base picker (`BasePicker`, 58 pt bases), laid out like the field from home, one
///   base per runner, at the base they started from (the batter at home, "Bat"), with **All** in the middle,
///   picked to begin with. A picked runner gets a check; runners out or home are faint and take no touch; a base
///   with nobody on it is faint too, so the diamond never changes shape. It sits in the bottom-left corner, where
///   the bottom-left column steps aside while I run the runners.
/// - **Right thumb**: the kit's round **Go** (primary) and **Back** (secondary) buttons, acting on the picked
///   runners, in the same spot as Catch and Dive (`SpoonBallActionLayout`). The word on each says where it sends
///   them ("Go 3rd", "All go", "Back 2nd", "Steal!"); VoiceOver hears the whole of it ("Runner on 2nd: go to
///   3rd"). Go pulses when a tag-up is on. Greyed when nothing can be done.
/// - **Over the right thumb**: the kit's hint pill says what is happening ("Wait at 2nd for the catch", "Caught!
///   Go to 3rd!"): it is about the Go button, as the pitching hint sits over Throw.
///
/// The touches are what they were: a tap on a base picks it (again: back to All), a tap on Go or Back sends the
/// call on the lift, and nothing counts while the match is paused.
struct RunnerPad: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let onAction: (Baseball.Action) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    typealias L = SpoonBallActionLayout

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
            let now = clock.now()
            let picks = client.runnerPicks(at: now)
            let go = client.runButton(go: true, at: now)
            let back = client.runButton(go: false, at: now)
            let canAct = go.enabled || back.enabled
            ZStack {
                picker(picks)
                    .opacity(canAct ? 1 : 0.7)
                    .padding(.leading, SpoonBallLayout.sideMargin)
                    .padding(.bottom, SpoonBallLayout.columnBottom)
                    .spoonBallThumbReach(.bottomLeading)
                rightThumb(go: go, back: back, headline: client.runnerHeadline(at: now), now: now)
                    .padding(.trailing, L.margin)
                    .padding(.bottom, L.margin)
                    .spoonBallThumbReach(.bottomTrailing)
            }
        }
        .defersSystemGestures(on: .bottom)
    }

    /// The base picker: each runner at the base they started from (the batter at home), All in the middle.
    private func picker(_ picks: [RunnerPick]) -> some View {
        let all = client.runSelection == nil
        typealias Picker = SpoonBallKit.BasePicker
        let bases = Picker.Spot.allCases.map { spot -> Picker.Base in
            let start = spot == .home ? 0 : spot.base
            guard let pick = picks.first(where: { $0.start == start }) else {
                // Nobody started here: faint, no button, the diamond keeps its shape.
                return Picker.Base(spot, look: .empty, title: start == 0 ? "Bat" : nil, spoken: "")
            }
            return Picker.Base(spot, look: Self.look(pick, allPicked: all), title: start == 0 ? "Bat" : nil,
                               spoken: start == 0 ? "The batter" : "Runner from \(Baseball.baseName(start))")
        }
        return Picker(bases: bases, centre: Picker.Centre("All", isSelected: all, spoken: "All runners"),
                      tint: tint.color, buttonSide: L.runnerBase,
                      onPick: { spot in select(spot == .home ? 0 : spot.base) },
                      onCentre: { select(nil) })
            .frame(width: L.pickerSide, height: L.pickerSide)
    }

    /// A runner's base on the picker: picked (with All not picked), out or home (no touch), or ready to pick.
    static func look(_ pick: RunnerPick, allPicked: Bool) -> SpoonBallKit.BasePicker.Look {
        if pick.mark == .out || pick.mark == .scored { return .done }
        return pick.selected && !allPicked ? .selected : .live
    }

    private func select(_ start: Int?) {
        guard !clock.isPaused else { return }   // paused: touches don't count
        client.selectRunner(start)
    }

    /// The hint over Go and Back, and the two buttons: Back beside Go, a little higher, along the thumb's arc.
    private func rightThumb(go: RunnerButton, back: RunnerButton, headline: String?, now: Double) -> some View {
        let pulse: CGFloat = go.urgent && !reduceMotion ? 1 + 0.06 * CGFloat(sin(now * 8)) : 1
        return VStack(alignment: .trailing, spacing: L.hintGap) {
            ZStack(alignment: .trailing) {
                if let headline {
                    SpoonBallKit.HintPill(text: headline, systemImage: go.urgent ? "figure.run" : "eye.fill",
                                          tint: tint.color)
                        .frame(height: L.hintSize.height)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: L.hintSize.width, alignment: .trailing)
            .frame(height: L.hintSize.height)
            .animation(AppTheme.Motion.state, value: headline)
            HStack(alignment: .bottom, spacing: L.pairGap) {
                SpoonBallKit.ActionButton(back.word, systemImage: "arrow.uturn.left", emphasis: .secondary,
                                          tint: tint.color, size: L.secondarySide, spoken: back.title) {
                    send(go: false)
                }
                .disabled(!back.enabled)
                .padding(.bottom, L.secondaryLift)
                SpoonBallKit.ActionButton(go.word, systemImage: go.waits ? "hourglass" : "arrow.right",
                                          tint: tint.color, size: L.primarySide, spoken: go.title) {
                    send(go: true)
                }
                .disabled(!go.enabled)
                .scaleEffect(pulse)
            }
        }
    }

    private func send(go: Bool) {
        guard !clock.isPaused else { return }   // paused: touches don't count
        if let action = client.sendRun(go: go, at: clock.now()) { onAction(action) }
    }
}
#endif
