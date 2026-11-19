import XCTest
@testable import AppUI

/// The app-wide graphics tier: the device decision, the override strings and what each tier allows.
final class GraphicsTierTests: XCTestCase {
    // MARK: Device decision

    func testIPhone14AndNewerGetTheFullLook() {
        for machine in ["iPhone14,7", "iPhone14,8", "iPhone15,2", "iPhone15,3", "iPhone16,1", "iPhone17,1",
                        "iPhone18,1", "iPhone19,2", "iPhone30,1"] {
            XCTAssertEqual(GraphicsTier.decide(machine: machine), .high, machine)
        }
        // iPhone 13 family and SE 3 share the A15 with the iPhone 14.
        for machine in ["iPhone14,2", "iPhone14,5", "iPhone14,6"] {
            XCTAssertEqual(GraphicsTier.decide(machine: machine), .high, machine)
        }
    }

    func testIPhone12FamilyIsReduced() {
        // iPhone 12 mini, 12, 12 Pro, 12 Pro Max (A14); the owner's 12 Pro is iPhone13,3.
        for machine in ["iPhone13,1", "iPhone13,2", "iPhone13,3", "iPhone13,4"] {
            XCTAssertEqual(GraphicsTier.decide(machine: machine, physicalMemory: 6 << 30), .standard, machine)
        }
    }

    func testOlderPhonesAreLow() {
        for machine in ["iPhone12,1", "iPhone12,3", "iPhone12,8", "iPhone11,8", "iPhone10,3"] {
            XCTAssertEqual(GraphicsTier.decide(machine: machine, physicalMemory: 4 << 30), .low, machine)
        }
    }

    func testIPadsAndMacs() {
        XCTAssertEqual(GraphicsTier.decide(machine: "iPad14,1"), .high)
        XCTAssertEqual(GraphicsTier.decide(machine: "iPad13,1"), .standard)
        XCTAssertEqual(GraphicsTier.decide(machine: "iPad11,6"), .low)
        XCTAssertEqual(GraphicsTier.decide(machine: "arm64"), .high)
    }

    func testUnknownDevicesFallBackOnMemory() {
        XCTAssertEqual(GraphicsTier.decide(machine: "", physicalMemory: 8 << 30), .high)
        XCTAssertEqual(GraphicsTier.decide(machine: "Watch7,1", physicalMemory: 6 << 30), .high)
        XCTAssertEqual(GraphicsTier.decide(machine: "x86_64", physicalMemory: 4 << 30), .standard)
        XCTAssertEqual(GraphicsTier.decide(machine: "mystery", physicalMemory: 3 << 30), .low)
        XCTAssertEqual(GraphicsTier.decide(machine: "mystery"), .low)
    }

    func testParsingModelIdentifiers() {
        let p = GraphicsTier.parse(machine: "iPhone13,3")
        XCTAssertEqual(p?.family, "iPhone")
        XCTAssertEqual(p?.major, 13)
        XCTAssertEqual(p?.minor, 3)
        XCTAssertNil(GraphicsTier.parse(machine: "arm64"))
        XCTAssertNil(GraphicsTier.parse(machine: "iPhone"))
        XCTAssertNil(GraphicsTier.parse(machine: "iPhone13"))
        XCTAssertNil(GraphicsTier.parse(machine: "iPhone13,x"))
        XCTAssertNil(GraphicsTier.parse(machine: ""))
    }

    // MARK: Override strings

    func testTierNamesRoundTrip() {
        for tier in GraphicsTier.allCases {
            XCTAssertEqual(GraphicsTier(name: tier.name), tier)
            XCTAssertEqual(GraphicsTier(name: " \(tier.name.uppercased()) "), tier)
            XCTAssertEqual(GraphicsTier(name: "\(tier.rawValue)"), tier)
        }
        XCTAssertNil(GraphicsTier(name: "ultra"))
        XCTAssertNil(GraphicsTier(name: ""))
        XCTAssertLessThan(GraphicsTier.low, .standard)
        XCTAssertLessThan(GraphicsTier.standard, .high)
    }

