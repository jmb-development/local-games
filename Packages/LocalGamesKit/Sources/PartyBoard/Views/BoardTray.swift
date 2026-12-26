#if os(iOS)
import GameCore
import SwiftUI
import AppUI

/// An item's picture: a symbol on a disc in the item's colour.
struct ItemIcon: View {
    let item: Item
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: item.symbol)
            .font(.system(size: size * 0.52, weight: .heavy))
            .foregroundStyle(KitchenPalette.chalk.color)
            .frame(width: size, height: size)
            .background(item.colour.color, in: .circle)
            .accessibilityHidden(true)
    }
}

extension Item {
    var symbol: String {
        switch self {
        case .doubleDice: return "dice.fill"
        case .cup: return "ruler.fill"
        case .trap: return "flag.fill"
        case .swap: return "arrow.left.arrow.right"
        case .mitt: return "hand.raised.fill"
        case .butter: return "drop.fill"
        }
    }

    var colour: HexColor {
        switch self {
        case .doubleDice: return HexColor(0x3B6FB6)
        case .cup: return HexColor(0x3F8F7A)
        case .trap: return HexColor(0xB3264A)
        case .swap: return HexColor(0x7A56A8)
        case .mitt: return HexColor(0xC4562F)
        case .butter: return HexColor(0xA87708)
        }
    }
}

