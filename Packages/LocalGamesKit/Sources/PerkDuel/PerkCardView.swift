// MARK: - Slots (plain Swift, so it compiles in the macOS tests too)

/// The four slots a perk writes into (spec 5.1): what a pea does, what the body does, what splats, shots and
/// landings do to the room, and the triggers that fire on an event. The pick screen uses them to show where a new
/// card plugs into what a player already holds.
enum PerkSlot: Int, CaseIterable, Sendable, Hashable, Comparable {
    case pea = 0, body, world, trigger

    static func < (a: PerkSlot, b: PerkSlot) -> Bool { a.rawValue < b.rawValue }

    /// Short label for a chip or a well heading.
    var label: String {
        switch self {
        case .pea: return "PEA"
        case .body: return "BODY"
        case .world: return "WORLD"
        case .trigger: return "TRIGGER"
        }
    }

    /// The same word in a sentence (VoiceOver).
    var name: String {
        switch self {
        case .pea: return "pea"
        case .body: return "body"
        case .world: return "world"
        case .trigger: return "trigger"
        }
    }

    /// The slots a perk writes into, the main one first, at most two (so the chips fit a narrow card). Read from
    /// the "Exact effect" column of spec 5.3.
    static func of(_ perk: PerkDuel.Perk) -> [PerkSlot] {
        switch perk {
        // Pea family
        case .rubberBand, .pepperShaker, .zippySpoon, .snifferSprout, .gummyBounce, .bottomlessBowl: return [.pea]
        case .splitPea, .eggTimer: return [.pea, .trigger]
        case .meatball, .popcornPop: return [.pea, .world]
        case .kickbackLadle: return [.pea, .body]
        // Body family
        case .secondHelping, .sugarRush, .jumpingBean, .suctionCups, .soapBubble, .napkinGlide: return [.body]
        case .castIronPan: return [.body, .world]
        case .popUpToaster, .spongeSoles: return [.body, .trigger]
        case .saladSpinner: return [.trigger, .pea]
        case .panicPickle: return [.trigger, .body]
        // Kitchen family
        case .jellySplats, .spatulaSmack, .noodleLasso: return [.world]
        case .stickySyrup, .hotSauce, .crumbCatcher, .fruitBowl, .cuttingBoard: return [.world, .trigger]
        case .butterSlide: return [.body, .world]
        case .heavyLanding: return [.trigger, .world]
        case .panParry: return [.trigger, .pea]
        // Rares and legendaries
        case .kettleSteam, .pepperSneeze, .rollingPin, .tableclothTrick, .drainPlughole: return [.trigger, .world]
        case .watermelonLob: return [.trigger, .pea]
        case .iceCube, .plateSwap: return [.trigger]
        }
    }
}

/// How a card fits a build: which held perks it works with or pulls against (from the catalogue's tags, likes
/// and dislikes, the same data the computer players value perks by), and which of its slots are already filled.
enum PerkFit {
    /// One perk in a build with the copies held.
    struct Entry: Hashable, Sendable {
        var perk: PerkDuel.Perk
        var count: Int
    }

    /// The build by slot: each perk once (in pick order) with its copies, under every slot it writes into.
    static func build(_ owned: [PerkDuel.Perk]) -> [PerkSlot: [Entry]] {
        var order: [PerkDuel.Perk] = []
        var counts: [PerkDuel.Perk: Int] = [:]
        for p in owned {
            if counts[p] == nil { order.append(p) }
            counts[p, default: 0] += 1
        }
        var out: [PerkSlot: [Entry]] = [:]
        for p in order {
            for slot in PerkSlot.of(p) { out[slot, default: []].append(Entry(perk: p, count: counts[p] ?? 1)) }
        }
        return out
    }

    /// The card's slots that already hold one of my perks.
    static func filledSlots(for perk: PerkDuel.Perk, owned: [PerkDuel.Perk]) -> Set<PerkSlot> {
        let mine = Set(owned.flatMap(PerkSlot.of))
        return Set(PerkSlot.of(perk)).intersection(mine)
    }

