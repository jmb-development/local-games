import Foundation
import GameCore
import RealtimeKit

// MARK: - The control kit's sizes (platform-free, so the layouts below are tested with the kit's own numbers)

/// The control kit's geometry (`SpoonBallKit`, iOS only), kept here so the play layouts and their tests use the
/// very numbers the kit draws with: the timing ring round an action button, and the base picker's spread and
/// plate. The kit reads its sizes from here.
public enum SpoonBallKitGeometry {
    /// The timing ring round an action button: its stroke, and its gap from the disc.
    public static let ringWidth: CGFloat = 8
    public static let ringGap: CGFloat = 6
    /// How far the ring reaches out past the disc's edge.
    public static var ringReach: CGFloat { ringGap + ringWidth }
    /// A ring drawn inside the disc instead (the Swing disc, which has no room round it): its outer edge this far
    /// in from the disc's.
    public static let innerRingInset: CGFloat = 4

    /// The base picker: its smallest base, the middle button's least size (a touch target), how far a `.best`
    /// halo reaches out past a base, the clear gap kept from a halo to the middle button, and the plate's rim.
    public static let smallestBase: CGFloat = 52
    public static let minTouchCentre: CGFloat = 44
    public static let haloReach: CGFloat = 7
    public static let centreGap: CGFloat = 5
    public static let platePadding: CGFloat = 8

    /// The picker's middle button for bases of `buttonSide`.
    public static func centreSide(_ buttonSide: CGFloat) -> CGFloat { max(minTouchCentre, buttonSide * 0.66) }

    /// From the picker's centre to each base's centre: far enough that a base (its `.best` halo too, on a picker
    /// that can show one: `halo`) keeps `centreGap` clear of the middle button, when there is one.
    public static func pickerSpread(_ buttonSide: CGFloat, hasCentre: Bool, halo: Bool = true) -> CGFloat {
        let plain = buttonSide * 0.98
        guard hasCentre else { return plain }
        return max(plain, buttonSide / 2 + (halo ? haloReach : 0) + centreSide(buttonSide) / 2 + centreGap)
    }

    /// The picker's plate, across, for bases of `buttonSide`.
    public static func pickerSide(buttonSide: CGFloat, hasCentre: Bool, halo: Bool = true) -> CGFloat {
        let b = max(buttonSide, smallestBase)
        return 2 * pickerSpread(b, hasCentre: hasCentre, halo: halo) + b + 2 * platePadding
    }
}

// MARK: - Where the fielding and running controls sit

/// The play controls that are not batting or pitching (`SpoonBallLayout` has batting, `SpoonBallPitchingLayout`
/// pitching, `SpoonBallThrowPad.Layout` the throw pad), worked out here so they are tested on Linux.
///
/// **Fielding** (the field shot, the follow camera on the ball):
///
/// - **The right thumb's one button**: Catch, a kit `ActionButton` 108 across, in the bottom-right corner,
///   `margin` in so the timing ring round it (`SpoonBallKitGeometry.ringReach` out) stays on screen. It turns to
///   Dive in its own place when the run comes up just short (`BaseballClient.diveIsTheTry`); there is no second
///   button (the Dive disc that stood to its left is gone: a dive was always one press, and two buttons read as
///   two steps).
/// - **The stick at rest** (`stickRest`, drawn only: the stick appears wherever the thumb lands on the left half):
///   a faint stick face in the bottom-left corner where the batting stick rests (the column steps aside while my
///   side fields, `SpoonBallPlayLine`), with the "Drag to run" words over it for my first chances in a game
///   (`stickWords`, `SpoonBallStickCue`).
///
/// **Running** (my side's runners: a steal, during the pitch, and a ball in play):
///
/// - **Run** (108, no ring) in the bottom-right corner, 8 pt in, where the Swing disc sits; **Back** (72) beside it
///   on the left, a little higher. Both inside the corner the cameras keep clear of the play (the pitching pad's
///   corner), so nothing in the field shot goes under them. During a steal Back is not shown (it never works then).
/// - **The runner picker** (`BasePicker` with All in the middle, the kit's smallest 52 pt bases, packed with no
///   room for a best-throw halo: the runner picker never shows one) in the bottom-left corner, inside the bottom-left
///   column's place (the column steps aside while I run the runners).
/// - **The runner hint** (what my runners are doing, a kit `HintPill` of up to two lines): over Run and Back in the
///   field shot, as wide as the pair; over the picker during a steal, where the batting shot keeps the zone, the
///   pitch and the call slot clear on the right.
///
///                        667 x 375 (no insets)          852 x 393 (59 / 59 / 21)
///     Catch              x 541 to 649, y 249 to 357     x 667 to 775, y 246 to 354
///     its timing ring    x 527 to 663, y 235 to 371     x 653 to 789, y 232 to 368
///     stick at rest      x 12 to 116, y 261 to 365      x 71 to 175, y 258 to 362
///     "Drag to run"      x 12 to 162, y 217 to 257      x 71 to 221, y 214 to 254
///     Go                 x 551 to 659, y 259 to 367     x 677 to 785, y 256 to 364
///     Back               x 471 to 543, y 283 to 355     x 597 to 669, y 280 to 352
///     runner hint, play  x 471 to 659, y 201 to 253     x 597 to 785, y 198 to 250
///     runner hint, steal x 12 to 198, y 135 to 187      x 71 to 257, y 132 to 184
///     runner picker      x 12 to 186, y 193 to 367      x 71 to 245, y 190 to 364
///
/// iPad: the views move each corner in by `ThumbReach`; pass it in `trailing`, `leading` and `bottom` here.
public struct SpoonBallActionLayout: Sendable, Equatable {
    public var size: CGSize
    public var leading: CGFloat
    public var trailing: CGFloat
    public var bottom: CGFloat