    @MainActor
    func testCodeOverrideWinsAndClears() async {
        let before = GraphicsSettings.tier
        GraphicsSettings.override = .low
        XCTAssertEqual(GraphicsSettings.tier, .low)
        XCTAssertEqual(GraphicsSettings.profile, GraphicsTier.low.profile)
        GraphicsSettings.override = .high
        XCTAssertEqual(GraphicsSettings.tier, .high)
        GraphicsSettings.override = nil
        XCTAssertEqual(GraphicsSettings.tier, before)
    }

    // MARK: Profiles

    func testHigherTiersNeverGetLess() {
        let tiers = GraphicsTier.allCases.map(\.profile)
        for (lo, hi) in zip(tiers, tiers.dropFirst()) {
            XCTAssertLessThanOrEqual(lo.materials, hi.materials)
            XCTAssertLessThanOrEqual(lo.shadowRange, hi.shadowRange)
            XCTAssertLessThanOrEqual(lo.propDensity, hi.propDensity)
            XCTAssertLessThanOrEqual(lo.particleScale, hi.particleScale)
            XCTAssertLessThanOrEqual(lo.detailTextureSize, hi.detailTextureSize)
            XCTAssertLessThanOrEqual(lo.maxFramesPerSecond, hi.maxFramesPerSecond)
            // Fewer cast shadows means a stronger contact shadow to ground the pieces.
            XCTAssertGreaterThanOrEqual(lo.contactShadowOpacity, hi.contactShadowOpacity)
            if lo.castsKeyShadows { XCTAssertTrue(hi.castsKeyShadows) }
            if lo.transparency { XCTAssertTrue(hi.transparency) }
            if lo.atmosphere { XCTAssertTrue(hi.atmosphere) }
        }
    }

    func testTierHighlights() {
        let low = GraphicsTier.low.profile, standard = GraphicsTier.standard.profile, high = GraphicsTier.high.profile
        XCTAssertEqual(low.materials, .simple)          // the old KitchenMaterial.lite
        XCTAssertFalse(low.castsKeyShadows)
        XCTAssertFalse(low.transparency)
        XCTAssertEqual(standard.materials, .standard)
        XCTAssertTrue(standard.castsKeyShadows)
        XCTAssertEqual(standard.maxFramesPerSecond, 60)
        XCTAssertEqual(high.materials, .detailed)
        XCTAssertTrue(high.rimLight)
        XCTAssertEqual(high.maxFramesPerSecond, 120)
        // Contact shadows stay see-through on every tier.
        for p in [low, standard, high] { XCTAssertLessThan(p.contactShadowOpacity, 0.4) }
    }

    func testParticleAndPropCounts() {
        let low = GraphicsTier.low.profile, high = GraphicsTier.high.profile
        XCTAssertEqual(high.particles(36), 36)
        XCTAssertEqual(low.particles(36), 18)
        XCTAssertEqual(GraphicsTier.standard.profile.particles(36), 27)
        XCTAssertEqual(low.particles(1), 1)
        XCTAssertEqual(low.particles(0), 0)
        XCTAssertEqual(low.props(10), 5)
        XCTAssertEqual(high.props(10), 10)
    }

    func testIncludedPropsAreSpreadEvenly() {
        for tier in GraphicsTier.allCases {
            let p = tier.profile
            XCTAssertTrue(p.includesProp(at: 0), "\(tier) keeps the first prop")
            XCTAssertFalse(p.includesProp(at: -1))
            for n in [4, 10, 24] {
                let kept = (0..<n).filter { p.includesProp(at: $0) }
                let expected = Int((Double(n) * p.propDensity + 1 - p.propDensity + 1e-9).rounded(.down))
                XCTAssertEqual(kept.count, min(n, expected), "\(tier) n=\(n)")
                // Never two gaps in a row when at least half are kept.
                if p.propDensity >= 0.5 {
                    for i in 0..<(n - 2) {
                        XCTAssertTrue(kept.contains(i) || kept.contains(i + 1) || kept.contains(i + 2))
                    }
                }
            }
        }
        // The low tier keeps about every other prop, not the first half.
        let low = GraphicsTier.low.profile
        let kept = (0..<10).filter { low.includesProp(at: $0) }
        XCTAssertGreaterThan(kept.last ?? 0, 6)
    }
}
