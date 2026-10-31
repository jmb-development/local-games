#if os(iOS)
import SwiftUI
import GameCore
import AppUI

// MARK: - Pack vote

/// Four big pack tiles; each shows who has voted for it.
struct PackVoteStage: View {
    let context: GameViewContext<WhoSaidIt>
    let isSending: Bool
    let onVote: (WhoSaidIt.Pack) -> Void

    var body: some View {
        let view = context.publicView
        let mine = context.privateView.packVote
        VStack(spacing: 14) {
            Text("What kind of questions tonight?")
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(WhoSaidIt.Pack.allCases, id: \.self) { pack in
                    let voters = view.packVotes.filter { $0.pack == pack }.compactMap { context.player($0.player) }
                    Button {
                        onVote(pack)
                    } label: {
                        PackTile(pack: pack, voters: voters, isSelected: mine == pack)
                    }
                    .buttonStyle(.plain)
                    .disabled(isSending || !context.privateView.isPlaying)
                    .accessibilityLabel(Text(accessibility(pack, voters: voters)))
                    .accessibilityAddTraits(mine == pack ? AccessibilityTraits.isSelected : AccessibilityTraits())
                }
            }
            .sensoryFeedback(.selection, trigger: mine)
            ProgressPill(text: WhoSaidIt.progressText(view))
        }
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

    var body: some View {
        let tint = Color(paletteIndex: tintIndex)
        VStack(spacing: 6) {
            Image(systemName: pack.symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: isSelected)
                .frame(height: 36)
            Text(pack.title)
                .font(.headline)
                .fontDesign(.rounded)
            Text(pack.blurb)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            HStack(spacing: -6) {
                ForEach(voters.prefix(6)) { PlayerAvatarView(player: $0, size: 22) }
            }
            .frame(height: 24)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 150)
        .background(isSelected ? tint.opacity(0.25) : Color.primary.opacity(0.06), in: .rect(cornerRadius: AppTheme.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                .strokeBorder(isSelected ? tint : Color.primary.opacity(0.08), lineWidth: isSelected ? 3 : 1)
        }
        .scaleEffect(isSelected ? 1.03 : 1)
        .animation(.snappy, value: isSelected)
        .animation(.snappy, value: voters.map(\.id))
        .contentShape(.rect(cornerRadius: AppTheme.Radius.card))
    }

    private var tintIndex: Int {
        switch pack {
        case .catchUp: return 1
        case .family: return 2
        case .spicy: return 0
        case .mix: return 4
        }
    }
}

// MARK: - Writing

/// The prompt, big, and how the room is doing. The answer box itself lives in the bottom zone.
struct WritingStage: View {
    let context: GameViewContext<WhoSaidIt>
    let compact: Bool

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        VStack(spacing: 14) {
            PromptCard(prompt: view.prompt ?? "", pack: view.pack, compact: compact)
            if !compact {
                if let answer = me.myAnswer {
                    QuoteCard(text: answer, caption: "Your answer (only you can see this)", tint: Color(paletteIndex: 1))
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                } else if me.passed {
                    Label("You're sitting this one out. You'll still guess.", systemImage: "forward.fill")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                }
                ProgressPill(text: WhoSaidIt.progressText(view))
            }
        }
        .animation(.snappy, value: me.myAnswer)
    }
}

