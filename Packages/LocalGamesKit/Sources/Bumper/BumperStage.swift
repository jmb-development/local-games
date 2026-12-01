import Foundation
import GameCore
import RealtimeKit

/// The 3D stage's numbers, kept free of RealityKit so they are unit-tested: where the fixed tabletop camera sits,
/// how the pan projects onto a phone in landscape, and the little motion curves the scene plays (the land squash,
/// the knock-out hop over the rim, the drop-in at a new round).
///
/// World mapping (as in Table Kickabout): a 2D arena point `(x, y)` sits at `(x, height, y)` in 3D, so arena +y
/// (screen down in the old top-down view) is RealityKit +z, toward the camera. The camera stands on the +z side
/// looking down at the pan, so "up" on the stick is still "away from me" on the pan. One scene unit is one arena
/// unit (the pan's floor is `Bumper.panRadius`, 290, across its radius).
public enum BumperStage {
    // MARK: Pan geometry (scene units)

    /// Outer radius of the pan's rolled lip (the flare from the floor to the lip is 42 wide).
    public static let lipRadius: Double = Bumper.panRadius + 42
    /// Height of the lip's top above the pan's floor.
    public static let lipHeight: Double = 33
    /// Height of the safe cooking surface's top (the toys stand on it) above the pan's floor.
    public static let surfaceHeight: Double = 2.5
    /// Height of a toy model (skirt to the top of its rider's head, `BumperRider`: the tallest look) before
    /// `toyDrawScale`, and of the toy without its rider (skirt to the tub's rim).
    public static let toyHeight: Double = 46
    public static let tubHeight: Double = 17.3
    /// The toys are drawn this much larger than their collision circle (`Bumper.puckRadius`), so a toy in the
    /// middle of the full pan reads as a 32 pt silhouette on the smallest phone (see `framing` below). Kept small
    /// enough to stay honest: two toys touching overlap by under 4.5 scene units (about 2 pt) a side, which the
    /// bump squash hides. Physics never sees it.
    public static let toyDrawScale: Double = 1.2
    /// Height of the name tag's centre above the surface: its bottom edge (72 - 14 = 58) clear of the rider's head
    /// (46 x 1.2 = 55.2).
    public static let badgeHeight: Double = 72
    /// Height of the name tag, in scene units: about 17 pt on an SE at full framing, more as the camera closes in.
    public static let badgeSize: Double = 28
    /// Height of the hob's top plate below the pan's floor (where a toy lands after it hops out).
    public static let hobTop: Double = -20

    // MARK: Camera

    /// Elevation of the camera above the table, in degrees (the tabletop grammar allows 35-55).
    public static let elevationDegrees: Double = 55
    /// Vertical field of view, in degrees (38-45 allowed).
    public static let fieldOfViewDegrees: Double = 40

    /// The camera frames the live safe surface, not the whole pan: as the heat shrinks the middle it moves in,
    /// down to `closestFramedRadius`, and eases back out when a new round resets it.
    ///
    /// Arithmetic (vertical field of view 40 degrees, so k = (H / 2) / tan 20 = 515 pt per unit depth on a
    /// 667 x 375 landscape SE; the fit is set by the height, every landscape phone is wider than 1.6 : 1):
    /// - full pan (radius 290): distance 832. The near lip runs a few points off the bottom edge (it is not
    ///   playable). A toy in the middle is about 32 pt across (the 32 pt silhouette floor, so
    ///   the pan cannot grow further without the toys shrinking below it on an SE); at the far rim about 27 pt.
    /// - radius 240: distance 701, middle toy 38 pt.
    /// - radius 180 or less: distance 545, middle toy 50 pt, far-rim toy 42 pt.
    /// The distance is a straight line in the radius (75 + 2.61 r), which keeps the framed circle's on-screen
    /// height nearly constant; `BumperStageTests` checks it fits on every phone at every radius.
    public static let closestFramedRadius: Double = 180

    /// The radius the camera frames for a live safe-surface radius.
    public static func framedRadius(_ liveRadius: Double) -> Double {
        guard liveRadius.isFinite else { return Bumper.panRadius }
        return min(max(liveRadius, closestFramedRadius), Bumper.panRadius)
    }

