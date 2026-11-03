import Foundation

// MARK: - The perk catalogue (spec §1)

extension PerkDuel {
    /// One entry per `Perk` case, sorted by raw value.
    public static let catalogue: [PerkDef] = buildCatalogue()

    /// Raw value → index into `catalogue` (-1 = no such perk). Built once.
    private static let catalogueIndex: [Int] = {
        var index = Array(repeating: -1, count: Perk.idLimit)
        for (k, d) in catalogue.enumerated() { index[d.perk.rawValue] = k }
        return index
    }()

    static func def(_ perk: Perk) -> PerkDef { catalogue[catalogueIndex[perk.rawValue]] }

    /// The string-free part of a def, for hot paths (offers, valuation, Stats).
    struct PerkMeta: Sendable {
        var rarity: Rarity
        var kind: PerkKind
        var maxStacks: Int
        var tags: PerkTags
        var likes: PerkTags
        var dislikes: PerkTags
        var groups: PerkGroups
        var conflictsWithTags: PerkTags
        var minRound: Int
        var minPlayers: Int
        var weight: Int
        var botValue: Double

        func conflicts(_ a: Perk, with b: Perk, _ other: PerkMeta) -> Bool {
            // Raw bit tests: the generic OptionSet algebra is slow in debug builds and this runs a lot.
            a != b && (groups.rawValue & other.groups.rawValue != 0
                || conflictsWithTags.rawValue & other.tags.rawValue != 0
                || other.conflictsWithTags.rawValue & tags.rawValue != 0)
        }
    }

    /// Indexed by raw value (only valid for real perks).
    static let metas: [PerkMeta] = {
        var out = Array(repeating: PerkMeta(rarity: .common, kind: .stat, maxStacks: 0, tags: [], likes: [], dislikes: [],
                                            groups: [], conflictsWithTags: [], minRound: 99, minPlayers: 99,
                                            weight: 0, botValue: 0), count: Perk.idLimit)
        for d in catalogue {
            out[d.perk.rawValue] = PerkMeta(rarity: d.rarity, kind: d.kind, maxStacks: d.maxStacks, tags: d.tags,
                                            likes: d.likes, dislikes: d.dislikes, groups: d.groups,
                                            conflictsWithTags: d.conflictsWithTags, minRound: d.minRound,
                                            minPlayers: d.minPlayers, weight: d.weight, botValue: d.botValue)
        }
        return out
    }()

