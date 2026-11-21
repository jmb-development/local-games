import XCTest
import GameCore
import RealtimeKit
@testable import Baseball

/// How the people on the field move as a phone draws them (`MotionProbe`): no teleports, no snapping from a
/// standstill to full stride or back within a frame, nobody standing between bases unless the play holds them
/// there.
final class BaseballMotionFeelTests: XCTestCase {
    typealias B = Baseball

    /// The probe's numbers for the plays it walks (`SPOONBALL_PROBE=1` prints them).
    func testProbeReport() throws {
        guard ProcessInfo.processInfo.environment["SPOONBALL_PROBE"] == "1" else { return }
        for lag in [0.0, 0.12] {
            var byKind: [String: MotionProbe.Report] = [:]
            var all = MotionProbe.Report()
            var seeds: [String: [UInt64]] = [:]
            for seed in UInt64(1)...240 {
                let bases = Int(seed % 8)
                guard let play = try MotionProbe.play(seed: seed, bases: bases, lag: lag) else { continue }
                let report = MotionProbe.measure(play)
                if report.teleports > 0 || report.snaps > 0 || report.stalls > 0 {
                    print("PROBE seed \(seed) bases \(bases) lag \(lag): \(report.line)")
                }
                let key = "\(play.kind?.rawValue ?? "-")\(play.thrown.map { " throw\($0)" } ?? "")"
                byKind[key, default: MotionProbe.Report()].add(report)
                seeds[key, default: []].append(seed)
                all.add(report)
            }
            print("PROBE lag \(lag) ALL: \(all.line)")
            for (key, report) in byKind.sorted(by: { $0.key < $1.key }) { print("PROBE lag \(lag) \(key): \(report.line)  seeds \(seeds[key]!.prefix(3))") }
        }
    }

    /// One play's runners and fielders, a line every tenth of a second (`SPOONBALL_TRACE=seed:bases`).
    func testProbeTrace() throws {
        guard let spec = ProcessInfo.processInfo.environment["SPOONBALL_TRACE"] else { return }
        let parts = spec.split(separator: ":").compactMap { Int($0) }
        let tapError = Double(ProcessInfo.processInfo.environment["SPOONBALL_TAP"] ?? "") ?? 0
        guard parts.count == 2,
              let play = try MotionProbe.play(seed: UInt64(parts[0]), bases: parts[1], tapError: tapError) else { return }
        print("TRACE \(play.kind?.rawValue ?? "-") throw \(play.thrown ?? -1) raced \(play.raced)")
        print("TRACE report: \(MotionProbe.measure(play).line)")
        var next = 0.0
        for frame in play.frames where frame.now >= next - 1e-9 {
            next = frame.now + 0.1
            let runners = frame.runners.sorted { $0.key < $1.key }
                .map { String(format: "%d:%.2f%@%@", $0.key, $0.value.s, $0.value.visible ? "" : "x", $0.value.holding ? "h" : "") }
            let fielders = frame.fielders.enumerated().map { String(format: "%d(%.0f,%.0f)", $0.offset, $0.element.x, $0.element.y) }
            let ball = frame.ball.map { String(format: "ball(%.1f,%.1f h%.1f) ", $0.p.x, $0.p.y, $0.h) } ?? ""
            print(String(format: "  %.2f m%.2f ", frame.now, frame.motion) + ball + runners.joined(separator: " ") + "  "
                  + fielders.joined(separator: " "))
        }
    }

    /// What the runner pad says through a fly with runners on (`SPOONBALL_PROBE=1` prints it).
    func testProbePadOnAFly() throws {
        guard ProcessInfo.processInfo.environment["SPOONBALL_PROBE"] == "1" else { return }
        for bases in [2, 1, 3, 4, 6] {
            for tap in [true, false] {
                var shown = 0
                for seed in UInt64(1)...400 where shown < 1 {
                    var lines: [String] = []
                    var lastLine = ""
                    let play = try MotionProbe.play(seed: seed, bases: bases, tap: tap,
                                                    accept: { ($0.chance?.hang ?? 0) > 0 }) { phone, now in
                        guard let view = phone.view, view.phase == .play else { return }
                        let go = phone.runButton(go: true, at: now)
                        let back = phone.runButton(go: false, at: now)
                        let runners = phone.drawnRunners(at: now).map { String(format: "%d@%.2f%@", $0.start, $0.s, $0.holding ? "h" : "") }
                        let line = "\(phone.runnerHeadline(at: now) ?? "-") | go \(go.enabled ? go.title : "(off)")"
                            + " | back \(back.enabled ? back.title : "(off)")"
                        if line != lastLine {
                            lines.append(String(format: "  t=%.2f ", phone.playTime(at: now)) + line + "  " + runners.joined(separator: " "))
                            lastLine = line
                        }
                    }
                    guard let play else { continue }
                    shown += 1
                    print("PAD bases \(bases) tap \(tap) seed \(seed): \(play.kind?.rawValue ?? "-")")
                    lines.forEach { print($0) }
                }
            }
        }
    }
}
