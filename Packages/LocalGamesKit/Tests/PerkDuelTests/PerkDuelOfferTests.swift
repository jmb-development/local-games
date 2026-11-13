import XCTest
import GameCore
import RealtimeKit
@testable import PerkDuel

final class PerkDuelOfferTests: XCTestCase {
    private func context(pickBreak: Int = 3, owned: [Perk] = [], behind: Int = 0, leading: Bool = false, last: [Perk] = [],
                         dry: Int = 0, taken: [Perk] = [], cards: Int = 3) -> PerkDuel.OfferContext {
        PerkDuel.OfferContext(pickBreak: pickBreak, owned: owned, behind: behind, leading: leading, lastOffer: last,
                              dryOffers: dry, takenLegendaries: taken, cards: cards)
    }

    func testTierWeightsReproduceTheTable() {
        func w(_ b: Int, _ behind: Int = 0, leading: Bool = false) -> [Int] {
            PerkDuel.tierWeights(pickBreak: b, behind: behind, leading: leading)
        }
        XCTAssertEqual(w(0), [70, 30, 0, 0])
        XCTAssertEqual(w(0, 3), [70, 30, 0, 0], "nobody is behind before round 1")
        // After round 1.
        XCTAssertEqual(w(1), [60, 32, 8, 0])
        XCTAssertEqual(w(1, 1), [55, 32, 13, 0])
        XCTAssertEqual(w(1, leading: true), [60, 32, 4, 0])
        // After round 2.
        XCTAssertEqual(w(2), [52, 34, 12, 2])
        XCTAssertEqual(w(2, 1), [44, 34, 17, 5])
        XCTAssertEqual(w(2, 2), [36, 34, 22, 8])
        XCTAssertEqual(w(2, leading: true), [52, 34, 6, 0])
        // After round 3.
        XCTAssertEqual(w(3), [46, 36, 15, 3])
        XCTAssertEqual(w(3, 1), [38, 36, 20, 6])
        XCTAssertEqual(w(3, 2), [30, 36, 25, 9])
        XCTAssertEqual(w(3, 3), [22, 36, 30, 12])
        XCTAssertEqual(w(3, leading: true), [46, 36, 7, 0])
        // After round 4.
        XCTAssertEqual(w(4), [40, 37, 19, 4])
        XCTAssertEqual(w(4, 1), [32, 37, 24, 7])
        XCTAssertEqual(w(4, 2), [24, 37, 29, 10])
        XCTAssertEqual(w(4, 3), [20, 37, 34, 13])
        XCTAssertEqual(w(4, leading: true), [40, 37, 9, 0])
        // After round 5 and later (the last row repeats; more than 3 behind counts as 3).
        for b in [5, 6, 9] {
            XCTAssertEqual(w(b), [36, 37, 22, 5])
            XCTAssertEqual(w(b, 1), [28, 37, 27, 8])
            XCTAssertEqual(w(b, 2), [20, 37, 32, 11])
            XCTAssertEqual(w(b, 3), [20, 37, 37, 14])
            XCTAssertEqual(w(b, 4), [20, 37, 37, 14])
            XCTAssertEqual(w(b, leading: true), [36, 37, 11, 0])
        }
    }