/// The bottom of the board: the big Roll button with my items over it, whatever choice I have to make, and while others
/// play, my items and a look at the whole map.
struct BoardTray: View {
    let context: GameViewContext<PartyBoard>
    let control: StageControl
    /// An item waiting to hear on whom, or how far.
    @State private var aiming: Item?
    @State private var rolled = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.gameHints) private var hints

    var body: some View {
        let view = context.publicView
        let mine = view.turn == context.me
        VStack(spacing: AppTheme.Spacing.xs) {
            if let duel = view.duel, duel.has(context.me) {
                DuelPad(isLive: duel.isLive, isDone: duel.done.contains(context.me)) { context.send(.draw($0)) }
            } else if mine, let ask = view.ask {
                choice(ask)
            } else if let item = aiming, canUse(item) {
                aim(item)
            } else if view.phase != .finale, view.phase != .finished {
                items(myTurn: mine && view.phase == .roll)
                if mine && view.phase == .roll { rollButton }
            }
        }
        .fontDesign(.rounded)
        .frame(maxWidth: .infinity)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.phase)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: aiming)
        .sensoryFeedback(.impact(weight: .heavy), trigger: rolled)
        .onChange(of: view.phase) { _, phase in if let item = aiming, !canUse(item) || (mine && phase == .ask) { aiming = nil } }
        .onChange(of: view.turn) { _, _ in aiming = nil }
        .onChange(of: mine && view.phase == .roll, initial: true) { _, myRoll in hints?.cue(GameHintCatalog.ID.roll, myRoll) }
    }

    private var me: PartyBoard.SeatView? { context.publicView.seat(context.me) }

    /// Whether `item` could be played now (the host has the last word).
    private func canUse(_ item: Item) -> Bool {
        let view = context.publicView
        guard let me, me.items.contains(item) else { return false }
        switch item {
        case .mitt: return false
        case .butter: return view.phase.isBoard && view.phase != .finale && view.seats.contains { $0.id != context.me && !$0.buttered }
        case .trap:
            let space = me.space
            guard BoardMap.named(view.map)[space].kind != .start, !view.traps.contains(where: { $0.space == space }) else { return false }
        case .doubleDice, .cup, .swap: break
        }
        return view.turn == context.me && view.phase == .roll && !view.usedItem
    }

    // MARK: Rolling

    private var rollButton: some View {
        Button {
            rolled += 1
            hints?.complete(GameHintCatalog.ID.roll)
            hints?.complete(LessonCatalog.PartyBoardStep.roll)
            context.send(.roll)
        } label: {
            Label(context.publicView.diceCount > 1 ? "Roll two dice" : "Roll", systemImage: "dice.fill")
        }
        .buttonStyle(.bigPrimary)
        .accessibilityHint(Text("Moves your character that many spaces"))
    }

    // MARK: Items

    private func items(myTurn: Bool) -> some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            ForEach(Array((me?.items ?? []).enumerated()), id: \.offset) { _, item in
                let ready = canUse(item)
                Button { tap(item) } label: {
                    HStack(spacing: 6) {
                        ItemIcon(item: item, size: 28)
                        Text(item.title).font(.footnote.weight(.bold)).lineLimit(2).multilineTextAlignment(.leading).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
                    .opacity(ready || !myTurn ? 1 : 0.55)
                }
                .buttonStyle(.pressable)
                .disabled(!ready)
                .accessibilityLabel(Text(item.title))
                .accessibilityHint(Text(item.blurb))
            }
            if me?.items.isEmpty != false {
                Text(myTurn ? "Lunch bags and \(context.publicView.words.shop) give you items to use here" : "Items you pick up go here")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppTheme.Ink.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, AppTheme.Spacing.s)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            }
            Button { control.showsMap.toggle() } label: {
                Image(systemName: control.showsMap ? "person.fill.viewfinder" : "map.fill")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.Ink.primary)
                    .frame(width: 48, height: 46)
                    .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(Text(control.showsMap ? "Back to the turn" : "See the whole map"))
        }
    }

    private func tap(_ item: Item) {
        switch item {
        case .cup, .swap, .butter: aiming = item
        case .doubleDice, .trap: context.send(.use(item, on: nil, number: nil))
        case .mitt: break
        }
    }

    /// How far (the measuring cup), or on whom (Swap, Butterfingers).
    @ViewBuilder
    private func aim(_ item: Item) -> some View {
        panel(item == .cup ? "How far do you want to go?" : item == .swap ? "Trade places with whom?" : "Whose fingers get buttered?") {
            if item == .cup {
                let sides = PartyBoard.dieSides
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(0..<2, id: \.self) { row in
                        GridRow {
                            ForEach(1...(sides / 2), id: \.self) { k in
                                let n = row * sides / 2 + k
                                Button { play(item, number: n) } label: {
                                    Text("\(n)").textRole(.bigButton).monospacedDigit()
                                        .foregroundStyle(AppTheme.Ink.primary)
                                        .frame(maxWidth: .infinity, minHeight: 46)
                                        .cardSurface(radius: AppTheme.Radius.tile)
                                }
                                .buttonStyle(.pressable)
                            }
                        }
                    }
                }
            } else {
                people(context.publicView.seats.filter { $0.id != context.me && !(item == .butter && $0.buttered) }) { seat in
                    play(item, on: seat.id)
                }
            }
            Button("Not now") { aiming = nil }.buttonStyle(.capsuleSecondary)
        }
    }

    private func play(_ item: Item, on rival: PlayerID? = nil, number: Int? = nil) {
        context.send(.use(item, on: rival, number: number))
        aiming = nil
    }

    // MARK: Choices

    @ViewBuilder
    private func choice(_ ask: PartyBoard.Ask) -> some View {
        let pick: (Int?) -> Void = { context.send(.pick($0, ask: ask.seq)) }
        switch ask.kind {
        case .fork:
            HStack(spacing: AppTheme.Spacing.xs) {
                Text("Tap a sign to pick your way").font(.headline.weight(.bold)).foregroundStyle(AppTheme.Ink.primary)
            }
            .padding(.horizontal, AppTheme.Spacing.m)
            .frame(minHeight: 46)
            .hudSolid()
        case .spoon:
            panel("The golden spoon", detail: "You have \(me?.crumbs ?? 0) crumbs") {
                Button { pick(0) } label: { Text("Buy it for \(ask.options.first?.price ?? PartyBoard.spoonPrice) crumbs") }
                    .buttonStyle(.bigPrimary)
                Button("Walk on") { pick(nil) }.buttonStyle(.capsuleSecondary)
            }
        case .shop:
            panel(context.publicView.words.shop.capitalisedFirst, detail: "You have \(me?.crumbs ?? 0) crumbs") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                    ForEach(Array(ask.options.enumerated()), id: \.offset) { k, option in
                        if let item = option.item {
                            Button { pick(k) } label: { shelf(item, price: option.price ?? item.price) }.buttonStyle(.pressable)
                        }
                    }
                }
                Button("Nothing today") { pick(nil) }.buttonStyle(.capsuleSecondary)
            }
        case .thief:
            panel("The \(context.publicView.words.thief) will rob someone for you", detail: "You have \(me?.crumbs ?? 0) crumbs") {
                ForEach([false, true], id: \.self) { forSpoon in
                    let offers = ask.options.enumerated().filter { ($0.element.spoon ?? false) == forSpoon }
                    if let price = offers.first?.element.price {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(forSpoon ? "Steal a golden spoon: \(price) crumbs" : "Steal some crumbs: \(price) crumbs")
                                .font(.subheadline.weight(.bold))
                            people(offers.compactMap { o in o.element.player.flatMap(context.publicView.seat) }) { seat in
                                offers.first { $0.element.player == seat.id }.map { pick($0.offset) }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button("No thanks") { pick(nil) }.buttonStyle(.capsuleSecondary)
            }
        case .duel:
            panel("Salt and pepper duel", detail: "Wait for the word, then tap. The faster tap takes up to \(PartyBoard.duelStake) crumbs.") {
                people(ask.options.compactMap { $0.player.flatMap(context.publicView.seat) }) { seat in
                    ask.options.firstIndex { $0.player == seat.id }.map { pick($0) }
                }
            }
        }
    }

    private func shelf(_ item: Item, price: Int) -> some View {
        HStack(spacing: 8) {
            ItemIcon(item: item, size: 32)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.subheadline.weight(.bold)).lineLimit(1)
                Text(item.blurb).font(.caption).foregroundStyle(AppTheme.Ink.secondary).lineLimit(2, reservesSpace: true)
            }
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Text("\(price)").font(.headline.weight(.heavy)).monospacedDigit()
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(8)
        .frame(maxWidth: .infinity)
        .cardSurface(radius: AppTheme.Radius.tile)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(item.title), \(price) crumbs. \(item.blurb)"))
    }

    /// Rivals to pick from, with what they own.
    private func people(_ seats: [PartyBoard.SeatView], pick: @escaping (PartyBoard.SeatView) -> Void) -> some View {
        HStack(spacing: 8) {
            ForEach(seats) { seat in
                let player = partyPlayer(seat.id, in: context.players)
                Button { pick(seat) } label: {
                    VStack(spacing: 2) {
                        PlayerAvatarView(player: player, size: 36)
                        Text(player.name).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                        ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true)
                    }
                    .foregroundStyle(AppTheme.Ink.primary)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .cardSurface(radius: AppTheme.Radius.tile)
                }
                .buttonStyle(.pressable)
            }
        }
    }

    private func panel<Content: View>(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            VStack(spacing: 0) {
                Text(title).textRole(.cardTitle).multilineTextAlignment(.center)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(AppTheme.Ink.secondary).multilineTextAlignment(.center) }
            }
            content()
        }
        .foregroundStyle(AppTheme.Ink.primary)
        .padding(AppTheme.Spacing.s)
        .frame(maxWidth: .infinity)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
