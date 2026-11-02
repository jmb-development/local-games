#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// Shopping List: a notepad with five items for `showFor` seconds, then a 3 × 3 shelf. Tapped items show a
/// tick (on the list) or a cross (a decoy).
struct ShoppingListView: View {
    let view: ShoppingList.View
    let mine: MiniPrivate?
    let players: [PlayerInfo]
    let me: PlayerID
    let clock: MiniClock
    let send: (PartyBoard.Action) -> Void
    @State private var tapped: [Int] = []

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let shelf = clock.elapsed() >= ShoppingList.showFor
            VStack(spacing: 16) {
                DoneStrip(ids: view.players, done: doneSet, players: players, me: me, labels: shelf ? progress : [:])
                if shelf { shelfGrid } else { notepad }
            }
            .fontDesign(.rounded)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: shelf)
        }
    }

    private func found(_ i: Int) -> Int { i < view.found.count ? view.found[i] : 0 }

    /// Done: the whole list found, or out of tries (the host says; older hosts only tell the found count).
    private var doneSet: Set<PlayerID> {
        if let done = view.done { return Set(done) }
        return Set(view.players.indices.filter { found($0) >= ShoppingList.listSize }.map { view.players[$0] })
    }

    private var progress: [PlayerID: String] {
        var out: [PlayerID: String] = [:]
        for (i, id) in view.players.enumerated() { out[id] = "\(found(i))/\(ShoppingList.listSize)" }
        return out
    }

    private var notepad: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Shopping list", systemImage: "list.bullet.clipboard.fill")
                .font(.title2.weight(.black))
            ForEach(view.list, id: \.self) { item in
                HStack(spacing: 12) {
                    Image(systemName: ShoppingList.items[item].symbol)
                        .font(.title2.weight(.bold))
                        .frame(width: 40)
                    Text(ShoppingList.items[item].name)
                        .font(.title2.weight(.semibold))
                }
            }
        }
        .padding(24)
        .frame(maxWidth: 380, alignment: .leading)
        .background(Color(red: 1, green: 0.98, blue: 0.85), in: .rect(cornerRadius: 18))
        .foregroundStyle(.black.opacity(0.8))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 6)
        .transition(.scale.combined(with: .opacity))
    }

    private var shelfGrid: some View {
        let picks = Set(tapped).union(mine?.picks ?? [])
        let done = mine?.done ?? false
        let found = picks.filter { view.list.contains(view.grid[$0]) }.count
        return VStack(spacing: 14) {
            Text(done ? "Done! \(found) found" : "Tap everything on the list")
                .font(.title2.weight(.heavy))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(view.grid.indices, id: \.self) { cell in
                    let item = view.grid[cell]
                    let isPicked = picks.contains(cell)
                    let right = view.list.contains(item)
                    Button {
                        guard !isPicked, !done else { return }
                        tapped.append(cell)
                        send(.answer(cell, t: clock.elapsed()))
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: ShoppingList.items[item].symbol)
                                .font(.system(size: 34, weight: .bold))
                            Text(ShoppingList.items[item].name)
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, minHeight: 96)
                        .overlay(alignment: .topTrailing) {
                            if isPicked {
                                Image(systemName: right ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.white, Color(paletteIndex: right ? 2 : 0))
                                    .padding(6)
                                    .transition(.scale)
                            }
                        }
                    }
                    .buttonStyle(.glass)
                    .disabled(isPicked || done)
                    .accessibilityLabel(Text(ShoppingList.items[item].name))
                }
            }
        }
        .sensoryFeedback(.selection, trigger: tapped.count)
    }
}
#endif
