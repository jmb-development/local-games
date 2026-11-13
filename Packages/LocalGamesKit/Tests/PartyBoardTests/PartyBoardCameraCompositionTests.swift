import XCTest
@testable import PartyBoard

/// The board camera's composition, checked with the same projection the 3D board renders with, for every space
/// on the board, on the two phone sizes the board is tuned for, with the board's HUD in place.
///
/// HUD insets (points), from the 402 x 874 simulator screenshots of the last build (3 px a point) and the layout
/// in `BoardScreen`. Measured: the navigation bar ends 115 pt down (62 status bar + 53 bar), the old seat strip
/// was 73 pt tall (28 pt avatar, name, scores, 4 + 4 padding inside and out), the status row 45 pt, the Roll bar
/// starts 763 pt down (111 pt with the home indicator), and the event card added 63 pt plus 8 spacing. The new
/// strip puts a 20 pt avatar beside the name over the scores: 20 + 2 + 13 + 8 + 8 = 51 pt (22 less), and the event
/// message is a short line inside the status row (the card is gone). So the top HUD ends at the bar's bottom + 4
/// padding + 51 strip + 8 + 45 status row + 8 air = bar + 116:
///
///   393 x 852 (iPhone 15/16, 59 pt status bar):  top 59 + 53 + 116 = 228; bottom 118 at the roll (Roll bar,
///                                                 home indicator, 8 air), 128 with the recipe card (moving, landing),
///                                                 180 with a fork's two choices. Free area at the roll 393 x 506.
///   375 x 667 (iPhone SE, 20 pt status bar):     top 20 + 53 + 116 = 189; bottom 84 / 94 / 146 (no home
///                                                 indicator). Free area at the roll 375 x 394.
///
/// (The camera itself uses the heights measured on the phone at run time, `BoardStage.viewport`.)
final class PartyBoardCameraCompositionTests: XCTestCase {
    typealias L = BoardLayout3D
    typealias D = BoardCameraDirector

    struct Phone {
        let name: String
        let roll: BoardViewport
        let fork: BoardViewport
        let event: BoardViewport
        let move: BoardViewport
        /// The smallest the mover may be drawn in a composed shot (points, head to foot; it is 30 or more from most
        /// spaces, see the printed medians).
        let smallestMover: Double
        /// The smallest during a move: the Sugar Bowl shortcut crosses the middle of the board, and with the
        /// piece in the middle of the screen that hop needs about half the board in view. Nine moves in ten keep
        /// the mover at `smallestMover` or larger.
        let smallestMoving: Double
    }

    static let phones = [
        Phone(name: "393x852",
              roll: BoardViewport(width: 393, height: 852, top: 228, bottom: 118),
              fork: BoardViewport(width: 393, height: 852, top: 228, bottom: 180),
              event: BoardViewport(width: 393, height: 852, top: 228, bottom: 128),
              move: BoardViewport(width: 393, height: 852, top: 228, bottom: 128),
              smallestMover: 26, smallestMoving: 16),
        Phone(name: "375x667",
              roll: BoardViewport(width: 375, height: 667, top: 189, bottom: 84),
              fork: BoardViewport(width: 375, height: 667, top: 189, bottom: 146),
              event: BoardViewport(width: 375, height: 667, top: 189, bottom: 94),
              move: BoardViewport(width: 375, height: 667, top: 189, bottom: 94),
              smallestMover: 20, smallestMoving: 12),
    ]

    /// Inside the free area with this much of its half size to spare (the shots keep 8%).
    let margin = 0.04

    private func figure(at foot: SIMD3<Double>) -> [SIMD3<Double>] {
        BoardShot.column(foot, radius: L.figureBaseRadius, height: L.figureHeight)
    }

    private func screen(_ p: SIMD3<Double>, _ pose: BoardCameraPose, _ v: BoardViewport) -> SIMD2<Double>? {
        pose.project(p, in: v).map(v.points)
    }

    /// Every point projects inside the free area's rectangle in points (clear of the top HUD, the status row, the
    /// action bar and the whole-board button beside it) and under no blocked rectangle.
    private func assertClearOfHUD(_ points: [SIMD3<Double>], _ pose: BoardCameraPose, _ v: BoardViewport, _ what: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let free = v.freeRect
        for p in points {
            guard let q = screen(p, pose, v) else { return XCTFail("\(what): behind the camera", file: file, line: line) }
            if !free.contains(q, pad: 0.01) || v.blocked.contains(where: { $0.contains(q) }) {
                return XCTFail("\(what): \(q) is under the HUD (free \(free))", file: file, line: line)
            }
        }
    }

