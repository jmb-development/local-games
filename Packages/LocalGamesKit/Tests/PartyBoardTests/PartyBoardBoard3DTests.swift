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
    /// iPhone SE (375 x 667) with the board's HUD at the roll: bars 64 + strip and status row, Roll button bar.
    private let smallestPhone = BoardViewport(width: 375, height: 667, top: 196, bottom: 84)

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
        for phase in [PartyBoard.Phase.roll, .moving, .fork, .event, .duel] {
            for mover in [0, 7, 15, 22, 29] {
                let shot = BoardCameraDirector.shot(phase: phase, moverSpace: mover, path: [mover, Board.space(mover).next[0]],
                                                    forkFrom: mover, forkOptions: Board.space(mover).next,
                                                    overview: overview, in: portrait)
                for zoom in stride(from: 0.0, through: 1.0, by: 0.25) {
                    let pose = BoardCameraDirector.pose(zoom: zoom, shot: shot, overview: overview)
                    XCTAssertTrue(AppTheme.TabletopCamera.elevation.contains(Float(pose.elevation)), "\(phase) \(pose.elevation)")
                    XCTAssertGreaterThan(pose.eye.y, 0)
                    XCTAssertGreaterThanOrEqual(pose.distance, BoardCamera.followDistance - 1e-6, "never closer than the close shot")
                }
                XCTAssertEqual(BoardCameraDirector.pose(zoom: 1, shot: shot, overview: overview), overview)
                XCTAssertEqual(BoardCameraDirector.pose(zoom: 0, shot: shot, overview: overview), shot)
            }
        }
        XCTAssertEqual(BoardCameraDirector.shot(phase: .roll, moverSpace: nil, path: [], forkFrom: nil, forkOptions: nil,
                                                overview: overview, in: portrait), overview)
    }

    func testEveryPhaseFramesWhatMattersInsideTheFreeArea() {
        typealias D = BoardCameraDirector
        for viewport in [portrait, bigPortrait, smallestPhone] {
            let overview = BoardCamera.overview(in: viewport)
            for mover in Board.spaces.map(\.id) {
                // The roller (with its name card) is always in the roll shot.
                let roll = D.shot(phase: .roll, moverSpace: mover, path: [], forkFrom: nil, forkOptions: nil, overview: overview,
                                  in: viewport)
                XCTAssertTrue(BoardCamera.fits(BoardShot.roll(mover: mover, ahead: 0, yaw: roll.yaw), roll, in: viewport),
                              "roll from \(mover)")
                // The landing: the tile with room for a crowd, and the hop that got it there.
                let path = [mover, Board.space(mover).next[0]]
                let event = D.shot(phase: .event, moverSpace: path[1], path: path, forkFrom: nil, forkOptions: nil,
                                   overview: overview, in: viewport)
                XCTAssertTrue(BoardCamera.fits(BoardShot.event(mover: path[1], path: path), event, in: viewport))
            }
            // Both ways at each fork, with their labels.
            for fork in [Board.bridgeFork, Board.sugarFork] {
                let options = Board.space(fork).next
                let shot = D.shot(phase: .fork, moverSpace: fork, path: [], forkFrom: fork, forkOptions: options,
                                  overview: overview, in: viewport)
                XCTAssertTrue(BoardCamera.fits(BoardShot.fork(from: fork, options: options, ahead: 0), shot, in: viewport))
            }
            // A standoff shows everyone.
            XCTAssertEqual(D.shot(phase: .duel, moverSpace: 10, path: [], forkFrom: nil, forkOptions: nil, overview: overview,
                                  in: viewport), overview)
            // The toaster's leap is framed end to end.
            let leap = [Board.toasterSpace, Board.toasterTarget]
            let shot = D.shot(phase: .event, moverSpace: Board.toasterTarget, path: leap, forkFrom: nil, forkOptions: nil,
                              overview: overview, in: viewport)
            XCTAssertTrue(BoardCamera.fits(BoardShot.move(path: leap), shot, in: viewport))
        }
    }

    /// Every move up to six hops: one still shot that holds the whole path, arcs and die included, or (too long
    /// for readable pieces) a pan whose shot holds the flying piece at every moment of the move.
    func testMovesKeepTheMoverInViewEveryFrame() {
        for viewport in [smallestPhone, bigPortrait] {
            let overview = BoardCamera.overview(in: viewport)
            for start in 0..<Board.loopCount {
                for hops in 1...6 {
                    var path = [start]
                    for _ in 0..<hops { path.append(Board.space(path[path.count - 1]).next.last ?? 0) }
                    if let still = BoardCameraDirector.moveShot(path: path, overview: overview, in: viewport) {
                        XCTAssertTrue(BoardCamera.fits(BoardShot.move(path: path), still, in: viewport), "\(path)")
                        continue
                    }
                    let windows = BoardCameraDirector.moveWindows(path: path, overview: overview, in: viewport)
                    XCTAssertEqual(windows.count, path.count)
                    let plan = HopPlan(points: path.map { L.position(of: $0) }, start: 0, durations: L.hopDurations(path: path))
                    for t in stride(from: 0.0, through: plan.total, by: 1.0 / 60) {
                        let s = plan.sample(at: t)
                        guard let pose = BoardCameraDirector.panned(windows, landed: s.landed, progress: s.progress) else {
                            return XCTFail("no pan")
                        }
                        let piece = BoardShot.column(s.position, radius: L.figureBaseRadius, height: L.figureHeight)
                        XCTAssertTrue(BoardCamera.fits(piece, pose, in: viewport), "\(path) at \(t)")
                    }
                }
            }
        }
    }

    /// The smallest supported phone (SE, 375 x 667) with the board's HUD: the roll keeps the mover readable (the
    /// base at least 22 points across), the close shot about 50. (Every space and both phone sizes:
    /// `PartyBoardCameraCompositionTests`.)
    func testShotsKeepPiecesReadableOnTheSmallestPhone() {
        let v = smallestPhone
        let overview = BoardCamera.overview(in: v)
        func baseWidth(_ pose: BoardCameraPose, at p: SIMD3<Double>) -> Double {
            let r = L.figureBaseRadius
            guard let a = pose.project(p - pose.right * r, in: v), let b = pose.project(p + pose.right * r, in: v) else { return 0 }
            return (b.x - a.x) / 2 * v.width
        }
        for mover in Board.spaces.map(\.id) {
            let roll = BoardCameraDirector.shot(phase: .roll, moverSpace: mover, path: [], forkFrom: nil, forkOptions: nil,
                                                overview: overview, in: v)
            XCTAssertGreaterThanOrEqual(baseWidth(roll, at: L.position(of: mover)), 22, "roll on \(mover)")
        }
        let close = BoardCamera.framing(BoardShot.event(mover: 3, path: []), in: v, overview: overview)
        XCTAssertEqual(close.distance, BoardCamera.followDistance, accuracy: 1e-6)
        XCTAssertGreaterThan(baseWidth(close, at: L.position(of: 3)), 40)
    }

    func testPiecesOutOfShotGetACueOnTheEdgeOfTheFreeArea() {
        let v = BoardViewport(width: 375, height: 667, top: 200, bottom: 100)
        let free = v.freeRect
        // Inside: no cue.
        XCTAssertNil(v.edgeCue(for: SIMD2(0, v.regionCentre.y), inset: 26))
        // Off to the right: on the right edge, pointing right.
        let right = try? XCTUnwrap(v.edgeCue(for: SIMD2(1.6, v.regionCentre.y), inset: 26))
        XCTAssertEqual(right?.x ?? 0, free.maxX - 26, accuracy: 1e-9)
        XCTAssertEqual(right?.angle ?? 9, 0, accuracy: 1e-9)
        // Under the top HUD (on screen, but covered): a cue on the free area's top edge, pointing up.
        let under = try? XCTUnwrap(v.edgeCue(for: SIMD2(0, 0.9), inset: 26))
        XCTAssertEqual(under?.y ?? 0, free.minY + 26, accuracy: 1e-9)
        XCTAssertLessThan(under?.angle ?? 0, 0)
        // Behind the camera: at the bottom.
        XCTAssertEqual(v.edgeCue(for: nil, inset: 26)?.y ?? 0, free.maxY - 26, accuracy: 1e-9)
        // A blocked corner pushes the cue out of it, and nothing is framed under it.
        let corner = BoardViewport.Rect(minX: 300, minY: 470, maxX: 375, maxY: 567)
        let blocked = BoardViewport(width: 375, height: 667, top: 200, bottom: 100, blocked: [corner])
        let cue = try? XCTUnwrap(blocked.edgeCue(for: SIMD2(1.5, -0.6), inset: 26))
        XCTAssertFalse(corner.contains(SIMD2(cue?.x ?? 0, cue?.y ?? 0), pad: 25))
        let overview = BoardCamera.overview(in: blocked)
        for p in L.overviewPoints {
            guard let q = overview.project(p, in: blocked) else { return XCTFail("behind") }
            XCTAssertFalse(corner.contains(blocked.points(q)))
        }
        // Rounded, so a gliding camera rarely re-draws the cues.
        let q = BoardEdgeCue(x: 101, y: 52.9, angle: 0.3).quantised()
        XCTAssertEqual(q.x, 102)
        XCTAssertEqual(q.y, 54)
        XCTAssertEqual(q.angle, Double.pi / 12, accuracy: 1e-9)
    }

    func testCameraSpringSmoothsWithoutOvershootAtAnyFrameRate() {
        let a = BoardCameraPose(target: SIMD3(0, 0, 0), distance: 80, elevation: 44, yaw: -20)
        let b = BoardCameraPose(target: SIMD3(30, 0, -20), distance: 200, elevation: 55, yaw: 25)
        func run(hz: Double) -> [BoardCameraPose] {
            var spring = BoardCameraSpring()
            spring.reset(to: a)
            return (0..<Int(hz)).map { _ in spring.step(toward: b, dt: 1 / hz) }
        }
        let sixty = run(hz: 60), oneTwenty = run(hz: 120)
        for pose in sixty + oneTwenty {
            XCTAssertLessThanOrEqual(pose.distance, b.distance + 1e-6, "no overshoot")
            XCTAssertLessThanOrEqual(pose.target.x, b.target.x + 1e-6)
            XCTAssertLessThanOrEqual(pose.yaw, b.yaw + 1e-6)
        }
        // Same place after a tenth of a second whatever the frame rate, and settled after half a second.
        XCTAssertEqual(sixty[5].distance, oneTwenty[11].distance, accuracy: 1e-6)
        XCTAssertEqual(sixty[29].distance, b.distance, accuracy: 1)
        XCTAssertEqual(sixty[29].yaw, b.yaw, accuracy: 0.5)
        XCTAssertLessThan(sixty[0].distance, a.distance + (b.distance - a.distance) * 0.2, "smooths, does not jump")
        // The yaw goes the short way round.
        var wrap = BoardCameraSpring()
        wrap.reset(to: BoardCameraPose(target: .zero, distance: 100, elevation: 45, yaw: 170))
        let turned = wrap.step(toward: BoardCameraPose(target: .zero, distance: 100, elevation: 45, yaw: -170), dt: 0.05)
        XCTAssertGreaterThan(turned.yaw, 170)
        // No pose yet: snaps.
        var fresh = BoardCameraSpring()
        XCTAssertEqual(fresh.step(toward: b, dt: 1 / 60), b)
    }

    func testAYawedCameraProjectsLikeTheUnturnedOneTurnedRoundTheTarget() {
        // Turning the camera by yaw round its target is the same as turning the table the other way.
        let v = portrait
        let target = SIMD3<Double>(4, 1.5, -6)
        let turned = BoardCameraPose(target: target, distance: 120, elevation: 48, yaw: 30)
        let square = BoardCameraPose(target: target, distance: 120, elevation: 48, yaw: 0)
        let r = -30 * Double.pi / 180
        for p in [SIMD3<Double>(0, 0, 0), SIMD3(20, 3, 10), SIMD3(-15, 0, -25)] {
            let d = p - target
            let q = target + SIMD3(d.x * cos(r) + d.z * sin(r), d.y, -d.x * sin(r) + d.z * cos(r))
            let a = turned.project(p, in: v), b = square.project(q, in: v)
            XCTAssertEqual(a?.x ?? 9, b?.x ?? 8, accuracy: 1e-9)
            XCTAssertEqual(a?.y ?? 9, b?.y ?? 8, accuracy: 1e-9)
        }
        XCTAssertEqual(BoardCamera.turn(from: 170, to: -170), 20, accuracy: 1e-9)
        XCTAssertEqual(BoardCamera.turn(from: -30, to: 30), 60, accuracy: 1e-9)
    }

    func testPiecesSquashStretchAndSettle() {
        XCTAssertEqual(PieceBounce.squash(since: 0), 1)
        XCTAssertEqual(PieceBounce.squash(since: PieceBounce.squashTime), 1 - PieceBounce.landDepth, accuracy: 1e-9)
        let after = stride(from: PieceBounce.squashTime, to: PieceBounce.settleTime, by: 0.005).map { PieceBounce.squash(since: $0) }
        XCTAssertLessThan(after.max() ?? 2, 1 + PieceBounce.landDepth * 0.1, "one small overshoot at most")
        XCTAssertEqual(PieceBounce.squash(since: PieceBounce.settleTime - 0.001), 1, accuracy: 0.005)
        XCTAssertEqual(PieceBounce.squash(since: 5), 1)
        for u in [0.0, 0.5, 1.0] {
            XCTAssertEqual(PieceBounce.stretch(progress: u), 1, accuracy: 1e-9)
        }
        XCTAssertGreaterThan(PieceBounce.stretch(progress: 0.25), 1.05)
        XCTAssertGreaterThan(PieceBounce.lean(progress: 0.25), 0)
        XCTAssertLessThan(PieceBounce.lean(progress: 0.75), 0)
        XCTAssertLessThan(abs(PieceBounce.lean(progress: 0.25)), 0.11, "about 6 degrees at most")
        XCTAssertEqual(PieceBounce.width(forHeight: 0.81), 1 / 0.9, accuracy: 1e-9)
    }

    func testPinchingZoomsBetweenTheShotAndTheWholeBoard() {
        typealias D = BoardCameraDirector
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
        XCTAssertEqual(after.progress, 1)
        XCTAssertEqual(plan.sample(at: 10 + PartyBoard.stepTime * 1.5).progress, 0.5, accuracy: 1e-9)
        XCTAssertEqual(before.progress, 0)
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
