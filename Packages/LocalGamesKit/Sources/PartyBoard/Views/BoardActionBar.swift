#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The bottom bar on the board: the big Roll button, the two paths at a fork, the rivals at a standoff, or (while
/// others play) my secret recipe card. Solid crockery surfaces, so it reads over the light kitchen.
struct BoardActionBar: View {
    let context: GameViewContext<PartyBoard>
    @State private var rolled = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// First-time hints (Roll), on this phone's first match only.
    @Environment(\.gameHints) private var hints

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
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.phase)
        .sensoryFeedback(.impact(weight: .heavy), trigger: rolled)
        .onChange(of: mine && view.phase == .roll, initial: true) { _, myRoll in
            hints?.cue(GameHintCatalog.ID.roll, myRoll)
        }
    }

    private var rollButton: some View {
        Button {
            rolled += 1
            hints?.complete(GameHintCatalog.ID.roll)
            hints?.complete(LessonCatalog.PartyBoardStep.roll)
            context.send(.roll)
        } label: {
            Label("Roll the die", systemImage: "dice.fill")
                .textRole(.bigButton)
                .frame(maxWidth: .infinity, minHeight: 44)
                .symbolEffect(.bounce, value: context.publicView.rollSeq)
        }
        .buttonStyle(.bigPrimary)
        .accessibilityHint(Text("Rolls one die and moves your character"))
    }

    private func forkButtons(_ options: [Int], from: Int) -> some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Text("Which way? Pick a path or tap its ringed space")
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xxs)
                .hudSolid()
            HStack(spacing: AppTheme.Spacing.xs) {
                ForEach(Array(options.enumerated()), id: \.offset) { index, next in
                    Button {
                        context.send(.path(index))
                    } label: {
                        VStack(spacing: AppTheme.Spacing.xxs) {
                            Text(Board.optionTitle(from: from, to: next))
                                .textRole(.cardTitle)
                                .foregroundStyle(AppTheme.Ink.primary)
                                .multilineTextAlignment(.center)
                            Text(Board.optionHint(from: from, to: next))
                                .font(.caption)
                                .foregroundStyle(AppTheme.Ink.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 76)
                        .padding(.horizontal, AppTheme.Spacing.xs)
                        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
                        // The same terracotta ring the option's tile wears on the board.
                        .overlay {
                            RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous)
                                .strokeBorder(AppTheme.Accent.boxRed, lineWidth: AppTheme.Stroke.selected)
                        }
                        .contentShape(.rect(cornerRadius: AppTheme.Radius.tile))
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
    }

    private func rivalButtons(_ view: PartyBoard.PublicView) -> some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            Label("Salt & Pepper Standoff: pick a rival", systemImage: SpaceKind.duel.symbol)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .padding(.horizontal, AppTheme.Spacing.s)
                .padding(.vertical, AppTheme.Spacing.xxs)
                .hudSolid()
            ScrollView(.horizontal) {
                HStack(spacing: AppTheme.Spacing.xs) {
                    ForEach(view.seats.filter { $0.id != context.me }) { seat in
                        let player = partyPlayer(seat.id, in: context.players)
                        Button {
                            context.send(.duel(seat.id))
                        } label: {
                            VStack(spacing: AppTheme.Spacing.xxs) {
                                PlayerAvatarView(player: player, size: 44)
                                    .playerMark(colorIndex: player.colorIndex, avatarSize: 44)
                                Text(player.name)
                                    .font(.subheadline.weight(.bold))
                                    .lineLimit(1)
                                ScorePair(spoons: seat.spoons, crumbs: seat.crumbs, compact: true)
                            }
                            .foregroundStyle(AppTheme.Ink.primary)
                            .fontDesign(.rounded)
                            .padding(AppTheme.Spacing.xs)
                            .frame(minWidth: 88, minHeight: 104)
                            .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
                            .contentShape(.rect(cornerRadius: AppTheme.Radius.tile))
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, AppTheme.Spacing.xxs)
                .padding(.vertical, AppTheme.Spacing.xs)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// My secret recipe: three ingredient tiles in the colours and symbols of their spaces on the board. A collected
/// one is filled in its colour with a tick; one still needed is an oat well with a dashed rim.
struct RecipeCard: View {
    let recipe: [Ingredient]
    let collected: [Ingredient]

    var body: some View {
        HStack(spacing: AppTheme.Spacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your recipe").textRole(.eyebrow)
                HStack(spacing: 4) {
                    SpoonIcon(size: 13)
                    Text("Finish it for a spoon")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 2)
            ForEach(recipe, id: \.self) { ing in
                IngredientChip(ingredient: ing, have: collected.contains(ing))
            }
        }
        .fontDesign(.rounded)
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .hudSolid(in: RoundedRectangle(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: collected)
    }
}

/// One ingredient as it looks on the board (its hexagon tile's colour and symbol), with its name under it.
struct IngredientChip: View {
    let ingredient: Ingredient
    let have: Bool

    var body: some View {
        let colour = TileStyle.colour(of: ingredient)
        let ink = colour.contrast(with: KitchenPalette.chalk) >= colour.contrast(with: KitchenPalette.rubber)
            ? KitchenPalette.chalk : KitchenPalette.rubber
        VStack(spacing: 2) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: ingredient.symbol)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(have ? ink.color : AppTheme.Ink.primary)
                    .frame(width: 42, height: 36)
                    .background {
                        RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                            .fill(have ? colour.color : AppTheme.Surface.oat)
                    }
                    .overlay {
                        if !have {
                            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                                .strokeBorder(colour.color, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        }
                    }
                if have {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(KitchenPalette.chalk.color, AppTheme.Accent.sage)
                        .offset(x: 5, y: 5)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            Text(ingredient.title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(have ? "\(ingredient.title), collected" : "\(ingredient.title), still needed"))
    }
}
#endif