    /// Where `foot` stands in the free area (fractions: 0 leading ... 1 trailing, 0 top ... 1 bottom).
    private func spot(_ foot: SIMD3<Double>, _ pose: BoardCameraPose, _ v: BoardViewport) -> SIMD2<Double>? {
        pose.project(foot, in: v).map { BoardCamera.spot($0, in: v) }
    }

    /// The mover's feet stand inside `BoardCamera.moverZone` (the middle 30% across, halfway to 82% down).
    private func assertCentred(_ foot: SIMD3<Double>, _ pose: BoardCameraPose, _ v: BoardViewport, _ what: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        guard let s = spot(foot, pose, v) else { return XCTFail("\(what): behind the camera", file: file, line: line) }
        let z = BoardCamera.moverZone
        XCTAssertTrue(s.x >= z.minX - 1e-6 && s.x <= z.maxX + 1e-6 && s.y >= z.minY - 1e-6 && s.y <= z.maxY + 1e-6,
                      "\(what): mover at \(s), outside the middle zone", file: file, line: line)
    }

    /// Every path of exactly `hops` hops from `start` the host can send as one move: along every branch from the
    /// start, and stopping at a fork (the move pauses there for a choice and goes on as a new path from it).
    private func paths(from start: Int, hops: Int) -> [[Int]] {
        var out = [[start]]
        for _ in 0..<hops {
            out = out.flatMap { p -> [[Int]] in
                let last = p[p.count - 1]
                if p.count > 1 && Board.space(last).next.count > 1 { return [] }
                return Board.space(last).next.map { p + [$0] }
            }
        }
        return out
    }

    /// The yaw a move from `start` begins at: the fork shot's at a fork, otherwise the roll shot's.
    private func turnYaw(from start: Int, _ phone: Phone) -> Double {
        let next = Board.space(start).next
        if next.count > 1 {
            return D.forkShot(from: start, options: next, overview: BoardCamera.overview(in: phone.fork), in: phone.fork).pose.yaw
        }
        return D.rollShot(mover: start, overview: BoardCamera.overview(in: phone.roll), in: phone.roll).pose.yaw
    }

    // MARK: The roll

    /// Every space as the mover's, alone, at the start crowd of four and with five others on their space, on both
    /// phones: the mover stands in the middle of the free area, two thirds down, readable, and the next six spaces
    /// along every branch are all inside the free area.
    func testRollShotCentresTheMoverAndShowsTheNextSixSpaces() {
        for phone in Self.phones {
          for sharing in [1, 4, 6] {
            let v = phone.roll
            let overview = BoardCamera.overview(in: v)
            var heights: [Double] = []
            var yaws: [Int: Int] = [:]
            var branchShort = 0
            for mover in Board.spaces.map(\.id) {
                let shot = D.rollShot(mover: mover, sharing: sharing, overview: overview, in: v)
                let pose = shot.pose
                let foot = BoardShot.moverFoot(mover, sharing: sharing, yaw: pose.yaw)
                let what = "\(phone.name) roll from \(mover) (\(sharing) there)"
                // The next six along the road, always; along every branch as far as `ahead`.
                let road = BoardShot.roadAhead(of: mover, steps: BoardShot.rollAhead)
                XCTAssertEqual(road.count, BoardShot.rollAhead, what)
                let framed = BoardShot.roll(mover: mover, ahead: shot.ahead, yaw: pose.yaw, sharing: sharing)
                    + road.flatMap { BoardShot.space($0) }
                XCTAssertTrue(BoardCamera.fits(framed, pose, in: v, margin: margin), what)
                assertClearOfHUD(framed, pose, v, what)
                for id in road + BoardShot.ahead(of: mover, steps: shot.ahead) {
                    assertClearOfHUD(BoardShot.space(id), pose, v, "\(what): space \(id)")
                }
                // Fewer than six on a side branch only where a side branch leaves within six, and only when one
                // more would make the mover too small; the next space on each branch then gets a cue off screen.
                if shot.ahead < BoardShot.rollAhead {
                    branchShort += 1
                    XCTAssertGreaterThan(BoardShot.ahead(of: mover, steps: BoardShot.rollAhead).count, road.count, what)
                    for id in D.aheadCueSpaces(from: mover, ahead: shot.ahead) {
                        let q = pose.project(L.position(of: id), in: v)
                        if !BoardCamera.fits([L.position(of: id)], pose, in: v) {
                            XCTAssertNotNil(v.edgeCue(for: q, inset: 26), "\(what): space \(id) off screen without a cue")
                        }
                    }
                }
                assertCentred(foot, pose, v, what)
                let height = BoardCamera.figureHeight(at: foot, pose, in: v)
                heights.append(height)
                XCTAssertGreaterThanOrEqual(height, phone.smallestMover, what)
                XCTAssertLessThanOrEqual(abs(pose.yaw), BoardCamera.yawLimit + 1e-9, what)
                XCTAssertGreaterThanOrEqual(pose.elevation, BoardCamera.followElevation - 1e-9)
                XCTAssertLessThanOrEqual(pose.elevation, BoardCamera.overviewElevation + 1e-9)
                XCTAssertGreaterThanOrEqual(pose.distance, BoardCamera.followDistance - 1e-6)
                yaws[Int(pose.yaw.rounded()), default: 0] += 1
            }
            let sorted = heights.sorted()
            XCTAssertLessThanOrEqual(branchShort, 12, "\(phone.name): side branches cut short only near the forks")
            print("CAMERA \(phone.name) sharing \(sharing) roll (side branch short from \(branchShort)): mover \(Int(sorted.first ?? 0))-\(Int(sorted.last ?? 0)) pt, median \(Int(sorted[sorted.count / 2])), yaws \(yaws.sorted { $0.key < $1.key })")
          }
        }
    }

