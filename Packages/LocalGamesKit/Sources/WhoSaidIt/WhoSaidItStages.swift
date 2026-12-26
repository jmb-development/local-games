#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// The stages on the kitchen table in the middle of the Who Said It? screen. Text never sits on the wood: it is
// on an index card or a cream plate.

// MARK: - Pack vote

/// Four pack tiles; each shows who has voted for it.
struct PackVoteStage: View {
    let context: GameViewContext<WhoSaidIt>
    let isSending: Bool
    let onVote: (WhoSaidIt.Pack) -> Void

    var body: some View {
        let view = context.publicView
        let mine = context.privateView.packVote
        let myColor = context.player(context.me)?.colorIndex ?? 0
        VStack(spacing: AppTheme.Spacing.m) {
            WhoPlate {
                VStack(spacing: AppTheme.Spacing.xxs) {
                    Text("What kind of questions tonight?")
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .multilineTextAlignment(.center)
                    Text("Most votes wins. A tie goes to the milder pack.")
                        .textRole(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: AppTheme.Spacing.s),
                                GridItem(.flexible(), spacing: AppTheme.Spacing.s)],
                      spacing: AppTheme.Spacing.s) {
                ForEach(WhoSaidIt.Pack.allCases, id: \.self) { pack in
                    let voters = view.packVotes.filter { $0.pack == pack }.compactMap { context.player($0.player) }
                    Button {
                        onVote(pack)
                    } label: {
                        PackTile(pack: pack, voters: voters, isSelected: mine == pack, selectionColor: Color(buttonPaletteIndex: myColor))
                    }
                    .buttonStyle(.pressable)
                    .disabled(isSending || !context.privateView.isPlaying)
                    .accessibilityLabel(Text(accessibility(pack, voters: voters)))
                    .accessibilityAddTraits(mine == pack ? AccessibilityTraits.isSelected : AccessibilityTraits())
                }
            }
            .sensoryFeedback(.selection, trigger: mine)
            DoneRow(players: activePlayers, done: view.done, text: WhoSaidIt.progressText(view))
        }
    }

    private var activePlayers: [PlayerInfo] {
        context.players.filter { context.publicView.active.contains($0.id) }
    }

    private func accessibility(_ pack: WhoSaidIt.Pack, voters: [PlayerInfo]) -> String {
        var parts = [pack.title, pack.blurb]
        parts.append(voters.isEmpty ? "No votes" : "Votes: " + voters.map(\.name).joined(separator: ", "))
        return parts.joined(separator: ". ")
    }
}

private struct PackTile: View {
    let pack: WhoSaidIt.Pack
    let voters: [PlayerInfo]
    let isSelected: Bool
    let selectionColor: Color

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            SaucerTile(systemImage: pack.symbol,
                       tint: pack == .spicy ? AppTheme.Accent.butter : AppTheme.color(for: WhoSaidIt.info), size: 48)
                .symbolEffect(.bounce, value: isSelected)
            Text(pack.title)
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
            Text(pack.blurb)
                .font(.caption)
                .foregroundStyle(AppTheme.Ink.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            HStack(spacing: -6) {
                ForEach(voters.prefix(6)) { voter in
                    PlayerAvatarView(player: voter, size: 24)
                        .overlay { Circle().strokeBorder(AppTheme.Surface.card, lineWidth: 1.5) }
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .frame(height: 26)
        }
        .padding(.vertical, AppTheme.Spacing.s)
        .padding(.horizontal, AppTheme.Spacing.xs)
        .frame(maxWidth: .infinity, minHeight: 168)
        .cardSurface(radius: AppTheme.Radius.tile, raised: isSelected)
        .selectionOutline(isSelected ? selectionColor : nil, radius: AppTheme.Radius.tile)
        .offset(y: isSelected ? -3 : 0)
        .animation(AppTheme.Motion.setDown, value: isSelected)
        .animation(AppTheme.Motion.setDown, value: voters.map(\.id))
        .contentShape(.rect(cornerRadius: AppTheme.Radius.tile))
    }
}

// MARK: - Writing

/// The prompt on an index card, the answer once it is in, and who the table is still waiting for. The answer box
/// itself lives in the bottom zone.
struct WritingStage: View {
    let context: GameViewContext<WhoSaidIt>
    let compact: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: AppTheme.Spacing.m) {
            PromptCard(prompt: view.prompt ?? "", pack: view.pack, compact: compact)
            if !compact {
                if let answer = me.myAnswer {
                    IndexCard(header: "Your answer, only you can see it", headerSymbol: "lock.fill", tilt: 1.2) {
                        QuotedAnswer(text: answer)
                    }
                    .transition(.asymmetric(insertion: .offset(y: 40).combined(with: .opacity), removal: .opacity))
                } else if me.passed {
                    WhoPlate {
                        Label("You're sitting this one out. You'll still guess.", systemImage: "forward.fill")
                            .font(.subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(AppTheme.Ink.secondary)
                    }
                }
                DoneRow(players: context.players.filter { view.active.contains($0.id) }, done: view.done,
                        text: WhoSaidIt.progressText(view))
            }
        }
        .animation(AppTheme.Motion.setDown, value: me.myAnswer)
    }
}

