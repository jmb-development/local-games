import Foundation
import GameCore
import RealtimeKit

/// A flying item (host only): a Cork Shot bouncing along the road, or a Syrup Storm falling on its target.
public struct RaceShot: Codable, Hashable, Sendable {
    public enum Kind: Int, Codable, Sendable, Hashable {
        case cork = 0, syrup = 1
    }

    public var kind: Kind
    /// Seat of the kart that fired it.
    public var owner: Int
    /// Steps since it was fired.
    public var age: Int = 0
    /// Cork: centreline distance, sideways offset and speed along the road.
    public var distance: Double = 0
    public var lateral: Double = 0
    public var speed: Double = 0
    /// Syrup: the seat it is falling on.
    public var target: Int?
    public var position: Vec2
    public var heading: Double = 0
}

/// A marble lying on the road (host only).
public struct RaceTrap: Codable, Hashable, Sendable {
    public var position: Vec2
    /// Seat of the kart that dropped it.
    public var owner: Int
    public var age: Int = 0
}

/// An item hit (host only), kept for a moment so every phone can announce it ("Ava corked Ben").
public struct RaceHit: Codable, Hashable, Sendable {
    /// What did the hitting.
    public enum Kind: Int, Codable, Sendable, Hashable {
        case cork = 0, syrup = 1, marble = 2, rocket = 3
    }

    /// Increases through the match.
    public var id: Int
    /// Seat of the kart that fired the item, dropped the marble or drove the rocket.
    public var by: Int?
    public var victim: PlayerID
    public var kind: Kind
    /// A Jelly Shield took it.
    public var blocked: Bool = false
    /// `raceSteps` when it happened.
    public var step: Int
}

extension Racing {
    /// The announcement for a hit, by name ("Ava corked Ben", "Ben hit Ava's marble"). `name` gives a player's
    /// display name; anyone it doesn't know is "Someone".
    public static func hitText(_ hit: HitView, name: (PlayerID) -> String?) -> String {
        let victim = name(hit.to) ?? "Someone"
        guard let by = hit.by else {
            return hit.wasBlocked ? "\(victim)'s shield took a hit" : "\(victim) got hit"
        }
        let shooter = name(by) ?? "Someone"
        let what: String
        switch hit.hitKind {
        case .cork?: what = "cork"
        case .syrup?: what = "syrup"
        case .marble?: what = "marble"
        case .rocket?: what = "rocket"
        case nil: what = "item"
        }
        if by == hit.to {
            if hit.wasBlocked { return "\(victim)'s shield stopped their own \(what)" }
            return hit.hitKind == .marble ? "\(victim) hit their own marble" : "\(victim) got caught by their own \(what)"
        }
        if hit.wasBlocked { return "\(victim)'s shield stopped \(shooter)'s \(what)" }
        switch hit.hitKind {
        case .cork?: return "\(shooter) corked \(victim)"
        case .syrup?: return "\(shooter) syruped \(victim)"
        case .marble?: return "\(victim) hit \(shooter)'s marble"
        case .rocket?: return "\(shooter) rocketed into \(victim)"
        case nil: return "\(shooter) hit \(victim)"
        }
    }
}

/// The host's item rules: boxes, picking up, using, and everything that flies or lies on the road. All of it runs
/// inside `RaceSimulation.step`, iterating arrays in seat order, so it is as deterministic as the driving.
enum RaceItems {
    /// Jelly Shield length (8 s).
    static let shieldSteps = 240
    /// Cork: speed on top of the firing kart's, how fast it curves toward its target, how far it looks ahead for
    /// one, and how long it flies.
    static let corkSpeed: Double = 380
    static let corkHoming: Double = 240
    static let corkSight: Double = 650
    static let corkLife = 90
    /// The firing kart can't be hit by its own cork for this long (it is behind it anyway).
    static let corkOwnerGrace = 20
    /// Syrup takes this long to fall (the target sees it coming and can shield).
    static let syrupFallSteps = 36
    /// Marbles last this long, and the kart that dropped one is safe from it for a second.
    static let trapLife = 900
    static let trapOwnerGrace = 30
    /// At most this many marbles on the road at once (the oldest roll away). Kept at 8 so a busy snapshot fits the
    /// 2 KB channel.
    static let maxTraps = 8
    /// A Marble Drop: this many marbles, fanned across the road this far apart.
    static let marblesPerDrop = 3
    static let marbleSpread: Double = 22
    /// Syrup splashes every other kart this close to where it lands, too.
    static let syrupSplash: Double = 60
    /// Hit reach of corks and marbles (from a kart's centre).
    /// Kept at its old size when karts got smaller, so items hit as often as before.
    static let hitReach: Double = 19

