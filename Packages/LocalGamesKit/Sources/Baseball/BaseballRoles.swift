import Foundation
import GameCore
import AppUI

// MARK: - Who pitches and who fields (two on a side)

/// **Defense roles**: with two players on the fielding side, one pitches and the other runs the fielders (steers
/// them to the ball, dives, picks the throw: everything `FieldChance.by` gets), and they swap every inning. Each of
/// their phones says which job is theirs this half ("You pitch", "You field": `PublicView.defenseRole(of:)`), and
/// the inning card says it again at each change of sides ("Swap!" only when this phone's job really changed hands,
/// `DefenseJobMemory`). A side of one player does both jobs, exactly as in one on one,
/// so a two-on-one game splits the pair's defense and leaves the solo player's alone, and a side that loses a
/// player mid-game falls back to that. Batting is unchanged: teammates already take turns at bat
/// (`Baseball.nextBatter`).
///
/// The decision is one pure function, `whoDefends(side:turn:bots:)`. With the gate on, the host picks the pitcher
/// with it at the start of every half and when the pitcher leaves (`nextPitcher`), and the fielder comes from its
/// same rule (`chooseFieldBy`, which run-to-the-ball already used). Its pitcher is the one the old rotation picked
/// whenever nobody has left, so a match plays the same; going by the inning instead of a running count only
/// matters once a player who left comes back (rejoin), when the swap picks up on the right inning again.
/// The fielder's job is run-to-the-ball's (`chaseOn`); with that off nobody is named and anyone on the side taps
/// as before, so the phones show no job.
extension Baseball {
    // MARK: Release gate

    /// The one switch for shipping defense roles in App Store builds. Off: an App Store build's host publishes no
    /// fielder (`PublicView.fielder` stays nil, so the wire is as before) and picks pitchers by its old rotation,
    /// and its phones show no job, so the game plays exactly as before. Xcode (DEBUG) and Labs (`KTG_LABS`) builds
    /// always have it.
    public static let defenseRolesInAppStoreBuilds = false

    /// Whether a build splits defense roles: every test build, and App Store builds once
    /// `defenseRolesInAppStoreBuilds` is on.
    public static func defenseRolesOn(testBuild: Bool) -> Bool { testBuild || defenseRolesInAppStoreBuilds }

    /// Whether this build splits defense roles (`AppModel.isTestBuild` is the build-time Labs flag).
    public static let defenseRoles: Bool = defenseRolesOn(testBuild: AppModel.isTestBuild)

    // MARK: Roles

    /// My job on defense this half, when my side splits them.
    public enum DefenseRole: String, Sendable, Hashable, CaseIterable {
        case pitch, field

        /// The short label on my phone ("You pitch", "You field").
        public var label: String {
            switch self {
            case .pitch: return "You pitch"
            case .field: return "You field"
            }
        }

        /// SF Symbol beside the label.
        public var symbol: String {
            switch self {
            case .pitch: return "baseball.fill"
            case .field: return "figure.run"
            }
        }

        /// The other job.
        public var other: DefenseRole { self == .pitch ? .field : .pitch }

        /// The inning card's line for a half I start in this job, after `previous`, my job in my side's last
        /// defensive half (`DefenseJobMemory`): "Swap! Now you pitch" when the teammates traded jobs, otherwise
        /// "Now you pitch" (the first time, after doing both jobs alone, after missing a half, or the same job again,
        /// as after a teammate left and came back).
        public func inningNote(after previous: DefenseRole?) -> String {
            let job = self == .pitch ? "pitch" : "field"
            return previous == other ? "Swap! Now you \(job)" : "Now you \(job)"
        }
    }

    /// What one phone remembers of its own defensive jobs, so the inning card says "Swap!" only when the job really
    /// changed hands. Fed every view the phone gets (`BaseballClient.receive`); a half's job is the one held on the
    /// last view of that half (a player whose teammate left mid-half ends it doing both jobs: no job). A phone that
    /// joins mid-game, or comes back, starts with nothing remembered, and so never says "Swap!" by mistake.
    public struct DefenseJobMemory: Sendable, Hashable {
        /// My job in my side's defensive half before the current one (nil: none seen, or I did both jobs).
        public private(set) var previous: DefenseRole?
        /// The defensive half I'm in or last fielded ("inning-half") and my job in it so far.
        private var half: String?
        private var job: DefenseRole?

        public init() {}

        public mutating func see(_ view: PublicView, me: PlayerID) {
            guard !view.finished, view.isFielding(me) else { return }
            let key = "\(view.inning)-\(view.half)"
            if key != half {
                // A new defensive half (the switch of sides already carries its jobs): the last one's job is history.
                if half != nil { previous = job }
                half = key
            }
            job = view.defenseRole(of: me)
        }
    }

    /// The fielding side's two jobs for one half. The same player in both is a side of one doing both jobs.
    public struct DefenseRoles: Sendable, Hashable {
        public var pitcher: PlayerID?
        public var fielder: PlayerID?

        public init(pitcher: PlayerID?, fielder: PlayerID?) {
            self.pitcher = pitcher
            self.fielder = fielder
        }

        /// Two players, one job each.
        public var isSplit: Bool { pitcher != nil && fielder != nil && pitcher != fielder }
    }

    /// Who pitches and who runs the fielders for a side this half. `side`: the side's players still in the match,
    /// in seat order. `turn`: how many halves the side has fielded before this one, which is `inning - 1` (each side
    /// fields once an inning), so the pitcher goes round the side an inning at a time and the teammate fields. A
    /// computer teammate never fields for a child who is pitching (the child does both), and a side of one does
    /// both jobs. Nobody left: nobody.
    public static func whoDefends(side: [PlayerID], turn: Int, bots: Set<PlayerID>) -> DefenseRoles {
        guard !side.isEmpty else { return DefenseRoles(pitcher: nil, fielder: nil) }
        let count = side.count
        let pitcher = side[((turn % count) + count) % count]
        return DefenseRoles(pitcher: pitcher, fielder: fielder(side: side, pitcher: pitcher, bots: bots))
    }

    /// Who runs the fielders on `side` when `pitcher` pitches: the teammate who isn't pitching, unless that's a
    /// computer and the pitcher isn't; on a side of one, the pitcher. A pitcher who isn't on the side (or none)
    /// leaves it to the side's first player.
    static func fielder(side: [PlayerID], pitcher: PlayerID?, bots: Set<PlayerID>) -> PlayerID? {
        guard !side.isEmpty else { return nil }
        let pitcher = pitcher.flatMap { side.contains($0) ? $0 : nil }
        guard let other = side.first(where: { $0 != pitcher }) else { return pitcher }
        if let pitcher, bots.contains(other), !bots.contains(pitcher) { return pitcher }
        return other
    }
}

extension Baseball.PublicView {
    /// `player`'s job on defense this half when their side splits the jobs (`Baseball.defenseRoles`): nil when
    /// they're batting, when one player does both jobs (a side of one, or a child with a computer teammate while
    /// the child pitches), and when the host doesn't name a fielder (gate off, or run-to-the-ball off).
    public func defenseRole(of player: PlayerID) -> Baseball.DefenseRole? {
        guard !finished, isFielding(player), let fielder, let pitcher, fielder != pitcher else { return nil }
        if pitcher == player { return .pitch }
        if fielder == player { return .field }
        return nil
    }
}
