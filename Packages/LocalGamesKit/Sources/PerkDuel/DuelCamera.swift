import Foundation
import RealtimeKit

// The side-on camera (spec 7.2): every living fighter in frame, zooming in when they are close and out when they
// are apart, and never putting a fighter under the score capsule or a thumb. Plain Swift so it is unit-tested
// (`PerkDuelCameraTests`); the canvas only calls `solve`, `eased` and `toScreen`.
//
// Worked checks on a 667 x 375 pt screen with no insets (F = 635 x 307 pt, also asserted in the tests):
// - Two fighters 250 u apart on one level: bbox 342 x 170 u, s0 = min(635 / 342, 307 / 170) = min(1.86, 1.81),
//   clamped to maxScale 1.5, so a 28 u figure is 42 pt tall. Centred, the right figure's 28 x 36 pt box would
//   touch the right thumb corner (x >= 477, y >= 225), so the search moves the box up to "bottom edge at 221".
// - Opposite ends of the Hob, 640 u apart and 130 u apart in height: bbox 732 x 212 u, s = 635 / 732 = 0.867, a
//   figure is 24 pt tall; the lower figure would sit in the left thumb corner when centred, so the search again
//   picks "bottom edge at 221" at the same scale.
// - Widest zoom 0.5 pt per unit: a figure is 14 pt tall.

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
    public static let zoomStep: Double = 0.92
    /// A tracked point counts as this big on screen (points) when checking it clears the frame edges and thumbs.
    public static let pointBox = Vec2(28, 36)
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

    // MARK: Solving

    /// What `place` found: the camera, and whether every tracked point clears the frame and both thumbs.
    public struct Placement: Hashable, Sendable {
        public var camera: DuelCamera
        public var valid: Bool
        /// Which of the nine positions was taken (0 = centred), for tests and for hysteresis.
        public var position: Int
    }

    /// The camera that keeps every point in `points` (world units) inside the frame and clear of the thumbs.
    public static func solve(points: [Vec2], screen: Vec2, safe: ScreenInsets) -> DuelCamera {
        place(points: points, screen: screen, safe: safe).camera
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

    /// The placement search of spec 7.2: from the fitting scale down to `minScale` in steps of `zoomStep`, the
    /// tracked box at nine positions (x centred, against the left thumb, against the right thumb; y centred, above
    /// the thumbs, on the frame's bottom), nearest to centred first. Pure and deterministic, at most 16 x 9 checks.
    public static func place(points: [Vec2], screen: Vec2, safe: ScreenInsets) -> Placement {
        let minS = minScale(screenHeight: screen.y), maxS = maxScale(screenHeight: screen.y)
        let frame = frameRect(screen: screen, safe: safe)
        guard let box = trackedBox(points), screen.x > 0, screen.y > 0, frame.width > 0, frame.height > 0 else {
            let c = trackedBox(points)?.center ?? .zero
            return Placement(camera: DuelCamera(center: c, scale: maxS), valid: false, position: 0)
        }
        let (left, right) = thumbs(screen: screen, safe: safe)
        let fit = Swift.min(frame.width / box.width, frame.height / box.height)
        var s = Swift.min(Swift.max(fit, minS), maxS)
        let fc = frame.center
        let leftEdge = left.max.x + 4, rightEdge = right.min.x - 4
        let aboveThumbs = Swift.min(left.min.y, right.min.y) - 4
        // Runs every frame: no arrays, the nine candidates are visited nearest first by repeated minimum search.
        for _ in 0..<16 {
            let w = box.width * s, h = box.height * s
            func x(_ i: Int) -> Double { i == 0 ? fc.x - w / 2 : (i == 1 ? leftEdge : rightEdge - w) }
            func y(_ i: Int) -> Double { i == 0 ? fc.y - h / 2 : (i == 1 ? aboveThumbs - h : frame.max.y - h) }
            func distance(_ index: Int) -> Double {
                Vec2(x(index % 3) + w / 2, y(index / 3) + h / 2).distance(to: fc)
            }
            var used = 0
            for _ in 0..<9 {
                var best = -1
                var bestD = Double.infinity
                for index in 0..<9 where used & (1 << index) == 0 {
                    let d = distance(index)
                    if d < bestD { best = index; bestD = d }   // ties keep the lower index (centred first)
                }
                guard best >= 0 else { break }
                used |= 1 << best
                let corner = Vec2(x(best % 3), y(best / 3))
                let camera = DuelCamera(center: box.min + (fc - corner) / s, scale: s)
                if clear(points, camera: camera, frame: frame, left: left, right: right) {
                    return Placement(camera: camera, valid: true, position: best)
                }
            }
            if s <= minS { break }
            s = Swift.max(s * zoomStep, minS)
        }
        let corner = Vec2(fc.x - box.width * minS / 2, fc.y - box.height * minS / 2)
        return Placement(camera: DuelCamera(center: box.min + (fc - corner) / minS, scale: minS), valid: false,
                         position: 0)
    }

    /// True when every point, as a `pointBox` on screen, is inside the frame rect and clear of both thumb corners.
    public static func isClear(points: [Vec2], camera: DuelCamera, screen: Vec2, safe: ScreenInsets) -> Bool {
        let (left, right) = thumbs(screen: screen, safe: safe)
        return clear(points, camera: camera, frame: frameRect(screen: screen, safe: safe), left: left, right: right)
    }

    static func clear(_ points: [Vec2], camera: DuelCamera, frame: AABB, left: AABB, right: AABB) -> Bool {
        let half = pointBox * 0.5
        let fc = frame.center
        for p in points where p.isFinite {
            let s = fc + (p - camera.center) * camera.scale
            let a = s - half, b = s + half
            guard a.x >= frame.min.x - 1e-9, a.y >= frame.min.y - 1e-9, b.x <= frame.max.x + 1e-9,
                  b.y <= frame.max.y + 1e-9 else { return false }
            if a.x < left.max.x && b.x > left.min.x && a.y < left.max.y && b.y > left.min.y { return false }
            if a.x < right.max.x && b.x > right.min.x && a.y < right.max.y && b.y > right.min.y { return false }
        }
        return true
    }

    /// True when some point (as a `pointBox`) is outside the frame rect with this camera: the easing then hurries.
    public static func losesPoint(_ points: [Vec2], camera: DuelCamera, screen: Vec2, safe: ScreenInsets) -> Bool {
        let frame = frameRect(screen: screen, safe: safe)
        let half = pointBox * 0.5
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
    public static func keepOuts(screen: Vec2, safe: ScreenInsets) -> [AABB] {
        let (left, right) = thumbs(screen: screen, safe: safe)
        return [left, right]
    }

    /// `keepOuts` without an array (the per-frame path).
    static func thumbs(screen: Vec2, safe: ScreenInsets) -> (left: AABB, right: AABB) {
        let left = safe.leading, right = screen.x - safe.trailing, bottom = screen.y - safe.bottom
        return (AABB(min: Vec2(left, bottom - leftThumb.y), max: Vec2(left + leftThumb.x, bottom)),
                AABB(min: Vec2(right - rightThumb.x, bottom - rightThumb.y), max: Vec2(right, bottom)))
    }
}
