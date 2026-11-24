#if os(iOS)
import SwiftUI
import UIKit
import GameCore
import AppUI
import RealtimeKit

// Playtest tools on a test build's Spoon Ball screen (TESTING.md, "Playtesting Spoon Ball on a phone"): the match
// recorder switched on for this phone (`SpoonBallRecorder`), the "felt weird" mark (the "..." menu, or a two-finger
// double tap anywhere) and practice (the "..." menu; `SpoonBallPractice`). None of it exists in an App Store build.

extension View {
    /// The playtest layer over the match (test builds only; nothing at all in an App Store build).
    func spoonBallPlaytest(context: GameViewContext<Baseball>, client: BaseballClient, clock: SystemClock) -> some View {
        modifier(SpoonBallPlaytestLayer(context: context, client: client, clock: clock))
    }
}

/// What the playtest layer shows and remembers.
@MainActor @Observable
final class SpoonBallPlaytestModel {
    /// Marks made (each one taps the phone).
    var marks = 0
    var showingMarked = false
    var showingPractice = false
    /// The situation being practised (the Again chip shows while there is one).
    var practising: SpoonBallPractice?
    @ObservationIgnored var lastView: Baseball.PublicView?
    @ObservationIgnored var wrappedSend = false

    func mark() {
        marks += 1
        showingMarked = true
        let mark = marks
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            if self?.marks == mark { self?.showingMarked = false }
        }
    }
}

struct SpoonBallPlaytestLayer: ViewModifier {
    let context: GameViewContext<Baseball>
    let client: BaseballClient
    let clock: SystemClock
    @State private var model = SpoonBallPlaytestModel()

    /// Practice runs on this phone's own host, against computers only.
    private var canPractise: Bool {
        context.isHost && context.players.allSatisfy { $0.id == context.me || $0.isBot }
    }

    func body(content: Content) -> some View {
        if AppModel.isTestBuild {
            content
                .overlay(alignment: .top) { chips }
                .background(TwoFingerDoubleTap { mark() })
                .gameMenuItems(menuItems)
                .sensoryFeedback(.impact(weight: .medium), trigger: model.marks)
                .sheet(isPresented: $model.showingPractice) {
                    SpoonBallPracticeSheet { setup in
                        model.showingPractice = false
                        start(setup)
                    } onCancel: {
                        model.showingPractice = false
                    }
                }
                .onAppear(perform: appeared)
                .onDisappear { SpoonBallRecorder.active?.viewDisappeared() }
                .onChange(of: context.updateCount) { _, _ in
                    let view = context.publicView
                    SpoonBallRecorder.active?.viewReceived(view, previous: model.lastView, clock: clock.now())
                    #if DEBUG
                    debugRepeat(view, previous: model.lastView)
                    #endif
                    model.lastView = view
                }
        } else {
            content
        }
    }

    private var menuItems: [GameMenuItem] {
        let model = model
        var items = [GameMenuItem(id: "spoonball.flag", title: "Felt weird", systemImage: "flag") { [self] in mark() }]
        if canPractise {
            items.append(GameMenuItem(id: "spoonball.practice", title: "Practice", systemImage: "scope") {
                model.showingPractice = true
            })
        }
        return items
    }

    @ViewBuilder private var chips: some View {
        VStack(spacing: 8) {
            if model.showingMarked {
                Text("Marked")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .transition(.opacity)
                    .accessibilityAddTraits(.isStaticText)
            }
            if let practising = model.practising {
                HStack(spacing: 10) {
                    Text(practising.ball.title)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    Button("Again") { start(practising) }
                        .font(.footnote.weight(.bold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button {
                        model.practising = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.footnote.weight(.bold))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Stop practice")
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .padding(.vertical, 4)
                .background(.thinMaterial, in: Capsule())
            }
        }
        .padding(.top, 52)
        .animation(.smooth(duration: 0.2), value: model.showingMarked)
        .animation(.smooth(duration: 0.2), value: model.practising)
    }

    #if DEBUG
    /// `-LGDebugSpoonBallPractice`: once a play is over, the practice is set up again `debugRepeatAfter` seconds
    /// into the aim that follows (time for the ball to go back to the pitcher and the next pitch to be offered).
    private func debugRepeat(_ view: Baseball.PublicView, previous: Baseball.PublicView?) {
        guard SpoonBallPractice.debugLaunch != nil, view.phase == .aim, previous?.phase == .play,
              let practising = model.practising else { return }
        let pitch = view.pitchNumber
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(SpoonBallPractice.debugRepeatAfter))
            if context.publicView.phase == .aim, context.publicView.pitchNumber == pitch { start(practising) }
        }
    }
    #endif

    private func appeared() {
        #if DEBUG
        if let practice = SpoonBallPractice.debugLaunch, canPractise {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                start(practice)
            }
        }
        #endif
        SpoonBallRecorder.startIfAvailable()
        SpoonBallRecorder.active?.viewAppeared(players: context.players, me: context.me, isHost: context.isHost)
        model.lastView = context.publicView
        // Every action this phone sends goes in the recording too (only the copy here; the send is unchanged).
        guard !model.wrappedSend else { return }
        model.wrappedSend = true
        let send = context.sendAction
        let clock = clock
        context.sendAction = { data in
            SpoonBallRecorder.active?.sent(data, clock: clock.now())
            send(data)
        }
    }