/// The round's prompt on an index card. Compact while typing on a small phone.
struct PromptCard: View {
    let prompt: String
    let pack: WhoSaidIt.Pack?
    var compact = false

    var body: some View {
        IndexCard(header: pack.map { "\($0.title) prompt" }, headerSymbol: pack?.symbol, tilt: compact ? 0 : -0.8) {
            Text(prompt)
                .font(compact ? .headline.weight(.bold) : .system(.title2, design: .serif).weight(.semibold))
                .fontDesign(compact ? .rounded : .serif)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Prompt: \(prompt)"))
    }
}

// MARK: - Guessing

/// Every answer of the round at once, each on its own index card with a row of the players who could have written
/// it. Tap a player under each answer; your own card is marked and has nothing to pick. Nobody is revealed until
/// everyone has guessed (or time runs out), so one reveal never gives away the next.
struct GuessingStage: View {
    let context: GameViewContext<WhoSaidIt>
    /// Picks tapped but not confirmed yet, by answer id, so the chip lights at once.
    let pendingPicks: [Int: PlayerID]
    let onGuess: (_ answer: Int, _ writer: PlayerID) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        var picks: [Int: PlayerID] = [:]
        for pick in me.myPicks { picks[pick.answer] = pick.writer }
        for (answer, writer) in pendingPicks { picks[answer] = writer }
        let candidates = context.players.filter { view.active.contains($0.id) && $0.id != context.me }
        return VStack(spacing: AppTheme.Spacing.m) {
            if let prompt = view.prompt {
                WhoPlate(padding: AppTheme.Spacing.s) {
                    Text(prompt)
                        .textRole(.cardTitle)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .accessibilityAddTraits(.isHeader)
            }
            ForEach(Array(view.cards.enumerated()), id: \.element.id) { index, card in
                let isMine = me.myCards.contains(card.id)
                IndexCard(header: isMine ? "Yours" : "Answer \(index + 1)", headerSymbol: isMine ? "pencil" : nil,
                          tilt: reduceMotion ? 0 : (index % 2 == 0 ? -0.6 : 0.6)) {
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.s) {
                        QuotedAnswer(text: card.text)
                        if isMine {
                            Text("You wrote this one. Keep a straight face.")
                                .font(.subheadline.weight(.semibold))
                                .fontDesign(.rounded)
                                .foregroundStyle(AppTheme.Ink.secondary)
                        } else {
                            WriterChips(players: candidates, selected: picks[card.id], answerNumber: index + 1,
                                        enabled: me.isPlaying) { onGuess(card.id, $0) }
                        }
                    }
                }
                .transition(.opacity)
            }
            DoneRow(players: context.players.filter { view.active.contains($0.id) }, done: view.done,
                    text: "\(view.done.count) of \(view.active.count) guessed")
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: view.cards)
    }
}