    /// Held perks (other than the card itself) that the card likes or that like the card, strongest first, then
    /// in pick order. A perk that also clashes is left out.
    static func partners(for perk: PerkDuel.Perk, owned: [PerkDuel.Perk]) -> [PerkDuel.Perk] {
        let card = perk.def
        var scored: [(perk: PerkDuel.Perk, score: Int, order: Int)] = []
        for (k, q) in unique(owned).enumerated() where q != perk {
            let other = q.def
            guard !clashes(card, other) else { continue }
            let score = card.likes.intersection(other.tags).rawValue.nonzeroBitCount
                + other.likes.intersection(card.tags).rawValue.nonzeroBitCount
            if score > 0 { scored.append((q, score, k)) }
        }
        return scored.sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }.map(\.perk)
    }

    /// Held perks the card pulls against (either side dislikes the other's tags), in pick order.
    static func clashes(for perk: PerkDuel.Perk, owned: [PerkDuel.Perk]) -> [PerkDuel.Perk] {
        let card = perk.def
        return unique(owned).filter { $0 != perk && clashes(card, $0.def) }
    }

    /// The card's one line about the build: "Works with Rubber Band and Meatball", else "Clashes with ...",
    /// else nil (nothing held, or nothing related).
    static func line(for perk: PerkDuel.Perk, owned: [PerkDuel.Perk]) -> (text: String, clash: Bool)? {
        let good = partners(for: perk, owned: owned)
        if !good.isEmpty { return ("Works with " + list(good.map(\.title)), false) }
        let bad = clashes(for: perk, owned: owned)
        if !bad.isEmpty { return ("Clashes with " + list(bad.map(\.title)), true) }
        return nil
    }

    /// "A", "A and B", "A, B and 2 more".
    static func list(_ names: [String], limit: Int = 2) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default:
            let shown = names.prefix(limit).joined(separator: ", ")
            return "\(shown) and \(names.count - limit) more"
        }
    }

    private static func clashes(_ a: PerkDuel.PerkDef, _ b: PerkDuel.PerkDef) -> Bool {
        !a.dislikes.intersection(b.tags).isEmpty || !b.dislikes.intersection(a.tags).isEmpty
    }

    private static func unique(_ perks: [PerkDuel.Perk]) -> [PerkDuel.Perk] {
        var seen = Set<PerkDuel.Perk>()
        return perks.filter { seen.insert($0).inserted }
    }
}

#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Colours for perk rarity and kind (Warm Kitchen: rarity climbs through ink, terracotta and butter rather than
/// new hues; the kind disc uses the brand accents). No emojis anywhere.
enum PerkStyle {
    /// Trade-off downsides.
    static let downside = AppTheme.Accent.tomato

    static func rarityColor(_ r: PerkDuel.Rarity) -> Color {
        switch r {
        case .common: return AppTheme.Ink.tertiary
        case .uncommon: return AppTheme.Ink.secondary
        case .rare: return AppTheme.Accent.terracotta
        case .legendary: return legendaryEdge
        }
    }

    /// Legendary borders and chip outlines: deep ochre in light mode (butter on cream is about 1.7:1), butter in dark.
    static let legendaryEdge = DuelPalette.legendary.color

    /// Border width (hairline for common).
    static func borderWidth(_ r: PerkDuel.Rarity) -> CGFloat {
        switch r {
        case .common: return AppTheme.Stroke.hairline
        case .uncommon: return 1.5
        case .rare: return 2
        case .legendary: return 3
        }
    }

    /// Background wash opacity in the rarity colour (legendary cards sit on a warm butter wash).
    static func wash(_ r: PerkDuel.Rarity) -> Double {
        switch r {
        case .rare: return 0.06
        case .legendary: return 0.16
        default: return 0
        }
    }

    /// The kind disc's fill and symbol colour.
    static func kindColor(_ k: PerkDuel.PerkKind) -> Color {
        switch k {
        case .stat: return AppTheme.Accent.duckEgg
        case .behaviour: return AppTheme.Accent.sage
        case .tradeoff: return AppTheme.Accent.tomato
        }
    }

    static func kindSymbolColor(_ k: PerkDuel.PerkKind) -> Color {
        switch k {
        case .stat: return AppTheme.Label.onDuckEgg
        case .behaviour: return AppTheme.Label.onSage
        case .tradeoff: return AppTheme.Label.onTomato
        }
    }
}

/// The rarity word: plain ink tiers for common and uncommon, terracotta for rare, an ink-on-butter badge for
/// legendary.
struct RarityTag: View {
    let rarity: PerkDuel.Rarity

    var body: some View {
        if rarity == .legendary {
            Text(rarity.label)
                .textRole(.badge)
                .foregroundStyle(AppTheme.Label.onButter)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(AppTheme.Accent.butter, in: .capsule)
        } else {
            Text(rarity.label)
                .textRole(.badge)
                .foregroundStyle(rarity == .common ? AppTheme.Ink.secondary : PerkStyle.rarityColor(rarity))
        }
    }
}

