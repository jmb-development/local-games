import XCTest
import GameCore
@testable import Werewolf

final class WerewolfPresentationTests: XCTestCase {
    func testStatusLinesTellEachPlayerWhatToDo() throws {
        var sim = Sim(playerCount: 6, seed: 51)
        let wolf = sim.wolves[0], seer = sim.seer!
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: seer)), "Tap your card, then tap Got it")
        XCTAssertTrue(Werewolf.needsAction(sim.publicView(), sim.privateView(for: seer)))
        try sim.send(.ready, as: seer)
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: seer)), "Waiting for 5 more…")
        XCTAssertEqual(Werewolf.progressText(sim.publicView()), "1 of 6 ready")
        try sim.readyAll()

        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: seer)), Role.seer.nightPrompt)
        XCTAssertEqual(Werewolf.phaseTitle(sim.publicView()), "Night 1")
        let target = sim.villagers[0]
        try sim.send(.pick(target), as: wolf)
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: wolf)), "Vote cast — you can still change it")
        XCTAssertTrue(Werewolf.canChoose(sim.publicView(), sim.privateView(for: wolf)), "wolves may re-vote")
        XCTAssertFalse(Werewolf.needsAction(sim.publicView(), sim.privateView(for: wolf)))
        try sim.send(.pick(wolf), as: seer)
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: seer)), "Submitted — waiting for the village…")
        XCTAssertFalse(Werewolf.canChoose(sim.publicView(), sim.privateView(for: seer)))
        XCTAssertEqual(Werewolf.progressText(sim.publicView()), "2 of 6 have chosen")
        try sim.night { _, role in role == .werewolf ? target : nil }

        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: target)), "You're dead — enjoy the show")
        XCTAssertFalse(Werewolf.canChoose(sim.publicView(), sim.privateView(for: target)))
        XCTAssertEqual(Werewolf.phaseTitle(sim.publicView()), "Dawn 1")
        XCTAssertEqual(Werewolf.revealedRole(of: target, in: sim.publicView()), .villager)
        XCTAssertNil(Werewolf.revealedRole(of: seer, in: sim.publicView()))
        try sim.toVoting()
        XCTAssertEqual(Werewolf.phaseTitle(sim.publicView()), "Day 1 · Vote")
        XCTAssertEqual(Werewolf.progressText(sim.publicView()), "0 of 5 voted")
        try sim.send(.vote(nil), as: seer)
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: seer)), "Vote locked in — waiting for the others")
        try sim.voteAll { _ in nil }
        XCTAssertNil(Werewolf.progressText(sim.publicView()))
        XCTAssertEqual(Werewolf.verdictLine(sim.publicView().tally!) { _ in "?" }, "The village chose to skip")
    }

    func testQuietModeCopy() {
        let me = PlayerInfo(id: PlayerID("me"), name: "Me")
        let bot = PlayerInfo(id: PlayerID("b"), name: "Bot", isBot: true)
        let friend = PlayerInfo(id: PlayerID("f"), name: "Friend")
        XCTAssertTrue(Werewolf.isQuiet(players: [me, bot], me: me.id))
        XCTAssertFalse(Werewolf.isQuiet(players: [me, bot, friend], me: me.id))
        XCTAssertNil(Werewolf.pokerFaceLine(quiet: true, onCall: true))
        XCTAssertEqual(Werewolf.pokerFaceLine(quiet: false, onCall: true), "Keep a straight face — everyone can see you!")
        XCTAssertEqual(Werewolf.pokerFaceLine(quiet: false, onCall: false), "Keep your phone low and your face calm.")
        XCTAssertTrue(Werewolf.discussionHint(quiet: true).hasPrefix("The computer players can't talk."))
        XCTAssertEqual(Werewolf.deathBadge(Werewolf.Death(player: me.id, role: .seer, cause: .killed, round: 1)), "Seer")
        XCTAssertEqual(Werewolf.deathBadge(Werewolf.Death(player: me.id, role: .seer, cause: .left, round: 1)), "Left")
    }

    func testVerdictLines() {
        let p1 = PlayerID("p1"), p2 = PlayerID("p2")
        let name: (PlayerID) -> String = { $0 == p1 ? "Ava" : "Ben" }
        func tally(_ entries: [(PlayerID, Int)], skips: Int, out: PlayerID?) -> Werewolf.VoteTally {
            Werewolf.VoteTally(day: 1, entries: entries.map { Werewolf.TallyEntry(player: $0.0, votes: $0.1) },
                               skips: skips, abstained: 0, eliminated: out)
        }
        XCTAssertEqual(Werewolf.verdictLine(tally([(p1, 3)], skips: 1, out: p1), name: name), "Ava was voted out")
        XCTAssertEqual(Werewolf.verdictLine(tally([(p1, 2), (p2, 2)], skips: 0, out: nil), name: name),
                       "It's a tie — nobody is eliminated")
        XCTAssertEqual(Werewolf.verdictLine(tally([], skips: 0, out: nil), name: name), "Nobody voted")
        XCTAssertEqual(Werewolf.verdictLine(tally([(p1, 1)], skips: 1, out: nil), name: name), "The village chose to skip")
    }

    func testRoleTextAndArtCoverEveryRole() {
        var indices = Set<Int>()
        for role in Role.allCases {
            XCTAssertFalse(role.nightPrompt.isEmpty)
            XCTAssertFalse(role.nightHint.isEmpty)
            XCTAssertFalse(role.blurb.isEmpty)
            XCTAssertFalse(role.symbolName.isEmpty)
            XCTAssertFalse(role.symbolName.isEmpty)
            indices.insert(role.paletteIndex)
            XCTAssertTrue((0..<PlayerPalette.count).contains(role.paletteIndex))
        }
        XCTAssertEqual(indices.count, Role.allCases.count, "each role has its own colour")
        XCTAssertEqual(Role.werewolf.withArticle, "a Werewolf")
        XCTAssertEqual(Role.seer.withArticle, "the Seer")
        XCTAssertEqual(Werewolf.Team.village.name, "The village")
        XCTAssertEqual(Werewolf.Team.village.victoryLine, "The village wins!")
        XCTAssertEqual(Werewolf.Team.werewolves.victoryLine, "The werewolves win!")
        for phase in Werewolf.Phase.allCases { XCTAssertFalse(phase.symbolName.isEmpty) }
    }

    func testNightChromeIsTheSameForEveryRole() throws {
        var sim = Sim(playerCount: 8, seed: 52)
        try sim.readyAll()
        let view = sim.publicView()
        // Before anyone picks, the banner state, accents, buttons and counters are identical on every phone;
        // only the prompt text (required to be role-specific) and the private grid differ.
        let chrome = Set(sim.living.map { p -> String in
            let me = sim.privateView(for: p)
            return [String(Werewolf.needsAction(view, me)), String(Werewolf.canChoose(view, me)),
                    String(view.phase.accentIndex), Werewolf.confirmTitle(phase: view.phase, targetName: "Ben"),
                    Werewolf.confirmTitle(phase: view.phase, targetName: nil), Werewolf.progressText(view) ?? ""]
                .joined(separator: "|")
        })
        XCTAssertEqual(chrome.count, 1, "\(chrome)")
        XCTAssertEqual(Werewolf.confirmTitle(phase: .night, targetName: "Ben"), "Choose Ben")
        XCTAssertEqual(Werewolf.confirmTitle(phase: .voting, targetName: "Ben"), "Vote out Ben")
        for phase in Werewolf.Phase.allCases {
            XCTAssertTrue((0..<PlayerPalette.count).contains(phase.accentIndex))
        }
        // Role colours never double as phase accents at night, so a tinted banner can't be mistaken for a role.
        XCTAssertNotEqual(Werewolf.Phase.night.accentIndex, Role.werewolf.paletteIndex)
    }

    func testHostButtonAndPackLines() throws {
        var sim = Sim(playerCount: 6, seed: 53)
        try sim.readyAll()
        try sim.night()
        try sim.fireScheduledTick()
        XCTAssertTrue(Werewolf.canCallVote(sim.publicView(), me: sim.host))
        XCTAssertFalse(Werewolf.canCallVote(sim.publicView(), me: sim[1]))
        try sim.send(.endDiscussion, as: sim.host)
        XCTAssertFalse(Werewolf.canCallVote(sim.publicView(), me: sim.host), "only during the discussion")

        let a = PlayerID("p1"), b = PlayerID("p2")
        let name: (PlayerID) -> String = { $0 == a ? "Ava" : "Ben" }
        XCTAssertEqual(Werewolf.packVoteLine(nil, living: [a, b], name: name), "still deciding…")
        XCTAssertEqual(Werewolf.packVoteLine(Werewolf.WolfVote(wolf: a, target: nil), living: [a, b], name: name), "no attack")
        XCTAssertEqual(Werewolf.packVoteLine(Werewolf.WolfVote(wolf: a, target: b), living: [a, b], name: name), "Ben")
        XCTAssertEqual(Werewolf.packVoteLine(Werewolf.WolfVote(wolf: a, target: b), living: [a], name: name),
                       "Ben (gone — vote again)")
    }

    func testAWerewolfIsToldWhenTheirTargetLeaves() throws {
        var sim = Sim(playerCount: 8, seed: 54)
        try sim.readyAll()
        let wolf = sim.wolves[0], target = sim.villagers[0]
        try sim.send(.pick(target), as: wolf)
        try sim.playerLeft(target)
        XCTAssertEqual(sim.phase, .night)
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: wolf)), "Your target is gone — choose again")
        let next = sim.privateView(for: wolf).allowedTargets[0]
        try sim.send(.pick(next), as: wolf)
        XCTAssertEqual(Werewolf.statusLine(sim.publicView(), sim.privateView(for: wolf)), "Vote cast — you can still change it")
    }

    func testBallotLines() {
        let a = PlayerID("p1"), b = PlayerID("p2"), c = PlayerID("p3"), d = PlayerID("p4")
        let names = [a: "Ava", b: "Ben", c: "Cleo", d: "Dev"]
        let tally = Werewolf.VoteTally(day: 2, entries: [Werewolf.TallyEntry(player: b, votes: 2, voters: [a, c]),
                                                         Werewolf.TallyEntry(player: a, votes: 1, voters: [b])],
                                       skips: 1, abstained: 0, eliminated: b, skipped: [d])
        XCTAssertEqual(Werewolf.ballotLines(tally) { names[$0]! }, ["Ben ← Ava, Cleo", "Ava ← Ben", "Skipped: Dev"])
        let empty = Werewolf.VoteTally(day: 1, entries: [], skips: 0, abstained: 4, eliminated: nil)
        XCTAssertEqual(Werewolf.ballotLines(empty) { names[$0]! }, [])
    }

    func testSeerLineAndStarField() {
        let result = Werewolf.SeerResult(night: 1, target: PlayerID("p2"), isWerewolf: true)
        XCTAssertEqual(Werewolf.seerLine(result, name: "Ben"), "Ben IS a werewolf!")
        XCTAssertEqual(Werewolf.seerLine(Werewolf.SeerResult(night: 1, target: PlayerID("p2"), isWerewolf: false), name: "Ben"),
                       "Ben is NOT a werewolf")
        let stars = WerewolfStar.field(count: 50, seed: 3)
        XCTAssertEqual(stars, WerewolfStar.field(count: 50, seed: 3))
        XCTAssertEqual(stars.count, 50)
        XCTAssertTrue(stars.allSatisfy { (0...1).contains($0.x) && (0...0.7).contains($0.y) && $0.alpha <= 1 })
        XCTAssertEqual(WerewolfStar.field(count: -1, seed: 3), [])
    }

    func testSubmissionsStayPendingUntilTheHostAnswers() throws {
        var sim = Sim(playerCount: 6, seed: 52)
        let wolf = sim.wolves[0], seer = sim.seer!
        let ready = Werewolf.Submission(phaseSerial: sim.publicView().phaseSerial, action: .ready)
        XCTAssertFalse(Werewolf.isAnswered(ready, view: sim.publicView(), me: sim.privateView(for: seer)))
        try sim.send(.ready, as: seer)
        XCTAssertTrue(Werewolf.isAnswered(ready, view: sim.publicView(), me: sim.privateView(for: seer)))
        try sim.readyAll()
        XCTAssertEqual(sim.phase, .night)
        XCTAssertTrue(Werewolf.isAnswered(ready, view: sim.publicView(), me: sim.privateView(for: wolf)),
                      "a new phase answers anything still pending")

        // A werewolf's changed vote is answered only once the new target shows, although they acted already.
        let targets = sim.living.filter { sim.role($0) != .werewolf }
        try sim.send(.pick(targets[0]), as: wolf)
        let change = Werewolf.Submission(phaseSerial: sim.publicView().phaseSerial, action: .pick(targets[1]))
        XCTAssertFalse(Werewolf.isAnswered(change, view: sim.publicView(), me: sim.privateView(for: wolf)))
        try sim.send(.pick(targets[1]), as: wolf)
        XCTAssertTrue(Werewolf.isAnswered(change, view: sim.publicView(), me: sim.privateView(for: wolf)))

        let call = Werewolf.Submission(phaseSerial: sim.publicView().phaseSerial, action: .endDiscussion)
        XCTAssertFalse(Werewolf.isAnswered(call, view: sim.publicView(), me: sim.privateView(for: sim.host)))
    }
}
