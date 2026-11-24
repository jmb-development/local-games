import XCTest
import GameCore
import RealtimeKit
@testable import Baseball
#if canImport(simd)
import simd
#endif

/// The batter's arms stay outside the torso through the stance, the load and the whole swing (the Nov 23
/// playtest's screenshots: both arms went through the chest), for every ring the rules allow, both figure kinds
/// and both batting sides, with both hands on the handle.
final class BaseballBattingArmsTests: XCTestCase {
    typealias Fig = SpoonBallFigure
    typealias S = SpoonBallSwing

    typealias Box = ToyFigure.Torso

    /// How far a point is outside the torso `box` (its rounded boxes as `ToyFigureMesh` builds them, in the chest's
    /// frame; negative inside).
    static func outside(_ p: SIMD3<Float>, pose: Fig.Pose, box: Box = ToyFigure.torso) -> Float {
        ToyFigure.outside(pose.chest.rotation.conjugate.act(p - pose.chest.position), torso: box)
    }

    /// Every ring the rules reach, both figure kinds, both levels, from the stance and the load through the swing
    /// and the follow-through: the forearms and the hands never go into the torso (the Nov 23 screenshots: the lead
    /// forearm crossed the chest from behind it), and the sleeves' middle lines stay outside it (a sleeve may press
    /// on the chest where an arm reaches across it, as a real one does, but never goes in); both hands on the
    /// handle. It was 0.67 deep (the upper arm's middle line 0.4 inside the chest) before.
    func testTheArmsStayOutsideTheTorsoThroughTheSwing() {
        var moments: [(Float, Double?)] = [(0, nil), (0.3, nil), (0.6, nil), (1, nil)]
        for k in 0...12 { moments.append((0, S.atTap + (1.1 - S.atTap) * Double(k) / 12)) }
        var worstUpper: Float = 0, worstFore: Float = 0
        for kind in SpoonBallPieces.Kind.allCases {
            for difficulty in SpoonBallDifficulty.allCases {
                for i in 0...4 {
                    for j in 0...4 {
                        let limit = Baseball.batLimit
                        let aim = Vec2(-limit + 2 * limit * Double(i) / 4, -limit + 2 * limit * Double(j) / 4)
                        for (load, progress) in moments {
                            let drive = Fig.batting(S.pose(aim: aim, kind: kind, difficulty: difficulty, load: load,
                                                           progress: progress))
                            let what = "\(kind) \(difficulty) \(aim) load \(load) swing \(progress ?? -1)"
                            XCTAssertLessThan(Fig.gripGap(drive), Fig.gripTolerance, what)
                            for pose in [Fig.pose(drive), Self.mirrored(drive)] {
                                let (upper, fore) = Self.sinks(pose)
                                worstUpper = max(worstUpper, upper)
                                worstFore = max(worstFore, fore)
                                XCTAssertLessThan(fore, 0.02, "forearm or hand into the chest: \(what)")
                                XCTAssertLessThan(upper, Fig.armRadius - 0.02, "sleeve into the chest: \(what)")
                            }
                        }
                    }
                }
            }
        }
        print("Spoon Ball batter: sleeves at most \(worstUpper) into the chest, forearms and hands \(worstFore)")
    }

    /// Every build and shape (lean, average and stocky; straight, a round middle, broad shoulders): the arms clear
    /// each batter's own torso (`ToyFigure.Person.torso`, which the scene passes), as well as they do the plain
    /// one, through the stance and the swing. A stocky or broad torso reaches nearly out to the shoulders, so even
    /// an arm hanging at rest presses on it: the sleeves go no more than 0.28 deeper than that (and never
    /// past their middle line on a torso the arms hang clear of). Before the arms cleared each body (they cleared
    /// the plain one), a stocky batter's forearms went 0.09 into the chest and its sleeves 0.39.
    func testTheArmsClearEveryBodyShape() {
        var moments: [(Float, Double?)] = [(0, nil), (0.6, nil), (1, nil)]
        for k in 0...12 { moments.append((0, S.atTap + (1.1 - S.atTap) * Double(k) / 12)) }
        for build in 0..<AvatarLook.buildNames.count {
            for shape in 0..<AvatarLook.shapeNames.count {
                let person = ToyFigure.Person(build: build, shape: shape)
                let box = person.torso
                // An arm hanging at rest against this torso.
                let rest = Self.sinks(Fig.standing, box: box).upper
                var worstUpper: Float = 0, worstFore: Float = 0
                for kind in SpoonBallPieces.Kind.allCases {
                    for i in 0...2 {
                        for j in 0...2 {
                            let limit = Baseball.batLimit
                            let aim = Vec2(-limit + 2 * limit * Double(i) / 2, -limit + 2 * limit * Double(j) / 2)
                            for (load, progress) in moments {
                                let swing = S.pose(aim: aim, kind: kind, difficulty: .easy, load: load, progress: progress)
                                let drive = Fig.batting(swing, left: false, torso: box)
                                XCTAssertLessThan(Fig.gripGap(drive), Fig.gripTolerance)
                                let (upper, fore) = Self.sinks(Fig.pose(drive), box: box)
                                worstUpper = max(worstUpper, upper)
                                worstFore = max(worstFore, fore)
                            }
                        }
                    }
                }
                let what = "build \(build) shape \(shape)"
                print("Spoon Ball batter, \(what): sleeves \(worstUpper) (at rest \(rest)), forearms and hands \(worstFore)")
                // The stocky build with broad shoulders is the one the shoulders' own pads stand out past the
                // shoulder joints on (its broad chest reaches 1.04 out against the shoulders' 0.95): reaching across
                // to the hands at full stretch, its forearms graze it (0.07, from 0.18 before the arms cleared each
                // body), the rest never.
                let widest = build == 2 && shape == 2
                XCTAssertLessThan(worstFore, widest ? 0.08 : 0.02, "forearms and hands into the chest: \(what)")
                XCTAssertLessThan(worstUpper, max(Fig.armRadius - 0.02, rest + 0.28), "sleeves into the chest: \(what)")
            }
        }
    }

    /// A left-handed batter's drive, posed.
    static func mirrored(_ drive: Fig.Drive) -> Fig.Pose {
        var d = drive
        d.mirrored = true
        return Fig.pose(d)
    }

    /// How deep the sleeves (past the shoulder's ball) and the forearms and hands sink into the torso, at most.
    static func sinks(_ pose: Fig.Pose, box: Box = ToyFigure.torso) -> (upper: Float, fore: Float) {
        var upper: Float = 0, fore: Float = 0
        for (up, low, hand) in [(pose.upperLeft, pose.foreLeft, pose.handLeft),
                                (pose.upperRight, pose.foreRight, pose.handRight)] {
            let elbow = low.position
            for k in 4...10 {
                let t = Float(k) / 10
                upper = max(upper, Fig.armRadius - outside(up.position + (elbow - up.position) * t, pose: pose, box: box))
            }
            for k in 0...10 {
                let t = Float(k) / 10
                fore = max(fore, Fig.armRadius - outside(elbow + (hand - elbow) * t, pose: pose, box: box))
            }
            fore = max(fore, Fig.handRadius - outside(hand, pose: pose, box: box))
        }
        return (upper, fore)
    }
}
