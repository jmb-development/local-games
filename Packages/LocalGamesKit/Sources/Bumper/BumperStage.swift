import Foundation
import GameCore
import RealtimeKit

/// The 3D stage's numbers, kept free of RealityKit so they are unit-tested: where the tabletop camera sits,
/// how the pan projects onto a phone in landscape, and the little motion curves the scene plays (the land squash,
/// the knock-out hop over the rim, the drop-in at a new round).
///
/// World mapping (as in Table Kickabout): a 2D arena point `(x, y)` sits at `(x, height, y)` in 3D, so arena +y
/// (screen down in the old top-down view) is RealityKit +z, toward the camera. The camera stands on the +z side
/// looking down at the pan, so "up" on the stick is still "away from me" on the pan. One scene unit is one arena
/// unit (the pan's floor is `Bumper.panRadius` across its radius).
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
    /// The toys are drawn this much larger than their collision circle (`Bumper.puckRadius`), so a toy in a round's
    /// line-up reads as a 32 pt silhouette on the smallest phone (see `Shot` below). Kept small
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

    /// The camera frames a circle on the pan (`Shot`): the toys still in play, never more than the live safe
    /// surface. So it moves in as the heat shrinks the middle, down to `closestFramedRadius`, and eases back out
    /// when a new round resets it.
    ///
    /// Arithmetic (vertical field of view 40 degrees, so k = (H / 2) / tan 20 = 515 pt per unit depth on a
    /// 667 x 375 landscape SE; the fit is set by the height, every landscape phone is wider than 1.6 : 1):
    /// - full pan (radius 340, toys spread right across it): distance 962. The near lip runs a few points off the
    ///   bottom edge (it is not playable). A toy in the middle is about 28 pt across.
    /// - a round's line-up (radius 282): distance 811, middle toy 33 pt.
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

    /// What the camera frames: a circle on the pan. The picture is the one of a circle of that radius in the middle
    /// of the pan, moved over with the camera: everything below that takes a `framing` radius holds for it, measured
    /// from `center`.
    public struct Shot: Sendable, Equatable {
        public var center: Vec2
        public var radius: Double

        public init(center: Vec2 = .zero, radius: Double = Bumper.panRadius) {
            self.center = center
            self.radius = radius
        }

        /// The whole live safe surface, from the middle.
        public static func whole(liveRadius: Double) -> Shot { Shot(radius: framedRadius(liveRadius)) }

        /// Whether every one of `points` is in the framed circle: a toy up to its rim is fully on screen.
        public func contains(_ points: [Vec2]) -> Bool {
            points.allSatisfy { $0.distance(to: center) <= radius + 1e-6 }
        }

        /// Whether a toy at every one of `points` is on screen. Every screen this is played on is wider than the
        /// framed circle, so that reaches further to the sides (`sideReach`).
        public func shows(_ points: [Vec2]) -> Bool {
            points.allSatisfy { p in
                let d = p - center
                return Vec2(d.x / BumperStage.sideReach, d.y).length <= radius + 1e-6
            }
        }
    }

    /// Room kept between a toy and the framed circle's edge: about a third of a second at top speed.
    public static let shotRoom: Double = 95
    /// The closest the camera comes to the toys while the pan is larger than this. (A pan smaller than it is framed
    /// whole.)
    public static let closestShotRadius: Double = 230

    /// How many framed radii to either side of the middle of the picture a toy still shows in full, on the squarest
    /// iPad as on a phone.
    public static let sideReach: Double = 1.2
    /// How far past the live safe surface's framing the closest shot may look, so toys near the rim need not pull it
    /// out. Less as the shot widens: the whole pan is framed from its middle.
    public static let shotOverlook: Double = 40
    /// Toys are also kept in the picture where they will be this much later (seconds), as they are moving now: the
    /// camera sets off with a hard hit, and the rim shows in front of whoever is sliding toward it.
    public static let shotLead: Double = 0.6

    /// The shot that holds `points` (the toys in play, the pickup) with `shotRoom` round them, looking no more than
    /// `shotOverlook` past the live safe surface's framing: the tightest one between `closestShotRadius` and the whole of it. Toys right
    /// across the pan are framed whole; no points, the same.
    public static func shot(holding points: [Vec2], liveRadius: Double) -> Shot {
        let whole = Shot.whole(liveRadius: liveRadius)
        // A toy over the edge is on its way out: held at the rim.
        let live = min(whole.radius, liveRadius.isFinite ? max(liveRadius, 0) : whole.radius)
        let held = points.filter(\.isFinite).map { $0.clamped(length: live) }
        guard let first = held.first else { return whole }
        var low = first, high = first
        for p in held {
            low = Vec2(min(low.x, p.x), min(low.y, p.y))
            high = Vec2(max(high.x, p.x), max(high.y, p.y))
        }
        let middle = (low + high) / 2
        // A wider shot has less room to sit off the middle, so its centre moves back as it grows: the first radius
        // (in small steps) that holds everyone. The whole pan always does.
        var radius = min(closestShotRadius, whole.radius)
        while radius < whole.radius {
            let past = shotOverlook * (whole.radius - radius) / max(whole.radius - closestShotRadius, 1)
            let center = middle.clamped(length: whole.radius - radius + past)
            // Room is not needed past the rim: nobody plays there.
            let need = held.map { p in
                p.distance(to: center) + min(shotRoom, max(live - p.length, 0) + 12)
            }.max() ?? 0
            if need <= radius { return Shot(center: center, radius: radius) }
            radius += 4
        }
        return whole
    }

    /// The spots the camera keeps in the picture for `pucks`: where each is and where it is heading (`shotLead`).
    public static func spots(for pucks: [Bumper.PuckView]) -> [Vec2] {
        pucks.filter { $0.status != .out }.flatMap { p in
            p.status == .falling ? [p.position] : [p.position, p.position + p.velocity * shotLead]
        }
    }

    /// The shot of a round's winner: beside the round-over card (which stands in the middle of the screen, up to 320 pt
    /// wide), on the `side` (-1 left, 1 right) they won on: chosen once (`winnerSide`), because they coast on.
    public static func shot(ofWinner at: Vec2, side: Double, liveRadius: Double) -> Shot {
        let radius = min(closestShotRadius, framedRadius(liveRadius))
        return Shot(center: Vec2(at.x - side * 1.19 * radius, at.y), radius: radius)
    }

    /// The side of the card a winner at `at` stands on: the side of the pan they are on.
    public static func winnerSide(_ at: Vec2) -> Double { at.x < 0 ? -1 : 1 }

    /// Eases the camera from shot to shot: a slow follow (critically damped, no overshoot), out faster than in, so a
    /// toy running for the edge is never cut off and the picture does not pump as they circle each other.
    public struct ShotFollow: Sendable, Equatable {
        public private(set) var shot: Shot
        private var centerSpeed = Vec2.zero
        private var radiusSpeed = 0.0
        /// The radius it is easing to: out at once, in at `closing`.
        private var aim: Double

        public static let centerTime = 0.5
        public static let outTime = 0.25
        public static let inTime = 0.9
        /// The camera comes closer no faster than this (units of radius per second), so it stays back while toys part
        /// and meet again...
        public static let closing = 25.0
        /// ...but goes straight in on a round's winner.
        public static let closingOnWinner = 250.0
        /// The fastest it hurries (units per second) after a toy that is about to leave the picture.
        public static let hurry = 700.0

        public init(_ shot: Shot = Shot()) {
            self.shot = shot
            aim = shot.radius
        }

        /// One frame toward `goal`. `mustHold`: toys that have to be on screen now, however fast they were hit; the
        /// camera hurries as far along the way as that takes.
        public mutating func step(toward goal: Shot, mustHold points: [Vec2] = [], closing: Double = Self.closing,
                                  dt: Double) {
            guard goal.center.isFinite, goal.radius.isFinite else { return }
            shot.center = SmoothFollow.smoothDamp(current: shot.center, target: goal.center, velocity: &centerSpeed,
                                                  smoothTime: Self.centerTime, dt: dt)
            aim = max(goal.radius, aim - closing * max(dt, 0))
            shot.radius = SmoothFollow.smoothDamp(current: shot.radius, target: aim, velocity: &radiusSpeed,
                                                  smoothTime: aim > shot.radius ? Self.outTime : Self.inTime, dt: dt)
            guard dt > 0, !points.isEmpty, !shot.shows(points), goal.shows(points) else { return }
            // Between here and a shot that holds them all there is a first one that does.
            let from = shot
            var low = 0.0, high = 1.0
            for _ in 0..<12 {
                let t = (low + high) / 2
                let s = Self.between(from, goal, t)
                if s.shows(points) { high = t } else { low = t }
            }
            let needed = Self.between(from, goal, high)
            let far = max(needed.center.distance(to: from.center), abs(needed.radius - from.radius))
            shot = Self.between(from, needed, min(1, Self.hurry * dt / max(far, 1e-9)))
            // It keeps that speed, so the next frame carries on instead of starting over.
            centerSpeed += (shot.center - from.center) / dt
            radiusSpeed += (shot.radius - from.radius) / dt
        }

        private static func between(_ a: Shot, _ b: Shot, _ t: Double) -> Shot {
            Shot(center: a.center + (b.center - a.center) * t, radius: a.radius + (b.radius - a.radius) * t)
        }
    }

    /// Distance from the camera to the point it looks at, framing `radius` (scene units).
    public static func distance(framing radius: Double) -> Double { 75 + 2.61 * framedRadius(radius) }

    /// The look-at point sits this far toward the camera from the pan's centre, so the near rim clears the
    /// bottom edge and the far one the top.
    public static func targetZ(framing radius: Double) -> Double { 0.08 * framedRadius(radius) }

    /// The full-pan framing (between rounds and at the start of each).
    public static var distance: Double { distance(framing: Bumper.panRadius) }
    public static var targetZ: Double { targetZ(framing: Bumper.panRadius) }

    /// The look-at point and the camera's position for a shot.
    public static func target(for shot: Shot) -> SIMD3<Double> {
        target(framing: shot.radius) + SIMD3(shot.center.x, 0, shot.center.y)
    }

    public static func eye(for shot: Shot) -> SIMD3<Double> {
        eye(framing: shot.radius) + SIMD3(shot.center.x, 0, shot.center.y)
    }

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

    // MARK: Name tags

    /// Something this high up hides the pan this much further away, per unit of height (the camera looks down at
    /// `elevationDegrees`).
    private static let hiddenPerHeight: Double = 1 / tan(elevationDegrees * .pi / 180)

    /// Whether the name tag (`width` scene units wide) over a toy at `toy` hides a toy standing at `other`, seen from
    /// the camera: then it is drawn faint, so two toys in a clash both show. A tag that is faint already (`wasHiding`)
    /// stays so until the other is clear of it, so it never flickers.
    public static func tagHides(toy: Vec2, width: Double, other: Vec2, wasHiding: Bool = false) -> Bool {
        let slack: Double = wasHiding ? 10 : 0
        let across = abs(other.x - toy.x), beyond = toy.y - other.y
        let half = Bumper.puckRadius * toyDrawScale
        // What each hides of the pan, as distances beyond the tag's own toy: the tag, and the other toy from its near
        // skirt up to its rider's head.
        let tag = ((badgeHeight - badgeSize / 2) * hiddenPerHeight - slack)
            ... ((badgeHeight + badgeSize / 2) * hiddenPerHeight + slack)
        let body = (beyond - half * 0.6)...(beyond + toyHeight * toyDrawScale * hiddenPerHeight)
        return across < width / 2 + half * 0.6 + slack && tag.overlaps(body)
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
    /// then the `setDown` spring (response 0.42, damping 0.74) back to 1. `age` in seconds since the hit; `strength`
    /// scales it (`hitStrength`).
    public static func squash(age: Double, strength: Double = 1) -> (horizontal: Double, vertical: Double) {
        guard age.isFinite, age >= 0 else { return (1, 1) }
        let down = 0.08
        var amount: Double
        if age < down {
            amount = age / down
        } else {
            let t = age - down
            let omega = 2 * Double.pi / 0.42, zeta = 0.74
            let damped = omega * (1 - zeta * zeta).squareRoot()
            amount = exp(-zeta * omega * t) * cos(damped * t)
        }
        amount *= strength
        return (1 + 0.06 * amount, 1 - 0.12 * amount)
    }

    /// How strongly a hit shows (its squash, its ring, the nudge of the camera) for a toy thrown at `speed` units a
    /// second: half for a nudge, 1 for two toys meeting at a run, up to 1.8 for a full Bonk.
    public static func hitStrength(speed: Double) -> Double {
        guard speed.isFinite else { return 1 }
        return min(max(speed / 400, 0.5), 1.8)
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