    /// The road ahead runs up the screen: from most spaces the sixth space ahead stands above the mover, and on
    /// average the road climbs more than it runs sideways.
    func testRollShotTurnsTheRoadAheadUpTheScreen() {
        for phone in Self.phones {
            let v = phone.roll
            let overview = BoardCamera.overview(in: v)
            var up = 0, climbs = 0.0, sideways = 0.0
            for mover in 0..<Board.loopCount {
                let pose = D.rollShot(mover: mover, overview: overview, in: v).pose
                guard let m = screen(L.position(of: mover), pose, v) else { return XCTFail("behind") }
                var far = mover
                for _ in 0..<BoardShot.rollAhead { far = Board.space(far).next[0] }
                guard let a = screen(L.position(of: far), pose, v) else { return XCTFail("behind") }
                if a.y < m.y { up += 1 }
                climbs += max(0, m.y - a.y)
                sideways += abs(a.x - m.x)
            }
            print("CAMERA \(phone.name) road up the screen from \(up) of \(Board.loopCount) loop spaces")
            XCTAssertGreaterThanOrEqual(up, Board.loopCount * 2 / 3, phone.name)
            XCTAssertGreaterThan(climbs, sideways, phone.name)
        }
    }

    // MARK: Forks

    func testForkShotsShowBothWaysWithTheirLabels() {
        for phone in Self.phones {
            let v = phone.fork
            let overview = BoardCamera.overview(in: v)
            for fork in [Board.bridgeFork, Board.sugarFork] {
                let options = Board.space(fork).next
                let shot = D.forkShot(from: fork, options: options, overview: overview, in: v)
                let framed = BoardShot.fork(from: fork, options: options, ahead: shot.ahead - 1)
                XCTAssertTrue(BoardCamera.fits(framed, shot.pose, in: v, margin: margin), "\(phone.name) fork \(fork)")
                assertClearOfHUD(framed, shot.pose, v, "\(phone.name) fork \(fork)")
                XCTAssertGreaterThanOrEqual(BoardCamera.figureHeight(at: L.position(of: fork), shot.pose, in: v),
                                            BoardCamera.readableHeight)
                assertCentred(L.position(of: fork), shot.pose, v, "\(phone.name) fork \(fork)")
                XCTAssertGreaterThanOrEqual(shot.ahead, 1, "\(phone.name) fork \(fork) shows both ways")
                print("CAMERA \(phone.name) fork \(fork): \(shot.ahead) ahead, yaw \(Int(shot.pose.yaw))")
            }
        }
    }

    // MARK: Moves

