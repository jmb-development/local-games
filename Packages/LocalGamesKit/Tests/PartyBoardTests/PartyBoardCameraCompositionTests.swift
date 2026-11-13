import XCTest
@testable import PartyBoard

/// The board camera's composition, checked with the same projection the 3D board renders with, for every space
/// on the board, on the two phone sizes the board is tuned for, with the board's HUD in place.
///
/// HUD insets (points). 393 x 852 (iPhone 15/16), logged from the app at the roll: top 254, bottom 118. 375 x 667
/// (iPhone SE), scaled from those: the top loses the taller phone's status and navigation bars (113 pt measured
/// in the screenshot) and gains the SE's 20 + 44, so 205; the bottom loses the 34 pt home indicator, so 84. The
/// other bars, from `BoardActionBar` and `NoteToast`: a fork's two choices make the bottom bar about 62 pt taller
/// (180 / 146), the event toast adds about 90 to the top (344 / 295), and while a piece moves the bar shows the
/// recipe (128 / 94, rounded up).
final class PartyBoardCameraCompositionTests: XCTestCase {
    typealias L = BoardLayout3D
    typealias D = BoardCameraDirector

    struct Phone {
        let name: String
        let roll: BoardViewport
        let fork: BoardViewport
        let event: BoardViewport
        let move: BoardViewport
    }

