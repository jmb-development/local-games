import XCTest
import Foundation
import GameCore
import AppUI
import RealtimeKit
@testable import Baseball

/// The play controls drawn with the control kit (CONTROLS-DESIGN.md): where the fielding pair (Catch and Dive), the
/// runner controls (the picker, Go and Back, the hint) and the throw pad's plate sit on every screen the game is
/// played on, phones and an iPad, with the kit's own sizes; the numbers the timing rings show; and which set of
/// controls a phone shows when. The touches are unchanged, so the behaviour suites (throw, chase, running) still
/// cover what they send.
final class BaseballControlLayoutTests: XCTestCase {
    typealias B = Baseball
    typealias L = SpoonBallActionLayout

    /// A landscape screen and its safe area (leading, trailing, bottom), plus the iPad's thumb-reach insets, as the
    /// views add them (`spoonBallThumbReach`, `ThumbReach`; zero on a phone).
    struct Screen {
        var size: CGSize
        var leading: CGFloat
        var trailing: CGFloat
        var bottom: CGFloat

        var reachX: CGFloat { CGFloat(ThumbReach.sideInset(width: Double(size.width), height: Double(size.height))) }
        var reachY: CGFloat { CGFloat(ThumbReach.bottomInset(width: Double(size.width), height: Double(size.height))) }
        var safe: CGRect {
            CGRect(x: leading, y: 0, width: size.width - leading - trailing, height: size.height - bottom)
        }
        var name: String { "\(Int(size.width)) x \(Int(size.height)) (\(Int(leading))/\(Int(trailing))/\(Int(bottom)))" }

        /// The layout as the views place it: each corner moved in by the thumb reach.
        var actions: L {
            L(size: size, leading: leading + reachX, trailing: trailing + reachX, bottom: bottom + reachY)
        }
    }

    /// The SE, a notched 6.1-inch phone, the Dynamic Island phones (an island on one side only either way round
    /// too: the game turns with the phone) and a 12.9-inch iPad in landscape.
    static let screens: [Screen] = [
        Screen(size: CGSize(width: 667, height: 375), leading: 0, trailing: 0, bottom: 0),
        Screen(size: CGSize(width: 844, height: 390), leading: 47, trailing: 47, bottom: 21),
        Screen(size: CGSize(width: 852, height: 393), leading: 59, trailing: 59, bottom: 21),
        Screen(size: CGSize(width: 852, height: 393), leading: 59, trailing: 0, bottom: 21),
        Screen(size: CGSize(width: 852, height: 393), leading: 0, trailing: 59, bottom: 21),
        Screen(size: CGSize(width: 932, height: 430), leading: 59, trailing: 59, bottom: 21),
        Screen(size: CGSize(width: 1366, height: 1024), leading: 0, trailing: 0, bottom: 20),
    ]

    func testTheScreensAreThePhonesAndAnIPad() {
        XCTAssertEqual(Self.screens[0].reachX, 0, "no thumb-reach inset on a phone")
        XCTAssertEqual(Self.screens[2].reachY, 0)
        XCTAssertGreaterThan(Self.screens.last!.reachX, 20, "the iPad's corners move in")
        XCTAssertGreaterThan(Self.screens.last!.reachY, 24)
    }

    // MARK: The kit's sizes