    func testStarterOffersHoldNoRareOrLegendary() {
        for seed in 1...300 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let offer = PerkDuel.drawOffer(context(pickBreak: 0), rng: &rng)
            XCTAssertEqual(offer.count, 3)
            XCTAssertTrue(offer.allSatisfy { $0.rarity <= .uncommon }, "\(offer)")
        }
    }

    func testALeaderNeverSeesALegendary() {
        for seed in 1...400 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let offer = PerkDuel.drawOffer(context(pickBreak: 6, leading: true, dry: Int(seed % 5)), rng: &rng)
            XCTAssertFalse(offer.contains { $0.rarity == .legendary }, "\(offer)")
        }
    }

    func testAtMostOneLegendaryPerOfferAndPerPlayer() {
        var sawLegendary = false
        for seed in 1...600 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let far = PerkDuel.drawOffer(context(pickBreak: 6, behind: 3, cards: 4), rng: &rng)
            XCTAssertLessThanOrEqual(far.filter { $0.rarity == .legendary }.count, 1, "\(far)")
            sawLegendary = sawLegendary || far.contains { $0.rarity == .legendary }
            // One legendary held: no more unless two or more behind.
            let capped = PerkDuel.drawOffer(context(pickBreak: 6, owned: [.plateSwap], behind: 1), rng: &rng)
            XCTAssertFalse(capped.contains { $0.rarity == .legendary }, "\(capped)")
            // Two held is the most anyone has.
            let full = PerkDuel.drawOffer(context(pickBreak: 6, owned: [.plateSwap, .drainPlughole], behind: 3), rng: &rng)
            XCTAssertFalse(full.contains { $0.rarity == .legendary }, "\(full)")
        }
        XCTAssertTrue(sawLegendary, "legendaries do turn up for a player far behind")
    }

    func testAHeldLegendaryIsNotOfferedToOthers() {
        let legendaries = Perk.allCases.filter { $0.rarity == .legendary }
        XCTAssertEqual(legendaries.count, 4)
        var seen: Set<Perk> = []
        for seed in 1...600 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let offer = PerkDuel.drawOffer(context(pickBreak: 6, behind: 3, taken: [.watermelonLob, .plateSwap]), rng: &rng)
            for p in offer where p.rarity == .legendary { seen.insert(p) }
        }
        XCTAssertFalse(seen.contains(.watermelonLob))
        XCTAssertFalse(seen.contains(.plateSwap))
        XCTAssertFalse(seen.isEmpty)

        // Through the real deal: seat 0 holds one, and two seats dealt in the same break never share one.
        for seed in 1...150 as ClosedRange<UInt64> {
            var s = combatState(players: 3, seed: seed)
            s.round = 6
            s.fighters[0].perks = [.tableclothTrick]
            s.fighters[0].wins = 3
            s.lastRoundWinner = s.fighters[0].id
            PerkDuel.makeOffers(&s)
            let dealt = s.fighters[1].offer + s.fighters[2].offer
            XCTAssertFalse(dealt.contains(.tableclothTrick))
            let both = dealt.filter { $0.rarity == .legendary }
            XCTAssertEqual(Set(both).count, both.count, "\(dealt)")
            XCTAssertTrue(s.fighters[0].offer.isEmpty, "the round winner does not pick")
        }
    }

    func testPityMakesTheThirdCardRareOrBetter() {
        for seed in 1...300 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let offer = PerkDuel.drawOffer(context(pickBreak: 2, dry: 3), rng: &rng)
            XCTAssertTrue(offer.contains { $0.rarity >= .rare }, "\(offer)")
        }
        // The count of dry offers is kept by the deal and reset by a rare.
        var s = combatState()
        s.round = 2
        s.lastRoundWinner = s.fighters[0].id
        s.fighters[1].dryOffers = 2
        PerkDuel.makeOffers(&s)
        let rare = s.fighters[1].offer.contains { $0.rarity >= .rare }
        XCTAssertEqual(s.fighters[1].dryOffers, rare ? 0 : 3)
    }

    func testEveryOfferHasACardThatIsNotAPlainStatCard() {
        for seed in 1...1000 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let offer = PerkDuel.drawOffer(context(pickBreak: Int(seed % 7)), rng: &rng)
            XCTAssertTrue(offer.contains { $0.kind != .stat }, "\(offer)")
        }
    }

    func testOffersNeverHoldAPerkAtMaxStacksOrRepeatTheLastOffer() {
        let maxed: [Perk] = [.rubberBand, .rubberBand, .rubberBand, .eggTimer, .soapBubble, .soapBubble, .iceCube]
        let last: [Perk] = [.meatball, .hotSauce, .splitPea]
        for seed in 1...500 as ClosedRange<UInt64> {
            var rng = GameRNG(seed: seed)
            let offer = PerkDuel.drawOffer(context(pickBreak: 4, owned: maxed, behind: 1, last: last), rng: &rng)
            XCTAssertEqual(offer.count, 3)
            XCTAssertEqual(Set(offer).count, 3, "no card twice")
            for p in [Perk.rubberBand, .eggTimer, .soapBubble, .iceCube] { XCTAssertFalse(offer.contains(p), "\(offer)") }
            XCTAssertTrue(offer.allSatisfy { !last.contains($0) }, "\(offer)")
        }
    }

    func testTwoThousandSeededOffersNeverComeUpShort() {
        var rng = GameRNG(seed: 2024)
        var held: [Perk] = []
        var last: [Perk] = []
        for k in 0..<2000 {
            let cards = k % 5 == 0 ? 4 : 3
            let c = context(pickBreak: k % 9, owned: held, behind: k % 4, leading: k % 7 == 0, last: last, dry: k % 5, cards: cards)
            let offer = PerkDuel.drawOffer(c, rng: &rng)
            XCTAssertEqual(offer.count, cards, "offer \(k) with \(held.count) held")
            XCTAssertEqual(Set(offer).count, offer.count)
            XCTAssertEqual(offer, offer.sorted { $0.rarity > $1.rarity || ($0.rarity == $1.rarity && offer.firstIndex(of: $0)! < offer.firstIndex(of: $1)!) })
            for p in offer { XCTAssertLessThan(held.filter { $0 == p }.count, p.maxStacks) }
            last = offer
            // Build up and tear down a hand so every stack level is met.
            if let p = offer.first { held.append(p) }
            if held.count > 24 { held.removeAll() }
        }
    }

    func testBestPerkAndAutoPick() {
        XCTAssertNil(PerkDuel.bestPerk(in: [], owned: []))
        let offer: [Perk] = [.kickbackLadle, .popcornPop, .sugarRush]
        XCTAssertEqual(PerkDuel.bestPerk(in: offer, owned: []), .popcornPop, "the highest value wins")
        // Copies already held make a card worth less.
        XCTAssertLessThan(PerkDuel.perkValue(.popcornPop, owned: [.popcornPop]), PerkDuel.perkValue(.popcornPop, owned: []))
        // Tags that go together make it worth more.
        XCTAssertGreaterThan(PerkDuel.perkValue(.rubberBand, owned: [.gummyBounce]), PerkDuel.perkValue(.rubberBand, owned: []))

        var s = combatState()
        s.phase = .picking
        s.phaseSteps = 1
        s.round = 2
        s.fighters[1].offer = [.kickbackLadle, .popcornPop, .sugarRush, .meatball]
        s.fighters[1].picksLeft = 2
        var effects: [GameEffect] = []
        PerkDuel.step(&s, effects: &effects)
        XCTAssertEqual(s.fighters[1].perks.count, 2)
        XCTAssertEqual(s.fighters[1].perks.first, .popcornPop)
        XCTAssertEqual(s.phase, .countdown)
        XCTAssertEqual(s.round, 3)
    }
}