/// The round's prompt on a glass card.
struct PromptCard: View {
    let prompt: String
    let pack: WhoSaidIt.Pack?
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let pack, !compact {
                Label(pack.title, systemImage: pack.symbol)
                    .font(.caption.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
            }
            Text(prompt)
                .font(compact ? .headline : .title2.weight(.bold))
                .fontDesign(.rounded)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(0.8)
        }
        .padding(compact ? AppTheme.Spacing.s : AppTheme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(paletteIndex: WhoSaidIt.phaseAccent(.writing)).opacity(0.12),
                    in: .rect(cornerRadius: AppTheme.Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Prompt: \(prompt)"))
    }
}

/// An answer in big quote marks.
struct QuoteCard: View {
    let text: String
    let caption: String?
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "quote.opening")
                .font(.title2.weight(.bold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .font(.title3.weight(.semibold))
                .fontDesign(.serif)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let caption {
                Text(caption)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(AppTheme.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: .rect(cornerRadius: AppTheme.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1.5)
        }
    }
}

// MARK: - Guessing

/// The anonymous answer and a tile for everyone who could have written it.
struct GuessingStage: View {
    let context: GameViewContext<WhoSaidIt>
    let pendingGuess: PlayerID?
    let onGuess: (PlayerID) -> Void

    var body: some View {
        let view = context.publicView
        let me = context.privateView
        let selected = pendingGuess ?? me.myGuess
        let candidates = context.players.filter { view.active.contains($0.id) && $0.id != context.me }
        VStack(spacing: 14) {
            if let prompt = view.prompt {
                Text(prompt)
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            QuoteCard(text: view.answerText ?? "", caption: nil, tint: Color(paletteIndex: 5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(WhoSaidIt.answerAccessibilityLabel(view)))
                .id(view.phaseSerial)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            if me.isMyAnswer {
                Label("This one's yours. Tap someone anyway so nobody can tell.", systemImage: "theatermasks.fill")
                    .font(.subheadline.weight(.semibold))
                    .fontDesign(.rounded)
                    .padding(.horizontal, AppTheme.Spacing.m)
                    .padding(.vertical, AppTheme.Spacing.s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(paletteIndex: 4).opacity(0.16), in: .rect(cornerRadius: AppTheme.Radius.card))
            }
            Text(me.isMyAnswer ? "Pick a decoy" : "Tap who you think wrote it")
                .font(.headline)
                .fontDesign(.rounded)
                .frame(maxWidth: .infinity, alignment: .leading)
            GuessGrid(players: candidates, selected: selected, enabled: me.isPlaying,
                      tint: Color(paletteIndex: WhoSaidIt.phaseAccent(.guessing)), onPick: onGuess)
            ProgressPill(text: "\(view.done.count) of \(view.active.count) guessed")
        }
        .animation(.snappy, value: view.phaseSerial)
    }
}

/// Big tappable player tiles.
struct GuessGrid: View {
    let players: [PlayerInfo]
    let selected: PlayerID?
    let enabled: Bool
    let tint: Color
    let onPick: (PlayerID) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
            ForEach(players) { player in
                let isSelected = player.id == selected
                Button {
                    onPick(player.id)
                } label: {
                    VStack(spacing: 6) {
                        PlayerAvatarView(player: player, size: 52, isHighlighted: isSelected)
                        Text(player.name)
                            .font(.subheadline.weight(.bold))
                            .fontDesign(.rounded)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.vertical, 12)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 104)
                    .background(isSelected ? tint.opacity(0.28) : Color.primary.opacity(0.07), in: .rect(cornerRadius: AppTheme.Radius.card))
                    .overlay {
                        RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous)
                            .strokeBorder(isSelected ? tint : Color.primary.opacity(0.08), lineWidth: isSelected ? 3 : 1)
                    }
                    .scaleEffect(isSelected ? 1.04 : 1)
                    .contentShape(.rect(cornerRadius: AppTheme.Radius.card))
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityLabel(Text(player.name))
                .accessibilityHint(Text("Guess that \(player.name) wrote it"))
                .accessibilityAddTraits(isSelected ? AccessibilityTraits.isSelected : AccessibilityTraits())
            }
        }
        .animation(.snappy, value: selected)
    }
}

// MARK: - Reveal

/// The talk-about-it moment: a short drumroll, then the writer pops in with how everyone guessed.
struct RevealStage: View {
    let context: GameViewContext<WhoSaidIt>
    @State private var shown = false
    @State private var confettiSeed: UInt64 = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let view = context.publicView
        VStack(spacing: 14) {
            if let reveal = view.reveal {
                QuoteCard(text: reveal.text, caption: view.prompt, tint: Color(paletteIndex: 5))
                writerCard(reveal)
                if shown {
                    GuessList(context: context, reveal: reveal)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    Label(WhoSaidIt.talkingPoint(reveal, name: context.name), systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .padding(.horizontal, AppTheme.Spacing.m)
                        .padding(.vertical, AppTheme.Spacing.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: AppTheme.Radius.card))
                        .transition(.opacity)
                }
            }
        }
        .overlay {
            if confettiSeed != 0 { ConfettiView(count: 90, seed: confettiSeed).id(confettiSeed) }
        }
        .task(id: view.phaseSerial) {
            shown = false
            confettiSeed = 0
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(1100)) }
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.6)) { shown = true }
            if let reveal = context.publicView.reveal, reveal.fooledCount >= 2 || reveal.correctGuessers.count >= 2 {
                confettiSeed = UInt64(truncatingIfNeeded: context.publicView.phaseSerial) &+ 1
            }
        }
    }

    @ViewBuilder
    private func writerCard(_ reveal: WhoSaidIt.Reveal) -> some View {
        let author = context.player(reveal.author)
        VStack(spacing: 8) {
            SwapText(shown ? WhoSaidIt.revealHeadline(reveal) : "And it was written by\u{2026}")
                .font(.title3.weight(.heavy))
                .fontDesign(.rounded)
                .multilineTextAlignment(.center)
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 84, height: 84)
                    .overlay {
                        Image(systemName: "questionmark")
                            .font(.system(size: 36, weight: .heavy, design: .rounded))
                            .foregroundStyle(.secondary)
                            .symbolEffect(.pulse, isActive: !shown && !reduceMotion)
                    }
                    .opacity(shown ? 0 : 1)
                if let author {
                    PlayerAvatarView(player: author, size: 84, isHighlighted: true)
                        .scaleEffect(shown ? 1 : 0.2)
                        .rotationEffect(.degrees(shown || reduceMotion ? 0 : -25))
                        .opacity(shown ? 1 : 0)
                }
            }
            .frame(height: 100)
            if shown && !reveal.coAuthors.isEmpty {
                HStack(spacing: 8) {
                    ForEach(reveal.coAuthors, id: \.self) { id in
                        if let player = context.player(id) {
                            PlayerAvatarView(player: player, size: 44, isHighlighted: true)
                        }
                    }
                }
                .transition(.scale.combined(with: .opacity))
            }
            if shown {
                Text(WhoSaidIt.authorLine(reveal, name: context.name))
                    .font(.headline)
                    .fontDesign(.rounded)
                    .multilineTextAlignment(.center)
                    .transition(.opacity)
            }
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity)
        .background((author.map { Color(player: $0) } ?? Color.primary).opacity(shown ? 0.22 : 0.06),
                    in: .rect(cornerRadius: AppTheme.Radius.card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(shown ? "\(WhoSaidIt.revealHeadline(reveal)) \(WhoSaidIt.authorLine(reveal, name: context.name))"
                                       : "Revealing who wrote it"))
        .sensoryFeedback(.impact(weight: .heavy), trigger: shown) { _, new in new }
    }
}

