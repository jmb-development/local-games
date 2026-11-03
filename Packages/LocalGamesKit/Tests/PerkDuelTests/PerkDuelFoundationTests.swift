import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

/// The perk catalogue v2 foundation: catalogue integrity (T1), offers (T2–T5), the snapshot budget (T6) and the
/// shared mechanics (T8).
final class PerkDuelFoundationTests: XCTestCase {
    typealias Rarity = PerkDuel.Rarity

    // MARK: T1 Catalogue integrity

    func testCatalogueIntegrity() {
        let defs = PerkDuel.catalogue
        XCTAssertEqual(defs.count, 100)
        XCTAssertEqual(defs.map(\.perk), Perk.allCases, "one def per case, sorted by raw value")
        XCTAssertEqual(Set(defs.map(\.perk.rawValue)).count, 100)
        XCTAssertTrue(defs.allSatisfy { $0.perk.rawValue < Perk.idLimit })
        XCTAssertEqual(Perk.allCases.map(\.rawValue), Array(0...79) + Array(100...119))
        XCTAssertEqual(Set(defs.map(\.title)).count, 100, "titles unique")
        XCTAssertEqual(Set(defs.map(\.symbol)).count, 100, "symbols unique")
        for d in defs {
            XCTAssertLessThanOrEqual(d.title.count, 18, d.title)
            XCTAssertLessThanOrEqual(d.blurb.count, 60, d.title)
            XCTAssertFalse(d.blurb.isEmpty)
            if d.kind == .tradeoff {
                let downside = d.downside ?? ""
                XCTAssertFalse(downside.isEmpty, d.title)
                XCTAssertLessThanOrEqual(downside.count, 40, d.title)
            } else {
                XCTAssertNil(d.downside, d.title)
            }
            for text in [d.title, d.blurb, d.downside ?? ""] {
                XCTAssertFalse(text.unicodeScalars.contains { $0.properties.isEmojiPresentation }, text)
            }
            if d.rarity == .legendary {
                XCTAssertEqual(d.maxStacks, 1, d.title)
                XCTAssertGreaterThanOrEqual(d.minRound, 2, d.title)
            }
            XCTAssertGreaterThan(d.maxStacks, 0)
        }
        // Roll perks all conflict with Cast Iron Pan, never with each other.
        let rolls = Perk.allCases.filter { $0.tags.contains(.roll) }
        XCTAssertEqual(rolls.map(\.rawValue), [16, 32, 33, 34, 35, 36, 37, 57, 61, 100, 102, 105, 115])
        for r in rolls {
            XCTAssertTrue(r.conflicts(with: .castIronPan), "\(r)")
            for q in rolls where q != r { XCTAssertFalse(r.conflicts(with: q), "\(r) vs \(q)") }
        }
        // Symmetric conflicts.
        for a in Perk.allCases { for b in Perk.allCases { XCTAssertEqual(a.conflicts(with: b), b.conflicts(with: a)) } }
        let byRarity = Rarity.allCases.map { r in defs.filter { $0.rarity == r }.count }
        XCTAssertEqual(byRarity, [45, 29, 18, 8])
        let byKind = [PerkDuel.PerkKind.stat, .behaviour, .tradeoff].map { k in defs.filter { $0.kind == k }.count }
        XCTAssertEqual(byKind, [10, 60, 30])
        XCTAssertEqual(Perk.frozenPeas.title, "Hard Peas")
        XCTAssertEqual(Perk.glassBowl.downside, "Max health -40%.")
    }

    // MARK: Offers (T2, T4)