    static func step(_ s: inout Racing.State, course: RaceCourse, effects: inout [GameEffect]) {
        for i in s.racers.indices where s.racers[i].shield > 0 { s.racers[i].shield -= 1 }
        guard s.itemsOn else {
            for i in s.racers.indices { s.racers[i].wantsItem = false }
            return
        }
        pickUp(&s, course: course, effects: &effects)
        use(&s, course: course, effects: &effects)
        moveShots(&s, track: course.track, effects: &effects)
        checkTraps(&s, effects: &effects)
    }

    // MARK: Boxes

    static func pickUp(_ s: inout Racing.State, course: RaceCourse, effects: inout [GameEffect]) {
        if s.boxes.count != course.boxes.count { s.boxes = Array(repeating: 0, count: course.boxes.count) }
        for b in s.boxes.indices where s.boxes[b] > 0 { s.boxes[b] -= 1 }
        for i in s.racers.indices where s.racers[i].collides && !s.racers[i].isAboveBoxes {
            let p = s.racers[i].car.position
            for b in course.boxes.indices where s.boxes[b] == 0 {
                guard course.boxes[b].center.distanceSquared(to: p) < ItemBoxSpot.reach * ItemBoxSpot.reach else {
                    continue
                }
                s.boxes[b] = RaceCourse.boxRespawnSteps
                guard s.racers[i].item == nil else { continue }
                let (place, cars) = racingPlace(of: i, in: s)
                s.racers[i].item = roll(place: place, cars: cars, rng: &s.rng)
                effects.append(.haptic(.light, players: [s.racers[i].id]))
            }
        }
    }

    /// Place among the karts still racing (finished karts don't count) and how many there are.
    static func racingPlace(of i: Int, in s: Racing.State) -> (place: Int, cars: Int) {
        let me = s.racers[i]
        var ahead = 0, cars = 0
        for r in s.racers where r.collides {
            cars += 1
            if r.id != me.id && Racing.raceOrder(r, me) { ahead += 1 }
        }
        return (ahead + 1, max(cars, 1))
    }

    /// A random item for a kart in `place` of `cars`, weighted by `RaceItem.odds`.
    static func roll(place: Int, cars: Int, rng: inout GameRNG) -> RaceItem {
        let odds = RaceItem.odds(place: place, of: cars)
        let total = odds.reduce(0) { $0 + $1.weight }
        var x = Int.random(in: 0..<max(total, 1), using: &rng)
        for (item, weight) in odds {
            if x < weight { return item }
            x -= weight
        }
        return .pepperPuff
    }

    // MARK: Using items

