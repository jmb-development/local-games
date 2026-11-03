import Foundation
import GameCore
import RealtimeKit

// MARK: - Learning how fast a person drives
//
// Every completed lap of the watched car (seen in the public snapshot: its lap count and the race clock) becomes a
// pace: the circuit's ideal lap time on the racing line divided by the lap time (1 = a perfect lap, 0.7 = 30%
// slower). Paces are kept per track difficulty, since people lose more time on twisty circuits. Bots use the
// person's expected pace to set how hard they push (the rubber band's target), and adaptive difficulty leans toward
// the bot level whose own pace matches theirs.

/// Track difficulty groups paces are learned in (`TrackStats.difficultyLabel`).
public enum RaceDifficultyBucket: Int, CaseIterable, Sendable {
    case easy, medium, tricky

    public init(_ stats: TrackStats) {
        self = stats.difficulty < TrackStats.mediumFrom ? .easy : stats.difficulty < TrackStats.trickyFrom ? .medium : .tricky
    }
}

/// What the computer has learned about one person's driving.
public struct RacingHabits: PlayerHabits {
    /// Lap pace (ideal lap time / lap time) on easy, medium and tricky circuits, one measurement per lap.
    public var paceEasy = HabitMean()
    public var paceMedium = HabitMean()
    public var paceTricky = HabitMean()

    public init() {}

    /// Pace assumed with no laps seen (a casual driver).
    public static let priorPace = 0.72

    public func scaled(by f: Double) -> RacingHabits {
        var h = self
        h.paceEasy = paceEasy.scaled(by: f); h.paceMedium = paceMedium.scaled(by: f); h.paceTricky = paceTricky.scaled(by: f)
        return h
    }

    public func adding(_ o: RacingHabits) -> RacingHabits {
        var h = self
        h.paceEasy = paceEasy + o.paceEasy; h.paceMedium = paceMedium + o.paceMedium; h.paceTricky = paceTricky + o.paceTricky
        return h
    }

    public var evidence: Double { paceEasy.weight + paceMedium.weight + paceTricky.weight }

    public func pace(_ bucket: RaceDifficultyBucket) -> HabitMean {
        switch bucket {
        case .easy: return paceEasy
        case .medium: return paceMedium
        case .tricky: return paceTricky
        }
    }

    mutating func record(_ value: Double, bucket: RaceDifficultyBucket) {
        switch bucket {
        case .easy: paceEasy.record(value)
        case .medium: paceMedium.record(value)
        case .tricky: paceTricky.record(value)
        }
    }

    /// Every lap on any circuit.
    public var overall: HabitMean { paceEasy + paceMedium + paceTricky }

    /// Expected pace on a circuit of this difficulty: its own laps, leaning on all their laps when there are few.
    public func expectedPace(_ bucket: RaceDifficultyBucket) -> Double {
        let all = overall.estimate(prior: Self.priorPace, strength: 2)
        return pace(bucket).estimate(prior: all, strength: 3)
    }
}

/// Measures lap paces of `watched` cars (all by default) from the public snapshots.
public struct RacingHabitTracker: Sendable {
    public let watched: Set<PlayerID>?
    public private(set) var habits: [PlayerID: RacingHabits] = [:]
    private var course: (id: RaceTrackID, ideal: Double, bucket: RaceDifficultyBucket)?
    /// Per car: laps completed and the race time the current lap began.
    private var laps: [PlayerID: (count: Int, startedAt: Double)] = [:]

    public init(watching: Set<PlayerID>? = nil) { watched = watching }

    /// Slower laps than this share of ideal pace are someone parked or lost, not their driving.
    public static let slowest = 0.25

    public mutating func observe(_ view: Racing.PublicView) {
        // Only racing counts (not the countdown, the race being picked or the cup standings).
        guard view.phase == .racing || view.phase == .finished else { return }
        if course?.id != view.trackID {
            let line = RaceLine.line(view.trackID)
            course = (view.trackID, line.idealLapTime, RaceDifficultyBucket(RaceTracks.info(view.trackID).stats))
            laps = [:]
        }
        guard let course else { return }
        for car in view.cars where watched?.contains(car.id) ?? true {
            guard let seen = laps[car.id] else {
                laps[car.id] = (car.lap, view.raceTime)
                continue
            }
            guard car.lap > seen.count else { continue }
            let now = car.finishTime ?? view.raceTime
            let time = (now - seen.startedAt) / Double(car.lap - seen.count)
            if time > 0 {
                let pace = course.ideal / time
                if pace >= Self.slowest {
                    for _ in seen.count..<car.lap { habits[car.id, default: RacingHabits()].record(min(1.1, pace), bucket: course.bucket) }
                }
            }
            laps[car.id] = (car.lap, now)
        }
    }
}

/// Learns one person's driving for `HabitLearningGame`.
public struct RacingHabitWatcher: HabitWatcher {
    public typealias Game = Racing
    public let player: PlayerID
    private var tracker: RacingHabitTracker

    public init(player: PlayerID) {
        self.player = player
        tracker = RacingHabitTracker(watching: [player])
    }

    public mutating func observe(_ view: Racing.PublicView) { tracker.observe(view) }
    public var observed: RacingHabits { tracker.habits[player] ?? RacingHabits() }
}

extension Racing: HabitLearningGame {
    public static var habitsVersion: Int { 1 }

    public static func makeHabitWatcher(watching player: PlayerID, players: [PlayerInfo]) -> RacingHabitWatcher {
        RacingHabitWatcher(player: player)
    }

    public static func makeBot(me: PlayerID, players: [PlayerInfo], skill: BotSkill, seed: UInt64,
                               habits: [PlayerID: RacingHabits]) -> RacingBot {
        let humans = Set(players.filter { !$0.isBot }.map(\.id))
        return RacingBot(me: me, skill: skill, humans: humans, seed: seed,
                         known: habits.filter { humans.contains($0.key) })
    }

    /// Mentions the person's pace once it is backed by a few laps and moved by a noticeable step.
    public static func habitInsight(before: RacingHabits, after: RacingHabits) -> String? {
        guard after.overall.weight >= 3, let now = after.overall.raw else { return nil }
        guard let then = before.overall.raw, before.overall.weight >= 3 else {
            return "The computer is learning your pace and will race close to it."
        }
        if now - then >= 0.03 { return "You're getting quicker. The computer will push harder." }
        if then - now >= 0.05 { return "The computer saw a slower race and will ease off a little." }
        return nil
    }

    /// The bot level whose own pace matches the person's.
    public static func suggestedLevel(for habits: RacingHabits) -> Double? {
        guard habits.overall.weight >= 3 else { return nil }
        return RacingBot.level(forPace: habits.overall.estimate(prior: RacingHabits.priorPace, strength: 2))
    }
}
