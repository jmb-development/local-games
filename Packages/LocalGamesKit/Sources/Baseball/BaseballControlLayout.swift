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

    /// The base picker: its smallest base, the middle button's least size (a touch target), how far a `.best`
    /// halo reaches out past a base, the clear gap kept from a halo to the middle button, and the plate's rim.
    public static let smallestBase: CGFloat = 52
    public static let minTouchCentre: CGFloat = 44
    public static let haloReach: CGFloat = 7
    public static let centreGap: CGFloat = 5
    public static let platePadding: CGFloat = 8

    /// The picker's middle button for bases of `buttonSide`.
    public static func centreSide(_ buttonSide: CGFloat) -> CGFloat { max(minTouchCentre, buttonSide * 0.66) }

    /// From the picker's centre to each base's centre: far enough that a `.best` halo keeps `centreGap` clear of
    /// the middle button, when there is one.
    public static func pickerSpread(_ buttonSide: CGFloat, hasCentre: Bool) -> CGFloat {
        let plain = buttonSide * 0.98
        guard hasCentre else { return plain }
        return max(plain, buttonSide / 2 + haloReach + centreSide(buttonSide) / 2 + centreGap)
    }

    /// The picker's plate, across, for bases of `buttonSide`.
    public static func pickerSide(buttonSide: CGFloat, hasCentre: Bool) -> CGFloat {
        let b = max(buttonSide, smallestBase)
        return 2 * pickerSpread(b, hasCentre: hasCentre) + b + 2 * platePadding
    }
}

// MARK: - Where the fielding and running controls sit

/// The play controls that are not batting or pitching (`SpoonBallLayout` has batting, `SpoonBallPitchingLayout`
/// pitching, `SpoonBallThrowPad.Layout` the throw pad), worked out here so they are tested on Linux:
///
/// - **The right thumb's pair** (fielding: Catch and Dive; running: Go and Back): the main action, a kit
///   `ActionButton` 108 across, in the bottom-right corner, `margin` in so the timing ring round Catch
///   (`SpoonBallKitGeometry.ringReach` out) stays on screen; the second action, 76 across, beside it on the left,
///   a little higher (along the thumb's arc) and far enough off that the ring never touches it.
/// - **The runner picker** (`BasePicker` with All in the middle, 58 pt bases) in the bottom-left corner, under
///   the left thumb, where the bottom-left column sits (it steps aside while I run the runners).
/// - **The runner hint** (what my runners are doing, a kit `HintPill`) over the right thumb's pair, right-aligned,
///   as the pitching hint sits over the Throw disc: it is about the Go button.
///
/// The fielding stick has no resting place: it is drawn where the thumb lands on the left half (the bottom-left
/// column, with the call slot telling me to run, stays in its corner).
///
///                        667 x 375 (no insets)          852 x 393 (59 / 59 / 21)
///     Catch / Go         x 541 to 649, y 249 to 357     x 667 to 775, y 246 to 354
///     its timing ring    x 527 to 663, y 235 to 371     x 653 to 789, y 232 to 368
///     Dive / Back        x 447 to 523, y 257 to 333     x 573 to 649, y 254 to 330
///     runner hint        x 349 to 649, y 203 to 243     x 475 to 775, y 200 to 240
///     runner picker      x 12 to 212, y 165 to 365      x 71 to 271, y 162 to 362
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

    /// The kit's action buttons (`SpoonBallKit.Metrics.primaryButton`, `.secondaryButton`).
    public static let primarySide: CGFloat = 108
    public static let secondarySide: CGFloat = 76
    /// From the safe area's right edge and bottom to the main action's disc: its timing ring and 4 pt more.
    public static var margin: CGFloat { SpoonBallKitGeometry.ringReach + 4 }
    /// The clear gap between the two discs: past the ring, with room to spare.
    public static var pairGap: CGFloat { SpoonBallKitGeometry.ringReach + 4 }
    /// How far the second action's bottom stands above the main one's.
    public static let secondaryLift: CGFloat = 24

    /// The runner picker's bases and the picker's size (the kit's `BasePicker.side(buttonSide:hasCentre:)`).
    public static let runnerBase: CGFloat = 58
    public static var pickerSide: CGFloat { SpoonBallKitGeometry.pickerSide(buttonSide: runnerBase, hasCentre: true) }
    /// The runner hint: as tall as the kit's `HintPill`, at most this wide (the pill itself is often narrower),
    /// and its gap above the pair.
    public static let hintSize = CGSize(width: 300, height: 40)
    public static let hintGap: CGFloat = 6

    private var right: CGFloat { size.width - trailing }
    private var floor: CGFloat { size.height - bottom }

    /// The main action's disc: Catch, or Go.
    public var primary: CGRect {
        CGRect(x: right - Self.margin - Self.primarySide, y: floor - Self.margin - Self.primarySide,
               width: Self.primarySide, height: Self.primarySide)
    }

    /// Catch's timing ring, as drawn.
    public var primaryRing: CGRect {
        primary.insetBy(dx: -SpoonBallKitGeometry.ringReach, dy: -SpoonBallKitGeometry.ringReach)
    }

    /// The second action's disc: Dive, or Back.
    public var secondary: CGRect {
        CGRect(x: primary.minX - Self.pairGap - Self.secondarySide,
               y: primary.maxY - Self.secondaryLift - Self.secondarySide,
               width: Self.secondarySide, height: Self.secondarySide)
    }

    /// The runner hint over Go and Back (right-aligned; the pill may be narrower). Go has no timing ring.
    public var runnerHint: CGRect {
        let bottom = min(primary.minY, secondary.minY) - Self.hintGap
        return CGRect(x: primary.maxX - Self.hintSize.width, y: bottom - Self.hintSize.height,
                      width: Self.hintSize.width, height: Self.hintSize.height)
    }

    /// The runner picker's plate, in the bottom-left corner (the bottom-left column's margins).
    public var runnerPicker: CGRect {
        CGRect(x: leading + SpoonBallLayout.sideMargin, y: floor - SpoonBallLayout.columnBottom - Self.pickerSide,
               width: Self.pickerSide, height: Self.pickerSide)
    }

    /// The pieces each set shows: fielding (Catch with its ring, and Dive) and running (Go, Back, the hint over
    /// them and the picker).
    public var fieldingPieces: [(rect: CGRect, name: String)] {
        [(primaryRing, "Catch and its ring"), (secondary, "Dive")]
    }
    public var runningPieces: [(rect: CGRect, name: String)] {
        [(primary, "Go"), (secondary, "Back"), (runnerHint, "runner hint"), (runnerPicker, "runner picker")]
    }

    /// The HUD round them: the app's chrome and the scoreboard (`SpoonBallLayout`).
    public var hud: [(rect: CGRect, name: String)] {
        let layout = SpoonBallLayout(size: size, leading: leading, trailing: trailing, bottom: bottom)
        return [(layout.chrome, "chrome"), (layout.scoreboard, "scoreboard")]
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
        if client.isFielding && view.phase == .play && view.chance != nil { return .tapFielding }
        return .idle
    }
}

// MARK: - The timing rings' numbers

/// The Swing button's power ring (`BattingControls`): the kit's timing ring round the Swing disc, filling clockwise
/// from the top while the thumb is down (full after `Baseball.swingChargeSeconds`), with ink ticks at a tap, half
/// power and full power; on release it holds for `freeze` seconds at the power swung, then drains over `drain`.
/// The ring sweeps `sweep` of the circle at full power, so the full tick is not the tap tick. No gold window: the
/// power is not timed against anything (the swing's timing is the release, judged on the ball).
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