    /// Every move of one to six hops from every space along every branch (every die roll), at the turn's yaw (the
    /// roll's, or the fork's for the rest of a move after a choice): the
    /// camera follows the piece space by space. At every frame (60 Hz) the piece with its die and every space it
    /// has still to pass are inside the free area and the piece's feet stand in the middle zone. The follow turns
    /// at most `yawStep` from one space to the next, and leads the piece a little.
    func testMovesFollowThePieceWithTheRoadAheadInFrame() {
        for phone in Self.phones {
            let v = phone.move
            let overview = BoardCamera.overview(in: v)
            var count = 0
            var smallest = Double.infinity
            var heights: [Double] = []
            var mostTurn = 0.0
            for start in Board.spaces.map(\.id) {
                let yaw = turnYaw(from: start, phone)
                for hops in 1...6 {
                    for path in paths(from: start, hops: hops) {
                        count += 1
                        let what = "\(phone.name) move \(path)"
                        let plan = HopPlan(points: path.map { L.position(of: $0) }, start: 0, durations: L.hopDurations(path: path))
                        let windows = D.moveWindows(path: path, yaw: yaw, overview: overview, in: v)
                        XCTAssertEqual(windows.count, path.count)
                        XCTAssertLessThanOrEqual(abs(BoardCamera.turn(from: yaw, to: windows.first?.yaw ?? 999)), D.firstTurn + 1e-9, what)
                        for k in 1..<windows.count {
                            let turn = abs(BoardCamera.turn(from: windows[k - 1].yaw, to: windows[k].yaw))
                            mostTurn = max(mostTurn, turn)
                            XCTAssertLessThanOrEqual(turn, D.yawStep(from: path[k - 1], to: path[k]) + 1e-9, what)
                        }
                        for (i, w) in windows.enumerated() {
                            assertCentred(L.position(of: path[i]), w, v, "\(what) at space \(i)")
                        }
                        for t in stride(from: 0.0, through: plan.total + 0.05, by: 1.0 / 60) {
                            let s = plan.sample(at: t)
                            guard let pose = D.panned(windows, landed: s.landed, progress: s.progress) else {
                                return XCTFail("no shot")
                            }
                            let ground = L.position(of: path[min(s.landed, path.count - 1)])
                            let h = BoardCamera.figureHeight(at: ground, pose, in: v)
                            smallest = min(smallest, h)
                            heights.append(h)
                            var must = BoardShot.column(s.position, radius: L.figureBaseRadius,
                                                        height: L.figureHeight + BoardShot.dieTop)
                            for id in path[min(s.landed + 1, path.count - 1)...] { must += BoardShot.space(id) }
                            if !BoardCamera.fits(must, pose, in: v) {
                                return XCTFail("\(what) at \(t): something still to come is out of frame")
                            }
                            // The feet (on the ground under the hop) stay in the middle zone, lead and all.
                            assertCentred(SIMD3(s.position.x, ground.y, s.position.z), pose, v, "\(what) at \(t)")
                        }
                    }
                }
            }
            heights.sort()
            XCTAssertGreaterThanOrEqual(smallest, phone.smallestMoving, phone.name)
            XCTAssertGreaterThanOrEqual(heights[heights.count / 10], phone.smallestMover, phone.name)
            print("CAMERA \(phone.name) moves: \(count) paths followed, mover \(Int(smallest)) pt at the smallest, \(Int(heights[heights.count / 10])) at the 10th percentile, median \(Int(heights[heights.count / 2])), largest turn per hop \(Int(mostTurn))")
        }
    }

    /// The follow runs a little ahead of the piece mid-move, starts where the piece stands and ends on the landing.
    func testTheFollowLeadsThePieceALittle() {
        let v = Self.phones[0].move
        let overview = BoardCamera.overview(in: v)
        let path = [0, 1, 2, 3, 4]
        let windows = D.moveWindows(path: path, yaw: 0, overview: overview, in: v)
        XCTAssertEqual(D.panned(windows, landed: 0, progress: 0), windows[0])
        XCTAssertEqual(D.panned(windows, landed: 4, progress: 1), windows[4])
        // Mid-way through the second hop the camera is already past the halfway shot.
        guard let mid = D.panned(windows, landed: 1, progress: 0.5) else { return XCTFail("no shot") }
        let half = BoardCameraPose.blend(windows[1], windows[2], 0.5)
        let ahead = mid.target - half.target, step = windows[2].target - windows[1].target
        XCTAssertGreaterThan((ahead * step).sum(), 0, "leads")
        XCTAssertLessThan((ahead * ahead).sum().squareRoot(), (step * step).sum().squareRoot() * (D.lead + 1e-6))
    }

