import Foundation
import RealtimeKit

/// The view onto the table. The table is wider and taller than a phone screen, so the screen shows a window of
/// it centred near my own figure: a little ahead of where I aim or walk, held inside the table's edges (with a
/// thin strip of the wooden table beyond the cloth), and eased so it glides rather than jerks. Rivals off the
/// screen get a small marker on the screen's edge pointing their way.
///
/// The simulation never sees any of this: it is how one phone draws the shared table. Plain Swift (no SwiftUI)
/// so the maths is tested off the phone. Screen points have y down, the same way as table units.
public struct DuelCamera: Hashable, Sendable {
    /// The table area a screen shows, in table units squared: about 640 x 300 on a landscape phone. A bigger
    /// screen shows a little more of the table and draws everything larger.
    public static let viewArea: Double = 640 * 300
    /// Points per table unit, at most and at least.
    public static let scaleRange: ClosedRange<Double> = 0.6...3.2
    /// How far past the cloth's edge the view may go, in table units (the wooden table shows there).
    public static let edgeMargin: Double = 28
    /// How far ahead of my figure the view looks while I aim, and while I only walk (table units, at full push).
    public static let aimLead: Double = 90
    public static let moveLead: Double = 60
    /// How quickly the view catches up (per second; about 0.2 s to cover most of a gap).
    public static let stiffness: Double = 6
    /// A jump bigger than this (a new round, a teleport) is not eased: the view cuts.
    public static let cutDistance: Double = 360

    /// The table point at the screen's centre.
    public var center: Vec2
    /// Points per table unit.
    public var scale: Double

    public init(center: Vec2, scale: Double) {
        self.center = center
        self.scale = scale
    }

    /// Points per table unit for a `screen`-sized view.
    public static func scale(screen: Vec2) -> Double {
        guard screen.x > 0, screen.y > 0, screen.isFinite else { return 1 }
        let s = (screen.x * screen.y / viewArea).squareRoot()
        return min(max(s, scaleRange.lowerBound), scaleRange.upperBound)
    }

    /// The table units a `screen` shows at `scale`.
    public static func visible(screen: Vec2, scale: Double) -> Vec2 {
        scale > 0 ? screen / scale : .zero
    }

    /// Where the view would like to be: my figure plus a lead toward my aim (while I aim) or my walk.
    /// `move` is the stick (length 0...1); `aim` a unit vector or nil.
    public static func lookAhead(focus: Vec2, move: Vec2, aim: Vec2?) -> Vec2 {
        if let aim, aim.lengthSquared > 1e-9, aim.isFinite { return focus + aim.normalized * aimLead }
        guard move.isFinite else { return focus }
        return focus + move.clamped(length: 1) * moveLead
    }

    /// `center` held so the view never shows more than `margin` beyond the table's edges; on an axis where the
    /// view is wider than the table plus both margins, the table is centred instead.
    public static func clamped(_ center: Vec2, visible: Vec2, arena: Vec2, margin: Double = edgeMargin) -> Vec2 {
        func axis(_ c: Double, _ view: Double, _ size: Double) -> Double {
            guard c.isFinite else { return size / 2 }
            let lo = view / 2 - margin, hi = size - view / 2 + margin
            return lo >= hi ? size / 2 : min(max(c, lo), hi)
        }
        return Vec2(axis(center.x, visible.x, arena.x), axis(center.y, visible.y, arena.y))
    }

    /// One frame of easing from `current` toward `target` over `dt` seconds (frame-rate independent). A big jump
    /// cuts straight there.
    public static func followed(_ current: Vec2, toward target: Vec2, dt: Double) -> Vec2 {
        guard current.isFinite, current.distance(to: target) <= cutDistance else { return target }
        let k = 1 - exp(-stiffness * max(0, min(dt, 0.25)))
        return current + (target - current) * k
    }

    /// The next camera for a frame: ease toward the look-ahead point, then hold it inside the table.
    public static func next(from current: Vec2?, focus: Vec2, move: Vec2, aim: Vec2?, screen: Vec2, arena: Vec2,
                            dt: Double) -> DuelCamera {
        let s = scale(screen: screen)
        let view = visible(screen: screen, scale: s)
        let goal = clamped(lookAhead(focus: focus, move: move, aim: aim), visible: view, arena: arena)
        let eased = current.map { followed($0, toward: goal, dt: dt) } ?? goal
        return DuelCamera(center: clamped(eased, visible: view, arena: arena), scale: s)
    }

    /// Where table point `p` is drawn on a `screen`-sized view.
    public func toScreen(_ p: Vec2, screen: Vec2) -> Vec2 { (p - center) * scale + screen / 2 }

    /// The table point under screen point `s`.
    public func toWorld(_ s: Vec2, screen: Vec2) -> Vec2 { (s - screen / 2) / max(scale, 1e-9) + center }

