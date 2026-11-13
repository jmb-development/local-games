import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

final class PerkDuelCatalogueTests: XCTestCase {
    func testThereAre41PerksAndEveryOneIsListed() {
        XCTAssertEqual(Perk.allCases.count, 41)
        XCTAssertEqual(PerkDuel.catalogue.count, 41)
        XCTAssertTrue(Perk.allCases.allSatisfy(\.isListed))
        XCTAssertEqual(PerkDuel.catalogue.map(\.perk), Perk.allCases.sorted())
        XCTAssertEqual(PerkDuel.allPerks, Perk.allCases.sorted())
    }

    func testIdsAreInTheirFamilyRangesAndBelowTheLimit() {
        XCTAssertEqual(Set(Perk.allCases.map(\.rawValue)).count, 41)
        XCTAssertTrue(Perk.allCases.allSatisfy { $0.rawValue >= 0 && $0.rawValue < Perk.idLimit })
        func ids(_ rows: [PerkDuel.PerkRow]) -> [Int] { rows.map(\.perk.rawValue).sorted() }
        XCTAssertEqual(ids(PerkDuel.PeaPerks.rows), Array(0...10))
        XCTAssertEqual(ids(PerkDuel.BodyPerks.rows), Array(20...29))
        XCTAssertEqual(ids(PerkDuel.KitchenPerks.rows), Array(40...51))
        XCTAssertEqual(ids(PerkDuel.RarePerks.rows), Array(60...67))
        XCTAssertEqual(Perk.known([0, 67, 68, 999, -1]), [.rubberBand, .plateSwap])
    }

    func testCopyRules() {
        let defs = PerkDuel.catalogue
        XCTAssertEqual(Set(defs.map(\.title)).count, defs.count, "titles are unique")
        XCTAssertEqual(Set(defs.map(\.symbol)).count, defs.count, "symbols are unique")
        for d in defs {
            XCTAssertFalse(d.title.isEmpty)
            XCTAssertLessThanOrEqual(d.title.count, 18, d.title)
            XCTAssertFalse(d.blurb.isEmpty, d.title)
            XCTAssertLessThanOrEqual(d.blurb.count, 60, d.title)
            XCTAssertLessThanOrEqual(d.downside?.count ?? 0, 40, d.title)
            for text in [d.title, d.blurb, d.downside ?? ""] {
                XCTAssertFalse(text.contains("!"), text)
                XCTAssertTrue(text.unicodeScalars.allSatisfy { $0.isASCII }, "plain characters only: \(text)")
            }
            XCTAssertFalse(d.symbol.isEmpty)
            XCTAssertGreaterThanOrEqual(d.maxStacks, 1, d.title)
            XCTAssertLessThanOrEqual(d.maxStacks, 3, d.title)
            XCTAssertGreaterThan(d.weight, 0, d.title)
            XCTAssertEqual(d.kind == .tradeoff, d.downside != nil, d.title)
        }
    }

    func testRaritiesAndKindsMatchTheDesign() {
        func count(_ r: PerkDuel.Rarity) -> Int { Perk.allCases.filter { $0.rarity == r }.count }
        XCTAssertEqual(count(.common), 14)
        XCTAssertEqual(count(.uncommon), 17)
        XCTAssertEqual(count(.rare), 6)
        XCTAssertEqual(count(.legendary), 4)
        XCTAssertEqual(Set(Perk.allCases.filter { $0.kind == .tradeoff }), [.kickbackLadle, .castIronPan])
        XCTAssertEqual(Set(Perk.allCases.filter { $0.kind == .stat }), [.meatball, .zippySpoon, .bottomlessBowl, .secondHelping, .sugarRush])
        XCTAssertEqual(Perk.gummyBounce.rarity, .rare)
        XCTAssertEqual(Perk.cuttingBoard.rarity, .rare)
        XCTAssertEqual(Perk.rubberBand.maxStacks, 3)
        XCTAssertEqual(Perk.eggTimer.maxStacks, 1)
        XCTAssertEqual(Perk.kickbackLadle.downside, "Each flick kicks you back.")
    }