/// The players who could have written one answer, as small avatar chips: the one I picked lifts, gets a tick and an
/// outline in that player's colour.
struct WriterChips: View {
    let players: [PlayerInfo]
    let selected: PlayerID?
    let answerNumber: Int
    let enabled: Bool
    let onPick: (PlayerID) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: AppTheme.Spacing.xxs)], spacing: AppTheme.Spacing.xxs) {
            ForEach(players) { player in
                let isSelected = player.id == selected
                Button {
                    onPick(player.id)
                } label: {
                    VStack(spacing: 4) {
                        PlayerAvatarView(player: player, size: 34)
                            .playerMark(colorIndex: player.colorIndex, avatarSize: 34)
                        Text(player.name)
                            .font(.caption.weight(.bold))
                            .fontDesign(.rounded)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.vertical, AppTheme.Spacing.xs)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(isSelected ? AppTheme.Surface.raised : AppTheme.Surface.oat,
                                in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
                    .selectionOutline(isSelected ? Color(buttonPaletteIndex: player.colorIndex) : nil,
                                      radius: AppTheme.Radius.small)
                    .overlay(alignment: .topTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(AppTheme.Label.onSage)
                                .frame(width: 18, height: 18)
                                .background(AppTheme.Accent.sage, in: .circle)
                                .padding(3)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .offset(y: isSelected ? -2 : 0)
                    .contentShape(.rect(cornerRadius: AppTheme.Radius.small))
                }
                .buttonStyle(.pressable)
                .disabled(!enabled)
                .accessibilityLabel(Text(player.name))
                .accessibilityHint(Text("Guess that \(player.name) wrote answer \(answerNumber)"))
                .accessibilityAddTraits(isSelected ? AccessibilityTraits.isSelected : AccessibilityTraits())
            }
        }
        .animation(AppTheme.Motion.hop, value: selected)
    }
}

// MARK: - Reveal