    static let phones = [
        Phone(name: "393x852",
              roll: BoardViewport(width: 393, height: 852, top: 254, bottom: 118),
              fork: BoardViewport(width: 393, height: 852, top: 254, bottom: 180),
              event: BoardViewport(width: 393, height: 852, top: 344, bottom: 118),
              move: BoardViewport(width: 393, height: 852, top: 254, bottom: 128)),
        Phone(name: "375x667",
              roll: BoardViewport(width: 375, height: 667, top: 205, bottom: 84),
              fork: BoardViewport(width: 375, height: 667, top: 205, bottom: 146),
              event: BoardViewport(width: 375, height: 667, top: 295, bottom: 84),
              move: BoardViewport(width: 375, height: 667, top: 205, bottom: 94)),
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

    /// Every path of 1...6 hops from every space along every branch (more than the rules allow: a move stops at
    /// a fork with a choice), so any segment the host sends is covered.
    private func paths(from start: Int, hops: Int) -> [[Int]] {
        var out = [[start]]
        for _ in 0..<hops { out = out.flatMap { p in Board.space(p[p.count - 1]).next.map { p + [$0] } } }
        return out
    }

    // MARK: The roll

    /// Every space as the mover's, alone and with five others on their space, on both phones.
    func testRollShotShowsTheMoverAndTheRoadAheadReadably() {
        for phone in Self.phones {
          for sharing in [1, 6] {
            let v = phone.roll
            let overview = BoardCamera.overview(in: v)
            var fallbacks: [Int] = []
            for mover in Board.spaces.map(\.id) {
                let shot = D.rollShot(mover: mover, sharing: sharing, overview: overview, in: v)
                let pose = shot.pose
                let foot = L.position(of: mover)
                let what = "\(phone.name) roll from \(mover) (\(sharing) there)"
                XCTAssertGreaterThanOrEqual(shot.ahead, 1, what)
                // The mover (with whoever shares the space, and the name card) and every space `ahead` along every
                // branch, with a margin.
                let framed = BoardShot.roll(mover: mover, ahead: shot.ahead, yaw: pose.yaw, sharing: sharing)
                XCTAssertTrue(BoardCamera.fits(framed, pose, in: v, margin: margin), what)
                assertClearOfHUD(framed, pose, v, what)
                for id in BoardShot.ahead(of: mover, steps: shot.ahead) {
                    XCTAssertTrue(BoardCamera.fits(BoardShot.space(id), pose, in: v, margin: margin), "\(what): space \(id)")
                }
                // Readable.
                XCTAssertGreaterThanOrEqual(BoardCamera.figureHeight(at: foot, pose, in: v), BoardCamera.readableHeight, what)
                // The yaw stays in its range, and the camera inside the tabletop rules.
                XCTAssertLessThanOrEqual(abs(pose.yaw), BoardCamera.yawLimit + 1e-9, what)
                XCTAssertGreaterThanOrEqual(pose.elevation, BoardCamera.followElevation - 1e-9)
                XCTAssertLessThanOrEqual(pose.elevation, BoardCamera.overviewElevation + 1e-9)
                XCTAssertGreaterThanOrEqual(pose.distance, BoardCamera.followDistance - 1e-6)
                // No dead worktop: unless already as close as the camera goes, the framed points span the free
                // area's width or its height (less the margins).
                if pose.distance > BoardCamera.followDistance + 1e-6 {
                    let qs = framed.compactMap { pose.project($0, in: v) }
                    let r = v.region
                    let w = (qs.map(\.x).max() ?? 0) - (qs.map(\.x).min() ?? 0)
                    let h = (qs.map(\.y).max() ?? 0) - (qs.map(\.y).min() ?? 0)
                    XCTAssertTrue(w >= (r.maxX - r.minX) * 0.9 || h >= (r.maxY - r.minY) * 0.9, "\(what): loose (\(w), \(h))")
                }
                // The fallback rule: fewer than six ahead only when one more step along every branch cannot be
                // framed with the mover readable at any yaw; the next space on each branch gets a cue when off screen.
                if shot.ahead < BoardShot.rollAhead {
                    fallbacks.append(mover)
                    for yaw in BoardCamera.yawCandidates {
                        let wider = BoardCamera.framing(BoardShot.roll(mover: mover, ahead: shot.ahead + 1, yaw: yaw, sharing: sharing), in: v,
                                                        overview: overview, yaw: yaw)
                        XCTAssertLessThan(BoardCamera.figureHeight(at: foot, wider, in: v), BoardCamera.readableHeight,
                                          "\(what): \(shot.ahead + 1) ahead fits readably at yaw \(yaw)")
                    }
                    let cues = D.aheadCueSpaces(from: mover, ahead: shot.ahead)
                    XCTAssertFalse(cues.isEmpty, what)
                    for id in cues {
                        let q = pose.project(L.position(of: id), in: v)
                        if !BoardCamera.fits([L.position(of: id)], pose, in: v) {
                            XCTAssertNotNil(v.edgeCue(for: q, inset: 26), "\(what): space \(id) off screen without a cue")
                        }
                    }
                } else {
                    XCTAssertEqual(D.aheadCueSpaces(from: mover, ahead: shot.ahead), [])
                }
            }
            // Six ahead, readable, from about half the board or more (the forks' approaches are the exception),
            // and from more of it than a camera that never turns could manage.
            XCTAssertLessThanOrEqual(fallbacks.count, 16, "\(phone.name) falls back from \(fallbacks)")
            let square = Board.spaces.map(\.id).filter { mover in
                let pose = BoardCamera.framing(BoardShot.roll(mover: mover, ahead: BoardShot.rollAhead, sharing: sharing), in: v,
                                               overview: overview)
                return BoardCamera.figureHeight(at: L.position(of: mover), pose, in: v) >= BoardCamera.readableHeight
            }
            XCTAssertGreaterThan(Board.spaces.count - fallbacks.count, square.count, phone.name)
            print("CAMERA \(phone.name) sharing \(sharing): six ahead readable from \(Board.spaces.count - fallbacks.count) spaces, \(square.count) at yaw 0")
            let short = fallbacks.map { "\($0):\(D.rollShot(mover: $0, sharing: sharing, overview: overview, in: v).ahead)" }
            print("CAMERA \(phone.name) sharing \(sharing) roll fallback from \(fallbacks.count) spaces (space:ahead): \(short)")
          }
        }
    }

    /// Where the mover stands in the roll shot, for the report (and a check that the composition leaves the road
    /// ahead the room: the mover is nearer the free area's edge than the spaces ahead on average).
    func testRollShotPutsTheMoverAtTheNearEndOfItsRoad() {
        for phone in Self.phones {
            let v = phone.roll
            let overview = BoardCamera.overview(in: v)
            var lines: [String] = []
            for mover in Board.spaces.map(\.id) {
                let shot = D.rollShot(mover: mover, overview: overview, in: v)
                guard let m = screen(L.position(of: mover), shot.pose, v) else { return XCTFail("behind") }
                let centre = v.points(v.regionCentre)
                let ahead = BoardShot.ahead(of: mover, steps: shot.ahead).compactMap { screen(L.position(of: $0), shot.pose, v) }
                let middle = ahead.reduce(SIMD2<Double>.zero, +) / Double(max(ahead.count, 1))
                // The mover is off centre, away from their road: further from the road's middle than the centre is.
                let gap = m - middle, centreGap = centre - middle
                XCTAssertGreaterThanOrEqual((gap * gap).sum().squareRoot(), (centreGap * centreGap).sum().squareRoot() - 1,
                                            "\(phone.name) roll from \(mover): mover \(m) sits in its own road \(middle)")
                let height = BoardCamera.figureHeight(at: L.position(of: mover), shot.pose, in: v)
                lines.append("\(mover): mover at (\(Int(m.x)), \(Int(m.y))) yaw \(Int(shot.pose.yaw)) ahead \(shot.ahead) height \(Int(height))")
            }
            print("CAMERA \(phone.name) free \(v.freeRect)\n" + lines.joined(separator: "\n"))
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
                XCTAssertGreaterThanOrEqual(shot.ahead, 1, "\(phone.name) fork \(fork) shows both ways")
                print("CAMERA \(phone.name) fork \(fork): \(shot.ahead) ahead, yaw \(Int(shot.pose.yaw))")
            }
        }
    }