    /// Distance from the camera to the point it looks at, framing `radius` (scene units).
    public static func distance(framing radius: Double) -> Double { 75 + 2.61 * framedRadius(radius) }

    /// The look-at point sits this far toward the camera from the pan's centre, so the near rim clears the
    /// bottom edge and the far one the top.
    public static func targetZ(framing radius: Double) -> Double { 0.08 * framedRadius(radius) }

    /// The full-pan framing (between rounds and at the start of each).
    public static var distance: Double { distance(framing: Bumper.panRadius) }
    public static var targetZ: Double { targetZ(framing: Bumper.panRadius) }

    /// The look-at point.
    public static var target: SIMD3<Double> { target(framing: Bumper.panRadius) }

    public static func target(framing radius: Double) -> SIMD3<Double> { SIMD3(0, 0, targetZ(framing: radius)) }

    /// The camera's position.
    public static var eye: SIMD3<Double> { eye(framing: Bumper.panRadius) }

    public static func eye(framing radius: Double) -> SIMD3<Double> {
        let e = elevationDegrees * .pi / 180
        let d = distance(framing: radius)
        return SIMD3(0, d * sin(e), targetZ(framing: radius) + d * cos(e))
    }

    /// The widest the full pan (lip to lip) may be on screen, as a share of the view's width, before the camera
    /// zooms out (`zoomOut`). Every landscape phone stays well under it (the pan is about 1.13 times the view's
    /// height across, and a phone is 1.78 or more times as wide as tall), so phones never zoom.
    public static let maxPanWidthShare: Double = 0.78

    /// How much the camera zooms out (1: not at all) so the pan keeps side rails on a squarer view.
    ///
    /// The field of view is vertical, so the pan's on-screen size follows the view's height: on a phone held
    /// sideways (1.78 to 2.2 : 1) that leaves 110 pt or more of rail either side for the stick and Bonk. An iPad
    /// is squarer (4:3 to about 1.5 : 1): at 4:3 the pan would still fit, but with rails of only 57 to 106 pt, so
    /// the thumbs' controls would sit over the pan's edge. Below `maxPanWidthShare` the field of view widens until
    /// the pan's width is that share of the view's width (about 10% at 4:3, about 1% at 1.45 : 1). Widening
    /// the field of view scales the whole picture down round the view's centre, so the framing's look (elevation,
    /// perspective, the camera moving in on the shrinking heat) is unchanged; everything is just a little smaller.
    public static func zoomOut(viewSize: Vec2) -> Double {
        guard viewSize.x > 0, viewSize.y > 0, viewSize.x.isFinite, viewSize.y.isFinite else { return 1 }
        let b = circleBounds(radius: lipRadius, low: 0, high: lipHeight, viewSize: viewSize, framing: Bumper.panRadius,
                             zoom: 1)
        let width = b.maxX - b.minX
        guard width.isFinite, width > 0 else { return 1 }
        return max(1, width / (maxPanWidthShare * viewSize.x))
    }

    /// The vertical field of view (degrees) for a view of `viewSize` points: `fieldOfViewDegrees`, widened on a
    /// view squarer than a phone's (`zoomOut`). Exactly `fieldOfViewDegrees` on every phone.
    public static func zoomedFieldOfViewDegrees(viewSize: Vec2) -> Double {
        let zoom = zoomOut(viewSize: viewSize)
        guard zoom > 1 else { return fieldOfViewDegrees }
        return 2 * atan(tan(fieldOfViewDegrees * .pi / 360) * zoom) * 180 / .pi
    }