    /// A random table, build and win vector for one offer.
    private func randomContext(_ rng: inout GameRNG) -> (PerkDuel.OfferContext, players: Int) {
        let players = rng.int(in: 2...4)
        let winsToTake = PerkDuel.Tuning.winsToTake(players: players)
        let wins = (0..<players).map { _ in rng.int(in: 0...(winsToTake - 1)) }
        let round = max(1, wins.reduce(0, +) + rng.int(in: 0...3))
        var owned: [Perk] = []
        let picks = rng.int(in: 0...12)
        for _ in 0..<picks {
            let p = Perk.allCases[rng.int(in: 0...(Perk.allCases.count - 1))]
            if owned.filter({ $0 == p }).count < p.maxStacks && !owned.contains(where: { $0.conflicts(with: p) })
                && (p.rarity != .legendary || owned.filter({ $0.rarity == .legendary }).count < 2) {
                owned.append(p)
            }
        }
        let best = wins.dropFirst().max() ?? 0
        let taken = (0..<rng.int(in: 0...3)).map { _ in [Perk.tableclothTrick, .drainPlughole, .sousChef, .copycatCook][rng.int(in: 0...3)] }
        let last = rng.int(in: 0...1) == 0 ? [] : (0..<3).map { _ in Perk.allCases[rng.int(in: 0...99)] }
        return (PerkDuel.OfferContext(round: round, presentPlayers: players, owned: owned,
                                      behind: (best - wins[0]).clamped(0, 4), lead: wins[0] - best, lastOffer: last,
                                      dryOffers: rng.int(in: 0...4), takenLegendaries: taken,
                                      rivalOnMatchPoint: wins.dropFirst().contains { $0 >= winsToTake - 1 }), players)
    }

    func testOfferMonteCarloRespectsEveryRule() {
        var rng = GameRNG(seed: 42)
        var dealer = GameRNG(seed: 7)
        var seen = Array(repeating: 0, count: Perk.idLimit)
        var seenBigTable = Array(repeating: 0, count: Perk.idLimit)
        var problems: [String] = []
        func check(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok && problems.count < 20 { problems.append(what()) } }
        for n in 0..<20_000 {
            let (c, players) = randomContext(&rng)
            let offer = PerkDuel.drawOffer(c, rng: &dealer)
            let eligible = PerkDuel.allPerks.filter { PerkDuel.isEligible($0, c) }
            let size = c.redeeming ? 5 : 3
            check(Set(offer).count == offer.count, "offer \(n) repeats a card: \(offer)")
            if eligible.count >= size * 4 { check(offer.count == size, "offer \(n) is short: \(offer)") }
            if !offer.isEmpty && eligible.filter({ $0.kind == .behaviour }).count >= 3 {
                check(offer.contains { $0.kind == .behaviour }, "offer \(n) has no behaviour: \(offer)")
            }
            for p in offer {
                check(PerkDuel.isEligible(p, c), "offer \(n): \(p) not eligible (stacks, round, players, conflicts)")
                check(!offer.contains { $0.conflicts(with: p) }, "offer \(n): \(p) conflicts inside the offer")
                if p.rarity == .legendary {
                    check(c.round >= 2 && c.lead <= 0 && !c.takenLegendaries.contains(p) && !c.legendaryCapReached,
                          "offer \(n): legendary \(p) breaks a limit")
                }
                seen[p.rawValue] += 1
                if players >= 3 { seenBigTable[p.rawValue] += 1 }
            }
            check(offer.filter { $0.rarity == .legendary }.count <= 1, "offer \(n): two legendaries")
            // lastOffer only comes back when nothing else fitted.
            if eligible.filter({ !c.lastOffer.contains($0) }).count >= 12 {
                check(offer.allSatisfy { !c.lastOffer.contains($0) }, "offer \(n) repeats the last offer")
            }
            // Display order: rarity descending.
            check(offer.map(\.rarity) == offer.map(\.rarity).sorted(by: >), "offer \(n) out of order")
        }
        XCTAssertEqual(problems, [])
        // T4 reachability.
        for p in Perk.allCases {
            let count = p.def.minPlayers >= 3 ? seenBigTable[p.rawValue] : seen[p.rawValue]
            XCTAssertGreaterThanOrEqual(count, 5, "\(p) seen \(count) times")
        }
    }