    static func use(_ s: inout Racing.State, course: RaceCourse, effects: inout [GameEffect]) {
        for i in s.racers.indices where s.racers[i].wantsItem {
            s.racers[i].wantsItem = false
            guard s.racers[i].collides, s.racers[i].kart.fall == 0, let item = s.racers[i].item else { continue }
            s.racers[i].item = nil
            var r = s.racers[i]
            switch item {
            case .pepperPuff:
                r.kart.boost = max(r.kart.boost, RaceKart.pepperBoostSteps)
            case .jellyShield:
                r.shield = shieldSteps
            case .toasterRocket:
                r.kart.rocket = RaceKart.rocketSteps
                r.kart.spin = 0
                r.kart.sticky = 0
            case .marbleDrop:
                // Laid across the road behind the kart, all on the road even when the kart hugs an edge.
                let track = course.track
                let spot = r.car.position - r.car.forward * 27
                let proj = RacePhysics.project(spot, track: track, segment: r.segment)
                let edge = track.halfWidth - 8
                let middle = min(max(signedLateral(spot, proj: proj, track: track), -edge + marbleSpread),
                                 edge - marbleSpread)
                for k in 0..<marblesPerDrop {
                    let across = Double(k) - Double(marblesPerDrop - 1) / 2
                    // The outer ones sit a little further back, so the three read as a fan.
                    let back = abs(across) * 6
                    let pose = track.pose(atDistance: proj.distanceAlong - back,
                                          lateralOffset: min(max(middle + across * marbleSpread, -edge), edge))
                    s.traps.append(RaceTrap(position: pose.position, owner: r.seat))
                }
                if s.traps.count > maxTraps { s.traps.removeFirst(s.traps.count - maxTraps) }
            case .corkShot:
                let track = course.track
                let proj = RacePhysics.project(r.car.position, track: track, segment: r.segment)
                let lateral = signedLateral(r.car.position, proj: proj, track: track)
                let distance = proj.distanceAlong + 24
                let pose = track.pose(atDistance: distance, lateralOffset: lateral)
                s.shots.append(RaceShot(kind: .cork, owner: r.seat, distance: distance, lateral: lateral,
                                        speed: max(r.car.speed, 0) + corkSpeed, position: pose.position,
                                        heading: pose.heading))
            case .syrupStorm:
                if let t = leaderTarget(for: i, in: s) {
                    s.shots.append(RaceShot(kind: .syrup, owner: r.seat, target: s.racers[t].seat,
                                            position: s.racers[t].car.position))
                    effects.append(.haptic(.warning, players: [s.racers[t].id]))
                }
            }
            s.racers[i] = r
            effects.append(.haptic(.light, players: [r.id]))
        }
    }

    /// The kart a Syrup Storm from kart `i` falls on: the leader among karts still racing, or second place when
    /// `i` is leading.
    static func leaderTarget(for i: Int, in s: Racing.State) -> Int? {
        var order = s.racers.indices.filter { s.racers[$0].collides }
        order.sort { Racing.raceOrder(s.racers[$0], s.racers[$1]) }
        return order.first { $0 != i }
    }

    /// Signed distance of `p` from the centreline (positive = right of travel).
    static func signedLateral(_ p: Vec2, proj: PathProjection, track: Track) -> Double {
        let dir = track.direction(atDistance: proj.distanceAlong)
        return dir.cross(p - proj.point) >= 0 ? proj.distance : -proj.distance
    }

    // MARK: Flying and lying

    static func moveShots(_ s: inout Racing.State, track: Track, effects: inout [GameEffect]) {
        guard !s.shots.isEmpty else { return }
        let length = track.length
        var kept: [RaceShot] = []
        kept.reserveCapacity(s.shots.count)
        shots: for var shot in s.shots {
            shot.age += 1
            switch shot.kind {
            case .syrup:
                guard let t = s.racers.firstIndex(where: { $0.seat == shot.target }), s.racers[t].collides else {
                    continue shots
                }
                shot.position = s.racers[t].car.position
                if shot.age >= syrupFallSteps {
                    let centre = s.racers[t].car.position
                    hit(t, in: &s, sticky: true, by: shot.owner, kind: .syrup, effects: &effects)
                    for j in s.racers.indices where j != t && s.racers[j].seat != shot.owner && s.racers[j].collides
                        && !s.racers[j].isAirborne
                        && s.racers[j].car.position.distanceSquared(to: centre) < syrupSplash * syrupSplash {
                        hit(j, in: &s, sticky: true, by: shot.owner, kind: .syrup, effects: &effects)
                    }
                    continue shots
                }
            case .cork:
                guard shot.age <= corkLife else { continue shots }
                shot.distance += shot.speed * Racing.dt
                // Curve toward the nearest kart ahead within sight.
                var best: (gap: Double, lateral: Double)?
                for r in s.racers where r.collides && r.seat != shot.owner {
                    var gap = (r.progress * length - shot.distance).truncatingRemainder(dividingBy: length)
                    if gap < 0 { gap += length }
                    guard gap < corkSight, gap < best?.gap ?? .infinity else { continue }
                    let proj = RacePhysics.project(r.car.position, track: track, segment: r.segment)
                    best = (gap, signedLateral(r.car.position, proj: proj, track: track))
                }
                if let best {
                    let turn = corkHoming * Racing.dt
                    shot.lateral += min(max(best.lateral - shot.lateral, -turn), turn)
                }
                let edge = track.halfWidth - 8
                shot.lateral = min(max(shot.lateral, -edge), edge)
                let pose = track.pose(atDistance: shot.distance, lateralOffset: shot.lateral)
                shot.position = pose.position
                shot.heading = pose.heading
                // A cork knocks a marble off the road (both are gone).
                if let t = s.traps.firstIndex(where: { $0.position.distanceSquared(to: shot.position) < 16 * 16 }) {
                    s.traps.remove(at: t)
                    continue shots
                }
                for i in s.racers.indices where s.racers[i].collides && !s.racers[i].isAirborne {
                    guard s.racers[i].seat != shot.owner || shot.age > corkOwnerGrace,
                          s.racers[i].car.position.distanceSquared(to: shot.position) < hitReach * hitReach else {
                        continue
                    }
                    hit(i, in: &s, by: shot.owner, kind: .cork, effects: &effects)
                    continue shots
                }
            }
            kept.append(shot)
        }
        s.shots = kept
    }