    /// The play layouts use the kit's own numbers: the ring round an action button, and the base picker's size.
    func testTheKitGeometry() {
        XCTAssertEqual(SpoonBallKitGeometry.ringReach, 14)
        // 58 pt bases with All in the middle: the bases stand far enough out that a halo clears All by the gap.
        let spread = SpoonBallKitGeometry.pickerSpread(58, hasCentre: true)
        XCTAssertEqual(spread - 29 - SpoonBallKitGeometry.haloReach - SpoonBallKitGeometry.centreSide(58) / 2,
                       SpoonBallKitGeometry.centreGap, accuracy: 1e-9)
        XCTAssertEqual(L.pickerSide, 200, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(SpoonBallKitGeometry.centreSide(58), 44, "All is a whole touch target")
        XCTAssertEqual(SpoonBallKitGeometry.pickerSide(buttonSide: 72, hasCentre: false), 2 * 72 * 0.98 + 72 + 16,
                       accuracy: 1e-9)
        XCTAssertEqual(SpoonBallKitGeometry.pickerSide(buttonSide: 30, hasCentre: false),
                       SpoonBallKitGeometry.pickerSide(buttonSide: 52, hasCentre: false), "never smaller than 52 pt bases")
    }

    // MARK: Fielding and running

    /// On every screen: Catch (with its timing ring) and Dive, and Go, Back, the hint over them and the runner
    /// picker, sit wholly inside the safe area, clear of the app's chrome and the scoreboard and of each other,
    /// every touch target at least 44 pt, the right thumb's buttons in reach of a thumb resting in the
    /// bottom-right corner, and the fielding pair clear of the bottom-left column (which stays up while I field).
    func testTheFieldingAndRunningControlsFitEveryScreen() {
        for screen in Self.screens {
            let l = screen.actions
            let at = screen.name
            let column = SpoonBallLayout(size: screen.size, leading: screen.leading, trailing: screen.trailing,
                                         bottom: screen.bottom).column
            for set in [l.fieldingPieces, l.runningPieces] {
                for (rect, name) in set {
                    XCTAssertTrue(screen.safe.contains(rect), "\(name) \(rect) in the safe area on \(at)")
                    for (hud, hudName) in l.hud {
                        XCTAssertFalse(rect.intersects(hud), "\(name) over the \(hudName) on \(at)")
                    }
                }
                for (i, a) in set.enumerated() {
                    for b in set[(i + 1)...] {
                        XCTAssertFalse(a.rect.intersects(b.rect), "\(a.name) over \(b.name) on \(at)")
                    }
                }
            }
            for (rect, name) in l.fieldingPieces {
                XCTAssertFalse(rect.intersects(column), "\(name) over the bottom-left column on \(at)")
            }
            // The discs: round, so the clear gap is the centres' distance less the radii (Catch's ring included).
            let gap = hypot(l.primary.midX - l.secondary.midX, l.primary.midY - l.secondary.midY)
                - l.primaryRing.width / 2 - l.secondary.width / 2
            XCTAssertGreaterThanOrEqual(gap, 4 - 1e-9, "Dive clear of Catch's ring on \(at)")
            XCTAssertLessThan(l.secondary.midY, l.primary.midY, "the second action a little higher, along the arc")
            XCTAssertGreaterThanOrEqual(l.secondary.width, 44)
            XCTAssertGreaterThanOrEqual(l.primary.width, 44)
            // In reach of the right thumb (the throw pad's measure).
            let corner = CGPoint(x: screen.safe.maxX, y: screen.safe.maxY)
            for rect in [l.primary, l.secondary] {
                XCTAssertLessThanOrEqual(hypot(rect.midX - corner.x, rect.midY - corner.y),
                                         245 + hypot(screen.reachX, screen.reachY), "on \(at)")
            }
            // The runner picker takes the bottom-left column's corner (the column steps aside while I run).
            XCTAssertEqual(l.runnerPicker.minX, column.minX + screen.reachX, accuracy: 1e-9)
            XCTAssertEqual(l.runnerPicker.maxY, column.maxY - screen.reachY, accuracy: 1e-9)
            XCTAssertLessThanOrEqual(l.runnerHint.maxY, l.primary.minY - L.hintGap + 1e-9)
            XCTAssertEqual(l.runnerHint.maxX, l.primary.maxX, accuracy: 1e-9, "right-aligned over Go")
        }
        // The numbers in `SpoonBallActionLayout`'s comment.
        let se = Self.screens[0].actions, wide = Self.screens[2].actions
        XCTAssertEqual(se.primary, CGRect(x: 541, y: 249, width: 108, height: 108))
        XCTAssertEqual(se.primaryRing, CGRect(x: 527, y: 235, width: 136, height: 136))
        XCTAssertEqual(se.secondary, CGRect(x: 447, y: 257, width: 76, height: 76))
        XCTAssertEqual(se.runnerHint, CGRect(x: 349, y: 203, width: 300, height: 40))
        XCTAssertEqual(se.runnerPicker, CGRect(x: 12, y: 165, width: 200, height: 200))
        XCTAssertEqual(wide.primary, CGRect(x: 667, y: 246, width: 108, height: 108))
        XCTAssertEqual(wide.secondary, CGRect(x: 573, y: 254, width: 76, height: 76))
        XCTAssertEqual(wide.runnerHint, CGRect(x: 475, y: 200, width: 300, height: 40))
        XCTAssertEqual(wide.runnerPicker, CGRect(x: 71, y: 162, width: 200, height: 200))
    }

    /// The fielding pair stays inside the corner the field shot keeps clear for it (`BaseballFramingTests`' catch
    /// disc, which the follow camera keeps the ball and the fielders out of) apart from the ring's and Dive's edge,
    /// and no higher than the old Catch ring reached, so nothing new covers the ball's path.
    func testTheFieldingPairStaysLowInTheCorner() {
        let se = Self.screens[0].actions
        let catchCorner = CGRect(x: 541, y: 249, width: 126, height: 126)
        XCTAssertTrue(catchCorner.contains(se.primary), "Catch in the kept-clear corner")
        XCTAssertGreaterThanOrEqual(se.secondary.minY, se.primaryRing.minY, "Dive no higher than Catch's ring")
        XCTAssertGreaterThanOrEqual(se.primaryRing.minY, 375 - 18 - 108 - 14 - 1e-9)
    }

    // MARK: The throw pad's plate

    /// The round plate under the throw pad's bases stays inside the safe area and clear of the HUD on every screen,
    /// with the buttons inside it.
    func testTheThrowPadPlateFits() {
        for screen in Self.screens {
            for side in [SpoonBallThrowPad.buttonSide, SpoonBallThrowPad.largestButton] {
                let pad = SpoonBallThrowPad.Layout(size: screen.size, leading: screen.leading,
                                                   trailing: screen.trailing + screen.reachX,
                                                   bottom: screen.bottom + screen.reachY, buttonSide: side)
                let at = "\(screen.name) at \(side)"
                XCTAssertTrue(screen.safe.contains(pad.plate), "the plate \(pad.plate) in the safe area on \(at)")
                for (rect, name) in pad.hud {
                    XCTAssertFalse(pad.plate.intersects(rect), "the plate over the \(name) on \(at)")
                }
                for base in SpoonBallThrowPad.bases {
                    // Round: each button's circle inside the plate's circle.
                    let f = pad.frame(of: base)
                    let d = hypot(f.midX - pad.plate.midX, f.midY - pad.plate.midY)
                    XCTAssertLessThanOrEqual(d + f.width / 2, pad.plate.width / 2 + 1e-9, "\(base) on \(at)")
                }
            }
        }
    }

    // MARK: Batting

    /// The batting controls (the kit's "Aim" hint, the stick at rest and the Swing button with its ring) keep
    /// their rectangles on the iPad too, inside the safe area, apart.
    func testTheBattingControlsFitTheIPad() {
        for screen in Self.screens {
            let l = SpoonBallLayout(size: screen.size, leading: screen.leading + screen.reachX,
                                    trailing: screen.trailing + screen.reachX, bottom: screen.bottom + screen.reachY)
            for rect in [l.aimPad, l.aimLabel, l.swingDisc] {
                XCTAssertTrue(screen.safe.contains(rect), "\(rect) on \(screen.name)")
            }
            XCTAssertFalse(l.aimLabel.intersects(l.aimPad))
        }
        // The Swing disc and its ring together fill the Swing square, so the ring reaches over nothing new.
        XCTAssertEqual(SpoonBallLayout.discSize - 2 * SpoonBallKitGeometry.ringReach, 80)
        XCTAssertGreaterThanOrEqual(SpoonBallLayout.discSize - 2 * SpoonBallKitGeometry.ringReach, 44)
    }

    // MARK: The rings

    /// The Swing ring: empty for a tap, full at full power, the power swung held and then drained, and its ticks
    /// in order inside the circle (the full tick short of the tap tick).
    func testTheSwingRing() {
        typealias M = SpoonBallSwingMeter
        XCTAssertEqual(M.fill(loading: B.minimumSwingPower, swung: nil, swungAt: nil, now: 0), 0)
        XCTAssertEqual(M.fill(loading: 1, swung: nil, swungAt: nil, now: 0), 1)
        XCTAssertEqual(M.fill(loading: nil, swung: nil, swungAt: nil, now: 5), 0)
        XCTAssertEqual(M.fill(loading: nil, swung: 1, swungAt: 2, now: 2 + M.freeze - 0.01), 1, "held at the power swung")
        XCTAssertEqual(M.fill(loading: nil, swung: 1, swungAt: 2, now: 2 + M.freeze + M.drain / 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(M.fill(loading: nil, swung: 1, swungAt: 2, now: 2 + M.freeze + M.drain + 1), 0, "drained")
        XCTAssertEqual(M.fill(loading: 0.9, swung: 1, swungAt: 2, now: 2.1), M.share(0.9), "a new load wins")
        XCTAssertEqual(M.progress(1), M.sweep)
        XCTAssertEqual(M.progress(2), M.sweep, "never past full")
        let marks = M.marks
        XCTAssertEqual(marks.count, 3)
        XCTAssertEqual(marks, marks.sorted())
        XCTAssertEqual(marks.first, 0)
        XCTAssertEqual(marks.last, M.sweep)
        XCTAssertLessThan(M.sweep, 0.95, "the full tick is not the tap tick")
        XCTAssertGreaterThan(marks[1], 0)
        XCTAssertLessThan(marks[1], M.sweep)
    }

    /// The Catch ring: runs round to the top as the ball comes in, and its head is in the gold exactly while a
    /// press is in time (`Baseball.CatchCue.live`), before and after the ball arrives.
    func testTheCatchRingIsGoldExactlyWhileInTime() {
        let lead = B.catchCueLead
        for window in [0.05, 0.12, 0.3] {
            // Off the window's edges (a step of 0.01 s, offset so no sample lands on an edge).
            for i in 0...220 {
                let t = -lead - 0.2 + Double(i) * 0.01 + 0.0037
                // The ball arrives at 0.
                let cue = B.CatchCue(closing: min(max((0 - t) / lead, 0), 1), live: abs(t) <= window + 1e-9,
                                     window: min(1, window / lead))
                let ring = SpoonBallCatchRing.ring(cue)
                let gold = ring.window?.contains(ring.progress) ?? false
                XCTAssertEqual(gold, cue.live, "at \(t) with a \(window) s window")
                XCTAssertTrue((0...1).contains(ring.progress))
                if t >= 0 { XCTAssertEqual(ring.progress, 1, "full once the ball is there") }
                if t <= -lead { XCTAssertEqual(ring.progress, 0) }
            }
        }
    }

    // MARK: Go and Back

    /// The words on the round Go and Back buttons: short enough for the disc, and the base said the way the bases
    /// on the picker say it.
    func testTheRunnerButtonWords() {
        XCTAssertEqual(B.runWord(go: true, to: 2), "Go 2nd")
        XCTAssertEqual(B.runWord(go: true, to: 3), "Go 3rd")
        XCTAssertEqual(B.runWord(go: true, to: 4), "Go home")
        XCTAssertEqual(B.runWord(go: false, to: 1), "Back 1st")
        XCTAssertEqual(B.runWord(go: false, to: 3), "Back 3rd")
        // A Go heads to second, third or home; a Back to first, second or third.
        for (go, bases) in [(true, 2...4), (false, 1...3)] {
            for base in bases {
                XCTAssertLessThanOrEqual(B.runWord(go: go, to: base).count, 8, "fits the disc")
            }
        }
        let off = RunnerButton(enabled: false, title: "Back", urgent: false)
        XCTAssertEqual(off.word, "Back", "with no word of its own, the title")
        XCTAssertFalse(off.waits)
    }

    // MARK: Which controls are up

    /// The batter bats, the pitcher pitches and everyone else has no thumb controls while a pitch is aimed.
    func testBattingAndPitchingPhones() throws {
        let sim = Table(playerCount: 4, seed: 5)
        let view = sim.publicView()
        XCTAssertEqual(view.phase, .aim)
        let batter = try XCTUnwrap(view.batter), pitcher = try XCTUnwrap(view.pitcher)
        for player in sim.players.map(\.id) {
            let phone = BaseballClient(me: player)
            phone.receive(view, at: 0)
            let set = SpoonBallControlSet.current(phone, view: view)
            switch player {
            case batter: XCTAssertEqual(set, .batting)
            case pitcher: XCTAssertEqual(set, .pitching)
            default: XCTAssertEqual(set, .idle, "\(player)")
            }
        }
    }

    /// A throw being picked: the thrower gets the pad, the other fielders only the markers; a ball coming to a
    /// fielder who doesn't steer is a tap anywhere, and one they steer is the stick with Catch and Dive.
    func testFieldingPhones() throws {
        for chase in [false, true] {
            let t = try spoonBallThrowing(chase: chase)
            let view = t.sim.publicView()
            XCTAssertEqual(SpoonBallControlSet.current(t.phone, view: view), .throwPick(pad: true), "steering \(chase)")
            let others = t.sim.players.map(\.id).filter { $0 != t.thrower }
            for other in others {
                let phone = BaseballClient(me: other)
                phone.receive(view, at: 0)
                XCTAssertEqual(SpoonBallControlSet.current(phone, view: view), .throwPick(pad: false))
            }
        }
        // Before the catch: the chance is open on the fielder's phone.
        for chase in [false, true] {
            let (view, fielder) = try fieldingChance(chase: chase)
            let phone = BaseballClient(me: fielder)
            phone.steeringEnabled = chase
            phone.receive(view, at: 0)
            XCTAssertEqual(SpoonBallControlSet.current(phone, view: view), chase ? .stickFielding : .tapFielding)
        }
    }

    /// A grounder on its way to a fielder (the host's view as the ball is hit) and whose chance it is.
    private func fieldingChance(chase: Bool) throws -> (B.PublicView, PlayerID) {
        for seed in UInt64(1)...400 {
            var rng = GameRNG(seed: seed &* 17 &+ 3)
            var sim = Table(playerCount: 4, seed: seed)
            sim.overrideState(B.initialState(players: sim.players, seed: seed, chase: chase))
            guard let pitcher = sim.state.pitcher, let batter = sim.state.batter else { continue }
            try sim.send(.pitch(B.Aim(kind: .simmer, x: 0, y: 0, accuracy: 1)), as: pitcher)
            guard let p = sim.state.pitch else { continue }
            while B.phaseElapsed(sim.state) < p.plateTime + 0.02 { try sim.tick(B.dt) }
            try sim.send(.swing(B.Swing(pitch: p.number, time: p.plateTime, height: p.y + 0.3,
                                        power: Double.random(in: 0.2...0.7, using: &rng))), as: batter)
            guard let chance = sim.state.chance else { continue }
            let fielder = chance.by ?? sim.state.teams[1 - sim.state.half][0]
            return (sim.publicView(), fielder)
        }
        throw XCTSkip("no chance to field")
    }
}