    func testRainCheckFlowPicksTwoOfFiveAndSpendsTheMarker() throws {
        var s = combatState(at: [topLeft, topRight, bottomLeft])
        s.fighters[1].perks = [.rainCheck]
        s.round = 2
        s.lastRoundWinner = s.f(0).id
        s.phase = .roundOver
        s.phaseSteps = 1
        simulate(&s)
        XCTAssertEqual(s.phase, .picking)
        XCTAssertEqual(s.f(1).offer.count, 5)
        XCTAssertEqual(s.f(1).picksLeft, 2)
        XCTAssertEqual(PerkDuel.privateView(s, for: s.f(1).id).picksLeft, 2)
        XCTAssertEqual(s.f(2).offer.count, 3)
        let offer = s.f(1).offer
        _ = try PerkDuel.reduce(&s, .action(.pick(offer[3]), from: s.f(1).id))
        XCTAssertEqual(s.phase, .picking)
        XCTAssertEqual(s.f(1).offer.count, 4)
        XCTAssertTrue(s.f(1).perks.contains(.rainCheck), "the marker stays until the last pick")
        XCTAssertThrowsError(try PerkDuel.reduce(&s, .action(.pick(offer[3]), from: s.f(1).id)))
        _ = try PerkDuel.reduce(&s, .action(.pick(offer[0]), from: s.f(1).id))
        XCTAssertEqual(s.f(1).perks, [offer[3], offer[0]])
        XCTAssertFalse(s.f(1).isPicking)
        // The timer takes the best cards for anyone still choosing.
        simulate(&s, PerkDuel.Tuning.pickSteps)
        XCTAssertEqual(s.f(2).perks.count, 1)
        XCTAssertEqual(s.phase, .countdown)
    }

    func testRainCheckTimerTakesTwo() {
        var s = combatState()
        s.fighters[1].perks = [.rainCheck]
        s.lastRoundWinner = s.f(0).id
        s.phase = .roundOver
        s.phaseSteps = 1
        simulate(&s)
        simulate(&s, PerkDuel.Tuning.pickSteps)
        XCTAssertEqual(s.f(1).perks.count, 2)
        XCTAssertFalse(s.f(1).perks.contains(.rainCheck))
    }

    func testLegendaryLimitsAndPity() {
        var c = PerkDuel.OfferContext(round: 1, presentPlayers: 2, owned: [], behind: 3, lead: -3, lastOffer: [],
                                      dryOffers: 0, takenLegendaries: [], rivalOnMatchPoint: false)
        XCTAssertFalse(PerkDuel.isEligible(.drainPlughole, c), "never in the first break")
        c.round = 2
        XCTAssertTrue(PerkDuel.isEligible(.drainPlughole, c))
        c.takenLegendaries = [.drainPlughole]
        XCTAssertFalse(PerkDuel.isEligible(.drainPlughole, c), "unique per table")
        c.takenLegendaries = []
        c.owned = [.sousChef]
        XCTAssertTrue(PerkDuel.isEligible(.drainPlughole, c), "two legendaries when 2+ behind")
        c.behind = 1
        XCTAssertFalse(PerkDuel.isEligible(.drainPlughole, c))
        c.owned = []
        c.lead = 1
        c.behind = 0
        XCTAssertFalse(PerkDuel.isEligible(.drainPlughole, c), "never for the strict leader")
        XCTAssertEqual(PerkDuel.tierWeights(round: 1, behind: 0, lead: 0, legendaryCapReached: false), [248, 104, 36, 0])

        // Pity: after 3 dry offers the third card is rare or better.
        var rng = GameRNG(seed: 3)
        let dry = PerkDuel.OfferContext(round: 3, presentPlayers: 2, owned: [], behind: 0, lead: 0, lastOffer: [],
                                        dryOffers: 3, takenLegendaries: [], rivalOnMatchPoint: false)
        for _ in 0..<300 {
            XCTAssertTrue(PerkDuel.drawOffer(dry, rng: &rng).contains { $0.rarity >= .rare })
        }
        // The counter on the fighter.
        var s = combatState()
        s.lastRoundWinner = s.f(0).id
        s.fighters[1].dryOffers = 5
        PerkDuel.makeOffers(&s)
        XCTAssertEqual(s.f(1).dryOffers, 0)
        XCTAssertEqual(s.f(1).lastOffer, s.f(1).offer)
    }