    func testEveryTerrainPerkWorksOnABareFloorOrOnEveryMap() {
        for d in PerkDuel.catalogue where !d.terrain.isEmpty && !d.hasBaseline {
            for def in DuelMaps.all {
                let counts = MapBuild.cached(def.id, mirror: false).classCounts
                for (cls, minimum) in TerrainCoverage.minimum where d.terrain.contains(cls) {
                    XCTAssertGreaterThanOrEqual(counts[cls] ?? 0, minimum, "\(d.title) on \(def.name)")
                }
            }
        }
    }

    func testStatsAreOrderIndependent() {
        var rng = GameRNG(seed: 41)
        for _ in 0..<200 {
            var build: [Perk] = []
            for _ in 0..<rng.int(in: 0...14) { build.append(rng.element(of: Perk.allCases)!) }
            let a = PerkDuel.Stats(perks: build)
            let b = PerkDuel.Stats(perks: rng.shuffled(build))
            let c = PerkDuel.Stats(perks: build.reversed())
            XCTAssertEqual(a, b)
            XCTAssertEqual(a, c)
        }
        XCTAssertEqual(PerkDuel.Stats(perks: []), PerkDuel.Stats())
    }

    func testFinishAppliesEveryCap() {
        var s = PerkDuel.Stats()
        s.maxHP = 900; s.weight = 9; s.runMul = 9; s.jumpMul = 9; s.gravityMul = 9; s.fallMul = 9; s.airAccelMul = 9
        s.airJumps = 9; s.rollCharges = 9; s.rollCooldown = 0.01; s.rollDistanceMul = 9; s.shields = 9
        s.stompLevel = 9; s.springMul = 9
        s.damage = 900; s.fireInterval = 0.001; s.magazine = 99; s.reloadTime = 0.01
        s.shotSpeedMul = 9; s.shotGravityMul = 9; s.shotRadius = 90; s.knock = 9000
        s.bounces = 99; s.restitution = 9; s.pellets = 99; s.pelletDamageMul = 9; s.splitPieces = 9
        s.homing = 99; s.burstRadius = 999; s.fuse = 9; s.recoil = 9999
        s.patchLife = 99; s.joltMul = 99; s.knockSign = -9; s.loosePushMul = 99; s.crumblyExtraCrumbs = 99
        s.finish()
        XCTAssertEqual(s.maxHP, T.maxHP)
        XCTAssertEqual(s.weight, T.maxWeight)
        XCTAssertEqual(s.airJumps, T.maxAirJumps)
        XCTAssertEqual(s.shields, T.maxShields)
        XCTAssertEqual(s.damage, T.maxShotDamage)
        XCTAssertEqual(s.fireInterval, T.minFireInterval)
        XCTAssertEqual(s.magazine, T.maxMagazine)
        XCTAssertEqual(s.shotRadius, T.maxShotRadius)
        XCTAssertEqual(s.bounces, T.maxBounces)
        XCTAssertEqual(s.recoil, T.maxRecoil)
        XCTAssertEqual(s.knock, T.maxKnock)
        XCTAssertEqual(s.fuse, T.maxStuckTime)
        XCTAssertLessThanOrEqual(T.shotSpeed * s.shotSpeedMul, T.maxShotSpeed + 1e-9)
        XCTAssertEqual(s.restitution, 1)
        XCTAssertEqual(s.pellets, 5)
        XCTAssertEqual(s.pelletDamageMul, 1)
        XCTAssertEqual(s.splitPieces, 3)
        XCTAssertEqual(s.rollCharges, 3)
        XCTAssertEqual(s.stompLevel, 3)
        XCTAssertEqual(s.knockSign, -1)
        XCTAssertLessThanOrEqual(s.runMul, 1.8)
        XCTAssertLessThanOrEqual(s.jumpMul, 1.5)
        XCTAssertGreaterThanOrEqual(s.rollCooldown, 0.5)
        XCTAssertGreaterThanOrEqual(s.reloadTime, 0.3)
        XCTAssertLessThanOrEqual(s.burstRadius, 80)
        XCTAssertLessThanOrEqual(s.patchLife, 12)
        XCTAssertLessThanOrEqual(s.joltMul, 4)

        var low = PerkDuel.Stats()
        low.maxHP = -5; low.weight = 0; low.magazine = 0; low.pellets = 0; low.rollCharges = 0; low.damage = -1
        low.bounces = -3; low.shields = -1; low.airJumps = -2
        low.finish()
        XCTAssertEqual(low.maxHP, 40)
        XCTAssertEqual(low.weight, 0.5)
        XCTAssertEqual(low.magazine, 1)
        XCTAssertEqual(low.pellets, 1)
        XCTAssertEqual(low.rollCharges, 1)
        XCTAssertEqual(low.bounces, 0)
        XCTAssertEqual(low.shields, 0)
        XCTAssertEqual(low.airJumps, 0)
        XCTAssertGreaterThan(low.damage, 0)
    }

