import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

// Checks shared by `PerkCapTests` and `PerkDuelSoakTests`: every cap of spec 5.5 and "every number is finite",
// asserted on a whole `State` after any step.

enum DuelInvariants {
    /// The first broken cap or non-finite number in `s`, or nil when everything holds.
    static func problem(in s: PerkDuel.State) -> String? {
        // Peas (5.5: unbounded peas, infinite bounces, split explosion, size and damage, speed).
        if s.shots.count > T.maxShots { return "\(s.shots.count) peas in the world" }
        var perOwner = [Int](repeating: 0, count: s.fighters.count)
        for p in s.shots {
            guard p.pos.isFinite, p.vel.isFinite, p.damage.isFinite, p.radius.isFinite, p.knock.isFinite,
                  p.age.isFinite, p.stuckLeft.isFinite else { return "pea \(p.id) has a non-finite number" }
            guard s.fighters.indices.contains(p.owner) else { return "pea \(p.id) has no owner" }
            perOwner[p.owner] += 1
            if p.radius > T.maxShotRadius + 1e-9 { return "pea radius \(p.radius)" }
            if p.damage > (p.legendary ? T.maxLegendaryDamage : T.maxShotDamage) + 1e-9 { return "pea damage \(p.damage)" }
            if p.knock > T.maxKnock + 1e-9 { return "pea knock \(p.knock)" }
            if p.contacts > T.maxContacts { return "pea contacts \(p.contacts)" }
            if p.bouncesLeft > T.maxBounces { return "pea bounces \(p.bouncesLeft)" }
            if p.age > p.life + dt + 1e-9 { return "pea age \(p.age) past its life \(p.life)" }
            if p.stuckLeft > T.maxStuckTime + 1e-9 { return "pea stuck for \(p.stuckLeft) s" }
            if p.growths > 4 { return "pea grew \(p.growths) times" }
            if p.steelBoosts > 2 { return "pea boosted off steel \(p.steelBoosts) times" }
            if p.gen >= 1, p.splitPieces > 0 { return "a perk-made pea can still split" }
            // Peas are capped at 900 u/s when made and when boosted; gravity and a whirlpool's pull add to that in
            // flight, never by more than a fall's worth.
            if p.stuckLeft <= 0, p.vel.length > T.maxShotSpeed + 700 { return "pea speed \(p.vel.length)" }
        }
        if let k = perOwner.firstIndex(where: { $0 > T.maxShotsPerOwner }) { return "seat \(k) has \(perOwner[k]) peas" }

        // Patches, crumbs, pops.
        if s.patches.count > T.maxPatches { return "\(s.patches.count) patches" }
        for i in s.fighters.indices where s.patches.filter({ $0.owner == i }).count > T.maxPatchesPerOwner {
            return "seat \(i) has more than \(T.maxPatchesPerOwner) patches"
        }
        if s.patches.contains(where: { !$0.x.isFinite || !$0.life.isFinite }) { return "a patch has a non-finite number" }
        if s.crumbs.count > T.maxCrumbs { return "\(s.crumbs.count) crumbs" }
        if s.crumbs.count != s.crumbLife.count { return "crumb lists differ in length" }
        if s.crumbs.contains(where: { !$0.isFinite }) || s.crumbLife.contains(where: { !$0.isFinite }) { return "a crumb is not finite" }
        if s.crumbLife.contains(where: { $0 > T.crumbLife + 1e-9 }) { return "a crumb outlives 12 s" }
        if s.pops.count > T.maxPops { return "\(s.pops.count) pops" }
        if s.pops.contains(where: { !$0.pos.isFinite }) { return "a pop is not finite" }

        // Things in the world and loose bodies.
        if s.objects.count > T.maxObjects { return "\(s.objects.count) objects" }
        if s.objects.contains(where: { !$0.pos.isFinite || !$0.vel.isFinite || !$0.life.isFinite }) { return "an object is not finite" }
        if s.objects.filter({ $0.kind == .board }).count > T.maxBoards { return "too many boards in the world" }
        for i in s.fighters.indices {
            let mine = s.objects.filter { $0.owner == i }
            if mine.filter({ $0.kind == .board }).count > T.boardsPerOwner { return "seat \(i) has too many boards" }
            if mine.filter({ $0.kind == .vent || $0.kind == .ventWarning }).count > 1 { return "seat \(i) has two vents" }
            for kind in [ObjectKind.whirlpool, .pepperCloud, .perkTomato, .pinRoller] where mine.filter({ $0.kind == kind }).count > 1 {
                return "seat \(i) has two of \(kind)"
            }
        }
        let loose = s.mapBuild.dynamic.filter(\.isLoose).count + s.objects.filter { $0.kind == .perkTomato || $0.kind == .pinRoller }.count
        if loose > T.maxLoose { return "\(loose) loose bodies" }
        let d = s.dyn
        if !(d.angle + d.angularHold + d.looseGone + d.standTime).allSatisfy(\.isFinite) || !(d.loosePos + d.looseVel).allSatisfy(\.isFinite) {
            return "a moving piece is not finite"
        }

        // Fighters (5.5: speed, immortality, never touching ground).
        for (i, f) in s.fighters.enumerated() {
            let b = f.body
            guard b.pos.isFinite, b.vel.isFinite, f.hp.isFinite, f.aim.isFinite, f.power.isFinite, f.cooldown.isFinite,
                  f.reload.isFinite, f.untouchable.isFinite, b.stun.isFinite, b.rollTime.isFinite, b.rollCooldown.isFinite
            else { return "seat \(i) has a non-finite number" }
            let stats = f.stats
            if abs(b.vel.x) > T.maxBodySpeed + 1e-6 || abs(b.vel.y) > T.maxBodySpeed + 1e-6 { return "seat \(i) moves at \(b.vel)" }
            if f.hp < 0 || f.hp > T.maxHP + 1e-9 { return "seat \(i) health \(f.hp)" }
            if stats.maxHP > T.maxHP || stats.weight > T.maxWeight || stats.shields > T.maxShields { return "seat \(i) stats past a cap" }
            if f.shield > T.maxShields { return "seat \(i) has \(f.shield) bubbles" }
            if stats.airJumps > T.maxAirJumps || b.airJumpsLeft > T.maxAirJumps { return "seat \(i) has too many air jumps" }
            if stats.fireInterval < T.minFireInterval - 1e-9 { return "seat \(i) flicks every \(stats.fireInterval) s" }
            if stats.bounces > T.maxBounces { return "seat \(i) peas bounce \(stats.bounces) times" }
            if stats.recoil > T.maxRecoil + 1e-9 { return "seat \(i) recoil \(stats.recoil)" }
            if f.ammo > T.maxMagazine { return "seat \(i) holds \(f.ammo) peas" }
        }
        return nil
    }

    /// Bytes of the snapshot the phones would get for `s`.
    static func snapshotBytes(_ s: PerkDuel.State) throws -> Int { try GameCoding.encode(PerkDuel.publicView(s)).count }
}