    // MARK: Moves

    /// Every move of one to six hops from every space, at the turn's yaw: either one still shot with the whole
    /// path, the arcs and the die, and a readable mover, or a push-in that keeps the piece with its die and every
    /// space it has still to pass inside the free area at every frame (60 Hz).
    func testMovesKeepThePieceTheDieAndEverySpaceToComeInFrame() {
        for phone in Self.phones {
            let v = phone.move
            let overview = BoardCamera.overview(in: v)
            var stills = 0, pushes = 0
            var smallest = Double.infinity
            for start in Board.spaces.map(\.id) {
                let yaw = D.rollShot(mover: start, overview: overview, in: phone.roll).pose.yaw
                for hops in 1...6 {
                    for path in paths(from: start, hops: hops) {
                        let plan = HopPlan(points: path.map { L.position(of: $0) }, start: 0, durations: L.hopDurations(path: path))
                        let still = D.moveShot(path: path, yaw: yaw, overview: overview, in: v)
                        let windows = still == nil ? D.moveWindows(path: path, yaw: yaw, overview: overview, in: v) : []
                        if let still {
                            stills += 1
                            XCTAssertTrue(BoardCamera.fits(BoardShot.move(path: path), still, in: v, margin: margin), "\(path)")
                            assertClearOfHUD(BoardShot.move(path: path), still, v, "\(phone.name) move \(path)")
                        } else {
                            pushes += 1
                            XCTAssertEqual(windows.count, path.count)
                            XCTAssertTrue(windows.allSatisfy { $0.yaw == yaw }, "the table does not turn during a move")
                        }
                        for t in stride(from: 0.0, through: plan.total + 0.05, by: 1.0 / 60) {
                            let s = plan.sample(at: t)
                            guard let pose = still ?? D.panned(windows, landed: s.landed, progress: s.progress) else {
                                return XCTFail("no shot")
                            }
                            smallest = min(smallest, BoardCamera.figureHeight(at: L.position(of: path[min(s.landed, path.count - 1)]), pose, in: v))
                            var must = BoardShot.column(s.position, radius: L.figureBaseRadius,
                                                        height: L.figureHeight + BoardShot.dieTop)
                            for id in path[min(s.landed + 1, path.count - 1)...] { must += BoardShot.space(id) }
                            if !BoardCamera.fits(must, pose, in: v) {
                                return XCTFail("\(phone.name) move \(path) at \(t): something still to come is out of frame")
                            }
                        }
                    }
                }
            }
            print("CAMERA \(phone.name) moves: \(stills) still, \(pushes) push in, smallest mover \(Int(smallest)) pt")
        }
    }

    /// Landing: the tile with room for a crowd and the hop that got the piece there, at the turn's yaw.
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
    /// part way through it (even with the smoothing spring behind it), the table turns at most 60 degrees, and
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