/// A duel's big button: grey until the word comes, then red. The first touch counts, by this phone's own clock from when the word
/// showed here, so a slow connection costs nobody a duel.
private struct DuelPad: View {
    let isLive: Bool
    let isDone: Bool
    let draw: (Int?) -> Void
    @State private var liveAt: ContinuousClock.Instant?
    @State private var openAt: ContinuousClock.Instant?
    @State private var tapped = false
    /// The fingers put down so far.
    @State private var fingers: Set<SpatialEventCollection.Event.ID> = []
    @Environment(\.self) private var environment

    var body: some View {
        let fill = isLive ? AppTheme.Accent.boxRed : AppTheme.Surface.oat, over = tapped || isDone
        let shape = RoundedRectangle(cornerRadius: AppTheme.Radius.sheet, style: .continuous)
        VStack(spacing: 2) {
            Image(systemName: over ? "checkmark" : isLive ? "hand.tap.fill" : "hourglass").font(.system(size: 34, weight: .bold))
            Text(over ? "Tapped!" : isLive ? "Tap!" : "Wait for it...").textRole(.bigButton)
        }
        .foregroundStyle(Color.readableLabel(on: fill, in: environment))
        .frame(maxWidth: .infinity, minHeight: 132)
        .background(fill, in: shape)
        .overlay { shape.strokeBorder(AppTheme.Line.ink, lineWidth: AppTheme.Stroke.ink) }
        .opacity(over ? 0.7 : 1)
        .contentShape(.rect)
        // Once for each finger put down, so one that was there already isn't a tap.
        .gesture(
            SpatialEventGesture().onChanged { events in
                for event in events where event.phase == .active && fingers.insert(event.id).inserted { tap() }
            }
        )
        // A little after the host begins to count them.
        .onAppear { openAt = openAt ?? .now + .seconds(PartyBoard.duelSettle + 0.1) }
        .onChange(of: isLive, initial: true) { _, live in if live, liveAt == nil { liveAt = .now } }
        .sensoryFeedback(.impact(weight: .heavy), trigger: isLive)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(isLive ? "Tap!" : "Wait for it"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap() }
    }

    private func tap() {
        guard !tapped, !isDone, let openAt, isLive || .now >= openAt else { return }
        tapped = true
        guard isLive, let liveAt else { return draw(nil) }
        let gone = liveAt.duration(to: .now)
        draw(Int(gone.components.seconds) * 1000 + Int(gone.components.attoseconds / 1_000_000_000_000_000))
    }
}
#endif
