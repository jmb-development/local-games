#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The bottom Liquid Glass bar on the board: the big Roll button, the two paths at a fork, the rivals at a
/// standoff, or (while others play) my secret recipe card.
struct BoardActionBar: View {
    let context: GameViewContext<PartyBoard>
    @State private var rolled = 0

    var body: some View {
        let view = context.publicView
        let mine = view.turn == context.me
        Group {
            if mine && view.phase == .roll {
                rollButton
            } else if mine && view.phase == .fork, let options = view.forkOptions {
                forkButtons(options, from: view.path.last ?? view.seat(context.me)?.space ?? 0)
            } else if mine && view.phase == .duel {
                rivalButtons(view)
            } else {
                RecipeCard(recipe: context.privateView.recipe, collected: context.privateView.collected)
            }
        }
        .frame(maxWidth: 560)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: view.phase)
        .sensoryFeedback(.impact(weight: .heavy), trigger: rolled)
    }

    private var rollButton: some View {
        Button {
            rolled += 1
            context.send(.roll)
        } label: {
            Label("Roll the die", systemImage: "dice.fill")
                .font(.title2.weight(.heavy))
                .fontDesign(.rounded)
                .frame(maxWidth: .infinity, minHeight: 64)
                .symbolEffect(.bounce, value: context.publicView.rollSeq)
        }
        .buttonStyle(.glassProminent)
        .tint(Color(paletteIndex: 5))
        .accessibilityHint(Text("Rolls one die and moves your character"))
    }

    private func forkButtons(_ options: [Int], from: Int) -> some View {
        VStack(spacing: 8) {
            Text("Which way?")
                .font(.headline.weight(.heavy))
                .fontDesign(.rounded)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach(Array(options.enumerated()), id: \.offset) { index, next in
                        Button {
                            context.send(.path(index))
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: index == 0 ? "arrow.up.left" : "arrow.up.right")
                                    .font(.title3.weight(.bold))
                                Text(Board.optionTitle(from: from, to: next))
                                    .font(.headline.weight(.heavy))
                                    .multilineTextAlignment(.center)
                                Text(Board.optionHint(from: from, to: next))
                                    .font(.caption)
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(.secondary)
                            }
                            .fontDesign(.rounded)
                            .frame(maxWidth: .infinity, minHeight: 92)
                            .padding(.horizontal, 6)
                        }
                        .buttonStyle(.glass)
                    }
                }
            }
        }
    }

    private func rivalButtons(_ view: PartyBoard.PublicView) -> some View {
        VStack(spacing: 8) {
            Text("Salt & Pepper Standoff: pick a rival")
                .font(.headline.weight(.heavy))
                .fontDesign(.rounded)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(view.seats.filter { $0.id != context.me }) { seat in
                        let player = partyPlayer(seat.id, in: context.players)
                        Button {
                            context.send(.duel(seat.id))
                        } label: {
                            VStack(spacing: 4) {
                                PlayerAvatarView(player: player, size: 48)
                                Text(player.name).font(.subheadline.weight(.bold)).lineLimit(1)
                                ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true)
                            }
                            .fontDesign(.rounded)
                            .frame(minWidth: 84, minHeight: 104)
                        }
                        .buttonStyle(.glass)
                    }
                }
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// My secret recipe: three ingredients with a tick on the ones I have.
struct RecipeCard: View {
    let recipe: [Ingredient]
    let collected: [Ingredient]

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your recipe")
                    .font(.caption.weight(.heavy))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    SpoonIcon(size: 14)
                    Text("Finish it for a spoon")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            ForEach(recipe, id: \.self) { ing in
                let have = collected.contains(ing)
                VStack(spacing: 2) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: ing.symbol)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Color(paletteIndex: ing.paletteIndex))
                            .frame(width: 44, height: 40)
                            .background(Color(paletteIndex: ing.paletteIndex).opacity(have ? 0.3 : 0.12),
                                        in: .rect(cornerRadius: 12))
                        if have {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white, Color(paletteIndex: 2))
                                .offset(x: 4, y: 4)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    Text(ing.title)
                        .font(.caption2.weight(.bold))
                        .lineLimit(1)
                }
                .opacity(have ? 1 : 0.85)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(have ? "\(ing.title), collected" : "\(ing.title), still needed"))
            }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: AppTheme.Radius.card))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: collected)
    }
}
#endif
