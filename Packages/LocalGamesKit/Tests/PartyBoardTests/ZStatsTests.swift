import XCTest
import GameCore
@testable import PartyBoard
final class ZStatsTests: XCTestCase {
  @MainActor func testStats() async throws {
    func run(_ name:String,_ skills:[BotSkill],_ n:Int) {
      var len=0.0, spoons=[Int](repeating:0,count:skills.count), last8=0, lead8=0, wins=[Int](repeating:0,count:skills.count), left=0, phases:[PB.Phase:Double]=[:], minis:[MinigameKind:Int]=[:], moments:[PB.Moment:Int]=[:], teams=0, asks:[PB.Ask.Kind:Int]=[:], minigame=0, turns=0, used:[Item:Int]=[:]
      for seed in 0..<n {
        let a=BotArena<PartyBoard>(skills:skills,seed:UInt64(seed+100))
        var order8:[PlayerID]?, lastNote=0, lastMini=0, lastAsk=0, lastRoll=0
        while a.result==nil {
          a.advance(by:0.05); let s=a.state
          phases[s.phase,default:0]+=0.05
          if s.round==8, order8==nil { order8=PB.ranking(s) }
          if s.noteSeq != lastNote { lastNote=s.noteSeq; moments[s.note!.moment,default:0]+=1 }
          if s.askSeq != lastAsk { lastAsk=s.askSeq; if let k=s.ask?.kind { asks[k,default:0]+=1 } }
          if s.rollSeq != lastRoll { lastRoll=s.rollSeq; turns+=1 }
          if s.miniSeq != lastMini { lastMini=s.miniSeq; minis[s.mini!.kind,default:0]+=1; if s.teams != nil { teams+=1 }; minigame+=1 }
        }
        len+=a.now
        let r=PB.ranking(a.state)
        for (i,id) in r.enumerated() { spoons[i]+=a.state.racer(id).spoons; left+=a.state.racer(id).crumbs }
        wins[a.ids.firstIndex(of:r[0])!]+=1
        if order8!.last==r[0] { last8+=1 }; if order8!.first==r[0] { lead8+=1 }
      }
      let d=Double(n)
      print("ZZ \(name): \(String(format:"%.1f",len/d/60)) min; spoons by place \(spoons.map{String(format:"%.1f",Double($0)/d)}); wins \(wins); last at 8 wins \(last8*100/n)%, leader \(lead8*100/n)%; crumbs left \(left/n/skills.count); per turn \(String(format:"%.1f",[PB.Phase.roll,.rolling,.moving,.ask,.event].map{phases[$0] ?? 0}.reduce(0,+)/Double(turns)))s")
      print("ZZ   phases", phases.mapValues{Int($0/len*100)}.sorted{$0.value>$1.value}.map{"\($0.key) \($0.value)%"}.joined(separator:", "))
      print("ZZ   minis",minis,"teams \(teams*100/minigame)%")
      print("ZZ   moments/match",moments.mapValues{String(format:"%.1f",Double($0)/d)}.map{"\($0.key) \($0.value)"}.sorted().joined(separator:", "))
      print("ZZ   asks/match",asks.mapValues{String(format:"%.1f",Double($0)/d)})
    }
    run("mixed",[.expert,.medium,.easy,.easy],30)
  }
}