/// The talk-about-it moment. First everyone's picks land on the players they picked, so the table sees how the
/// guessing went; then the writer's tile lifts with a butter outline and "Wrote it", the rest fade back, and the
/// headline, points and a question to talk about follow. One view per reveal (`WhoSaidItView.reveals`).
struct RevealStage: View {
    let context: GameViewContext<WhoSaidIt>
    /// This reveal's view, handed in rather than read from `context`, so a card on its way out keeps its own words.
    let view: WhoSaidIt.PublicView
    /// Brings the last lines up when the reveal is longer than the screen.
    let scroll: ScrollViewProxy
    /// The writer is on screen: the points may show.
    let onWriterShown: () -> Void
    /// 0: picks landing, 1: writer shown, 2: talk.
    @State private var step = 0
    @State private var confettiSeed: UInt64 = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: AppTheme.Spacing.m) {
            if let reveal = view.reveal {
                IndexCard(header: view.prompt, tilt: reduceMotion ? 0 : -0.6) {
                    QuotedAnswer(text: reveal.text)
                }
                .accessibilityElement(children: .combine)
                WhoPlate(padding: AppTheme.Spacing.m) {
                    VStack(spacing: AppTheme.Spacing.s) {
                        SwapText(step >= 1 ? WhoSaidIt.revealHeadline(reveal) : "Who wrote it?")
                            .font(.title3.weight(.heavy))
                            .fontDesign(.rounded)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .multilineTextAlignment(.center)
                        tally(reveal, view: view)
                        if step >= 2 {
                            Text(WhoSaidIt.authorLine(reveal, name: context.name))
                                .font(.headline)
                                .fontDesign(.rounded)
                                .foregroundStyle(AppTheme.Ink.primary)
                                .multilineTextAlignment(.center)
                                .transition(.opacity.combined(with: .offset(y: AppTheme.Motion.entranceRise)))
                            if !reveal.missed.isEmpty {
                                Text("No guess: " + reveal.missed.map { context.name($0) }.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.Ink.secondary)
                                    .transition(.opacity)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(step >= 1 ? accessibility(reveal) : "Revealing who wrote it"))
                if step >= 2 {
                    WhoPlate(padding: AppTheme.Spacing.m) {
                        Label(WhoSaidIt.talkingPoint(reveal, name: context.name), systemImage: "bubble.left.and.bubble.right.fill")
                            .font(.subheadline.weight(.semibold))
                            .fontDesign(.rounded)
                            .foregroundStyle(AppTheme.Ink.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .transition(.opacity.combined(with: .offset(y: AppTheme.Motion.entranceRise)))
                    .id(talkID)
                }
            }
        }
        // Who wrote it and what to talk about come last: many players or large text push them under Next.
        .onChange(of: step >= 2, initial: true) { _, talking in
            guard talking else { return }
            withAnimation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)) {
                scroll.scrollTo(talkID, anchor: .bottom)
            }
        }
        .overlay {
            if confettiSeed != 0, let reveal = view.reveal {
                let author = context.player(reveal.author)
                ConfettiView(count: 48, seed: confettiSeed,
                             colors: [author.map { Color(paletteIndex: $0.colorIndex) } ?? AppTheme.Accent.boxRed,
                                      AppTheme.Accent.butter, KitchenPalette.chalk.color])
                    .id(confettiSeed)
            }
        }
        .sensoryFeedback(trigger: step >= 1) { _, shown in
            guard shown, let reveal = view.reveal else { return nil }
            return WhoSaidIt.revealHaptic(reveal, me: context.me) == .success
                ? SensoryFeedback.success : SensoryFeedback.impact(weight: .medium)
        }
        .task {
            // Runs again if the stage comes back on screen: it goes on from where it was.
            if step == 0 {
                if reduceMotion {
                    step = 2
                    onWriterShown()
                    return
                }
                // Long enough for every pick to land and for the table to say "who was it?" on the call.
                try? await Task.sleep(for: .milliseconds(1300))
                guard !Task.isCancelled else { return }
                withAnimation(AppTheme.Motion.setDown) { step = 1 }
                onWriterShown()
                if let reveal = view.reveal, reveal.fooledCount >= 2 || reveal.correctGuessers.count >= 2 {
                    confettiSeed = UInt64(truncatingIfNeeded: view.phaseSerial) &+ 1
                }
            }
            guard step == 1 else { return }
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            withAnimation(AppTheme.Motion.setDown) { step = 2 }
        }
    }

    private var talkID: String { "talk-\(view.phaseSerial)" }

    /// Every player still in the game, with the picks they got.
    private func tally(_ reveal: WhoSaidIt.Reveal, view: WhoSaidIt.PublicView) -> some View {
        let picks = WhoSaidIt.picks(reveal, candidates: context.players.map(\.id).filter { view.active.contains($0) })
        let columns = WhoSaidIt.tallyColumns(players: picks.count, largeText: textSize.isAccessibilitySize)
            .map { Array(repeating: GridItem(.flexible(), spacing: AppTheme.Spacing.xs), count: $0) }
            ?? [GridItem(.adaptive(minimum: 92), spacing: AppTheme.Spacing.xs)]
        return LazyVGrid(columns: columns, spacing: AppTheme.Spacing.s) {
            ForEach(picks, id: \.player) { entry in
                if let player = context.player(entry.player) {
                    TallyTile(player: player, pickers: entry.pickedBy.compactMap { context.player($0) },
                              isMe: player.id == context.me, isAuthor: reveal.authors.contains(player.id),
                              revealed: step >= 1, reduceMotion: reduceMotion)
                }
            }
        }
        .padding(.top, AppTheme.Spacing.xs)
    }

    private func accessibility(_ reveal: WhoSaidIt.Reveal) -> String {
        var parts = [WhoSaidIt.revealHeadline(reveal), WhoSaidIt.authorLine(reveal, name: context.name)]
        for line in reveal.guesses {
            parts.append("\(context.name(line.guesser)) guessed \(context.name(line.picked)), "
                         + (line.isCorrect ? "right, plus \(WhoSaidIt.Points.correctGuess)" : "wrong"))
        }
        return parts.joined(separator: ". ")
    }
}

/// One player at the reveal: their avatar and name, and small avatars of everyone who picked them, which drop in
/// one by one. Once the writer is shown, the writer's tile lifts with a butter outline and a "Wrote it" tab (the
/// right picks on it turn sage), and everyone else's tile fades back.
private struct TallyTile: View {
    let player: PlayerInfo
    let pickers: [PlayerInfo]
    let isMe: Bool
    let isAuthor: Bool
    let revealed: Bool
    let reduceMotion: Bool
    @State private var landed = false

    var body: some View {
        let lit = revealed && isAuthor
        VStack(spacing: 6) {
            PlayerAvatarView(player: player, size: 44, isHighlighted: lit)
                .playerMark(colorIndex: player.colorIndex, avatarSize: 44)
            Text(isMe ? "You" : player.name)
                .font(.subheadline.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            HStack(spacing: -7) {
                ForEach(Array(pickers.prefix(4).enumerated()), id: \.element.id) { index, picker in
                    PlayerAvatarView(player: picker, size: 22)
                        .overlay {
                            Circle().strokeBorder(lit ? AppTheme.Accent.sage : AppTheme.Surface.card, lineWidth: 2)
                        }
                        .scaleEffect(landed || reduceMotion ? 1 : 0.3)
                        .opacity(landed ? 1 : 0)
                        .offset(y: landed || reduceMotion ? 0 : -10)
                        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion)
                            .delay(reduceMotion ? 0 : 0.25 + Double(index) * 0.12), value: landed)
                }
                if pickers.count > 4 {
                    Text("+\(pickers.count - 4)")
                        .textRole(.badge)
                        .foregroundStyle(AppTheme.Ink.secondary)
                        .padding(.leading, 10)
                }
            }
            .frame(height: 24)
        }
        .padding(.top, AppTheme.Spacing.s)
        .padding(.bottom, AppTheme.Spacing.xs)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 112)
        .background(lit ? AppTheme.Surface.raised : AppTheme.Surface.oat,
                    in: .rect(cornerRadius: AppTheme.Radius.tile, style: .continuous))
        .selectionOutline(lit ? AppTheme.Accent.butter : nil, radius: AppTheme.Radius.tile)
        .overlay(alignment: .top) {
            if lit {
                Text("Wrote it")
                    .textRole(.badge)
                    .foregroundStyle(AppTheme.Label.onButter)
                    .padding(.horizontal, AppTheme.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(AppTheme.Accent.butter, in: .capsule)
                    .offset(y: -11)
                    .transition(.scale(scale: 0.6, anchor: .bottom).combined(with: .opacity))
            }
        }
        .elevation(lit ? .lifted : .contact)
        .scaleEffect(lit && !reduceMotion ? 1.05 : 1)
        .offset(y: lit && !reduceMotion ? -4 : 0)
        .opacity(revealed && !isAuthor ? 0.55 : 1)
        .zIndex(lit ? 1 : 0)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion), value: revealed)
        .onAppear { landed = true }
    }
}