/// One slot word as a small capsule. A slot the player already has something in is drawn in their colour (a
/// light wash with a solid edge, so it reads without colour too): that is where the card plugs in.
struct SlotChip: View {
    let slot: PerkSlot
    var filled = false
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            if filled {
                Image(systemName: "link")
                    .font(.system(size: 8, weight: .bold))
            }
            Text(slot.label)
        }
        .font(.caption2.weight(.bold))
        .fontDesign(.rounded)
        .foregroundStyle(AppTheme.Ink.primary)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background {
            Capsule().fill(filled ? tint.opacity(0.18) : AppTheme.Surface.oat)
        }
        .overlay {
            if filled { Capsule().strokeBorder(tint, lineWidth: 1.25) }
        }
    }
}

/// One perk as a big tappable crockery card: kind disc, title, rarity, stack level, blurb, the downside in
/// tomato for trade-offs, and at the foot how it plugs into my build: its slots (the ones I already fill in my
/// colour) and the held perks it works with. The border climbs with rarity; the chosen card gets my colour's
/// outline.
struct PerkCard: View {
    let perk: PerkDuel.Perk
    let isChosen: Bool
    let tint: Color
    /// Every perk I hold, copies repeated (drives the stack level and the fit line).
    var owned: [PerkDuel.Perk] = []
    /// Smaller cards for the four-card break (two rounds behind, pick two).
    var compact = false
    /// A tall tile (landscape, cards side by side): symbol and rarity on top, then title, blurb and downside.
    var vertical = false

    private var corner: CGFloat { compact ? AppTheme.Radius.small : AppTheme.Radius.tile }
    private var held: Int { owned.filter { $0 == perk }.count }

    var body: some View {
        if vertical { tile } else { row }
    }

