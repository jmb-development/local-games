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
            XCTAssertFalse(role.emoji.isEmpty)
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

    func testSeerLineAndStarField() {
        let result = Werewolf.SeerResult(night: 1, target: PlayerID("p2"), isWerewolf: true)
        XCTAssertEqual(Werewolf.seerLine(result, name: "Ben"), "Ben is a werewolf!")
        XCTAssertEqual(Werewolf.seerLine(Werewolf.SeerResult(night: 1, target: PlayerID("p2"), isWerewolf: false), name: "Ben"),
                       "Ben is not a werewolf.")
        let stars = WerewolfStar.field(count: 50, seed: 3)
        XCTAssertEqual(stars, WerewolfStar.field(count: 50, seed: 3))
        XCTAssertEqual(stars.count, 50)
        XCTAssertTrue(stars.allSatisfy { (0...1).contains($0.x) && (0...0.7).contains($0.y) && $0.alpha <= 1 })
        XCTAssertEqual(WerewolfStar.field(count: -1, seed: 3), [])
    }
}
