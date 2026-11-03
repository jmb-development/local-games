import XCTest
import AppUI
@testable import PartyBoard

/// The 3D board's layout, tile styles and camera maths.
final class PartyBoardBoard3DTests: XCTestCase {
    typealias L = BoardLayout3D

    private func flat(_ v: SIMD3<Double>) -> SIMD2<Double> { SIMD2(v.x, v.z) }
    private func dist(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double { ((a - b) * (a - b)).sum().squareRoot() }

    // MARK: Layout

    func testSpacesLieOnTheMatAndTilesNeverTouch() {
        for s in Board.spaces {
            let p = L.position(of: s.id)
            let r = TileStyle.of(s).radius
            XCTAssertLessThanOrEqual(abs(p.x) + r, L.matHalf.x, "space \(s.id) hangs off the mat")
            XCTAssertLessThanOrEqual(abs(p.z) + r, L.matHalf.z, "space \(s.id) hangs off the mat")
            XCTAssertGreaterThan(p.y, L.matTop, "tiles stand on the mat")
        }
        for a in Board.spaces {
            for b in Board.spaces where b.id > a.id {
                let gap = dist(flat(L.position(of: a.id)), flat(L.position(of: b.id)))
                    - TileStyle.of(a).radius - TileStyle.of(b).radius
                XCTAssertGreaterThan(gap, 0.4, "tiles \(a.id) and \(b.id) touch")
            }
        }
    }

    func testBoardMappingKeepsTheStartNearestTheCamera() {
        let start = L.position(of: Board.startSpace)
        XCTAssertEqual(start.x, 0, accuracy: 1e-9)
        XCTAssertEqual(Board.spaces.map { L.position(of: $0.id).z }.max() ?? 0, start.z, accuracy: 1e-9)
        let corner = L.world(boardX: 1, boardY: Board.aspect)
        XCTAssertEqual(corner.x, L.scale / 2, accuracy: 1e-9)
        XCTAssertEqual(corner.z, L.scale * Board.aspect / 2, accuracy: 1e-9)
    }

    func testConnectionsCoverEveryStep() {
        XCTAssertEqual(L.connections.count, Board.spaces.reduce(0) { $0 + $1.next.count })
        XCTAssertTrue(L.connections.contains { $0.from == Board.bridgeFork && $0.to == Board.bridgeEntry })
        XCTAssertTrue(L.connections.contains { $0.from == Board.sugarBowlSpace && $0.to == Board.startSpace })
    }

    func testPathKindsKeepTheForksLoopStepsOnTheLoop() {
        XCTAssertEqual(L.pathKind(from: Board.bridgeFork, to: Board.bridgeFork + 1), .loop)
        XCTAssertEqual(L.pathKind(from: Board.sugarFork, to: Board.sugarFork + 1), .loop)
        XCTAssertEqual(L.pathKind(from: Board.bridgeFork, to: Board.bridgeEntry), .bridge)
        XCTAssertEqual(L.pathKind(from: 28, to: Board.bridgeExit), .bridge)
        XCTAssertEqual(L.pathKind(from: Board.sugarFork, to: Board.sugarBowlSpace), .shortcut)
        XCTAssertEqual(L.pathKind(from: Board.sugarBowlSpace, to: Board.startSpace), .shortcut)
        let loopSteps = L.connections.filter { L.pathKind(from: $0.from, to: $0.to) == .loop }
        XCTAssertEqual(loopSteps.count, Board.loopCount, "every loop step drawn once")
    }

    func testSharedSpacesSpreadPiecesSoBasesDoNotOverlap() {
        XCTAssertEqual(L.seatOffset(slot: 0, of: 1), .zero)
        for count in 2...6 {
            let offsets = (0..<count).map { L.seatOffset(slot: $0, of: count) }
            for i in 0..<count {
                for j in (i + 1)..<count {
                    XCTAssertGreaterThanOrEqual(dist(offsets[i], offsets[j]), 2 * L.figureBaseRadius, "\(count) pieces")
                }
            }
            // The first piece stands nearest the camera.
            XCTAssertEqual(offsets.map(\.y).max() ?? 0, offsets[0].y, accuracy: 1e-9)
            // Crowds still stay round their own tile, short of the neighbours' middles.
            XCTAssertLessThan(L.ringRadius(count) + L.figureBaseRadius, 7.2)
        }
    }

    func testHopsArcBetweenSpacesAndBigJumpsGoHigherAndSlower() {
        let a = L.position(of: 3), b = L.position(of: 4)
        XCTAssertEqual(L.hop(from: a, to: b, t: 0), a)
        XCTAssertEqual(L.hop(from: a, to: b, t: 1), b)
        let mid = L.hop(from: a, to: b, t: 0.5)
        XCTAssertGreaterThan(mid.y, max(a.y, b.y) + 2)
        XCTAssertEqual(L.hop(from: a, to: b, t: 2), b, "clamped")
        XCTAssertEqual(L.hopDuration(distance: 9.6), PartyBoard.stepTime)
        let toaster = dist(flat(L.position(of: Board.toasterSpace)), flat(L.position(of: Board.toasterTarget)))
        XCTAssertGreaterThan(L.hopDuration(distance: toaster), PartyBoard.stepTime)
        XCTAssertLessThanOrEqual(L.hopDuration(distance: toaster), 1.1)
        XCTAssertGreaterThan(L.hopHeight(distance: toaster), L.hopHeight(distance: 9.6))
    }

    func testPiecesFaceWhereTheyHop() {
        XCTAssertEqual(L.yaw(facing: SIMD2(1, 0)), 0, accuracy: 1e-9)
        // Toward the camera (+z) is the resting yaw.
        XCTAssertEqual(L.yaw(facing: SIMD2(0, 1)), L.restYaw, accuracy: 1e-9)
        XCTAssertEqual(L.yaw(facing: .zero), L.restYaw)
    }

    // MARK: Tiles

    func testEveryCommonSpaceKindHasItsOwnShape() {
        func shape(_ kind: SpaceKind) -> TileShape {
            TileStyle.of(Board.space(Board.spaces(of: kind)[0])).shape
        }
        let common: [SpaceKind] = [.start, .crumbs, .spill, .ingredient, .fortune, .duel, .toaster, .tipJar, .sugarCube,
                                   .lazySusan]
        XCTAssertEqual(Set(common.map(shape)).count, common.count, "a shape per kind, so colour is not the only cue")
        for s in Board.spaces {
            let style = TileStyle.of(s)
            XCTAssertGreaterThanOrEqual(style.colour.contrast(with: style.ink), 2.4, "symbol on space \(s.id) readable")
            XCTAssertFalse(style.symbol.isEmpty)
        }
        // Ingredients share a shape but each has its own colour and symbol.
        let ingredients = Ingredient.allCases.map { TileStyle.colour(of: $0) }
        XCTAssertEqual(Set(ingredients).count, Ingredient.allCases.count)
        XCTAssertEqual(Set(Ingredient.allCases.map(\.symbol)).count, Ingredient.allCases.count)
    }

    // MARK: Camera

    private let portrait = BoardViewport(width: 375, height: 667, top: 190, bottom: 110)
    private let bigPortrait = BoardViewport(width: 440, height: 956, top: 210, bottom: 120)
    private let landscape = BoardViewport(width: 667, height: 375, top: 60, bottom: 70)

    func testOverviewShowsTheWholeBoardInTheFreeArea() {
        for viewport in [portrait, bigPortrait, landscape, BoardViewport(width: 320, height: 568, top: 170, bottom: 100)] {
            let pose = BoardCamera.overview(in: viewport)
            XCTAssertTrue(BoardCamera.fits(L.overviewPoints, pose, in: viewport), "\(viewport)")
            // As close as it can: a little nearer and something falls outside.
            var nearer = pose
            nearer.distance *= 0.9
            XCTAssertFalse(BoardCamera.fits(L.overviewPoints, BoardCamera.centred(nearer, points: L.overviewPoints, in: viewport),
                                            in: viewport), "\(viewport) could be closer")
        }
    }

    func testFollowShotPutsThePieceInTheMiddleOfTheFreeArea() {
        for id in [0, 7, 15, 22, 29] {
            let subject = L.position(of: id)
            let pose = BoardCamera.follow(subject, in: portrait)
            let q = try? XCTUnwrap(pose.project(subject, in: portrait))
            XCTAssertEqual(q?.x ?? 9, portrait.regionCentre.x, accuracy: 1e-3)
            XCTAssertEqual(q?.y ?? 9, portrait.regionCentre.y, accuracy: 1e-3)
            XCTAssertLessThan(pose.distance, BoardCamera.overview(in: portrait).distance, "follow is closer")
        }
    }

    func testCameraStaysInsideTheTabletopRules() {
        XCTAssertTrue(AppTheme.TabletopCamera.fieldOfView.contains(Float(BoardCamera.fov)))
        for e in [BoardCamera.followElevation, BoardCamera.overviewElevation] {
            XCTAssertTrue(AppTheme.TabletopCamera.elevation.contains(Float(e)))
        }
        let overview = BoardCamera.overview(in: portrait)
        for zoom in stride(from: 0.0, through: 1.0, by: 0.1) {
            let pose = BoardCameraDirector.pose(zoom: zoom, subject: L.position(of: 9), overview: overview, in: portrait)
            XCTAssertTrue(AppTheme.TabletopCamera.elevation.contains(Float(pose.elevation)))
            XCTAssertGreaterThan(pose.eye.y, 0)
        }
        XCTAssertEqual(BoardCameraDirector.pose(zoom: 1, subject: L.position(of: 9), overview: overview, in: portrait), overview)
        XCTAssertEqual(BoardCameraDirector.pose(zoom: 0.4, subject: nil, overview: overview, in: portrait), overview)
    }

    func testDirectorFollowsMovesAndPullsBackBetweenTurns() {
        typealias D = BoardCameraDirector
        XCTAssertEqual(D.autoZoom(phase: .moving), 0)
        XCTAssertLessThan(D.autoZoom(phase: .event), D.autoZoom(phase: .roll))
        XCTAssertLessThan(D.autoZoom(phase: .fork), D.autoZoom(phase: .roll))
        XCTAssertGreaterThan(D.autoZoom(phase: .duel), D.autoZoom(phase: .roll))
        // Pinching: fingers apart moves in, together moves out, always inside 0...1.
        XCTAssertLessThan(D.pinched(from: 0.5, magnification: 1.5), 0.5)
        XCTAssertGreaterThan(D.pinched(from: 0.5, magnification: 0.7), 0.5)
        XCTAssertEqual(D.pinched(from: 0.5, magnification: 1), 0.5, accuracy: 1e-12)
        XCTAssertEqual(D.pinched(from: 0.9, magnification: 0.01), 1)
        XCTAssertEqual(D.pinched(from: 0.1, magnification: 50), 0)
    }

    func testViewportKeepsSomeRoomWhateverTheHUD() {
        let v = BoardViewport(width: 375, height: 667, top: 900, bottom: 900)
        let r = v.region
        XCTAssertGreaterThan(r.maxY - r.minY, 0.3)
        XCTAssertEqual(BoardViewport(width: 375, height: 667).regionCentre, .zero)
    }
}

/// Pieces hop space by space, on time.
final class PartyBoardHopPlanTests: XCTestCase {
    func testAPlanHopsEverySpaceInTurnAndEndsOnTheLast() {
        let path = [3, 4, 5, 6]
        let plan = HopPlan(points: path.map { BoardLayout3D.position(of: $0) }, start: 10)
        XCTAssertEqual(plan.durations.count, 3)
        XCTAssertEqual(plan.total, 3 * PartyBoard.stepTime, accuracy: 1e-9)
        // The host's moving phase lasts hops x stepTime + 0.15 s, so the 3D hops never run past it.
        XCTAssertLessThanOrEqual(plan.total, Double(path.count - 1) * PartyBoard.stepTime + 0.15)
        let before = plan.sample(at: 9)
        XCTAssertEqual(before.position, BoardLayout3D.position(of: 3))
        XCTAssertFalse(before.done)
        XCTAssertEqual(before.landed, 0)
        let mid = plan.sample(at: 10 + PartyBoard.stepTime * 1.5)
        XCTAssertEqual(mid.landed, 1)
        XCTAssertGreaterThan(mid.position.y, BoardLayout3D.position(of: 4).y)
        XCTAssertNotEqual(mid.yaw, BoardLayout3D.restYaw, "faces along the hop")
        let after = plan.sample(at: 20)
        XCTAssertTrue(after.done)
        XCTAssertEqual(after.landed, 3)
        XCTAssertEqual(after.position, BoardLayout3D.position(of: 6))
        XCTAssertEqual(after.yaw, BoardLayout3D.restYaw)
    }

