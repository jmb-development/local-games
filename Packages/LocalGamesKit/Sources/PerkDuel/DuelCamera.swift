import Foundation
import AppUI
import RealtimeKit

// The side-on camera (spec 7.2): every living fighter in frame, zooming in when they are close and out when they
// are apart, never putting a fighter under the HUD band or a thumb, and showing the part of the map people can
// actually stand on rather than the scenery under it. Plain Swift so it is unit-tested (`PerkDuelCameraTests`);
// the canvas only calls `playArea` once per map, then `solve`, `eased` and `toScreen` per frame.
//
// How a frame is solved (`place`): the zoom starts at the scale that fits the padded box round the fighters (capped
// at 1.5 pt per unit on a 375 pt tall screen). At that zoom the camera wants the box's centre in the middle of the
// frame, pulled toward the map's play area so the screen is not spent on what lies below the lowest counter or
// beside the outermost piece; when the fighters are high it also moves down to show the lowest counter, until the
// highest fighter is `middleBand` (22 %) of the frame from its top. That wish is clamped to the range of centres
// that keeps every fighter inside the frame. If a fighter would then sit under a thumb, the camera tries the
// smallest moves that take each fighter clear of each thumb corner (up, or sideways) and keeps the nearest that
// clears everyone (a move that would lift the highest ledge behind the HUD band counts four times its length). Only when no move works does it zoom out, 5 % at a time, down to 0.5 pt per unit.
//
// Worked checks on a 667 x 375 pt screen with no insets (F = 635 x 307 pt, also asserted in the tests):
// - Two fighters 250 u apart on one level: box 342 x 170 u, fit = min(635 / 342, 307 / 170) = 1.81, capped at
//   1.5: a 28 u figure is 42 pt tall. Centred, the right figure's box (36 x 51 pt at this zoom) would overlap the
//   right thumb corner (x >= 477, y >= 225), so the camera moves the pair just clear of it.
// - A figure is 32 pt tall at 32 / 28 = 1.143 pt per unit. Fit reaches that while the padded box is at most
//   635 / 1.143 = 556 u wide and 307 / 1.143 = 269 u tall: fighters up to 464 u apart across and 187 u apart in
//   height (pads 46 + 46 across, 52 + 30 in height).
// - The thumb corners leave 477 - 150 = 327 pt of the bottom of the screen between them. Two fighters on one level
//   more than about 250 u apart therefore cannot both stand low on the screen at 32 pt: one is over a corner, and
//   the camera lifts that level to just above the corner (feet at about 220 of 375 pt). That is the one case
//   where the screen shows a band under the lowest counter; the start spots are chosen so no round opens that way
//   (`testRoundStartsShowTheKitchenNotWhatIsUnderIt`: at most 64 u of the screen under the lowest counter).
// - The Hob's play area is x -36...780, y 26...396 (its standing surfaces plus 40 u beside, 120 u above, 46 u
//   below). A two-player round opens on the spice shelf and the lid shelf, 442 u apart: fit = 635 / 534 = 1.19
//   (33 pt figures), the screen shows y 80...396, hood lip to cooker top, with 46 u (55 pt) of oven under it. The
//   old opening had both fighters on the cooker top: the top sat at y 160 of 393 and the rest was oven.
// - Widest zoom 0.5 pt per unit: a figure is 14 pt tall.
// - Every place to stand under the HUD band: the Hob's hood lip (172) to its cooker top (350) plus the margins is
//   4 + 178 + 10 = 192 u. At the closest zoom that fits: 667 x 375, frame 307 pt / 1.5 = 205 u; 852 x 393 with a
//   21 pt bottom inset, frame 304 pt / 1.572 = 193 u. So with fighters low the camera rises until the lip is 4 u
//   under the band (on the larger phone it was 3 u behind it before the rule, and 33 u when the lip was at 146).

/// Safe-area insets in points.
public struct ScreenInsets: Hashable, Sendable {
    public var top, leading, bottom, trailing: Double

    public init(top: Double = 0, leading: Double = 0, bottom: Double = 0, trailing: Double = 0) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }
}