    /// The table area on screen (with `pad` table units added round it).
    public func visibleRect(screen: Vec2, pad: Double = 0) -> AABB {
        let half = Self.visible(screen: screen, scale: scale) / 2
        return AABB(min: center - half - Vec2(pad, pad), max: center + half + Vec2(pad, pad))
    }

    /// For a figure drawn at screen point `p`: nil while it is on screen (`slack` points past the edge still
    /// counts, so a figure half off the edge gets no marker), else where its edge marker goes, `inset` points
    /// inside the screen's edge on the line from the screen's centre toward it, and that line's angle.
    public static func edgeMarker(screenPoint p: Vec2, screen: Vec2, inset: Double,
                                  slack: Double = 0) -> (position: Vec2, angle: Double)? {
        guard p.isFinite, screen.x > 0, screen.y > 0 else { return nil }
        if p.x >= -slack && p.y >= -slack && p.x <= screen.x + slack && p.y <= screen.y + slack { return nil }
        let c = screen / 2
        let d = p - c
        let hx = max(screen.x / 2 - inset, 1), hy = max(screen.y / 2 - inset, 1)
        let tx = abs(d.x) > 1e-9 ? hx / abs(d.x) : .infinity
        let ty = abs(d.y) > 1e-9 ? hy / abs(d.y) : .infinity
        let t = min(tx, ty, 1)
        return (c + d * t, d.angle)
    }
}

/// Paint left on the tablecloth where peas burst: a phone-side memory of recent hits (nothing on the wire). New
/// pops in a snapshot become stains in the colour of the pea that made them; stains fade out after a while and
/// only the newest `cap` are kept, so drawing them stays cheap. They clear when a new round starts.
public struct DuelStains: Sendable, Equatable {
    public struct Stain: Sendable, Equatable {
        public var position: Vec2
        /// Seat whose pea made it (nil: unknown, drawn pea green).
        public var seat: Int?
        /// Radius in table units.
        public var size: Double
        /// Local time it landed.
        public var born: Double
        /// Shape variety.
        public var seed: Int
    }

    /// Most stains kept.
    public static let cap = 40
    /// Seconds a stain stays, the last `fade` of them fading out.
    public static let life: Double = 14
    public static let fade: Double = 4

    public private(set) var items: [Stain] = []
    private var round = -1
    private var lastPops: [PerkDuel.Mark] = []
    private var serial = 0

    public init() {}

    /// Size of the stain a pop leaves (nil: it leaves none).
    static func size(popKind: Int) -> Double? {
        switch PerkDuel.PopKind(rawValue: popKind) {
        case .hit: return 8
        case .wall: return 5
        case .splash: return 16
        case .knockout: return 20
        default: return nil
        }
    }

    /// Takes in a snapshot that arrived at local time `time`; `previous` is the one before it (for the peas'
    /// owners).
    public mutating func absorb(_ view: PerkDuel.PublicView, previous: PerkDuel.PublicView?, at time: Double) {
        if view.round != round {
            items.removeAll()
            lastPops = []
            round = view.round
        }
        for pop in view.pops where !lastPops.contains(pop) {
            guard let size = Self.size(popKind: pop.kind) else { continue }
            serial += 1
            items.append(Stain(position: pop.position, seat: owner(of: pop, view: view, previous: previous),
                               size: size, born: time, seed: serial &* 7919 &+ Int(pop.x) &* 31 &+ Int(pop.y)))
        }
        lastPops = view.pops
        prune(at: time)
    }

    /// Drops faded stains and keeps the newest `cap`.
    public mutating func prune(at time: Double) {
        items.removeAll { time - $0.born >= Self.life }
        if items.count > Self.cap { items.removeFirst(items.count - Self.cap) }
    }

    /// 0...1: full while fresh, fading to 0 over the last `fade` seconds.
    public static func opacity(_ stain: Stain, at time: Double) -> Double {
        let left = Self.life - (time - stain.born)
        return min(max(left / Self.fade, 0), 1)
    }

    /// The seat whose pea burst at `pop`: the nearest pea in the previous snapshot (a knockout takes the
    /// knocked-out figure's colour instead).
    private func owner(of pop: PerkDuel.Mark, view: PerkDuel.PublicView, previous: PerkDuel.PublicView?) -> Int? {
        if pop.kind == PerkDuel.PopKind.knockout.rawValue {
            let near = zip(view.fighters, view.seatList).min {
                $0.0.position.distanceSquared(to: pop.position) < $1.0.position.distanceSquared(to: pop.position)
            }
            guard let near, near.0.position.distance(to: pop.position) < 30 else { return nil }
            return near.1
        }
        let shots = (previous?.shots ?? []) + view.shots
        let near = shots.min { $0.position.distanceSquared(to: pop.position) < $1.position.distanceSquared(to: pop.position) }
        guard let near, near.position.distance(to: pop.position) < 40 else { return nil }
        return near.owner
    }
}