    /// Where world point `p` lands on a view of `viewSize` points (origin top-left, y down), for the camera
    /// framing `radius`, with a vertical field of view (RealityKit's `.vertical` orientation) of
    /// `zoomedFieldOfViewDegrees(viewSize:)`. `zoom` overrides `zoomOut(viewSize:)` (worked out once per box by
    /// `circleBounds`). Nil behind the camera.
    public static func project(_ p: SIMD3<Double>, viewSize: Vec2,
                               framing radius: Double = Bumper.panRadius, zoom: Double? = nil) -> Vec2? {
        let eye = self.eye(framing: radius)
        var f = target(framing: radius) - eye
        f /= length(f)
        // Right = forward x up, then the camera's own up.
        var r = SIMD3<Double>(-f.z, 0, f.x)
        r /= length(r)
        let u = SIMD3<Double>(r.y * f.z - r.z * f.y, r.z * f.x - r.x * f.z, r.x * f.y - r.y * f.x)
        let d = p - eye
        let depth = dot(d, f)
        guard depth > 1e-6, viewSize.y > 0 else { return nil }
        let k = (viewSize.y / 2) / tan(fieldOfViewDegrees * .pi / 360) / (zoom ?? zoomOut(viewSize: viewSize))
        return Vec2(viewSize.x / 2 + dot(d, r) / depth * k, viewSize.y / 2 - dot(d, u) / depth * k)
    }

    /// The on-screen bounding box of a circle of `radius` round the pan's centre, between heights `low` and
    /// `high`, for the camera framing `framing` (and zoomed out as `zoomOut` says, unless `zoom` is given).
    public static func circleBounds(radius: Double, low: Double, high: Double, viewSize: Vec2,
                                    framing: Double = Bumper.panRadius, zoom: Double? = nil)
        -> (minX: Double, maxX: Double, minY: Double, maxY: Double) {
        let zoom = zoom ?? zoomOut(viewSize: viewSize)
        var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
        for k in 0..<72 {
            let a = Double(k) / 72 * 2 * .pi
            for h in [low, high] {
                guard let s = project(SIMD3(radius * cos(a), h, radius * sin(a)), viewSize: viewSize,
                                      framing: framing, zoom: zoom) else { continue }
                minX = min(minX, s.x); maxX = max(maxX, s.x)
                minY = min(minY, s.y); maxY = max(maxY, s.y)
            }
        }
        return (minX, maxX, minY, maxY)
    }

    /// The pan's on-screen bounding box (lip and floor all round) at the full-pan framing, in points.
    public static func panBounds(viewSize: Vec2) -> (minX: Double, maxX: Double, minY: Double, maxY: Double) {
        circleBounds(radius: lipRadius, low: 0, high: lipHeight, viewSize: viewSize)
    }

    /// The play area's on-screen box for the live safe radius `liveRadius`: the safe surface widened by a drawn
    /// toy standing on its rim, from the surface up to the top of the rider's head (or, `riders` false, the
    /// tub's rim).
    public static func playBounds(liveRadius: Double, viewSize: Vec2, riders: Bool = true)
        -> (minX: Double, maxX: Double, minY: Double, maxY: Double) {
        circleBounds(radius: liveRadius + Bumper.puckRadius * toyDrawScale, low: surfaceHeight,
                     high: surfaceHeight + (riders ? toyHeight : tubHeight) * toyDrawScale, viewSize: viewSize,
                     framing: liveRadius)
    }

    /// Landscape: the width of the narrower side rail between the screen edge and the pan's widest point, at the
    /// full-pan framing (the HUD lays out from it; the camera only moves in later in a round).
    public static func railWidth(viewSize: Vec2) -> Double {
        let b = panBounds(viewSize: viewSize)
        guard b.minX.isFinite else { return 0 }
        return max(0, min(b.minX, viewSize.x - b.maxX))
    }

    /// One step of the camera's ease toward the framing for `liveRadius`: critically damped, quicker on the way
    /// in (following the shrinking heat) than back out (a new round's reset). Frame-rate independent.
    public static func easedFraming(_ current: Double, toward liveRadius: Double, dt: Double) -> Double {
        let goal = framedRadius(liveRadius)
        guard current.isFinite else { return goal }
        let rate = goal < current ? 4.0 : 2.2
        return current + (goal - current) * (1 - exp(-rate * max(dt, 0)))
    }

    // MARK: Effect timer