/// Who guessed whom, with a tick or a cross.
private struct GuessList: View {
    let context: GameViewContext<WhoSaidIt>
    let reveal: WhoSaidIt.Reveal

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(reveal.guesses, id: \.guesser) { line in
                HStack(spacing: 8) {
                    if let guesser = context.player(line.guesser) { PlayerAvatarView(player: guesser, size: 28) }
                    Text(context.name(line.guesser))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "arrow.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(context.name(line.picked))
                        .font(.subheadline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: line.isCorrect ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(line.isCorrect ? Color(paletteIndex: 2) : Color(paletteIndex: 0))
                    Text(line.isCorrect ? "+\(WhoSaidIt.Points.correctGuess)" : "")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .frame(width: 24, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("\(context.name(line.guesser)) guessed \(context.name(line.picked)), "
                                         + (line.isCorrect ? "right, plus \(WhoSaidIt.Points.correctGuess)" : "wrong")))
            }
            if !reveal.missed.isEmpty {
                Text("No guess: " + reveal.missed.map { context.name($0) }.joined(separator: ", "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(AppTheme.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: AppTheme.Radius.card))
    }
}

// MARK: - Scores

/// The leaderboard between rounds (and at the very end).
struct ScoresStage: View {
    let context: GameViewContext<WhoSaidIt>

    var body: some View {
        let view = context.publicView
        let board = WhoSaidIt.leaderboard(view)
        VStack(spacing: 12) {
            Text(view.phase == .gameOver ? "Final scores" : "Scores after round \(view.round)")
                .font(.title2.weight(.bold))
                .fontDesign(.rounded)
            VStack(spacing: 8) {
                ForEach(Array(board.enumerated()), id: \.element.player) { index, line in
                    let rank = board.firstIndex { $0.score == line.score }.map { $0 + 1 } ?? index + 1
                    HStack(spacing: 12) {
                        Text("\(rank)")
                            .font(.headline.weight(.heavy))
                            .monospacedDigit()
                            .frame(width: 24)
                        if let player = context.player(line.player) { PlayerAvatarView(player: player, size: 36) }
                        Text(context.name(line.player) + (line.player == context.me ? " (you)" : ""))
                            .font(.headline)
                            .fontDesign(.rounded)
                            .lineLimit(1)
                            .opacity(view.active.contains(line.player) ? 1 : 0.5)
                        Spacer()
                        Text("\(line.score)")
                            .font(.title3.weight(.bold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(rank == 1 ? Color(paletteIndex: 3).opacity(0.2) : Color.primary.opacity(0.05),
                                in: .rect(cornerRadius: AppTheme.Radius.small))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Place \(rank), \(context.name(line.player)), \(line.score) points"))
                }
            }
            if view.phase == .roundEnd {
                ProgressPill(text: "\(view.done.count) of \(view.active.count) ready")
            }
        }
    }
}

/// "3 of 6 done" as a glass capsule with a rolling number.
struct ProgressPill: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "person.3.fill")
            .font(.subheadline.weight(.semibold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .contentTransition(.numericText())
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .glassEffect(.regular, in: .capsule)
            .animation(.snappy, value: text)
    }
}
#endif