/// Where the camera looks (world units) and how many points one unit is on screen. `center` is the world point
/// drawn at the centre of the frame rect `F` (not of the screen: the top band is HUD).
public struct DuelCamera: Hashable, Sendable {
    public var center: Vec2
    public var scale: Double

    public init(center: Vec2, scale: Double) {
        self.center = center
        self.scale = scale
    }

    // MARK: Tuning (owner list, spec 13)

    /// Room round the tracked points, world units: left and right, above (a head and a lobbed pea), below.
    public static let padSide: Double = 46
    public static let padAbove: Double = 52
    public static let padBelow: Double = 30
    /// The tracked box is never smaller than this (world units), so two figures side by side do not fill the screen.
    public static let minimumBox = Vec2(300, 170)
    /// Each step of the placement search zooms out by this factor.
    public static let zoomStep: Double = 0.95
    /// A tracked point counts as at least this big on screen (points) when checking it clears the frame edges and
    /// thumbs; when zoomed in, as big as the figure and its spoon (`pointBoxUnits` world units).
    public static let pointBox = Vec2(28, 36)
    public static let pointBoxUnits = Vec2(24, 34)
    /// The play area round a map's standing surfaces, world units: beside the outermost ones (the drop at an open
    /// end), above the highest (a full jump and a head), below the lowest (the counter's front edge).
    public static let playSide: Double = 40
    public static let playAbove: Double = 120
    public static let playBelow: Double = 46
    /// When the fighters are high on a map, the camera moves down to show the lowest counter only until the
    /// highest fighter's box is this share of the frame's height under the frame's top.
    public static let middleBand: Double = 0.22
    /// The highest standing surface is kept this far under the frame's top (the HUD band), and the lowest this far
    /// over the frame's bottom, whenever both fit at the zoom the fighters need (world units).
    public static let ledgeMargin: Double = 4
    public static let counterMargin: Double = 10
    /// A figure's height in points at the zoom the camera tries to keep while fighters are close enough.
    public static let comfortableFigure: Double = 32
    /// Easing rates (1/s): zooming out or a point about to leave the frame; zooming in; Reduce Motion.
    public static let fastRate: Double = 10
    public static let slowRate: Double = 3.5
    public static let reduceMotionRate: Double = 20
    /// Frame insets inside the safe rect, points.
    public static let frameSide: Double = 16
    public static let frameTop: Double = 52
    public static let frameBottom: Double = 16
    /// Thumb corners, points: bottom-leading and bottom-trailing.
    public static let leftThumb = Vec2(150, 130)
    public static let rightThumb = Vec2(190, 150)

    /// Points per unit at the closest and widest zoom, for a screen this tall.
    public static func maxScale(screenHeight: Double) -> Double { 1.5 * screenHeight / 375 }
    public static func minScale(screenHeight: Double) -> Double { 0.5 * screenHeight / 375 }

    /// The narrowest screen shape the zoom limits were tuned for: a phone held sideways, 667 x 375 or wider.
    public static let phoneShape = Vec2(667, 375)

    /// The height the zoom limits are measured against on `screen`. On a phone (and any screen below iPad size)
    /// its own height. On an iPad the screen is much squarer (4:3 to about 1.52:1), so limits by height alone
    /// would show far less of the kitchen across than a phone does (on 1180 x 820, 329 u wide at the closest zoom
    /// against 423 u on 667 x 375); there it is the height a 667:375 screen of the same width would have, when
    /// that is less, so the closest zoom shows about as much of the arena across as on a phone.
    public static func zoomHeight(screen: Vec2) -> Double {
        guard ScreenLayout.isBig(width: screen.x, height: screen.y) else { return screen.y }
        return Swift.min(screen.y, screen.x * phoneShape.y / phoneShape.x)
    }

    /// `maxScale` and `minScale` for a whole screen (`zoomHeight`): the same as by height on a phone.
    public static func maxScale(screen: Vec2) -> Double { maxScale(screenHeight: zoomHeight(screen: screen)) }
    public static func minScale(screen: Vec2) -> Double { minScale(screenHeight: zoomHeight(screen: screen)) }