    public init(size: CGSize, leading: CGFloat = 0, trailing: CGFloat = 0, bottom: CGFloat = 0) {
        self.size = size
        self.leading = leading
        self.trailing = trailing
        self.bottom = bottom
    }

    /// When the runner controls are up: a steal (the pitch on its way, the batting shot's HUD round them) or a
    /// ball in play (the field shot).
    public enum RunnerMoment: Sendable, Hashable {
        case steal, play

        /// The moment for a phase (`.pitch`: a steal).
        public init(_ phase: Baseball.Phase) { self = phase == .pitch ? .steal : .play }
    }

    /// The kit's main action button (`SpoonBallKit.Metrics.primaryButton`).
    public static let primarySide: CGFloat = 108
    /// From the safe area's right edge and bottom to Catch's disc: its timing ring and 4 pt more.
    public static var margin: CGFloat { SpoonBallKitGeometry.ringReach + 4 }

    /// Go has no ring: it sits as far in as the Swing disc. Back, a little smaller than the kit's secondary
    /// button so the pair fits the kept-clear corner, its gap from Go and how far its bottom stands above Go's.
    public static var runMargin: CGFloat { SpoonBallLayout.discMargin }
    public static let backSide: CGFloat = 72
    public static let runGap: CGFloat = 8
    public static let backLift: CGFloat = 12

    /// The runner picker's bases (the kit's smallest) and the picker's size (no best-throw halo:
    /// `SpoonBallKit.BasePicker.side(buttonSide:hasCentre:showsBest:)`), and its margin from the bottom.
    public static var runnerBase: CGFloat { SpoonBallKitGeometry.smallestBase }
    public static var pickerSide: CGFloat {
        SpoonBallKitGeometry.pickerSide(buttonSide: runnerBase, hasCentre: true, halo: false)
    }
    public static let pickerBottom: CGFloat = 8
    /// The runner hint: up to two lines of the kit's `HintPill`, its gap from what it sits over, and how wide it
    /// is over the picker during a steal.
    public static let hintHeight: CGFloat = 52
    public static let hintGap: CGFloat = 6
    public static var stealHintWidth: CGFloat { pickerSide + 12 }

    /// The "Drag to run" words over the fielding stick at rest, and their gap from it (the batting "Aim" hint's).
    public static let stickWordsSize = CGSize(width: 150, height: 40)
    public static var stickWordsGap: CGFloat { SpoonBallLayout.padLabelGap }

    private var right: CGFloat { size.width - trailing }
    private var floor: CGFloat { size.height - bottom }
    private var batting: SpoonBallLayout {
        SpoonBallLayout(size: size, leading: leading, trailing: trailing, bottom: bottom)
    }

    // MARK: Fielding

    /// Catch's disc.
    public var primary: CGRect {
        CGRect(x: right - Self.margin - Self.primarySide, y: floor - Self.margin - Self.primarySide,
               width: Self.primarySide, height: Self.primarySide)
    }

    /// Catch's timing ring, as drawn.
    public var primaryRing: CGRect {
        primary.insetBy(dx: -SpoonBallKitGeometry.ringReach, dy: -SpoonBallKitGeometry.ringReach)
    }

    /// The follow camera keeps everything it follows (the ball, the glove ring, the runner) above this line: the
    /// bottom of its box (`SpoonBallFraming.followBottom`, a share of the half-height below the middle).
    public var followFloor: CGFloat { size.height * (1 + CGFloat(SpoonBallFraming.followBottom)) / 2 }

    /// The stick at rest: where the left thumb lands, in the bottom-left corner, exactly where the batting and
    /// pitching sticks rest (`SpoonBallLayout.aimPad`), full size. That corner is the bottom-left column's, which
    /// steps aside while my side fields a ball in play (`SpoonBallPlayLine`), and the cameras keep it clear of the
    /// play. (It used to be a small faint face squeezed in right of the column, under the follow box, because the
    /// column's cards sat where the thumb went: John's playtest.)
    public var stickRest: CGRect { batting.aimPad }

