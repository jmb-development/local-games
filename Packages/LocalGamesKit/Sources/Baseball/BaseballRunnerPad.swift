#if os(iOS)
import SwiftUI
import AppUI
import GameCore
import RealtimeKit

/// The runner controls (base running, `Baseball.baseRunning`), bottom-left under the left thumb, for the player
/// running the batting side's runners (`RunPlay.by`): a small diamond picker (one button per runner, at the base
/// they started from, the batter at home; **All** in the middle, picked to begin with) and two big buttons, **Go**
/// and **Back**, that act on the picked runners. The buttons say where they send them ("Go 3rd", "All go"), wait
/// for the catch on a fly ("Go at the catch") and pulse "Go!" when a tag-up is on. A line above says what is
/// happening. Greyed when nothing can be done. The throw pad lives on the right, so the two thumbs never meet.
struct RunnerPad: View {
    let client: BaseballClient
    let clock: SystemClock
    let tint: HexColor
    let onAction: (Baseball.Action) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15)) { _ in
            let now = clock.now()
            let picks = client.runnerPicks(at: now)
            let go = client.runButton(go: true, at: now)
            let back = client.runButton(go: false, at: now)
            let pulse: CGFloat = go.urgent && !reduceMotion ? 1 + 0.06 * CGFloat(sin(now * 8)) : 1
            VStack(alignment: .leading, spacing: AppTheme.Spacing.xs) {
                Spacer(minLength: 0)
                if let line = client.runnerHeadline(at: now) {
                    Text(line)
                        .font(.subheadline.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(AppTheme.Ink.primary)
                        .padding(.horizontal, AppTheme.Spacing.s)
                        .padding(.vertical, 4)
                        .hudSolid(in: Capsule())
                }
                HStack(alignment: .bottom, spacing: AppTheme.Spacing.s) {
                    DiamondPicker(picks: picks, allSelected: client.runSelection == nil, tint: tint) { start in
                        guard !clock.isPaused else { return }   // paused: touches don't count
                        client.selectRunner(start)
                    }
                    VStack(spacing: AppTheme.Spacing.xs) {
                        RunButton(button: go, symbol: "arrow.right", filled: true, tint: tint) { send(go: true) }
                            .scaleEffect(pulse)
                        RunButton(button: back, symbol: "arrow.uturn.left", filled: false, tint: tint) { send(go: false) }
                    }
                    .frame(width: 128)
                }
                .opacity(go.enabled || back.enabled ? 1 : 0.55)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, AppTheme.Spacing.s)
            .padding(.bottom, 10)
        }
    }

    private func send(go: Bool) {
        guard !clock.isPaused else { return }   // paused: touches don't count
        if let action = client.sendRun(go: go, at: clock.now()) { onAction(action) }
    }
}

/// The diamond: home at the bottom, first on the right, second on top, third on the left, All in the middle.
private struct DiamondPicker: View {
    let picks: [RunnerPick]
    let allSelected: Bool
    let tint: HexColor
    let select: (Int?) -> Void

    static let size: CGFloat = 132

    var body: some View {
        let half = Self.size / 2
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: half, y: Self.size - 18))
                p.addLine(to: CGPoint(x: Self.size - 18, y: half))
                p.addLine(to: CGPoint(x: half, y: 18))
                p.addLine(to: CGPoint(x: 18, y: half))
                p.closeSubpath()
            }
            .stroke(KitchenPalette.chalk.color.opacity(0.8), lineWidth: 3)
            Button { select(nil) } label: {
                Text("All")
                    .font(.subheadline.weight(.heavy))
                    .fontDesign(.rounded)
                    .foregroundStyle(allSelected ? KitchenPalette.chalk.color : tint.color)
                    .frame(width: 44, height: 44)
                    .background(allSelected ? tint.color : KitchenPalette.chalk.color, in: Circle())
                    .overlay { Circle().strokeBorder(tint.color, lineWidth: 2) }
            }
            .buttonStyle(.plain)
            .position(x: half, y: half)
            .accessibilityLabel(Text("All runners"))
            ForEach(picks) { pick in
                Button { select(pick.start) } label: {
                    Text(pick.start == 0 ? "Bat" : Baseball.runBaseName(pick.start))
                        .font(.caption.weight(.heavy))
                        .fontDesign(.rounded)
                        .foregroundStyle(pick.selected && !allSelected ? KitchenPalette.chalk.color : AppTheme.Ink.primary)
                        .frame(width: 40, height: 40)
                        .background(pick.selected && !allSelected ? tint.color : KitchenPalette.chalk.color,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous).rotation(.degrees(45)))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous).rotation(.degrees(45))
                                .stroke(pick.mark == .running || pick.mark == .waiting ? tint.color : AppTheme.Ink.secondary,
                                        lineWidth: 2)
                        }
                        .opacity(pick.mark == .out || pick.mark == .scored ? 0.4 : 1)
                }
                .buttonStyle(.plain)
                .disabled(pick.mark == .out || pick.mark == .scored)
                .position(Self.spot(pick.start, half: half))
                .accessibilityLabel(Text(pick.start == 0 ? "The batter" : "Runner from \(Baseball.baseName(pick.start))"))
            }
        }
        .frame(width: Self.size, height: Self.size)
        .hudSolid(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    static func spot(_ start: Int, half: CGFloat) -> CGPoint {
        switch start {
        case 1: return CGPoint(x: size - 22, y: half)
        case 2: return CGPoint(x: half, y: 22)
        case 3: return CGPoint(x: 22, y: half)
        default: return CGPoint(x: half, y: size - 22)
        }
    }
}

private struct RunButton: View {
    let button: RunnerButton
    let symbol: String
    let filled: Bool
    let tint: HexColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.subheadline.weight(.heavy))
                Text(button.title)
                    .font(.headline.weight(.heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .fontDesign(.rounded)
            .foregroundStyle(filled ? KitchenPalette.chalk.color : tint.color)
            .frame(maxWidth: .infinity, minHeight: filled ? 60 : 48)
            .background(filled ? tint.color : KitchenPalette.chalk.color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.color, lineWidth: 2)
            }
            .opacity(button.enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!button.enabled)
        .accessibilityLabel(Text(button.title))
    }
}
#endif