// MARK: - Scores

/// The leaderboard between rounds (and at the very end): rows set down one after another, the leader in butter.
struct ScoresStage: View {
    let context: GameViewContext<WhoSaidIt>
    @State private var landed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        let board = WhoSaidIt.leaderboard(view)
        VStack(spacing: AppTheme.Spacing.s) {
            WhoPlate {
                Text(view.phase == .gameOver ? "Final scores" : "Scores after round \(view.round)")
                    .textRole(.displaySmall)
                    .foregroundStyle(AppTheme.Ink.primary)
            }
            VStack(spacing: AppTheme.Spacing.xs) {
                ForEach(Array(board.enumerated()), id: \.element.player) { index, line in
                    let rank = board.firstIndex { $0.score == line.score }.map { $0 + 1 } ?? index + 1
                    row(line, rank: rank, active: view.active.contains(line.player))
                        .opacity(landed ? 1 : 0)
                        .offset(y: landed || reduceMotion ? 0 : AppTheme.Motion.entranceRise)
                        .animation(AppTheme.Motion.resolved(AppTheme.Motion.setDown, reduceMotion: reduceMotion)
                            .delay(reduceMotion ? 0 : AppTheme.Motion.entranceStagger * Double(min(index, AppTheme.Motion.entranceStaggerCap))),
                                   value: landed)
                }
            }
            if view.phase == .roundEnd {
                DoneRow(players: context.players.filter { view.active.contains($0.id) }, done: view.done,
                        text: "\(view.done.count) of \(view.active.count) ready")
            }
        }
        .onAppear { landed = true }
    }

    private func row(_ line: WhoSaidIt.ScoreLine, rank: Int, active: Bool) -> some View {
        let leader = rank == 1
        return HStack(spacing: AppTheme.Spacing.s) {
            Text("\(rank)")
                .font(.headline.weight(.heavy))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(leader ? AppTheme.Label.onButter : AppTheme.Ink.secondary)
                .frame(width: 30, height: 30)
                .background(leader ? AppTheme.Accent.butter : AppTheme.Surface.oat, in: .circle)
            if let player = context.player(line.player) {
                PlayerAvatarView(player: player, size: 36)
                    .playerMark(colorIndex: player.colorIndex, avatarSize: 36)
            }
            Text(context.name(line.player) + (line.player == context.me ? " (you)" : ""))
                .textRole(.cardTitle)
                .foregroundStyle(AppTheme.Ink.primary)
                .lineLimit(1)
                .opacity(active ? 1 : 0.5)
            Spacer(minLength: AppTheme.Spacing.xs)
            Text("\(line.score)")
                .textRole(.hudNumeral)
                .foregroundStyle(AppTheme.Ink.primary)
        }
        .padding(.horizontal, AppTheme.Spacing.s)
        .padding(.vertical, AppTheme.Spacing.xs)
        .cardSurface(radius: AppTheme.Radius.tile, raised: leader)
        .selectionOutline(line.player == context.me ? Color(buttonPaletteIndex: context.player(line.player)?.colorIndex ?? 0) : nil,
                          radius: AppTheme.Radius.tile)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Place \(rank), \(context.name(line.player)), \(line.score) points"))
    }
}
#endif