    /// How far ahead of a running figure the camera also keeps in frame: its speed times `leadTime`, at most
    /// `leadMax` world units, only past `leadMinSpeed`. So the player sees where they are heading, not only where
    /// they are.
    public static let leadTime: Double = 0.35
    public static let leadMax: Double = 90
    public static let leadMinSpeed: Double = 40

    /// The look-ahead point for a figure at `position` moving at `velocity` (sideways only), kept inside `bounds`;
    /// nil when it is not running.
    public static func leadPoint(position: Vec2, velocity: Vec2, bounds: AABB?) -> Vec2? {
        guard position.isFinite, velocity.isFinite, abs(velocity.x) > leadMinSpeed else { return nil }
        var x = position.x + min(max(velocity.x * leadTime, -leadMax), leadMax)
        var y = position.y
        if let bounds {
            x = min(max(x, bounds.min.x), bounds.max.x)
            y = min(max(y, bounds.min.y), bounds.max.y)
        }
        return Vec2(x, y)
    }

    // MARK: Solving

    /// What `place` found: the camera, and whether every tracked point clears the frame and both thumbs.
    public struct Placement: Hashable, Sendable {
        public var camera: DuelCamera
        public var valid: Bool
        /// 0: the camera is where it wanted to be (the fighters' box centred, pulled toward the play area);
        /// 1: it moved to take a fighter clear of a thumb corner.
        public var position: Int
    }

    /// The camera that keeps every point in `points` (world units) inside the frame and clear of the thumbs,
    /// showing as little as it can outside `bounds` (a map's `playArea`).
    public static func solve(points: [Vec2], screen: Vec2, safe: ScreenInsets, bounds: AABB? = nil) -> DuelCamera {
        place(points: points, screen: screen, safe: safe, bounds: bounds).camera
    }