    /// Landing: the tile with room for a crowd and the hop that got the piece there, at the turn's yaw, with the
    /// mover in the middle of the free area.
    func testTheLandingIsFramed() {
        for phone in Self.phones {
            let v = phone.event
            let overview = BoardCamera.overview(in: v)
            for mover in Board.spaces.map(\.id) {
                for previous in Board.spaces.map(\.id) where Board.space(previous).next.contains(mover) {
                    let path = [previous, mover]
                    for yaw in [-BoardCamera.yawLimit, 0, BoardCamera.yawLimit] {
                        let shot = D.shot(phase: .event, moverSpace: mover, path: path, forkFrom: nil, forkOptions: nil, yaw: yaw,
                                          overview: overview, in: v)
                        XCTAssertEqual(shot.yaw, yaw)
                        XCTAssertTrue(BoardCamera.fits(BoardShot.event(mover: mover, path: path), shot, in: v, margin: margin))
                        assertClearOfHUD(BoardShot.event(mover: mover, path: path), shot, v, "\(phone.name) landing \(path)")
                        assertCentred(L.position(of: mover), shot, v, "\(phone.name) landing \(path)")
                    }
                }
            }
            let leap = [Board.toasterSpace, Board.toasterTarget]
            let shot = D.shot(phase: .event, moverSpace: Board.toasterTarget, path: leap, forkFrom: nil, forkOptions: nil, yaw: 10,
                              overview: overview, in: v)
            XCTAssertTrue(BoardCamera.fits(BoardShot.move(path: leap), shot, in: v, margin: margin))
        }
    }

    // MARK: The whole board

    func testWholeBoardShowsEverySpaceBetweenTheHUDs() {
        for phone in Self.phones {
            for v in [phone.roll, phone.fork, phone.event] {
                let pose = BoardCamera.overview(in: v)
                XCTAssertEqual(pose.yaw, 0)
                assertClearOfHUD(L.overviewPoints, pose, v, "\(phone.name) whole board")
                // Four pieces on the start: all inside too (the name card is not shown this far out).
                var crowd: [SIMD3<Double>] = []
                for slot in 0..<4 {
                    crowd += figure(at: L.piecePosition(space: Board.startSpace, slot: slot, of: 4))
                }
                assertClearOfHUD(crowd, pose, v, "\(phone.name) whole board crowd")
                let nearest = Board.spaces.map { BoardCamera.figureHeight(at: L.position(of: $0.id), pose, in: v) }
                XCTAssertGreaterThanOrEqual(nearest.min() ?? 0, 9, "\(phone.name): pieces findable on the whole board")
                print("CAMERA \(phone.name) whole board: figures \(Int(nearest.min() ?? 0))-\(Int(nearest.max() ?? 0)) pt")
            }
        }
    }

    // MARK: Pieces sharing a space

    /// Up to six pieces on one space, every yaw the camera uses, close and far: the mover stands nearest the
    /// camera, nobody's head is hidden behind someone nearer, and the mover's name card covers no head.
    func testSharedSpacesKeepEveryHeadInSightAndClearOfTheNameCard() {
        let v = Self.phones[0].roll
        let headRadius = 1.3
        for count in 1...6 {
            for yaw in BoardCamera.yawCandidates {
                for (distance, elevation) in [(BoardCamera.followDistance, BoardCamera.followElevation),
                                              (160.0, 50.0), (260.0, BoardCamera.overviewElevation)] {
                    let space = 4
                    let pose = BoardCameraPose(target: L.position(of: space), distance: distance, elevation: elevation, yaw: yaw)
                    let feet = (0..<count).map { L.piecePosition(space: space, slot: $0, of: count, cameraYaw: yaw) }
                    let depth = feet.map { ($0 - pose.eye) * pose.forward }.map { $0.sum() }
                    XCTAssertEqual(depth.min() ?? 0, depth[0], accuracy: 1e-9, "the mover stands nearest the camera")
                    let px = v.height / 2 / (distance * tan(BoardCamera.fov * Double.pi / 360))
                    func head(_ foot: SIMD3<Double>) -> SIMD2<Double>? {
                        screen(foot + SIMD3(0, L.figureHeight - headRadius, 0), pose, v)
                    }
                    // The name card's rectangle on screen.
                    let corners = BoardShot.nameplateCorners(foot: feet[0], yaw: yaw).compactMap { screen($0, pose, v) }
                    let card = BoardViewport.Rect(minX: corners.map(\.x).min() ?? 0, minY: corners.map(\.y).min() ?? 0,
                                                  maxX: corners.map(\.x).max() ?? 0, maxY: corners.map(\.y).max() ?? 0)
                    for i in 0..<count {
                        guard let h = head(feet[i]) else { return XCTFail("behind") }
                        XCTAssertFalse(card.contains(h, pad: headRadius * px), "\(count) on a space, yaw \(yaw), d \(distance): card over head \(i)")
                        // Nobody nearer the camera stands over this head on screen.
                        for j in 0..<count where j != i && depth[j] < depth[i] {
                            guard let foot = screen(feet[j], pose, v), let top = head(feet[j]) else { continue }
                            let body = BoardViewport.Rect(minX: foot.x - L.figureBaseRadius * px, minY: top.y - headRadius * px,
                                                          maxX: foot.x + L.figureBaseRadius * px, maxY: foot.y)
                            XCTAssertFalse(body.contains(h), "\(count) on a space, yaw \(yaw): piece \(j) hides head \(i)")
                        }
                    }
                }
            }
        }
    }