    private static func buildCatalogue() -> [PerkDef] {
        // Columns: perk, title, blurb (" / " splits a trade-off's downside), rarity C/U/R/L, kind S/B/T,
        // max stacks, tags, likes, dislikes, groups, symbol, bot value. Options: !roll, P3.
        typealias Row = (Perk, String, String, Character, Character, Int, String, String, String, PerkGroups,
                         String, Double)
        let rows: [Row] = [
            // Core 0–19
            (.secondHelping, "Second Helping", "+30 max health.", "C", "S", 4, "tank", "sustain lifesteal", "-", [], "heart.fill", 6),
            (.frozenPeas, "Hard Peas", "Peas hit 40% harder; flick 25% slower.", "C", "S", 3, "burst", "bigShot homing", "volume", [], "circle.circle.fill", 6),
            (.meatball, "Meatball Ammo", "50% bigger peas that fly 10% slower.", "C", "S", 3, "bigShot", "splash pierce", "fastShot", [], "circle.fill", 6),
            (.sugarRush, "Sugar Rush", "Run 15% faster.", "C", "S", 4, "mobility", "roll rangeShort", "-", [], "hare.fill", 5),
            (.quickRefill, "Quick Refill", "Reload 30% faster.", "C", "S", 4, "reload", "bigShot field", "-", [], "arrow.clockwise", 5),
            (.bottomlessBowl, "Bottomless Bowl", "+3 peas before you reload.", "C", "S", 4, "magazine", "volume", "-", [], "takeoutbag.and.cup.and.straw.fill", 5),
            (.rapidFlick, "Rapid Flick", "Flick 25% faster, peas 12% softer.", "C", "S", 4, "volume", "lifesteal status", "bigShot", [], "bolt.fill", 6),
            (.zippySpoon, "Zippy Spoon", "Peas fly 30% faster and 10% further.", "C", "S", 3, "fastShot", "rangeLong", "-", [], "wind", 5),
            (.rubberBand, "Rubber Band", "Peas bounce off clutter once more.", "C", "B", 3, "bounce", "homing bounce", "-", [], "arrow.uturn.backward", 6),
            (.splitPea, "Split Pea", "Each pea splits into 2 more mid-flight.", "U", "B", 3, "split volume", "splash lifesteal status", "-", [], "arrow.triangle.branch", 6),
            (.sniffer, "Sniffer Sprout", "Peas curve toward the nearest rival.", "U", "B", 3, "homing", "bounce burst", "-", [], "scope", 5),
            (.snackBack, "Snack Back", "Heal 20% of the damage you deal.", "U", "B", 3, "lifesteal", "volume split", "-", [], "fork.knife", 7),
            (.soapBubble, "Soap Bubble", "A bubble blocks the first hit each round.", "U", "B", 2, "shield", "small", "-", [], "bubbles.and.sparkles.fill", 7),
            (.popcorn, "Popcorn Pop", "Peas burst and splash rivals nearby.", "U", "B", 3, "splash", "split bigShot", "-", [], "burst.fill", 7),
            (.skewer, "Kebab Skewer", "Peas pass through one more rival.", "C", "B", 3, "pierce", "bigShot", "-", [], "arrow.right.to.line", 4),
            (.syrup, "Sticky Syrup", "Hits slow rivals for 1 s.", "C", "B", 3, "control onHit status", "volume", "-", [], "drop.fill", 5),
            (.butterSlide, "Butter Slide", "Longer rolls that leave slippery butter.", "U", "B", 3, "roll mobility field", "roll", "-", [], "figure.roll", 4),
            (.spatula, "Spatula Smack", "Hits shove rivals 8 px.", "C", "S", 3, "knockback", "control field", "-", [], "hand.raised.fill", 4),
            (.tinyTot, "Tiny Tot", "20% smaller target. Max health -15.", "C", "S", 2, "small", "shield mobility", "tank", .bodySize, "arrow.down.right.and.arrow.up.left", 5),
            (.leftovers, "Leftovers", "Heal 5 a second after 2.5 s unhurt.", "C", "B", 3, "sustain", "tank rangeLong", "-", [], "leaf.fill", 5),

            // Behaviours 20–49
            (.ladleReturn, "Ladle Return", "Missed peas fly back to you and can hit again.", "U", "B", 2, "volume onHit", "split fastShot", "-", [], "arrow.uturn.left.circle.fill", 5),
            (.longSimmer, "Long Simmer", "Peas gain +25% damage per 100 units flown, up to +75%.", "C", "B", 2, "rangeLong burst", "fastShot bounce rangeLong", "rangeShort volume", [], "chart.line.uptrend.xyaxis", 4),
            (.croutonCrumble, "Crouton Crumble", "Peas that hit clutter burst into 3 crumbs (40% dmg).", "C", "B", 2, "split volume", "bounce splash", "pierce", [], "square.split.diagonal.2x2", 5),
            (.steamPeas, "Steam Peas", "Peas pass through one piece of clutter (-30% dmg).", "R", "B", 1, "pierce", "rangeLong homing burst", "-", [], "cloud.fill", 6),
            (.dryingRack, "Drying Rack", "Peas hang in the air for 1.2 s, then fly on.", "U", "B", 1, "field control", "split field", "fastShot", [], "pause.circle", 4),
            (.lazySusan, "Lazy Susan", "A pea circles you, blocking peas and bumping rivals.", "U", "B", 3, "shield onHit", "tank rangeShort", "-", .orbit, "circle.dashed", 6),
            (.hotSauce, "Hot Sauce", "Hits set rivals burning: 5 dmg/s for 3 s. Rolls put it out.", "C", "B", 3, "onHit status", "volume split", "-", [], "flame.fill", 6),
            (.iceCube, "Ice Cube", "Every 3rd hit on a rival freezes them for 0.5 s.", "R", "B", 2, "onHit status control", "volume burst", "-", [], "cube.transparent", 6),
            (.tasteTest, "Taste Test", "Hit rivals take +20% damage from everyone for 3 s.", "U", "B", 3, "onHit status", "volume splash", "-", [], "fork.knife.circle", 5),
            (.butterfingers, "Butterfingers", "Each hit knocks 1 pea out of the rival's bowl.", "C", "B", 2, "onHit control", "volume", "bigShot", [], "drop.triangle", 4),
            (.noodleLasso, "Noodle Lasso", "Hits pull rivals 10 px toward you.", "C", "B", 1, "control rangeShort", "rangeShort", "rangeLong", [], "lasso", 3),
            (.seasoning, "Seasoning", "Hits in a row add +8% damage each, up to +40%. Misses reset.", "U", "B", 2, "burst", "homing pierce bigShot", "volume split", [], "sparkles", 4),
            (.cookieCutter, "Cookie Cutter", "Rolling leaves a cookie double that soaks 1 pea.", "R", "B", 2, "roll summon", "roll mobility", "-", [], "person.2.fill", 5),
            (.popUpToaster, "Pop-Up Toaster", "Your roll becomes an instant 92 px hop.", "U", "B", 2, "roll mobility", "roll", "-", .rollReplace, "arrow.up.forward.circle", 6),
            (.saladSpinner, "Salad Spinner", "Finishing a roll flicks 6 peas all around you (50% dmg).", "U", "B", 2, "roll volume", "roll status", "-", [], "circle.grid.cross", 6),
            (.tumbleRefill, "Tumble Refill", "Finishing a roll adds 2 peas to your bowl.", "C", "B", 2, "roll reload", "roll magazine", "-", [], "arrow.triangle.2.circlepath", 4),
            (.doubleDip, "Double Dip", "Hold 2 rolls. Each recharges on its own.", "U", "B", 1, "roll mobility", "roll", "-", [], "chevron.right.2", 6),
            (.closeShave, "Close Shave", "Roll through a pea: roll ready again, next pea x2.", "R", "B", 1, "roll burst", "roll mobility", "-", [], "scissors", 5),
            (.pricklyPear, "Prickly Pear", "When hit, 3 thorns fly back at the shooter (8 dmg).", "C", "B", 2, "onHurt", "tank sustain shield", "small", [], "staroflife.fill", 5),
            (.hangry, "Hangry", "Under 40% health: flick 30% faster, run 15% faster.", "C", "B", 2, "lowHP comeback", "sustain lifesteal", "tank", [], "bolt.heart.fill", 4),
            (.sitDown, "Sit-Down Dinner", "Stand still 0.5 s: peas hit 35% harder and fly faster.", "C", "B", 2, "rangeLong burst", "rangeLong pierce", "mobility", [], "chair.fill", 4),
            (.panParry, "Pan Parry", "Every 4 s, bat back one pea that hits your front.", "U", "B", 2, "shield onHurt", "tank", "-", [], "frying.pan.fill", 6),
            (.panicPickle, "Panic Pickle", "Once a round at 30% health: blast rivals and peas away.", "C", "B", 2, "lowHP knockback", "lowHP sustain", "-", [], "exclamationmark.circle.fill", 5),
            (.cleanPlate, "Clean Plate", "Splat a rival: heal 40, refill your bowl and roll.", "C", "B", 2, "sustain comeback", "burst splash status", "-", [], "checkmark.circle.fill", 4),
            (.coasterCover, "Coaster Cover", "When hit, a coaster pops up to block the next 3 peas.", "U", "B", 2, "onHurt field shield", "tank", "-", [], "circle.square", 5),
            (.garlicBreath, "Garlic Breath", "Rivals within 44 px take 6 damage per second.", "U", "B", 3, "rangeShort field", "tank control rangeShort", "rangeLong", [], "wind.circle", 4),
            (.tenderizer, "Meat Tenderizer", "Bump a rival: 15 damage and an 18 px shove. x2 rolling.", "C", "B", 2, "rangeShort knockback", "mobility tank control", "rangeLong", [], "hammer.fill", 3),
            (.cherryBomb, "Cherry Bomb", "Reloading drops a cherry tomato mine (30 dmg).", "U", "B", 2, "field reload", "reload control", "magazine", [], "smallcircle.filled.circle", 5),
            (.bottomOfTheBowl, "Bottom Scoop", "The last pea in each bowl is huge: x2.2 damage.", "C", "B", 2, "burst magazine", "reload roll", "magazine volume", [], "circle.bottomhalf.filled", 5),
            (.sweetRevenge, "Sweet Revenge", "Hit the last rival who hurt you for +30% damage.", "C", "B", 2, "onHurt burst", "tank shield", "-", [], "arrow.turn.up.left", 4),

            // Trade-offs 50–79
            (.glassBowl, "Glass Bowl", "Peas hit 50% harder. / Max health -40%.", "C", "T", 2, "burst", "lifesteal shield", "tank sustain", [], "wineglass", 6),
            (.halfPortion, "Half Portion", "Peas hit 80% harder. / Half the peas in your bowl.", "C", "T", 2, "burst bigShot", "reload homing", "volume magazine", [], "circle.lefthalf.filled", 5),
            (.ghostPepper, "Ghost Pepper", "Peas hit 50% harder. / Each flick costs you 3 health.", "C", "T", 1, "burst", "lifesteal sustain", "volume", [], "heart.slash.fill", 5),
            (.doubleEspresso, "Double Espresso", "Run and flick 20% faster. / Lose 2 health every second.", "U", "T", 1, "mobility volume", "lifesteal sustain", "zone", .pace, "cup.and.saucer.fill", 5),
            (.paperPlate, "Paper Plate", "2 bubbles each round block 2 hits. / Max health -40.", "C", "T", 1, "shield", "small", "tank", [], "shield.lefthalf.filled", 5),
            (.bigAppetite, "Big Appetite", "+60 max health. / 30% bigger body, run 15% slower.", "C", "T", 2, "tank", "sustain lifesteal", "small mobility", .bodySize, "circle.circle", 6),
            (.castIronPan, "Cast Iron Pan", "Take 30% less damage. Can't be shoved. / You can't roll.", "U", "T", 1, "tank", "tank sustain", "-", .rollReplace, "lock.shield.fill", 5),
            (.jumpingBean, "Jumping Bean", "Roll twice as often. / Max health -25.", "C", "T", 2, "roll mobility", "roll", "tank", [], "figure.roll.runningpace", 5),
            (.greasedPan, "Greased Pan", "Run 40% faster. / You always slide, like on butter.", "U", "T", 1, "mobility", "mobility", "rangeShort", [], "figure.skating", 2),
            (.kickbackLadle, "Kickback Ladle", "Peas hit 30% harder. / Each flick shoves you backward.", "C", "T", 2, "burst knockback", "magazine", "zone", [], "arrow.uturn.backward.circle", 3),
            (.saladTongs, "Salad Tongs", "Each flick also fires a pea behind you. / Each flick uses 2 peas.", "U", "T", 1, "volume", "magazine bounce", "bigShot", [], "arrow.up.arrow.down", 5),
            (.sugarCrash, "Sugar Crash", "Run 45% faster. / Slowed for 1 s after every roll.", "C", "T", 1, "mobility roll", "mobility", "roll", [], "bolt.heart", 4),
            (.fastFood, "Fast Food", "Run 25% faster, flick 15% faster. / Max health -30.", "C", "T", 2, "mobility volume", "mobility", "tank", [], "figure.run", 5),
            (.leakyBowl, "Leaky Bowl", "Reload 3x faster. / 2 fewer peas per bowl.", "C", "T", 1, "reload", "bigShot", "magazine", .bowlSize, "drop.halffull", 5),
            (.bulkBin, "Bulk Bin", "+8 peas per bowl. / Reload 2x slower, only when empty.", "C", "T", 1, "magazine volume", "volume split", "reload bigShot", .bowlSize, "shippingbox.fill", 5),
            (.wasteNot, "Waste Not", "Peas that hit come back to your bowl. / 3 fewer peas per bowl.", "U", "T", 1, "magazine", "homing rangeLong", "volume", .bowlSize, "arrow.counterclockwise.circle", 4),
            (.ironStomach, "Iron Stomach", "Immune to burn, freeze, marks and slow. / All your healing is halved.", "U", "T", 1, "tank", "tank", "lifesteal sustain", [], "staroflife.circle", 2),
            (.pepperShaker, "Pepper Shaker", "Flick 3 small peas in a fan. / Peas fly half as far.", "U", "T", 2, "volume rangeShort", "splash lifesteal mobility", "rangeLong homing", .shotForm, "ellipsis.circle.fill", 5),
            (.pepperGrinder, "Pepper Grinder", "Flick twice as fast, +6 peas per bowl. / Peas 40% softer, reload 60% slower.", "C", "T", 1, "volume", "lifesteal control", "bigShot", .shotForm, "circle.grid.3x3.fill", 6),
            (.longSpoon, "Long Spoon", "Fast long-range peas, 40% harder. / Flick 80% slower, 2 fewer peas.", "C", "T", 2, "rangeLong fastShot burst", "fastShot homing", "rangeShort", .shotForm, "binoculars.fill", 5),
            (.dumplingDrop, "Dumpling Drop", "Huge peas: 2x damage, pass through 1. / Peas half as fast, flick 80% slower.", "R", "T", 1, "bigShot pierce knockback", "splash pierce", "volume fastShot", .shotForm, "oval.fill", 5),
            (.wobblySpoon, "Wobbly Spoon", "Flick 15% faster, peas 30% harder. / Each pea flies a little off line.", "C", "T", 1, "burst rangeShort", "bigShot homing splash", "rangeLong", [], "scribble.variable", 5),
            (.burntToast, "Burnt Toast", "Peas hit 50% harder. / 1 in 5 flicks is a dud.", "C", "T", 1, "burst", "magazine volume", "bigShot", [], "smoke.fill", 5),
            (.paringKnife, "Paring Knife", "Peas cut through bubbles and parries. / Peas hit 20% softer.", "U", "T", 1, "onHit", "bigShot burst", "volume", [], "line.diagonal", 2),
            (.pinballPeas, "Pinball Peas", "Peas bounce off 2 more walls. / Bounced peas can hit you.", "U", "T", 1, "bounce", "bounce rangeLong", "split", [], "arrow.triangle.swap", 3),
            (.greaseFire, "Grease Fire", "Peas splash on impact, 20% harder. / The splash burns you too.", "U", "T", 1, "splash burst", "rangeLong splash", "rangeShort", [], "flame.circle.fill", 4),
            (.crockPot, "Crock Pot", "Peas 45% harder after 10 seconds. / Peas 30% softer for the first 10 s.", "C", "T", 1, "burst sustain", "sustain tank zone", "mobility", .timing, "hourglass", 4),
            (.appetizer, "Appetizer", "Peas 50% harder for the first 8 s. / Peas 20% softer after that.", "C", "T", 1, "burst", "mobility", "sustain zone", .timing, "sunrise.fill", 5),
            (.sourGrapes, "Sour Grapes", "Peas hit the leader 50% harder. / Everyone else: 30% softer.", "U", "T", 1, "comeback", "rangeLong burst", "homing", [], "crown", 5),
            (.rainCheck, "Rain Check", "Next time you lose: pick 2 of 5. / No perk this time.", "R", "T", 1, "comeback", "-", "-", [], "ticket.fill", 3),

            // Rares and legendaries 100–119
            (.tableclothTrick, "Tablecloth Trick", "Your first roll each round yanks the tablecloth.", "L", "B", 1, "roll control", "roll field zone", "-", [], "rectangle.split.3x3", 7),
            (.drainPlughole, "Drain Plughole", "Every 7th pea opens a whirlpool that drags rivals in.", "L", "B", 1, "control field", "control knockback splash", "-", [], "tornado", 8),
            (.kitchenTimer, "Kitchen Timer", "A close-shave roll slows nearby peas to a crawl.", "L", "B", 1, "roll control", "roll mobility", "-", [], "stopwatch", 5),
            (.backForSeconds, "Back for Seconds", "Once a round, pop back up after you're splatted.", "L", "B", 1, "sustain", "tank sustain", "-", .cheatDeath, "arrow.up.circle.fill", 9),
            (.watermelonLob, "Watermelon Lob", "Every 8 seconds, flick a huge piercing watermelon.", "L", "B", 1, "bigShot burst pierce", "burst knockback lifesteal", "volume", [], "circle.inset.filled", 8),
            (.plateSwap, "Plate Swap", "Roll at a rival to swap places. Rolls recharge slower.", "L", "B", 1, "roll mobility control", "field zone", "-", [], "arrow.left.arrow.right", 6),
            (.sousChef, "Sous Chef", "A little helper follows you and copies your flicks.", "L", "B", 1, "summon volume", "volume magazine", "-", [], "person.fill.badge.plus", 8),
            (.copycatCook, "Copycat Cook", "Each round, borrow the leader's latest trick.", "L", "B", 1, "comeback", "-", "-", [], "doc.on.doc.fill", 6),
            (.twoSpoons, "Two Spoons", "Every other flick, a free pea goes at another rival.", "R", "B", 1, "volume onHit", "onHit status", "-", [], "arrow.triangle.merge", 6),
            (.saltMill, "Salt Mill", "Empty your bowl to drop a salt-mill turret.", "R", "B", 1, "summon field", "reload", "magazine", [], "cylinder.fill", 6),
            (.gummyBounce, "Gummy Bounce", "+1 bounce. Peas hit harder after every bounce.", "R", "B", 2, "bounce burst", "bounce homing", "-", [], "waveform.path", 6),
            (.clingWrap, "Cling Wrap", "Hits jump to a second rival nearby for half damage.", "R", "B", 2, "onHit", "volume pierce", "-", [], "link", 6),
            (.underTheNapkin, "Under the Napkin", "Stand still to fade almost out of sight.", "R", "B", 1, "stealth", "sustain rangeLong", "-", [], "eye.slash.fill", 4),
            (.bendyStraw, "Bendy Straw", "Your peas bend to follow your aim as you drag.", "R", "B", 1, "homing", "fastShot bounce rangeLong", "-", [], "point.topleft.down.curvedto.point.bottomright.up", 6),
            (.pepperSneeze, "Pepper Sneeze", "Getting hit puffs a pepper cloud that spoils aim.", "R", "B", 1, "onHurt control field", "tank", "-", [], "cloud.fog.fill", 5),
            (.cuttingBoard, "Cutting Board", "Every 10 s, your roll drops a board that blocks peas.", "R", "B", 1, "roll field shield", "roll", "-", [], "minus.rectangle.fill", 6),
            (.ovenMitts, "Oven Mitts", "The folding tablecloth can't hurt you.", "R", "B", 1, "zone", "sustain tank", "mobility", [], "hand.raised.square.fill", 5),
            (.hotPotato, "Hot Potato", "Every 8 s, a hit hands the rival a hot potato.", "R", "B", 1, "onHit splash", "mobility", "-", [], "exclamationmark.triangle.fill", 6),
            (.soggyCereal, "Soggy Cereal", "Hits make the rival's next 2 peas soggy and weak.", "R", "B", 2, "onHit control status", "volume", "-", [], "humidity.fill", 5),
            (.microwaveReheat, "Microwave Reheat", "Once a round, a fatal pea rewinds you 2 seconds.", "R", "B", 1, "sustain", "tank", "-", .cheatDeath, "clock.arrow.circlepath", 7),
        ]
        let minPlayers3: Set<Perk> = [.cleanPlate, .sourGrapes, .clingWrap]
        let rarity: [Character: Rarity] = ["C": .common, "U": .uncommon, "R": .rare, "L": .legendary]
        let kind: [Character: PerkKind] = ["S": .stat, "B": .behaviour, "T": .tradeoff]
        return rows.map { r in
            let parts = r.2.components(separatedBy: " / ")
            let tier = rarity[r.3]!
            return PerkDef(perk: r.0, title: r.1, blurb: parts[0], downside: parts.count > 1 ? parts[1] : nil,
                           symbol: r.10, rarity: tier, kind: kind[r.4]!, maxStacks: r.5, tags: PerkTags(r.6),
                           likes: PerkTags(r.7), dislikes: PerkTags(r.8), groups: r.9,
                           conflictsWithTags: r.0 == .castIronPan ? .roll : [],
                           minRound: tier == .legendary ? 2 : 1, minPlayers: minPlayers3.contains(r.0) ? 3 : 2,
                           weight: 4, botValue: r.11)
        }.sorted { $0.perk.rawValue < $1.perk.rawValue }
    }
}