    /// Where fighters can be on `map`, plus room round it: every standing surface and start spot, `playSide` beside,
    /// `playAbove` above and `playBelow` below. Worked out once per map.
    public static func playArea(_ map: MapBuild) -> AABB {
        var lo = Vec2(Double.infinity, Double.infinity), hi = Vec2(-Double.infinity, -Double.infinity)
        func take(_ p: Vec2) {
            lo = Vec2(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y))
            hi = Vec2(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y))
        }
        for s in map.standables {
            take(s.a)
            take(s.b)
        }
        for p in map.spawns { take(p) }
        guard lo.isFinite, hi.isFinite else { return AABB(min: .zero, max: map.size) }
        return AABB(min: Vec2(lo.x - playSide, lo.y - playAbove), max: Vec2(hi.x + playSide, hi.y + playBelow))
    }

    /// The tracked box of `points` (world units): their bounds, padded, grown symmetrically to `minimumBox`.
    public static func trackedBox(_ points: [Vec2]) -> AABB? {
        var lo = Vec2(Double.infinity, Double.infinity), hi = Vec2(-Double.infinity, -Double.infinity)
        var any = false
        for p in points where p.isFinite {
            any = true
            lo = Vec2(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y))
            hi = Vec2(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y))
        }
        guard any else { return nil }
        var box = AABB(min: lo - Vec2(padSide, padAbove), max: hi + Vec2(padSide, padBelow))
        if box.width < minimumBox.x {
            let c = box.center.x
            box.min.x = c - minimumBox.x / 2
            box.max.x = c + minimumBox.x / 2
        }
        if box.height < minimumBox.y {
            let c = box.center.y
            box.min.y = c - minimumBox.y / 2
            box.max.y = c + minimumBox.y / 2
        }
        return box
    }

    /// Half the on-screen box a tracked point needs at `scale` (points).
    public static func halfBox(scale: Double) -> Vec2 {
        let s = scale.isFinite ? Swift.max(scale, 0) : 0
        return Vec2(Swift.max(pointBox.x, pointBoxUnits.x * s), Swift.max(pointBox.y, pointBoxUnits.y * s)) * 0.5
    }

    /// The centre the camera would like at `scale`: `box`'s centre, pulled toward `bounds` so the screen shows as
    /// little as possible outside it. Where the screen is wider (taller) than the bounds, they are centred across
    /// (sit on the screen's bottom edge, so the spare room is above the play, not under it).
    static func preferred(box: AABB, scale s: Double, screen: Vec2, frame: AABB, bounds: AABB?) -> Vec2 {
        var c = box.center
        guard let b = bounds, b.width > 0, b.height > 0 else { return c }
        let fc = frame.center
        let left = fc.x / s, right = (screen.x - fc.x) / s, up = fc.y / s, down = (screen.y - fc.y) / s
        if left + right >= b.width {
            c.x = b.center.x - (right - left) / 2
        } else {
            c.x = Swift.min(Swift.max(c.x, b.min.x + left), b.max.x - right)
        }
        if up + down >= b.height {
            c.y = b.max.y - down
        } else {
            c.y = Swift.min(Swift.max(c.y, b.min.y + up), b.max.y - down)
        }
        return c
    }

    /// The placement search: from the fitting scale down to `minScale` in steps of `zoomStep`; at each scale the
    /// preferred centre clamped so every point is in the frame, else the nearest of the moves that take each point
    /// clear of each thumb (up above it, or sideways past its inner edge). Pure and deterministic; it allocates
    /// nothing (it runs every frame).
    public static func place(points: [Vec2], screen: Vec2, safe: ScreenInsets, bounds: AABB? = nil) -> Placement {
        let minS = minScale(screen: screen), maxS = maxScale(screen: screen)
        let frame = frameRect(screen: screen, safe: safe)
        guard let box = trackedBox(points), screen.x > 0, screen.y > 0, frame.width > 0, frame.height > 0 else {
            let c = trackedBox(points)?.center ?? .zero
            return Placement(camera: DuelCamera(center: c, scale: maxS), valid: false, position: 0)
        }
        var lo = Vec2(Double.infinity, Double.infinity), hi = Vec2(-Double.infinity, -Double.infinity)
        for p in points where p.isFinite {
            lo = Vec2(Swift.min(lo.x, p.x), Swift.min(lo.y, p.y))
            hi = Vec2(Swift.max(hi.x, p.x), Swift.max(hi.y, p.y))
        }
        let (left, right) = thumbs(screen: screen, safe: safe)
        let fit = Swift.min(frame.width / box.width, frame.height / box.height)
        var s = Swift.min(Swift.max(fit, minS), maxS)
        let fc = frame.center
        let n = points.count
        for _ in 0..<40 {
            let half = halfBox(scale: s)
            // Centres that keep every point's box inside the frame.
            let xLo = hi.x - (frame.max.x - half.x - fc.x) / s, xHi = lo.x + (fc.x - frame.min.x - half.x) / s
            let yLo = hi.y - (frame.max.y - half.y - fc.y) / s, yHi = lo.y + (fc.y - frame.min.y - half.y) / s
            if xLo <= xHi + 1e-9 && yLo <= yHi + 1e-9 {
                var wish = preferred(box: box, scale: s, screen: screen, frame: frame, bounds: bounds)
                // The lowest centre that keeps the highest ledge under the HUD band (when it can be).
                var ledgeCap = Double.infinity
                // Show the lowest counter when the fighters are high, as far as keeps the highest of them in the
                // middle band (its box no nearer the frame's top than `middleBand` of the frame's height).
                if let b = bounds {
                    let floorWish = b.max.y - (screen.y - fc.y) / s
                    let bandTop = lo.y + (fc.y - frame.min.y - middleBand * frame.height - half.y) / s
                    if floorWish > wish.y { wish.y = Swift.max(wish.y, Swift.min(floorWish, bandTop)) }
                    // Every place to stand clear of the HUD band: when the highest ledge and the lowest counter
                    // both fit in the frame at this zoom, move up (only up) until the ledge is under the band.
                    let ledgeWish = b.min.y + playAbove - ledgeMargin + (fc.y - frame.min.y) / s
                    let counterNeed = b.max.y - playBelow + counterMargin - (frame.max.y - fc.y) / s
                    if ledgeWish >= counterNeed {
                        ledgeCap = ledgeWish
                        if wish.y > ledgeWish { wish.y = ledgeWish }
                    }
                }
                let want = Vec2(Swift.min(Swift.max(wish.x, xLo), xHi), Swift.min(Swift.max(wish.y, yLo), yHi))
                if clear(points, camera: DuelCamera(center: want, scale: s), frame: frame, left: left, right: right) {
                    return Placement(camera: DuelCamera(center: want, scale: s), valid: true, position: 0)
                }
                // Candidate x: the wish, or point k moved just past the inner edge of the left (even) or right (odd)
                // thumb. Candidate y: the wish, or point k moved just above the left (even) or right (odd) thumb.
                func cx(_ i: Int) -> Double {
                    guard i > 0 else { return want.x }
                    let p = points[(i - 1) / 2]
                    let v = (i - 1) % 2 == 0 ? p.x + (fc.x - half.x - left.max.x - 1) / s
                                             : p.x + (fc.x + half.x - right.min.x + 1) / s
                    return Swift.min(Swift.max(v, xLo), xHi)
                }
                func cy(_ i: Int) -> Double {
                    guard i > 0 else { return want.y }
                    let p = points[(i - 1) / 2]
                    let top = (i - 1) % 2 == 0 ? left.min.y : right.min.y
                    return Swift.min(Swift.max(p.y + (fc.y + half.y - top + 1) / s, yLo), yHi)
                }
                var best: Vec2?
                var bestD = Double.infinity
                for i in 0...(2 * n) {
                    let x = cx(i)
                    guard x.isFinite else { continue }
                    for j in 0...(2 * n) {
                        let y = cy(j)
                        guard y.isFinite else { continue }
                        // A move that would put the highest ledge behind the HUD band counts four times over,
                        // so clearing a thumb sideways is preferred to lifting the scene into the band.
                        let d = abs(x - want.x) + abs(y - want.y) + 3 * Swift.max(0, y - ledgeCap)
                        guard d < bestD else { continue }
                        let c = Vec2(x, y)
                        if clear(points, camera: DuelCamera(center: c, scale: s), frame: frame, left: left, right: right) {
                            best = c
                            bestD = d
                        }
                    }
                }
                if let best { return Placement(camera: DuelCamera(center: best, scale: s), valid: true, position: 1) }
            }
            if s <= minS { break }
            s = Swift.max(s * zoomStep, minS)
        }
        return Placement(camera: DuelCamera(center: box.center, scale: minS), valid: false, position: 0)
    }

    /// True when every point, as a `halfBox` on screen, is inside the frame rect and clear of both thumb corners.
    public static func isClear(points: [Vec2], camera: DuelCamera, screen: Vec2, safe: ScreenInsets) -> Bool {
        let (left, right) = thumbs(screen: screen, safe: safe)
        return clear(points, camera: camera, frame: frameRect(screen: screen, safe: safe), left: left, right: right)
    }

    static func clear(_ points: [Vec2], camera: DuelCamera, frame: AABB, left: AABB, right: AABB) -> Bool {
        let half = halfBox(scale: camera.scale)
        let fc = frame.center
        for p in points where p.isFinite {
            let s = fc + (p - camera.center) * camera.scale
            let a = s - half, b = s + half
            guard a.x >= frame.min.x - 1e-6, a.y >= frame.min.y - 1e-6, b.x <= frame.max.x + 1e-6,
                  b.y <= frame.max.y + 1e-6 else { return false }
            if a.x < left.max.x && b.x > left.min.x && a.y < left.max.y && b.y > left.min.y { return false }
            if a.x < right.max.x && b.x > right.min.x && a.y < right.max.y && b.y > right.min.y { return false }
        }
        return true
    }

    /// True when some point (as a `halfBox`) is outside the frame rect with this camera: the easing then hurries.
    public static func losesPoint(_ points: [Vec2], camera: DuelCamera, screen: Vec2, safe: ScreenInsets) -> Bool {
        let frame = frameRect(screen: screen, safe: safe)
        let half = halfBox(scale: camera.scale)
        for p in points where p.isFinite {
            let s = camera.toScreen(p, screen: screen, safe: safe)
            if s.x - half.x < frame.min.x || s.y - half.y < frame.min.y || s.x + half.x > frame.max.x
                || s.y + half.y > frame.max.y { return true }
        }
        return false
    }

    // MARK: Easing

    /// Moves `current` toward `target`: the centre and the log of the scale by `1 - exp(-k dt)`, with the fast rate
    /// when zooming out and the slow one when zooming in (Reduce Motion: 20). No current camera: the target (a cut).
    public static func eased(from current: DuelCamera?, to target: DuelCamera, dt: Double, reduceMotion: Bool) -> DuelCamera {
        eased(from: current, to: target, dt: dt, reduceMotion: reduceMotion, urgent: false)
    }

    /// `eased`, hurrying (`fastRate`) when `urgent` (a tracked point would leave the frame with the current camera).
    public static func eased(from current: DuelCamera?, to target: DuelCamera, dt: Double, reduceMotion: Bool,
                             urgent: Bool) -> DuelCamera {
        guard let c = current, c.center.isFinite, c.scale.isFinite, c.scale > 0, target.center.isFinite,
              target.scale.isFinite, target.scale > 0 else { return target }
        let step = Swift.min(Swift.max(dt.isFinite ? dt : 0, 0), 0.25)
        let k: Double
        if reduceMotion {
            k = reduceMotionRate
        } else if urgent || target.scale < c.scale {
            k = fastRate
        } else {
            k = slowRate
        }
        let a = 1 - exp(-k * step)
        let logS = log(c.scale) + (log(target.scale) - log(c.scale)) * a
        return DuelCamera(center: c.center + (target.center - c.center) * a, scale: exp(logS))
    }

    // MARK: Mapping

    /// The camera's centre is drawn at the middle of the frame rect.
    public func toScreen(_ p: Vec2, screen: Vec2, safe: ScreenInsets) -> Vec2 {
        let frame = DuelCamera.frameRect(screen: screen, safe: safe)
        return frame.center + (p - center) * scale
    }

    public func toWorld(_ s: Vec2, screen: Vec2, safe: ScreenInsets) -> Vec2 {
        let frame = DuelCamera.frameRect(screen: screen, safe: safe)
        return center + (s - frame.center) / Swift.max(scale, 1e-6)
    }

    /// The world rect the whole screen shows.
    public func visibleWorld(screen: Vec2, safe: ScreenInsets) -> AABB {
        AABB(min: toWorld(.zero, screen: screen, safe: safe), max: toWorld(screen, screen: screen, safe: safe))
    }

    /// Where fighters may be drawn: the safe rect inset by 16 pt at the sides and bottom and 52 pt at the top.
    public static func frameRect(screen: Vec2, safe: ScreenInsets) -> AABB {
        AABB(min: Vec2(safe.leading + frameSide, safe.top + frameTop),
             max: Vec2(screen.x - safe.trailing - frameSide, screen.y - safe.bottom - frameBottom))
    }

    /// The two thumb corners no fighter is drawn under: bottom-leading 150 x 130 pt, bottom-trailing 190 x 150 pt.
    /// On an iPad the controls sit further in and up (`ThumbReach`, `DuelControlsLayout`), so each corner grows by
    /// those insets (zero on a phone) and still covers them and the hand between them and the edge.
    public static func keepOuts(screen: Vec2, safe: ScreenInsets) -> [AABB] {
        let (left, right) = thumbs(screen: screen, safe: safe)
        return [left, right]
    }

    /// `keepOuts` without an array (the per-frame path).
    static func thumbs(screen: Vec2, safe: ScreenInsets) -> (left: AABB, right: AABB) {
        let left = safe.leading, right = screen.x - safe.trailing, bottom = screen.y - safe.bottom
        let side = ThumbReach.sideInset(width: screen.x, height: screen.y)
        let up = ThumbReach.bottomInset(width: screen.x, height: screen.y)
        return (AABB(min: Vec2(left, bottom - leftThumb.y - up), max: Vec2(left + leftThumb.x + side, bottom)),
                AABB(min: Vec2(right - rightThumb.x - side, bottom - rightThumb.y - up), max: Vec2(right, bottom)))
    }
}