    func testTheSlotsReachTheBodyAndThePea() {
        var stats = PerkDuel.Stats()
        stats.runMul = 1.15
        stats.jumpMul = 0.92
        stats.gravityMul = 1.15
        stats.airJumps = 2
        stats.rollDistanceMul = 1.4
        stats.wallGrip = true
        stats.glide = true
        var status = PerkDuel.StatusBlock()
        let p = stats.moveParams(seat: 3, status: status)
        XCTAssertEqual(p.seat, 3)
        XCTAssertEqual(p.runSpeed, T.runSpeed * 1.15, accuracy: 1e-9)
        XCTAssertEqual(p.jumpSpeed, T.jumpSpeed * 0.92, accuracy: 1e-9)
        XCTAssertEqual(p.gravity, T.gravity * 1.15, accuracy: 1e-9)
        XCTAssertEqual(p.airJumps, 2)
        XCTAssertEqual(p.rollTime, T.rollTime * 1.4, accuracy: 1e-9)
        XCTAssertTrue(p.wallGrip && p.glide && !p.frozen)
        status.slowTime = 1
        status.freezeTime = 1
        let held = stats.moveParams(seat: 0, status: status)
        XCTAssertEqual(held.runSpeed, T.runSpeed * 1.15 * T.slowRunFactor, accuracy: 1e-9)
        XCTAssertTrue(held.frozen)

        stats.damage = 30
        stats.knock = 300
        stats.knockSign = -0.9
        stats.bounces = 3
        stats.shotRadius = 7
        stats.shotSpeedMul = 1.25
        stats.shotGravityMul = 0.8
        stats.burstRadius = 34
        stats.splitPieces = 2
        stats.fuse = 1
        stats.patchTraits = [.slick, .hot]
        stats.joltMul = 1.5
        let s = combatState()
        let flicked = PerkDuel.makeShot(s, 0, stats: stats, aim: Vec2(1, 0), power: 0.6)
        XCTAssertEqual(flicked.damage, 30)
        XCTAssertEqual(flicked.knock, 300)
        XCTAssertEqual(flicked.knockSign, -0.9)
        XCTAssertEqual(flicked.bouncesLeft, 3)
        XCTAssertEqual(flicked.radius, 7)
        XCTAssertEqual(flicked.vel.x, T.shotSpeed * 1.25 * 0.6, accuracy: 1e-9)
        XCTAssertEqual(flicked.gravity, T.shotGravity * 0.8, accuracy: 1e-9)
        XCTAssertEqual(flicked.burstRadius, 34)
        XCTAssertEqual(flicked.splitPieces, 2)
        XCTAssertEqual(flicked.fuse, 1)
        XCTAssertEqual(flicked.patchTraits, [.slick, .hot])
        XCTAssertEqual(flicked.joltMul, 1.5)
        XCTAssertEqual(flicked.pos, Ballistics.muzzle(pos: s.fighters[0].body.pos, aim: Vec2(1, 0)))
        // A perk-made pea keeps the passive slot but never splits and bursts at 60% radius.
        let made = PerkDuel.makeShot(s, 0, stats: stats, aim: Vec2(0, -1), power: 1, from: Vec2(50, 50), gen: 1)
        XCTAssertEqual(made.gen, 1)
        XCTAssertEqual(made.splitPieces, 0)
        XCTAssertEqual(made.burstRadius, 34 * T.burstGenOneRadius, accuracy: 1e-9)
        XCTAssertEqual(made.bouncesLeft, 3)
        XCTAssertEqual(made.pos, Vec2(50, 50))
    }
}