    /// Two to four pieces on a space (four at the start) stand in a staggered row: nobody directly behind anyone
    /// (every two at least `crowdPitch` apart across the screen), the mover in front, all on their own tile.
    func testSmallCrowdsStandInAStaggeredRow() {
        for count in 2...4 {
            for yaw in BoardCamera.yawCandidates {
                let pose = BoardCameraPose(target: .zero, distance: 120, elevation: 48, yaw: yaw)
                let offsets = (0..<count).map { L.seatOffset(slot: $0, of: count, cameraYaw: yaw) }
                let across = offsets.map { $0.x * pose.right.x + $0.y * pose.right.z }
                let near = offsets.map { -($0.x * pose.away.x + $0.y * pose.away.y) }
                for i in 0..<count {
                    for j in (i + 1)..<count {
                        XCTAssertGreaterThanOrEqual(abs(across[i] - across[j]), L.crowdPitch - 1e-9, "\(count) at yaw \(yaw)")
                    }
                }
                XCTAssertEqual(near.max() ?? 0, near[0], accuracy: 1e-9, "the mover in front")
                XCTAssertLessThan(abs(across[0]), L.crowdPitch, "the mover near the middle")
            }
            XCTAssertLessThan(L.crowdExtent(count), 7.2, "\(count) stay on their own tile")
        }
    }

    // MARK: The room

    /// The camera turns all the way round, so the kitchen has four walls; every shot's eye stands inside them
    /// (clear of the cabinets), so the camera never looks at the back of a wall.
    func testTheCameraStaysInsideTheKitchen() {
        let wallX = L.roomHalf.x + L.roomWallGap - 33, wallZ = L.roomHalf.z + L.roomWallGap - 33
        for phone in Self.phones {
            for v in [phone.roll, phone.fork, phone.event, phone.move] {
                let overview = BoardCamera.overview(in: v)
                var poses = [overview]
                for mover in Board.spaces.map(\.id) {
                    let roll = D.rollShot(mover: mover, sharing: 4, overview: overview, in: v).pose
                    poses.append(roll)
                    poses += D.moveWindows(path: BoardShot.roadAhead(of: mover, steps: 6).reduce([mover]) { $0 + [$1] }, yaw: roll.yaw,
                                           overview: overview, in: v)
                }
                // Glides between turns pull back mid-way (sampled with the tightest HUD, a fork's).
                let shots = v == phone.fork ? Board.spaces.map { D.rollShot(mover: $0.id, overview: overview, in: v).pose } : []
                for a in shots {
                    for b in shots {
                        let g = BoardCameraGlide.make(from: a, to: b, subject: figure(at: b.target), start: 0, in: v)
                        poses += stride(from: 0.0, through: 1, by: 0.1).map { g.pose(at: $0 * g.duration, toward: b) }
                    }
                }
                let far = poses.map { max(abs($0.eye.x) / wallX, abs($0.eye.z) / wallZ) }.max() ?? 9
                XCTAssertLessThan(far, 0.8, "\(phone.name): the eye comes within 20% of a wall")
            }
        }
    }