    /// The timer ring round a toy with a pickup's effect: this many short bars lying on the surface in a circle,
    /// of radius `effectRingRadius` (just outside the drawn skirt and inside its contact shadow), seen by everyone.
    public static let effectRingSegments = 20
    public static let effectRingRadius: Double = 33

    /// How many of the ring's bars show for an effect with `share` (0...1) of its time left: all of them when it
    /// is fresh, one fewer each twentieth, none once it is over. A bar shows while any of its slice is left.
    public static func effectRingBars(share: Double?) -> Int {
        guard let share, share.isFinite, share > 0 else { return 0 }
        return min(effectRingSegments, Int((min(share, 1) * Double(effectRingSegments)).rounded(.up)))
    }

    // MARK: Motion

    /// How far to lift a toy tipped by `tilt` radians about its base's centre so the low edge of its skirt (drawn
    /// radius `Bumper.puckRadius * toyDrawScale`, widened by up to 6% by a squash) stays on the surface instead of
    /// dipping into it and the butter puddle lying on it.
    public static func tiltLift(_ tilt: Double) -> Double {
        guard tilt.isFinite else { return 0 }
        return Bumper.puckRadius * toyDrawScale * 1.06 * sin(min(abs(tilt), .pi / 2))
    }

    /// Squash on landing or on a bonk (docs/ART_DIRECTION.md 7, `land`): 80 ms down to 0.88 tall and 1.06 wide,
    /// then the `setDown` spring (response 0.42, damping 0.74) back to 1. `age` in seconds since the hit.
    public static func squash(age: Double) -> (horizontal: Double, vertical: Double) {
        guard age.isFinite, age >= 0 else { return (1, 1) }
        let down = 0.08
        let amount: Double
        if age < down {
            amount = age / down
        } else {
            let t = age - down
            let omega = 2 * Double.pi / 0.42, zeta = 0.74
            let damped = omega * (1 - zeta * zeta).squareRoot()
            amount = exp(-zeta * omega * t) * cos(damped * t)
        }
        return (1 + 0.06 * amount, 1 - 0.12 * amount)
    }

    /// How long a squash plays before the scene stops updating it.
    public static let squashDuration: Double = 0.7

    /// The knock-out hop: a toy that went over the edge springs up out of the hot pan, clears the lip and lands
    /// on the hob beyond it. `progress` is the snapshot's fall progress (0...1) and `radius` the toy's current
    /// distance from the pan's centre. Returns how much further out to draw it, its height above the safe surface,
    /// how far it has tipped (radians, away from the pan) and its scale (it shrinks away at the very end).
    public static func fallHop(progress: Double, radius: Double) -> (outward: Double, height: Double, tilt: Double,
                                                                       scale: Double) {
        let f = min(max(progress.isFinite ? progress : 0, 0), 1)
        let landing = lipRadius + 40
        let reach = max(0, landing - max(radius, 0))
        let outward = reach * smoothstep(0.05, 0.9, f)
        // A parabola from the surface, peaking about 50 up, down onto the hob at f = 1.
        let end = hobTop - surfaceHeight
        let a = 220.0, b = a - end
        let height = a * f - b * f * f
        let tilt = 1.9 * f
        let scale = f < 0.8 ? 1 : 1 - 0.65 * (f - 0.8) / 0.2
        return (outward, height, tilt, scale)
    }

    /// The drop-in at the start of a round: the toy is set down from `dropHeight` over `dropDuration` seconds
    /// (easing in, as if placed by a hand), then squashes as it lands. Height above the surface for `age`.
    public static let dropHeight: Double = 70
    public static let dropDuration: Double = 0.3

    public static func dropIn(age: Double) -> Double {
        guard age.isFinite else { return 0 }
        let t = min(max(age / dropDuration, 0), 1)
        return dropHeight * (1 - t * t)
    }

    // MARK: Helpers

    static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = min(max((x - e0) / max(e1 - e0, 1e-9), 0), 1)
        return t * t * (3 - 2 * t)
    }

    static func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }

    static func length(_ a: SIMD3<Double>) -> Double { dot(a, a).squareRoot() }
}