    private func mark() {
        let now = clock.now()
        let view = context.publicView
        SpoonBallRecorder.active?.flag(clock: now, playTime: view.phase == .play ? client.playTime(at: now) : nil,
                                       phase: view.phase)
        model.mark()
    }

    private func start(_ setup: SpoonBallPractice) {
        model.practising = setup
        SpoonBallPractice.request(setup, for: context.me)
    }
}

// MARK: - Practice picker

/// Pick a situation to practise: what you play, the ball, the outs, the runners and the count.
struct SpoonBallPracticeSheet: View {
    let onStart: (SpoonBallPractice) -> Void
    let onCancel: () -> Void
    @AppStorage("SpoonBall.practice") private var saved = ""
    @State private var setup = SpoonBallPractice()

    var body: some View {
        NavigationStack {
            Form {
                Picker("You", selection: $setup.role) {
                    ForEach(SpoonBallPractice.Role.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Ball", selection: $setup.ball) {
                    ForEach(SpoonBallPractice.Ball.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Outs", selection: $setup.outs) {
                    ForEach(0..<Baseball.outsPerHalf, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Runners")
                    Spacer()
                    ForEach(1...3, id: \.self) { base in
                        Toggle(["1st", "2nd", "3rd"][base - 1], isOn: runner(base))
                            .toggleStyle(.button)
                    }
                }
                Picker("Balls", selection: $setup.balls) {
                    ForEach(0..<Baseball.ballsForWalk, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Strikes", selection: $setup.strikes) {
                    ForEach(0..<Baseball.strikesForOut, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
                Section {
                    Text(footnote).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Practice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        if let data = try? JSONEncoder().encode(setup) { saved = String(decoding: data, as: UTF8.self) }
                        onStart(setup)
                    }
                }
            }
        }
        .onAppear {
            if let last = try? JSONDecoder().decode(SpoonBallPractice.self, from: Data(saved.utf8)) { setup = last }
        }
    }

    private var footnote: String {
        switch (setup.role, setup.ball) {
        case (_, .live): return "A real pitch and a real swing, in this situation."
        case (.bat, _): return "The ball is hit for you: let the pitch go, or swing at anything, then run."
        case (.field, _): return "The pitch is thrown for you and the computer hits this ball. Field it."
        }
    }

    private func runner(_ base: Int) -> Binding<Bool> {
        Binding(get: { setup.runners & (1 << (base - 1)) != 0 },
                set: { on in setup.runners = on ? setup.runners | (1 << (base - 1)) : setup.runners & ~(1 << (base - 1)) })
    }
}

// MARK: - Two-finger double tap

/// A two-finger double tap anywhere in the window, seen alongside every other touch: it never takes, delays or
/// cancels a touch the game's controls get.
///
/// It was a `UITapGestureRecognizer` (two touches, two taps) on the window, and John marked every moment of his
/// 21 November playtest from the "..." menu instead. A tap recognizer is one of the gesture recognizers in the
/// window's arbitration: once SwiftUI's own recognizers for the game's touch layers (the batting halves, the
/// catch-anywhere layer, the sticks: `DragGesture(minimumDistance: 0)`, which begin the moment a thumb lands)
/// have begun, they may prevent it, and a recognizer that is prevented fails at once and sees nothing more of that
/// sequence. A tap recognizer is also strict: both fingers down together, about 10 pt of movement and a short
/// gap between the taps. So this is now a recognizer that only watches: it can be prevented by nothing and
/// prevents nothing (`canBePrevented(by:)`, `canPrevent(_:)`), never leaves `.possible` while fingers are down
/// (so it never takes part in the arbitration), and leaves the counting to `SpoonBallTwoFingerTaps`, with a
/// thumb's slack.
private struct TwoFingerDoubleTap: UIViewRepresentable {
    let action: @MainActor () -> Void

    func makeUIView(context: Context) -> Installer { Installer(action: action) }
    func updateUIView(_ view: Installer, context: Context) { view.action = action }

    final class Installer: UIView {
        var action: @MainActor () -> Void
        private var recognizer: Watcher?

        init(action: @escaping @MainActor () -> Void) {
            self.action = action
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
            guard let newWindow else { return }
            let watcher = Watcher { [weak self] in self?.action() }
            newWindow.addGestureRecognizer(watcher)
            recognizer = watcher
        }
    }

    /// Watches every touch in the window and counts two-finger taps; never recognizes, so never gets in the way.
    final class Watcher: UIGestureRecognizer {
        private let fire: @MainActor () -> Void
        private var taps = SpoonBallTwoFingerTaps()
        private var starts: [ObjectIdentifier: CGPoint] = [:]

        init(fire: @escaping @MainActor () -> Void) {
            self.fire = fire
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            requiresExclusiveTouchType = false
        }

        override func canBePrevented(by preventing: UIGestureRecognizer) -> Bool { false }
        override func canPrevent(_ prevented: UIGestureRecognizer) -> Bool { false }
        override func shouldRequireFailure(of other: UIGestureRecognizer) -> Bool { false }
        override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches { starts[ObjectIdentifier(touch)] = touch.location(in: view) }
            taps.down(fingers: starts.count, at: touches.first?.timestamp ?? 0)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches {
                guard let start = starts[ObjectIdentifier(touch)] else { continue }
                let p = touch.location(in: view)
                taps.moved(Double(hypot(p.x - start.x, p.y - start.y)))
            }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches { starts[ObjectIdentifier(touch)] = nil }
            if taps.up(fingersLeft: starts.count, at: touches.first?.timestamp ?? 0) { fire() }
            if starts.isEmpty { state = .failed }   // done with this sequence: reset, keep counting taps
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches { starts[ObjectIdentifier(touch)] = nil }
            taps.cancel()
            if starts.isEmpty { state = .failed }
        }

        override func reset() {
            super.reset()
            starts = [:]
        }
    }
}
#endif

// MARK: - Counting two-finger taps (platform-free, tested in BaseballPlaytestTests)

/// Counts two-finger double taps from the touches going down and up: a tap is two fingers down (the second within
/// `fingerSpread` of the first; never a third), up again within `tapLength`, neither moving more than `slop`
/// points; two taps with no more than `tapGap` between them mark the moment. Looser than UIKit's tap recognizer
/// (about 10 pt of movement), since thumbs on a phone held sideways roll.
public struct SpoonBallTwoFingerTaps: Sendable {
    public static let fingerSpread = 0.15
    public static let tapLength = 0.45
    public static let tapGap = 0.5
    public static let slop = 30.0

    private var tapStart: Double?
    private var most = 0
    private var spoiled = false
    private var lastTapEnd: Double?

    public init() {}

    /// Fingers are down (`fingers` of them now, counting the new ones) at `time` (seconds).
    public mutating func down(fingers: Int, at time: Double) {
        if tapStart == nil {
            tapStart = time
            most = 0
            spoiled = false
        }
        most = max(most, fingers)
        if fingers > 2 { spoiled = true }
        if fingers == 2, let start = tapStart, time - start > Self.fingerSpread { spoiled = true }
    }

    /// A finger has moved `distance` points from where it went down.
    public mutating func moved(_ distance: Double) {
        if distance > Self.slop { spoiled = true }
    }

    /// Fingers lifted, `fingersLeft` still down, at `time`. True when this completes a two-finger double tap.
    public mutating func up(fingersLeft: Int, at time: Double) -> Bool {
        guard fingersLeft == 0, let start = tapStart else { return false }
        tapStart = nil
        let tapped = !spoiled && most == 2 && time - start <= Self.tapLength
        guard tapped else {
            lastTapEnd = nil
            return false
        }
        if let last = lastTapEnd, start - last <= Self.tapGap {
            lastTapEnd = nil
            return true
        }
        lastTapEnd = time
        return false
    }

    /// The system took the touches away: start again.
    public mutating func cancel() {
        tapStart = nil
        lastTapEnd = nil
        spoiled = false
        most = 0
    }
}

#if DEBUG && os(iOS)
extension SpoonBallPractice {
    /// DEBUG only, for checking a situation frame by frame: the launch argument
    /// `-LGDebugSpoonBallPractice <role>:<ball>[:<runners>]` (e.g. `field:grounderFirst:1`, the runners as the
    /// practice sheet's bits) starts that practice when the match opens and sets it up again
    /// `debugRepeatAfter` seconds into each aim after a play, so the play and the ball's way back to the pitcher
    /// repeat unattended. With `-LGDebugSpoonBallDemo` the demo pitches and swings as usual.
    static let debugLaunch: SpoonBallPractice? = {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-LGDebugSpoonBallPractice"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: ":").map(String.init)
        guard parts.count >= 2, let role = Role(rawValue: parts[0]), let ball = Ball(rawValue: parts[1]) else {
            return nil
        }
        return SpoonBallPractice(role: role, ball: ball, runners: parts.count > 2 ? Int(parts[2]) ?? 0 : 0)
    }()
    static let debugRepeatAfter = 4.0
}
#endif