    func testLegendaryDrawnForOneSeatIsOutForLaterSeats() {
        for seed in 1...60 as ClosedRange<UInt64> {
            var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight], seed: seed)
            s.round = 8
            s.fighters[0].wins = 3
            s.lastRoundWinner = s.f(0).id
            PerkDuel.makeOffers(&s)
            let legendaries = s.fighters.flatMap(\.offer).filter { $0.rarity == .legendary }
            XCTAssertEqual(Set(legendaries).count, legendaries.count, "seed \(seed)")
        }
    }

    // MARK: T3 Rates

    func testTierRatesMatchTheTable() {
        for (r, d) in [(3, 0), (6, 2)] {
            let w = PerkDuel.tierWeights(round: r, behind: d, lead: -d, legendaryCapReached: false)
            let total = Double(w.reduce(0, +))
            var rng = GameRNG(seed: UInt64(r * 10 + d))
            var counts = [0, 0, 0, 0]
            for _ in 0..<30_000 { counts[PerkDuel.weightedIndex(w, rng: &rng)!] += 1 }
            for k in 0..<4 {
                XCTAssertEqual(Double(counts[k]) / 30_000, Double(w[k]) / total, accuracy: 0.015, "r=\(r) d=\(d) tier \(k)")
            }
        }
        // §2.4 table spot checks.
        let w = PerkDuel.tierWeights(round: 3, behind: 0, lead: 0, legendaryCapReached: false)
        XCTAssertEqual(Double(w[3]) / Double(w.reduce(0, +)), 0.038, accuracy: 0.001)
        let late = PerkDuel.tierWeights(round: 10, behind: 3, lead: -3, legendaryCapReached: false)
        XCTAssertEqual(Double(late[0]) / Double(late.reduce(0, +)), 0.35, accuracy: 0.01)
    }

    func testFullOfferTierSharesAtRoundThree() {
        let c = PerkDuel.OfferContext(round: 3, presentPlayers: 2, owned: [], behind: 0, lead: 0, lastOffer: [],
                                      dryOffers: 0, takenLegendaries: [], rivalOnMatchPoint: false)
        var rng = GameRNG(seed: 11)
        var counts = [0, 0, 0, 0]
        var cards = 0
        for _ in 0..<6000 {
            for p in PerkDuel.drawOffer(c, rng: &rng) { counts[p.rarity.rawValue] += 1; cards += 1 }
        }
        let shares = counts.map { Double($0) / Double(cards) }
        // Stored expectation (the behaviour guarantee and per-offer legendary cap shift the raw tier odds a bit).
        let expected = PerkDuelFoundationTests.roundThreeShares
        print("round-3 card tier shares \(shares)")
        for k in 0..<4 { XCTAssertEqual(shares[k], expected[k], accuracy: 0.03, "tier \(k)") }
    }

    static let roundThreeShares = [0.560, 0.283, 0.121, 0.036]

    // MARK: T5 Determinism

    func testOffersAndCombatAreDeterministic() {
        func offers() -> [[Perk]] {
            var rng = GameRNG(seed: 99), dealer = GameRNG(seed: 5)
            return (0..<200).map { _ in PerkDuel.drawOffer(randomContext(&rng).0, rng: &dealer) }
        }
        XCTAssertEqual(offers(), offers())

        func combat() -> PerkDuel.State {
            var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight], seed: 17)
            var pick = GameRNG(seed: 23)
            for i in s.fighters.indices {
                var perks: [Perk] = []
                for _ in 0..<8 {
                    let p = Perk.allCases[pick.int(in: 0...99)]
                    if !perks.contains(where: { $0.conflicts(with: p) }) && perks.filter({ $0 == p }).count < p.maxStacks {
                        perks.append(p)
                    }
                }
                s.fighters[i].perks = perks
                let stats = s.fighters[i].stats
                s.fighters[i].hp = stats.maxHP
                s.fighters[i].ammo = stats.magazine
                s.fighters[i].rollCharges = stats.rollCharges
            }
            var bots = s.fighters.map { PerkDuelBot(me: $0.id, skill: .hard, seed: UInt64($0.seat + 1)) }
            for _ in 0..<600 where s.phase == .combat {
                let view = PerkDuel.publicView(s)
                for i in s.fighters.indices {
                    guard let mine = view.fighter(s.f(i).id), mine.alive else { continue }
                    s.fighters[i].input = bots[i].controls(view, mine: mine)
                    s.fighters[i].inputAge = 0
                }
                simulate(&s)
            }
            return s
        }
        let a = combat()
        XCTAssertGreaterThan(a.roundSteps, 30)
        XCTAssertEqual(a, combat())
    }

    // MARK: T6 Snapshot budget

    /// Four players with the app's real id format ("player-" + 12 characters).
    private func realPlayers() -> [PlayerInfo] {
        (0..<4).map { i in
            PlayerInfo(id: PlayerID("player-k3f9x2m7q8w\(i)"), name: "Player \(i)", colorIndex: i)
        }
    }

    func testWorstCaseCombatSnapshotFitsTheBudget() throws {
        var s = PerkDuel.initialState(players: realPlayers(), seed: 1)
        s.phase = .combat
        s.roundSteps = 20 * 30
        for i in s.fighters.indices {
            s.fighters[i].perks = Array(Perk.allCases.suffix(14))
            s.fighters[i].pos = Vec2(123.456 + Double(i), 234.567)
            s.fighters[i].vel = Vec2(-123.45, 111.11)
            s.fighters[i].aim = -1.2345
            s.fighters[i].hp = 259.5
            s.fighters[i].reload = 0.5
            s.fighters[i].dodgeTime = 0.1
            s.fighters[i].rollCharges = 0
            s.fighters[i].dodgeCooldown = 1.3
            s.fighters[i].shield = 4
            s.fighters[i].wins = 3
            s.fighters[i].ammo = 17
        }
        for k in 0..<40 {
            var shot = PerkDuel.makeShot(s, k % 4, stats: s.f(k % 4).stats, angle: 0, from: Vec2(123.4, 321.9))
            shot.id = 900 + k % 99
            shot.radius = 12.6
            shot.kind = 7
            s.shots.append(shot)
        }
        for k in 0..<30 {
            s.slicks.append(PerkDuel.Slick(pos: Vec2(311.2, 399.9), owner: 3, life: 1))
            s.pops.append(PerkDuel.Pop(pos: Vec2(311.2, 399.9), kind: .swap, steps: 3, data: k % 2 == 0 ? 359 : nil))
            PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .coaster, pos: Vec2(299.7, 388.8), owner: 3, life: 9))
        }
        var view = PerkDuel.publicView(s)
        for k in view.fighters.indices {
            view.fighters[k].flags = (1 << 18) - 1
            view.fighters[k].orbiters = 3
            view.fighters[k].borrowedID = 119
            view.fighters[k].swapTarget = 3
        }
        XCTAssertEqual(s.shots.count, PerkDuel.Tuning.maxShots)
        XCTAssertEqual(view.shots.count, PerkDuel.Tuning.maxShotsSent)
        XCTAssertEqual(view.slicks.count, 16)
        XCTAssertEqual(view.pops.count, 12)
        XCTAssertEqual(view.objects.count, PerkDuel.Tuning.maxObjects)
        XCTAssertTrue(view.fighters.allSatisfy { $0.perks.isEmpty }, "perks are left out in combat")
        let data = try GameCoding.encode(view)
        print("T6 worst-case combat snapshot: \(data.count) bytes")
        XCTAssertLessThan(data.count, 1900)
        let decoded = try GameCoding.decode(PerkDuel.PublicView.self, from: data)
        XCTAssertTrue(decoded.fighters.allSatisfy { $0.id.rawValue.isEmpty }, "combat snapshots name fighters by seat")
        XCTAssertEqual(PerkDuel.PerkCache(seatPlayers: realPlayers().map(\.id)).resolve(decoded), view)

        // Picking: 4 × 14 perks with ids ≥ 100.
        var picking = s
        picking.phase = .picking
        picking.shots = []
        picking.pops = []
        picking.slicks = []
        picking.objects = []
        for i in picking.fighters.indices {
            picking.fighters[i].perks = Array((Perk.allCases.filter { $0.rawValue >= 100 } + [.wasteNot, .ironStomach]).prefix(14))
        }
        let pickBytes = try GameCoding.encode(PerkDuel.publicView(picking)).count
        print("T6 picking snapshot with 4 × 14 perks: \(pickBytes) bytes")
        XCTAssertLessThan(pickBytes, 1900)
    }

    func testLenientDecodingDropsUnknownPerkIds() throws {
        let json = #"{"o":[13,120,15,127],"a":3}"#
        let priv = try GameCoding.decode(PerkDuel.PrivateView.self, from: Data(json.utf8))
        XCTAssertEqual(priv.offer, [.popcorn, .syrup])
        var s = combatState()
        s.phase = .picking
        s.fighters[0].perks = [.popcorn]
        let data = try GameCoding.encode(PerkDuel.publicView(s))
        let patched = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""p":[13]"#, with: #""p":[13,125]"#)
        let view = try GameCoding.decode(PerkDuel.PublicView.self, from: Data(patched.utf8))
        XCTAssertEqual(view.fighters[0].perks, [.popcorn])
    }

    func testClientsCachePerksAcrossCombatSnapshots() {
        var s = combatState(perks: [[.sugarRush], [.tinyTot]])
        s.phase = .countdown
        let client = DuelClient(me: s.f(0).id)
        client.receive(PerkDuel.publicView(s), at: 0)
        s.phase = .combat
        let combat = PerkDuel.publicView(s)
        XCTAssertTrue(combat.fighters[1].perks.isEmpty)
        let decoded = try! GameCoding.decode(PerkDuel.PublicView.self, from: GameCoding.encode(combat))
        client.receive(decoded, at: 0.1)
        XCTAssertEqual(client.latest?.fighters[1].perks, [.tinyTot])
        XCTAssertEqual(client.latest?.fighters.map(\.id), s.fighters.map(\.id), "ids come back from the cache")
        XCTAssertEqual(client.withCachedPerks(combat).fighters[0].perks, [.sugarRush])
    }

    // MARK: T8 Foundation mechanics

    func testPerOwnerPeaCap() {
        var s = combatState(at: [topLeft, bottomRight], perks: [Array(repeating: .bottomlessBowl, count: 4)])
        s.fighters[0].ammo = 18
        var most = 0
        for _ in 0..<24 {
            control(&s, 0, aimAt: Vec2(300, 40), fire: true)
            s.fighters[0].cooldown = 0
            simulate(&s)
            most = max(most, s.shots.filter { $0.owner == 0 }.count)
        }
        XCTAssertEqual(most, PerkDuel.Tuning.maxShotsPerOwner)
        XCTAssertEqual(s.f(0).ammo, 18 - 14, "a refused flick keeps its pea")
        // Spawning straight past the cap is refused.
        var t = combatState()
        for _ in 0..<20 { PerkDuel.spawnShot(&t, PerkDuel.makeShot(t, 0, stats: t.f(0).stats, angle: 1)) }
        PerkDuel.flushSpawned(&t)
        XCTAssertEqual(t.shots.count, PerkDuel.Tuning.maxShotsPerOwner)
    }

    func testTableFullDropsTheBiggestOwnersOldestPea() {
        var s = combatState(at: [topLeft, topRight, bottomLeft, bottomRight])
        for owner in [0, 0, 1, 2] {
            for _ in 0..<10 { PerkDuel.spawnShot(&s, PerkDuel.makeShot(s, owner, stats: s.f(owner).stats, angle: 1)) }
        }
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(s.shots.count, 34)   // seat 0 capped at 14
        for _ in 0..<6 { PerkDuel.spawnShot(&s, PerkDuel.makeShot(s, 3, stats: s.f(3).stats, angle: 1)) }
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(s.shots.count, 40)
        let oldest = s.shots[0].id
        PerkDuel.spawnShot(&s, PerkDuel.makeShot(s, 3, stats: s.f(3).stats, angle: 1))
        PerkDuel.flushSpawned(&s)
        XCTAssertEqual(s.shots.count, 40)
        XCTAssertFalse(s.shots.contains { $0.id == oldest })
        XCTAssertEqual(s.shots.filter { $0.owner == 0 }.count, 13)
    }

    func testDamageCapsAndTakenClamp() {
        var s = combatState()
        s.fighters[1].hp = 500
        var hit = PerkDuel.Hit(source: .pea, shooter: 0, amount: 300)
        XCTAssertEqual(PerkDuel.hurt(&s, 1, hit), .dealt(80))
        hit.legendary = true
        XCTAssertEqual(PerkDuel.hurt(&s, 1, hit), .dealt(100))
        // Non-pea damage isn't capped; a mark adds to damage taken, clamped at x1.6.
        s.fighters[1].status.markBonus = 0.9
        s.fighters[1].status.markTime = 3
        XCTAssertEqual(PerkDuel.hurt(&s, 1, PerkDuel.Hit(source: .blast, shooter: 0, amount: 100)), .dealt(160))
        XCTAssertEqual(s.f(1).lastHitBy, 0)
        // Health costs never go below 1.
        s.fighters[0].hp = 2
        PerkDuel.hurt(&s, 0, PerkDuel.Hit(source: .cost, shooter: nil, amount: 5))
        XCTAssertEqual(s.f(0).hp, 1)
    }

    func testShoveIsADirectMoveAndResolvesAgainstClutter() {
        var s = combatState(at: [topLeft, Vec2(160, 100)])
        s.layout = 0
        s.mirror = false
        let start = s.f(1).pos
        XCTAssertFalse(PerkDuel.shove(&s, 1, Vec2(1, 0), 12))
        XCTAssertEqual(s.f(1).pos.x, start.x + 12, accuracy: 1e-9)
        XCTAssertTrue(PerkDuel.shove(&s, 1, Vec2(0, -1), 500), "the table edge stops it")
        XCTAssertEqual(s.f(1).pos.y, s.f(1).stats.radius, accuracy: 1e-9)
    }

    func testStatusesTickAndIronStomachIgnoresThem() {
        var s = combatState()
        PerkDuel.applyBurn(&s, 1, dps: 5, seconds: 1, owner: 0)
        PerkDuel.applyBurn(&s, 1, dps: 3, seconds: 2, owner: 0)
        XCTAssertEqual(s.f(1).status.burnDPS, 5, "the strongest burn wins")
        XCTAssertEqual(s.f(1).status.burnTime, 2, "and the timer refreshes")
        simulate(&s, 30)
        XCTAssertEqual(s.f(1).hp, 95, accuracy: 0.3)
        XCTAssertEqual(s.f(1).lastHitBy, 0)
        XCTAssertTrue(PerkDuel.applyFreeze(&s, 1))
        XCTAssertFalse(PerkDuel.applyFreeze(&s, 1), "3 s of freeze immunity")
        let pos = s.f(1).pos
        control(&s, 1, move: Vec2(0, 1))
        simulate(&s, 5)
        XCTAssertEqual(s.f(1).pos, pos, "frozen fighters stand still")
        XCTAssertTrue(PerkDuel.publicView(s).fighters[1].has(PerkDuel.FighterFlag.frozen))
        // Marks: the highest live one counts.
        PerkDuel.applyMark(&s, 0, bonus: 0.3, seconds: 1)
        PerkDuel.applyMark(&s, 0, bonus: 0.2, seconds: 3)
        XCTAssertEqual(s.f(0).status.markBonus, 0.3)
        XCTAssertEqual(s.f(0).status.markTime, 1)
    }

    func testRollChargesAndCastIronPan() {
        var s = combatState()
        control(&s, 0, move: Vec2(0, 1), dodges: 1)
        simulate(&s)
        XCTAssertGreaterThan(s.f(0).dodgeTime, 0)
        XCTAssertEqual(s.f(0).rollCharges, 0)
        XCTAssertNotNil(PerkDuel.publicView(s).fighters[0].dodgeWait)
        simulate(&s, Int(PerkDuel.Tuning.dodgeCooldown * 30) + 2)
        XCTAssertEqual(s.f(0).rollCharges, 1)
        XCTAssertNil(PerkDuel.publicView(s).fighters[0].dodgeWait)

        // A build that can't roll (Cast Iron Pan's Stats line, which package A writes).
        var stats = PerkDuel.Stats(perks: [])
        stats.canRoll = false
        XCTAssertFalse(stats.canRoll)
        XCTAssertTrue(Perk.castIronPan.conflicts(with: .butterSlide))
    }

    func testTableObjectsCapEvictsTheOwnersOldest() {
        var s = combatState(at: [topLeft, topRight])
        let cap = PerkDuel.Tuning.maxObjects
        for k in 0..<(cap / 2) { PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .decoy, pos: Vec2(Double(k), 0), owner: 1, life: 5)) }
        for k in 0..<(cap / 2) { PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .mineArmed, pos: Vec2(Double(k), 9), owner: 0, life: 5)) }
        XCTAssertEqual(s.objects.count, cap)
        PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .coaster, pos: .zero, owner: 0, life: 5))
        XCTAssertEqual(s.objects.count, cap)
        XCTAssertEqual(s.objects.filter { $0.owner == 1 }.count, cap / 2, "the creator's own oldest goes")
        XCTAssertEqual(s.objects.first { $0.owner == 0 }?.pos, Vec2(1, 9))
        PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .decoy, pos: Vec2(50, 50), owner: 3, life: 5))
        XCTAssertEqual(s.objects.first?.pos, Vec2(1, 0), "then the oldest overall")
        // Boards are clutter.
        PerkDuel.addObject(&s, PerkDuel.TableObject(kind: .board90, pos: Vec2(160, 40), owner: 0, life: 5))
        XCTAssertEqual(s.blockers.count, s.obstacles.count + 1)
        XCTAssertTrue(PerkDuel.Arena.standard.isBlocked(Vec2(160, 55), radius: 4, obstacles: s.blockers))
        XCTAssertFalse(PerkDuel.Arena.standard.isBlocked(Vec2(175, 40), radius: 4, obstacles: s.blockers))
        XCTAssertEqual(PerkDuel.publicView(s).blockers.count, s.blockers.count)
        simulate(&s, 160)
        XCTAssertTrue(s.objects.isEmpty, "objects expire")
    }

    func testOrbiterAngleMatchesOnHostAndPhone() {
        var s = combatState()
        simulate(&s, 7)
        let view = PerkDuel.publicView(s)
        XCTAssertEqual(view.tick, s.clock.tick)
        let host = PerkDuel.orbiterPositions(center: s.f(0).pos, distance: 28, tick: s.clock.tick, n: 3, seat: 0)
        let phone = PerkDuel.orbiterPositions(center: view.fighters[0].position, distance: 28, tick: view.tick, n: 3, seat: 0)
        for (a, b) in zip(host, phone) { XCTAssertEqual(a.distance(to: b), 0, accuracy: 0.2) }
    }

    func testPerfectRollIsDetectedOncePerPea() {
        var s = combatState(at: [topLeft, Vec2(110, 40)])
        flick(&s, 0, at: Vec2(110, 40))
        control(&s, 1, move: Vec2(-1, 0), dodges: 1)
        simulate(&s, 6)
        XCTAssertEqual(s.f(1).rollPeas.count, 1)
        XCTAssertEqual(s.f(1).hp, 100)
    }
}