    /// "Drag to run" over the stick at rest, where the batting "Aim" hint sits (the pill itself may be narrower).
    public var stickWords: CGRect {
        let rest = stickRest
        return CGRect(x: rest.minX, y: rest.minY - Self.stickWordsGap - Self.stickWordsSize.height,
                      width: Self.stickWordsSize.width, height: Self.stickWordsSize.height)
    }

    // MARK: Running

    /// Go's disc.
    public var go: CGRect {
        CGRect(x: right - Self.runMargin - Self.primarySide, y: floor - Self.runMargin - Self.primarySide,
               width: Self.primarySide, height: Self.primarySide)
    }

    /// Back's disc (shown in the field shot only).
    public var back: CGRect {
        CGRect(x: go.minX - Self.runGap - Self.backSide, y: go.maxY - Self.backLift - Self.backSide,
               width: Self.backSide, height: Self.backSide)
    }

    /// The runner picker's plate, in the bottom-left corner (the bottom-left column's place).
    public var runnerPicker: CGRect {
        CGRect(x: leading + SpoonBallLayout.sideMargin, y: floor - Self.pickerBottom - Self.pickerSide,
               width: Self.pickerSide, height: Self.pickerSide)
    }

    /// The runner hint (the pill may be narrower; it keeps to the side it sits on).
    public func runnerHint(_ moment: RunnerMoment) -> CGRect {
        switch moment {
        case .play:
            let bottom = min(go.minY, back.minY) - Self.hintGap
            return CGRect(x: back.minX, y: bottom - Self.hintHeight, width: go.maxX - back.minX, height: Self.hintHeight)
        case .steal:
            let picker = runnerPicker
            return CGRect(x: picker.minX, y: picker.minY - Self.hintGap - Self.hintHeight, width: Self.stealHintWidth,
                          height: Self.hintHeight)
        }
    }

    // MARK: Each set's pieces, and the HUD round them

    /// The pieces each set shows: fielding (Catch, or Dive in its place, with its ring; the stick at rest and its
    /// words) and running (Go, Back in the field shot, the hint and the picker).
    public var fieldingPieces: [(rect: CGRect, name: String)] {
        [(primaryRing, "Catch and its ring"), (stickRest, "stick at rest"), (stickWords, "Drag to run")]
    }
    public func runningPieces(_ moment: RunnerMoment) -> [(rect: CGRect, name: String)] {
        var pieces: [(rect: CGRect, name: String)] = [(go, "Go")]
        if moment == .play { pieces.append((back, "Back")) }
        pieces += [(runnerHint(moment), "runner hint"), (runnerPicker, "runner picker")]
        return pieces
    }

    /// The HUD round them: in the field shot the app's chrome and the scoreboard; during a steal the batting
    /// shot's HUD as a phone that is not batting draws it (`SpoonBallLayout.watchersHUD`: the call slot too).
    public func hud(_ moment: RunnerMoment = .play) -> [(rect: CGRect, name: String)] {
        switch moment {
        case .play: return [(batting.chrome, "chrome"), (batting.scoreboard, "scoreboard")]
        case .steal: return batting.watchersHUD
        }
    }
}

/// The "Drag to run" words beside the fielding stick at rest: for the first `chances` chances I run in a game,
/// then the faint stick alone. Kept by the game's view (one per game), counted by pitch, so a chance seen twice
/// (the view redrawn) counts once.
public struct SpoonBallStickCue: Sendable, Equatable {
    public static let chances = 2
    public private(set) var seen: [Int] = []

    public init() {}

    /// A chance on pitch `pitch` is mine to run.
    public mutating func note(_ pitch: Int) {
        if !seen.contains(pitch), seen.count < Self.chances { seen.append(pitch) }
    }

    /// Whether the words show on pitch `pitch`'s chance.
    public func showsWords(_ pitch: Int) -> Bool {
        seen.contains(pitch) || seen.count < Self.chances
    }
}

// MARK: - Which controls are up

/// Which set of thumb controls a phone shows now (`SpoonBallView` lays out the one this says), decided here so the
/// choice is tested. The runner controls (`BaseballClient.runsRunners`) come on top of any of these.
public enum SpoonBallControlSet: Sendable, Hashable {
    /// I bat: the aim stick and Swing (up through the call too, so nothing comes and goes between pitches).
    case batting
    /// I pitch: the aim stick, the pitch chips, and Throw (hold) or the drawing plate (draw).
    case pitching
    /// A throw is being picked: the bases are marked on the field for everyone; `pad`: the pick is mine (I made
    /// the catch), so the throw pad is up under my right thumb.
    case throwPick(pad: Bool)
    /// The chance is mine to run: the stick on the left half, Catch and Dive on the right.
    case stickFielding
    /// A ball comes to my side's glove and I don't steer: tap anywhere to catch.
    case tapFielding
    /// No thumb controls.
    case idle