    /// A kart that hits a marble scatters the rest of that drop: every other marble this close to it rolls away
    /// too, so one fan costs one hit (a Jelly Shield is not popped and then spun through by the next marble).
    static let marbleScatter: Double = marbleSpread * 2 + hitReach

    static func checkTraps(_ s: inout Racing.State, effects: inout [GameEffect]) {
        guard !s.traps.isEmpty else { return }
        var kept: [RaceTrap] = []
        var struck: [Vec2] = []
        var hitKarts = Set<Int>()
        traps: for var trap in s.traps {
            trap.age += 1
            guard trap.age <= trapLife else { continue }
            for i in s.racers.indices where s.racers[i].collides && !s.racers[i].isAirborne && !hitKarts.contains(i) {
                guard s.racers[i].seat != trap.owner || trap.age > trapOwnerGrace,
                      s.racers[i].car.position.distanceSquared(to: trap.position) < hitReach * hitReach else { continue }
                hit(i, in: &s, by: trap.owner, kind: .marble, effects: &effects)
                hitKarts.insert(i)
                struck.append(s.racers[i].car.position)
                continue traps
            }
            kept.append(trap)
        }
        if !struck.isEmpty {
            kept.removeAll { trap in
                struck.contains { $0.distanceSquared(to: trap.position) < marbleScatter * marbleScatter }
            }
        }
        s.traps = kept
    }

    /// Most hit events kept at once.
    static let maxHitEvents = 6

    /// Kart `i` is hit by the item `kind` from the kart in seat `shooter`: a shield pops instead, a Toaster
    /// Rocket shrugs it off; otherwise it spins out (or, for syrup, slows right down for a moment). Hits and
    /// popped shields are recorded for the "who hit whom" announcement. Returns true when the kart was slowed.
    @discardableResult
    static func hit(_ i: Int, in s: inout Racing.State, sticky: Bool = false, by shooter: Int? = nil,
                    kind: RaceHit.Kind? = nil, effects: inout [GameEffect]) -> Bool {
        guard s.racers.indices.contains(i), s.racers[i].collides, s.racers[i].kart.rocket == 0,
              s.racers[i].kart.fall == 0 else { return false }
        let blocked = s.racers[i].shield > 0
        if let kind {
            s.hits.append(RaceHit(id: s.nextHit, by: shooter, victim: s.racers[i].id, kind: kind, blocked: blocked,
                                  step: s.raceSteps))
            s.nextHit += 1
            if s.hits.count > maxHitEvents { s.hits.removeFirst(s.hits.count - maxHitEvents) }
        }
        if blocked {
            s.racers[i].shield = 0
            effects.append(.haptic(.light, players: [s.racers[i].id]))
            return false
        }
        var k = s.racers[i].kart
        k.boost = 0
        k.launch = 0
        if sticky {
            k.sticky = RaceKart.stickySteps
            k.wobble = RaceKart.wobbleSteps
        } else {
            k.spin = RaceKart.spinSteps
            k.drift = 0
            k.driftSide = 0
        }
        s.racers[i].kart = k
        effects.append(.haptic(.heavy, players: [s.racers[i].id]))
        return true
    }
}