    private var kindDisc: some View {
        let size: CGFloat = compact ? 30 : (vertical ? 36 : 44)
        return Image(systemName: perk.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(PerkStyle.kindSymbolColor(perk.kind))
            .frame(width: size, height: size)
            .background(PerkStyle.kindColor(perk.kind), in: .circle)
            .glazeFinish(Circle())
            .overlay { Circle().strokeBorder(AppTheme.Shadow.warm.opacity(0.22), lineWidth: AppTheme.Stroke.hairline) }
            .elevation(.contact)
            .accessibilityHidden(true)
    }

    private var kindChip: some View {
        Text(perk.kind.label)
            .textRole(.badge)
            .foregroundStyle(AppTheme.Ink.primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(AppTheme.Surface.oat, in: .capsule)
    }

    @ViewBuilder private var downside: some View {
        if let downside = perk.downside {
            Label {
                Text(downside)
            } icon: {
                Image(systemName: "minus.circle.fill")
            }
            .font((compact ? Font.caption2 : Font.footnote).weight(.semibold))
            .foregroundStyle(PerkStyle.downside)
            .minimumScaleFactor(0.8)
        }
    }

    /// The card's slots, the ones I already fill marked as links.
    private var slots: some View {
        let filled = PerkFit.filledSlots(for: perk, owned: owned)
        let mine = PerkSlot.of(perk)
        return HStack(spacing: 4) {
            ForEach(mine, id: \.self) { slot in
                SlotChip(slot: slot, filled: filled.contains(slot), tint: tint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(slotsLabel(mine, filled: filled)))
    }

    private func slotsLabel(_ mine: [PerkSlot], filled: Set<PerkSlot>) -> String {
        let names = PerkFit.list(mine.map(\.name), limit: 4)
        let word = mine.count == 1 ? "slot" : "slots"
        guard !filled.isEmpty else { return "Goes in the \(names) \(word)" }
        let joins = PerkFit.list(mine.filter(filled.contains).map(\.name), limit: 4)
        return "Goes in the \(names) \(word). Joins what you have in \(joins)"
    }

    /// "Works with Rubber Band" in sage, or "Clashes with Meatball" in ink; nothing when it is not related.
    @ViewBuilder private var fitLine: some View {
        if let fit = PerkFit.line(for: perk, owned: owned) {
            Label {
                Text(fit.text)
            } icon: {
                Image(systemName: fit.clash ? "arrow.left.arrow.right" : "link")
            }
            .font((compact ? Font.caption2 : Font.caption).weight(.semibold))
            .foregroundStyle(fit.clash ? AppTheme.Ink.secondary : AppTheme.Accent.sage)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
        }
    }

    /// Rarity and kind side by side when the tile is wide enough, else stacked.
    private var tags: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                RarityTag(rarity: perk.rarity)
                kindChip
            }
            VStack(alignment: .trailing, spacing: 3) {
                RarityTag(rarity: perk.rarity)
                kindChip
            }
        }
    }

    /// A tight tile: the disc with the tags beside it, then title, blurb and downside straight under, and the foot.
    /// It sizes to its text (the pick panel gives the row the fullest card's height), so there is no empty middle.
    private var tile: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack(alignment: .center, spacing: 6) {
                kindDisc
                Spacer(minLength: 2)
                tags
                if isChosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(tint)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            Text(perk.title)
                .font((compact ? Font.footnote : Font.headline).weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if held > 0 && perk.maxStacks > 1 {
                StackLevel(held: held, maxStacks: perk.maxStacks, tint: tint)
            }
            Text(perk.blurb)
                .font(compact ? .caption2 : .footnote)
                .foregroundStyle(AppTheme.Ink.secondary)
                .minimumScaleFactor(0.8)
            downside
            // Only the gap between this card and the fullest one in the row, so the feet line up.
            Spacer(minLength: compact ? 2 : 4)
            // The foot: where it plugs in, then what it works with.
            slots
            fitLine
        }
        .padding(compact ? AppTheme.Spacing.xs : AppTheme.Spacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(PerkCardChrome(rarity: perk.rarity, isChosen: isChosen, tint: tint, corner: corner))
    }

    private var row: some View {
        HStack(spacing: compact ? 10 : 14) {
            kindDisc
            VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                HStack(spacing: 6) {
                    Text(perk.title)
                        .font((compact ? Font.subheadline : Font.headline).weight(.bold))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .lineLimit(1)
                    kindChip
                    Spacer(minLength: 4)
                    RarityTag(rarity: perk.rarity)
                }
                if held > 0 && perk.maxStacks > 1 {
                    StackLevel(held: held, maxStacks: perk.maxStacks, tint: tint)
                }
                Text(perk.blurb)
                    .font(compact ? .footnote : .subheadline)
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                downside
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    slots
                    fitLine
                }
            }
            if isChosen {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(tint)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(compact ? 9 : 12)
        .frame(maxWidth: .infinity, minHeight: compact ? 68 : 84, alignment: .leading)
        .modifier(PerkCardChrome(rarity: perk.rarity, isChosen: isChosen, tint: tint, corner: corner))
    }
}

/// A perk card's crockery: raised cream surface, rarity wash and border (rare and legendary also carry a 4 pt
/// rim band along the bottom, like a game card's colour band), the chosen outline in my colour, and the set-down
/// feel when chosen.
private struct PerkCardChrome: ViewModifier {
    let rarity: PerkDuel.Rarity
    let isChosen: Bool
    let tint: Color
    let corner: CGFloat

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(AppTheme.Surface.raised)
                    if PerkStyle.wash(rarity) > 0 {
                        // The wash stays butter for legendary (warm cream in light mode, a glow in dark).
                        shape.fill((rarity == .legendary ? AppTheme.Accent.butter : PerkStyle.rarityColor(rarity))
                            .opacity(PerkStyle.wash(rarity)))
                    }
                    if rarity >= .rare {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Rectangle()
                                .fill(rarity == .legendary ? AppTheme.Accent.butter : PerkStyle.rarityColor(rarity))
                                .frame(height: 4)
                        }
                    }
                }
                .clipShape(shape)
            }
            .glazeFinish(shape)
            .overlay { shape.strokeBorder(rarity == .common ? AppTheme.Line.hairline : PerkStyle.rarityColor(rarity),
                                          lineWidth: PerkStyle.borderWidth(rarity)) }
            .selectionOutline(isChosen ? tint : nil, radius: corner)
            .elevation(isChosen ? .lifted : .resting)
            .contentShape(.rect(cornerRadius: corner))
            .scaleEffect(isChosen ? 1.02 : 1)
            .animation(AppTheme.Motion.setDown, value: isChosen)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
    }
}

/// A row of small capsules: the stacks held filled, the next one outlined in the player tint.
struct StackLevel: View {
    let held: Int
    let maxStacks: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            ForEach(0..<maxStacks, id: \.self) { k in
                Capsule()
                    .fill(k < held ? tint : Color.clear)
                    .overlay {
                        Capsule().strokeBorder(k == held ? tint : AppTheme.Ink.secondary.opacity(k < held ? 0 : 1),
                                               lineWidth: 1.5)
                    }
                    .frame(width: 14, height: 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Level \(min(held + 1, maxStacks)) of \(maxStacks)"))
    }
}
#endif