    /// The set for `client` (whose view is `view`), as `SpoonBallView.controls` lays it out.
    public static func current(_ client: BaseballClient, view: Baseball.PublicView) -> SpoonBallControlSet {
        if client.isBatting && SpoonBallFraming.showsBattingHUD(view, me: client.me) { return .batting }
        if client.isPitching && view.phase == .aim { return .pitching }
        if view.phase == .play, view.throwChoice != nil { return .throwPick(pad: client.showsThrowPad) }
        if client.steersChance { return .stickFielding }
        // A ball coming to my side's glove that is mine to take (nobody runs it, or I do). A teammate's ball is
        // theirs: nothing to press here, and the play line says whose it is (`SpoonBallFieldingWait`).
        if client.isFielding && view.phase == .play, let chance = view.chance, chance.by == nil || chance.by == client.me {
            return .tapFielding
        }
        return .idle
    }
}

// MARK: - The timing rings' numbers

/// The swing's power meter (`BattingControls`): a bar in the meter card top-right under the scoreboard
/// (`SpoonBallLayout.meterCard`, the kit's `MeterCard` and `PowerBar`), where the right thumb doesn't cover it.
/// It fills left to right while the thumb is down (full after `Baseball.swingChargeSeconds`), with ink ticks at a
/// tap, half power and full power; on release it holds for `freeze` seconds at the power swung, then drains over
/// `drain`, and the card goes once it is empty (`showsCard`). No gold: the power is not timed against anything
/// (the swing's timing is the release, judged on the ball). The ring helpers (`progress`, `marks`, `sweep`) are
/// kept for a ring-style meter (the kit previews); the Swing disc itself no longer carries one.
public enum SpoonBallSwingMeter {
    public static let sweep = 0.86
    public static let freeze = 0.4
    public static let drain = 0.2

    /// A swing power's share of the meter: 0 a tap (`Baseball.minimumSwingPower`) ... 1 full power.
    public static func share(_ power: Double) -> Double {
        min(max((power - Baseball.minimumSwingPower) / (1 - Baseball.minimumSwingPower), 0), 1)
    }

    /// The meter's fill now, 0 ... 1: the load so far (`loading`, the power a release now would swing), or the
    /// power just swung (`swung`, at `swungAt`), held, then draining.
    public static func fill(loading: Double?, swung: Double?, swungAt: Double?, now: Double) -> Double {
        if let loading { return share(loading) }
        guard let swung, let swungAt else { return 0 }
        let age = now - swungAt
        if age < freeze { return share(swung) }
        return share(swung) * max(0, 1 - (age - freeze) / drain)
    }

    /// The ring's progress for a fill.
    public static func progress(_ fill: Double) -> Double { min(max(fill, 0), 1) * sweep }

    /// The ticks on the ring: a tap, half power (`Baseball.mediumSwingPower`) and full power.
    public static var marks: [Double] { [0, share(Baseball.mediumSwingPower) * sweep, sweep] }

    /// The ticks on the card's bar (shares of the bar): a tap, half power and full power.
    public static var barMarks: [Double] { [0, share(Baseball.mediumSwingPower), 1] }

    /// Whether the meter card is up: while the swing loads (`loading`), and after a swing (`swungAt`) until the
    /// bar has drained.
    public static func showsCard(loading: Bool, swungAt: Double?, now: Double) -> Bool {
        if loading { return true }
        guard let swungAt else { return false }
        let age = now - swungAt
        return age >= 0 && age < freeze + drain
    }

    /// The card's caption for a fill: the size of the swing in one short word (the card is narrow), so the bar is
    /// never read by its length alone.
    public static func caption(_ fill: Double) -> String {
        if fill >= 0.995 { return "Full!" }
        if fill >= share(Baseball.mediumSwingPower) { return "Big" }
        return "Easy"
    }
}

/// The Catch button's timing ring (`StickFieldingControls`) from the catch cue (`Baseball.catchCue`): the ring
/// runs round to the top as the ball comes in (it is full the moment the ball arrives), and the gold window is the
/// catch window before that moment. Once the window has gone by, the gold goes too, so a late press is never shown
/// as in time.
public enum SpoonBallCatchRing {
    public static func ring(_ cue: Baseball.CatchCue) -> (progress: Double, window: ClosedRange<Double>?) {
        let progress = min(max(1 - cue.closing, 0), 1)
        let late = cue.closing <= 0 && !cue.live
        let w = min(max(cue.window, 0), 1)
        return (progress, late || w <= 0 ? nil : (1 - w)...1)
    }
}