    func testEveryOrdinaryStepTakesOneStepTimeSoNoMoveOverrunsTheHost() {
        // Any path the host sends (the loop, the bridge, the shortcut) hops in exactly hops x stepTime, so the
        // piece lands before the moving phase ends (hops x stepTime + 0.15 s).
        for c in BoardLayout3D.connections {
            XCTAssertEqual(BoardLayout3D.hopDurations(path: [c.from, c.to]), [PartyBoard.stepTime],
                           "step \(c.from) to \(c.to)")
        }
        let bridge = [Board.bridgeFork, 26, 27, 28, Board.bridgeExit]
        let shortcut = [Board.sugarFork, Board.sugarBowlSpace, Board.startSpace]
        for path in [Array(0..<Board.loopCount) + [0], bridge, shortcut] {
            let plan = HopPlan(points: path.map { BoardLayout3D.position(of: $0) }, start: 0,
                               durations: BoardLayout3D.hopDurations(path: path))
            XCTAssertLessThanOrEqual(plan.total, Double(path.count - 1) * PartyBoard.stepTime + 0.15, "\(path)")
        }
        // The toaster's launch is not a step: it keeps its longer leap.
        XCTAssertGreaterThan(BoardLayout3D.hopDurations(path: [Board.toasterSpace, Board.toasterTarget])[0],
                             PartyBoard.stepTime)
    }

    func testEmptyAndSingleSpacePlansAreAlreadyDone() {
        XCTAssertTrue(HopPlan(points: [], start: 0).sample(at: 1).done)
        let one = HopPlan(points: [BoardLayout3D.position(of: 2)], start: 5)
        XCTAssertTrue(one.sample(at: 0).done)
        XCTAssertEqual(one.sample(at: 0).position, BoardLayout3D.position(of: 2))
    }

    func testTheToasterLeapIsOneLongerHop() {
        let plan = HopPlan(points: [Board.toasterSpace, Board.toasterTarget].map { BoardLayout3D.position(of: $0) }, start: 0)
        XCTAssertEqual(plan.durations.count, 1)
        XCTAssertGreaterThan(plan.total, PartyBoard.stepTime)
        let peak = plan.sample(at: plan.total / 2).position.y
        XCTAssertGreaterThan(peak, BoardLayout3D.position(of: Board.toasterSpace).y + 8)
    }
}