    func testPiecesAtRestFaceTheCamera() {
        XCTAssertEqual(L.restYaw(cameraYaw: 0), L.restYaw, accuracy: 1e-9)
        for yaw in BoardCamera.yawCandidates {
            let pose = BoardCameraPose(target: .zero, distance: 100, elevation: 45, yaw: yaw)
            // A figure built facing +x, turned by its rest yaw, faces back along the camera's line of sight.
            let r = L.restYaw(cameraYaw: yaw)
            let facing = SIMD2(cos(r), -sin(r))
            XCTAssertEqual((facing * -pose.away).sum(), 1, accuracy: 1e-9, "yaw \(yaw)")
        }
    }

    // MARK: Glides

    /// From any mover's roll shot to any other's: the glide is short, the new mover is inside the free area from
    /// part way through it (even with the smoothing spring behind it), the table turns the short way round, and
    /// the shot has settled well under a second after the change.
    func testGlidesToTheNextMoverAreShortAndKeepThemInView() {
        for phone in Self.phones {
            let v = phone.roll
            let overview = BoardCamera.overview(in: v)
            let shots = Board.spaces.map { D.rollShot(mover: $0.id, overview: overview, in: v).pose }
            var longest = 0.0, mostLift = 0.0, slowest = 0.0
            for a in Board.spaces.map(\.id) {
                for b in Board.spaces.map(\.id) where a != b {
                    let subject = figure(at: L.position(of: b))
                    let glide = BoardCameraGlide.make(from: shots[a], to: shots[b], subject: subject, start: 0, in: v)
                    longest = max(longest, glide.duration)
                    mostLift = max(mostLift, glide.lift)
                    XCTAssertLessThanOrEqual(glide.duration, 0.6 + 1e-9)
                    XCTAssertLessThanOrEqual(abs(BoardCamera.turn(from: shots[a].yaw, to: shots[b].yaw)), 2 * BoardCamera.yawLimit + 1e-9)
                    var spring = BoardCameraSpring()
                    spring.reset(to: shots[a])
                    let dt = 1.0 / 60
                    var settled: Double?
                    for k in 1...60 {
                        let t = Double(k) * dt
                        let shown = spring.step(toward: glide.pose(at: t, toward: shots[b]), dt: dt)
                        if t >= BoardCameraGlide.subjectInBy * glide.duration + 0.1 {
                            XCTAssertTrue(BoardCamera.fits(subject, shown, in: v), "\(phone.name) glide \(a) to \(b) at \(t)")
                        }
                        let off = shown.target - shots[b].target
                        if settled == nil, (off * off).sum().squareRoot() < 0.5, abs(shown.distance - shots[b].distance) < 1,
                           abs(BoardCamera.turn(from: shown.yaw, to: shots[b].yaw)) < 0.5 {
                            settled = t
                        }
                    }
                    slowest = max(slowest, settled ?? 9)
                }
            }
            XCTAssertLessThanOrEqual(slowest, 0.8, "\(phone.name): settles well under a second")
            print("CAMERA \(phone.name) glides: longest \(longest) s, settled by \(slowest) s, most pull-back \(Int(mostLift)) cm")
        }
    }

    // MARK: Looking around

    func testDraggingSlidesTheTableUnderTheFingerAndStaysOverTheMat() {
        let v = Self.phones[1].roll
        let overview = BoardCamera.overview(in: v)
        for mover in [0, 9, 20] {
            let shot = D.rollShot(mover: mover, overview: overview, in: v).pose
            let spot = shot.target
            guard let before = screen(spot, shot, v) else { return XCTFail("behind") }
            let drag = SIMD2<Double>(40, 30)
            let offset = D.dragged(from: .zero, translation: drag, pose: shot, in: v)
            let moved = D.pose(shot, panned: offset)
            guard let after = screen(spot, moved, v) else { return XCTFail("behind") }
            // The table point under the finger follows it (within a fifth: the tilt is not uniform).
            XCTAssertEqual(after.x - before.x, drag.x, accuracy: drag.x * 0.2, "mover \(mover)")
            XCTAssertEqual(after.y - before.y, drag.y, accuracy: drag.y * 0.2, "mover \(mover)")
            // A wild fling stops with the shot's target still over the placemat.
            let far = D.dragged(from: .zero, translation: SIMD2(-5000, 9000), pose: shot, in: v)
            let flung = D.pose(shot, panned: far)
            XCTAssertLessThanOrEqual(abs(flung.target.x), L.matHalf.x + 1e-9)
            XCTAssertLessThanOrEqual(abs(flung.target.z), L.matHalf.z + 1e-9)
        }
    }
}
