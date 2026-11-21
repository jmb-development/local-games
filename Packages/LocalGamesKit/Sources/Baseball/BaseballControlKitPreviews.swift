#if os(iOS) && DEBUG
import Foundation
import SwiftUI
import AppUI
import GameCore
import RealtimeKit

// Xcode previews for the Spoon Ball control kit (`BaseballControlKit.swift`): every piece in its states over a
// grass backdrop, a few you can touch ("Try it"), and the four screens laid out as CONTROLS-DESIGN.md sketches
// them. Debug builds only.

// MARK: - Preview scaffolding

/// A mown-grass backdrop for the previews.
private struct KitGrass: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.40, green: 0.66, blue: 0.33), Color(red: 0.27, green: 0.53, blue: 0.24)],
                           startPoint: .top, endPoint: .bottom)
            HStack(spacing: 0) {
                ForEach(0..<14, id: \.self) { i in
                    Rectangle().fill(Color.white.opacity(i.isMultiple(of: 2) ? 0.05 : 0))
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// One specimen with its caption under it.
private struct Specimen<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 10) {
            content
            Text(title)
                .font(.caption.weight(.bold))
                .fontDesign(.rounded)
                .foregroundStyle(Color.white)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        }
    }
}

/// A grass page of specimens.
private struct KitPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            KitGrass()
            ScrollView([.horizontal, .vertical]) {
                content.padding(32)
            }
        }
    }
}

private enum KitTint {
    static let tomatoes = SpoonBallColors.style(0).control.color
    static let basils = SpoonBallColors.style(1).control.color
}

// MARK: - Touchable demos

/// A fixed stick you can push.
private struct StickDemo: View {
    @State private var value = CGPoint.zero

    var body: some View {
        VStack(spacing: 8) {
            SpoonBallKit.ThumbStick(value: $value, tint: KitTint.tomatoes, label: "Move fielder")
            SpoonBallKit.HintPill(text: SpoonBallKit.ThumbStickFace.describe(value))
        }
    }
}

/// Hold the button: the ring loads over 1.4 s; let go in the window.
private struct HoldButtonDemo: View {
    @State private var start: Date?
    @State private var result = "Hold, let go in the gold"
    static let window = 0.62...0.8

    var body: some View {
        VStack(spacing: 16) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: start == nil)) { context in
                let p = start.map { min(1, context.date.timeIntervalSince($0) / 1.4) } ?? 0
                SpoonBallKit.ActionButton("Swing", systemImage: "hand.tap.fill", tint: KitTint.tomatoes, progress: p,
                                          window: Self.window, onPress: { start = .now }, onRelease: {
                                              let p = start.map { min(1, Date.now.timeIntervalSince($0) / 1.4) } ?? 0
                                              result = Self.window.contains(p) ? "Perfect!" : p < Self.window.lowerBound ? "Early" : "Late"
                                              start = nil
                                          })
            }
            SpoonBallKit.HintPill(text: result)
        }
    }
}

/// Hold to wind up a pitch: the arc meter climbs over 1.6 s.
private struct MeterDemo: View {
    @State private var start: Date?
    @State private var last = 0.0
    let kind = Baseball.PitchKind.swirl

    var body: some View {
        VStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: start == nil)) { context in
                let v = start.map { min(1, context.date.timeIntervalSince($0) / 1.6) } ?? last
                let zone = SpoonBallKit.HoldMeter.Zones.pitch(kind).zone(of: v)
                SpoonBallKit.HoldMeter(value: v, zones: .pitch(kind), isHolding: start != nil,
                                       caption: start == nil ? "Hold" : zone == .perfect ? "Let go!" : "Hold...")
                    .frame(width: 168, height: 112)
            }
            SpoonBallKit.ActionButton("Pitch", systemImage: "baseball.fill", tint: KitTint.basils,
                                      onPress: { start = .now },
                                      onRelease: {
                                          last = start.map { min(1, Date.now.timeIntervalSince($0) / 1.6) } ?? 0
                                          start = nil
                                      })
        }
    }
}

/// Pick a pitch.
private struct ChipsDemo: View {
    @State private var picked = Baseball.PitchKind.sizzler

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
                SpoonBallKit.PitchChip(kind.title, subtitle: kind.blurb, systemImage: kind.symbol,
                                       isSelected: picked == kind, tint: KitTint.tomatoes) { picked = kind }
            }
        }
    }
}

/// Draw from the dot to the target.
private struct DrawDemo: View {
    @State private var points: [SpoonBallKit.GestureTrail.Point] = []
    @State private var look = SpoonBallKit.GestureTrail.TargetLook.waiting
    let target = CGPoint(x: 250, y: 70)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            SpoonBallKit.GestureTrail(points: points, now: now, tint: KitTint.tomatoes,
                                      guide: [CGPoint(x: 50, y: 170), CGPoint(x: 150, y: 60), target],
                                      target: target, targetLook: look)
                .frame(width: 300, height: 220)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            if points.isEmpty || look != .waiting { look = .waiting }
                            points.append(.init(drag.location, time: Date.now.timeIntervalSinceReferenceDate))
                        }
                        .onEnded { drag in
                            let dx = drag.location.x - target.x, dy = drag.location.y - target.y
                            look = (dx * dx + dy * dy).squareRoot() < 36 ? .hit : .missed
                            points = []
                        }
                )
        }
        .spoonBallPlate(in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
    }
}

/// A finished stroke: points along a curve, the newest `age` seconds old at the end.
private func sampleStroke(to end: CGPoint, from start: CGPoint, bend: CGFloat, now: Double) -> [SpoonBallKit.GestureTrail.Point] {
    (0...24).map { i -> SpoonBallKit.GestureTrail.Point in
        let t = CGFloat(i) / 24
        let mid = CGPoint(x: (start.x + end.x) / 2 - bend, y: (start.y + end.y) / 2 - bend)
        let a = CGPoint(x: start.x + (mid.x - start.x) * t, y: start.y + (mid.y - start.y) * t)
        let b = CGPoint(x: mid.x + (end.x - mid.x) * t, y: mid.y + (end.y - mid.y) * t)
        let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        return SpoonBallKit.GestureTrail.Point(p, time: now - 0.5 + 0.5 * Double(t))
    }
}

// MARK: - Pieces

#Preview("Kit: Thumb stick") {
    KitPage {
        HStack(alignment: .top, spacing: 36) {
            Specimen(title: "Resting") {
                SpoonBallKit.ThumbStickFace(value: .zero, isActive: false, tint: KitTint.tomatoes)
            }
            Specimen(title: "Active, up and left") {
                SpoonBallKit.ThumbStickFace(value: CGPoint(x: -0.55, y: -0.65), isActive: true, tint: KitTint.tomatoes)
            }
            Specimen(title: "Active, Basils, sideways only") {
                SpoonBallKit.ThumbStickFace(value: CGPoint(x: 0.9, y: 0), isActive: true, tint: KitTint.basils,
                                            hint: .horizontal)
            }
            Specimen(title: "Disabled") {
                SpoonBallKit.ThumbStickFace(value: .zero, isActive: false, tint: KitTint.tomatoes)
                    .disabled(true)
            }
            Specimen(title: "Try it") { StickDemo() }
        }
    }
}

#Preview("Kit: Action buttons") {
    KitPage {
        VStack(alignment: .leading, spacing: 36) {
            HStack(alignment: .top, spacing: 36) {
                Specimen(title: "Primary") {
                    SpoonBallKit.ActionButton("Catch", systemImage: "hand.raised.fill", tint: KitTint.tomatoes) {}
                }
                Specimen(title: "Pressed") {
                    SpoonBallKit.ActionButton("Catch", systemImage: "hand.raised.fill", tint: KitTint.tomatoes,
                                              showsPressed: true) {}
                }
                Specimen(title: "Secondary") {
                    SpoonBallKit.ActionButton("Dive", systemImage: "figure.fall", emphasis: .secondary,
                                              tint: KitTint.tomatoes) {}
                }
                Specimen(title: "Disabled") {
                    SpoonBallKit.ActionButton("Catch", systemImage: "hand.raised.fill", tint: KitTint.tomatoes) {}
                        .disabled(true)
                }
            }
            HStack(alignment: .top, spacing: 44) {
                Specimen(title: "Ring loading") {
                    SpoonBallKit.ActionButton("Swing", systemImage: "hand.tap.fill", tint: KitTint.basils,
                                              progress: 0.4, window: 0.62...0.8, onPress: {}, onRelease: {})
                }
                Specimen(title: "Ring in the window") {
                    SpoonBallKit.ActionButton("Let go", systemImage: "hand.tap.fill", tint: KitTint.basils,
                                              progress: 0.7, window: 0.62...0.8, showsPressed: true,
                                              onPress: {}, onRelease: {})
                }
                Specimen(title: "Try it (hold)") { HoldButtonDemo() }
            }
        }
    }
}

#Preview("Kit: Hold meter") {
    let zones = SpoonBallKit.HoldMeter.Zones.pitch(.sizzler)
    return KitPage {
        VStack(alignment: .leading, spacing: 36) {
            HStack(alignment: .top, spacing: 32) {
                Specimen(title: "Arc, building") {
                    SpoonBallKit.HoldMeter(value: 0.35, zones: zones, isHolding: true, caption: "Hold")
                        .frame(width: 168, height: 112)
                }
                Specimen(title: "Arc, perfect") {
                    SpoonBallKit.HoldMeter(value: 0.78, zones: zones, isHolding: true, caption: "Let go!")
                        .frame(width: 168, height: 112)
                }
                Specimen(title: "Arc, boiled over") {
                    SpoonBallKit.HoldMeter(value: 0.97, zones: zones, caption: "Too long")
                        .frame(width: 168, height: 112)
                }
                Specimen(title: "Try it") { MeterDemo() }
            }
            HStack(alignment: .top, spacing: 32) {
                Specimen(title: "Bar, good") {
                    SpoonBallKit.HoldMeter(value: 0.68, zones: zones, style: .bar, isHolding: true,
                                           trackWidth: 30, pointer: true)
                        .frame(width: 220, height: 36)
                }
                Specimen(title: "Column, perfect (a throw meter)") {
                    SpoonBallKit.HoldMeter(value: 0.6, zones: .init(good: 0.45...0.75, perfect: 0.55...0.65),
                                           style: .column, isHolding: true, label: "Throw meter")
                        .frame(width: 36, height: 160)
                }
            }
        }
    }
}

#Preview("Kit: Base picker") {
    KitPage {
        HStack(alignment: .top, spacing: 36) {
            Specimen(title: "Throw: 2nd is the best") {
                SpoonBallKit.BasePicker(bases: [.init(.first, look: .live), .init(.second, look: .best),
                                                .init(.third, look: .empty), .init(.home, look: .live)],
                                        tint: KitTint.tomatoes, onPick: { _ in })
            }
            Specimen(title: "Throw picked") {
                SpoonBallKit.BasePicker(bases: [.init(.first, look: .done), .init(.second, look: .selected),
                                                .init(.third, look: .empty), .init(.home, look: .done)],
                                        tint: KitTint.tomatoes, onPick: { _ in })
            }
            Specimen(title: "Runners: All picked") {
                SpoonBallKit.BasePicker(bases: [.init(.home, look: .live, title: "Bat", spoken: "The batter"),
                                                .init(.first, look: .live, spoken: "Runner on first"),
                                                .init(.second, look: .empty), .init(.third, look: .empty)],
                                        centre: SpoonBallKit.BasePicker.Centre("All", isSelected: true, spoken: "All runners"),
                                        tint: KitTint.basils, buttonSide: 58, onPick: { _ in })
            }
            Specimen(title: "Runners: one picked") {
                SpoonBallKit.BasePicker(bases: [.init(.home, look: .live, title: "Bat"),
                                                .init(.first, look: .selected), .init(.second, look: .empty),
                                                .init(.third, look: .done)],
                                        centre: SpoonBallKit.BasePicker.Centre("All", isSelected: false),
                                        tint: KitTint.basils, buttonSide: 58, onPick: { _ in })
            }
        }
    }
}

#Preview("Kit: Pitch chips and hints") {
    KitPage {
        HStack(alignment: .top, spacing: 40) {
            Specimen(title: "Try it") { ChipsDemo() }
            Specimen(title: "Disabled (mid wind-up)") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Baseball.PitchKind.allCases, id: \.self) { kind in
                        SpoonBallKit.PitchChip(kind.title, subtitle: kind.blurb, systemImage: kind.symbol,
                                               isSelected: kind == .swirl, tint: KitTint.basils) {}
                    }
                }
                .disabled(true)
            }
            Specimen(title: "Hint pills") {
                VStack(alignment: .leading, spacing: 10) {
                    SpoonBallKit.HintPill(text: "Drag to aim", systemImage: "scope")
                    SpoonBallKit.HintPill(text: "Let go in the gold", systemImage: "hand.raised.fill",
                                          tint: SpoonBallKit.Palette.perfect)
                    SpoonBallKit.HintPill(text: "Caught! Tap Run to tag up", systemImage: "figure.run",
                                          tint: KitTint.tomatoes)
                }
            }
        }
    }
}

#Preview("Kit: Gesture trail") {
    let now = 100.0
    let start = CGPoint(x: 40, y: 180), end = CGPoint(x: 240, y: 60)
    return KitPage {
        HStack(alignment: .top, spacing: 28) {
            Specimen(title: "Drawing, guide and target") {
                SpoonBallKit.GestureTrail(points: sampleStroke(to: CGPoint(x: 190, y: 80), from: start, bend: 40, now: now),
                                          now: now, tint: KitTint.tomatoes, guide: [start, CGPoint(x: 120, y: 70), end],
                                          target: end)
                    .frame(width: 280, height: 220)
                    .spoonBallPlate(in: RoundedRectangle(cornerRadius: AppTheme.Radius.card, style: .continuous))
            }
            Specimen(title: "Hit") {
                SpoonBallKit.GestureTrail(points: sampleStroke(to: end, from: start, bend: 40, now: now), now: now + 0.2,
                                          tint: KitTint.tomatoes, target: end, targetLook: .hit)
                    .frame(width: 280, height: 220)
            }
            Specimen(title: "Missed") {
                SpoonBallKit.GestureTrail(points: sampleStroke(to: CGPoint(x: 200, y: 150), from: start, bend: -30, now: now),
                                          now: now + 0.2, tint: KitTint.tomatoes, target: end, targetLook: .missed)
                    .frame(width: 280, height: 220)
            }
            Specimen(title: "Try it") { DrawDemo() }
        }
    }
}

// MARK: - Screens (CONTROLS-DESIGN.md's sketches, on an 852 x 393 phone)

/// A landscape phone screen with the HUD's fixed places blocked in: the app's circles top-left and the
/// scoreboard top-right. The controls go on top.
private struct KitScreen<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            KitGrass()
            VStack {
                HStack {
                    HStack(spacing: 12) {
                        ForEach(["xmark", "ellipsis"], id: \.self) { symbol in
                            Image(systemName: symbol)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(SpoonBallKit.Palette.ink)
                                .frame(width: 32, height: 32)
                                .spoonBallPlate(in: Circle())
                        }
                    }
                    Spacer()
                    Text("TOM 2  BAS 1   3rd")
                        .font(.subheadline.weight(.heavy).monospacedDigit())
                        .fontDesign(.rounded)
                        .foregroundStyle(SpoonBallKit.Palette.ink)
                        .frame(width: 188, height: 40)
                        .spoonBallPlate(in: Capsule())
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            content
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
                .padding(.top, 60)
        }
        .frame(width: 852, height: 393)
    }
}

#Preview("Screen: Batting", traits: .landscapeLeft) {
    KitScreen {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                SpoonBallKit.HintPill(text: "Aim", systemImage: "scope")
                SpoonBallKit.ThumbStickFace(value: CGPoint(x: 0.2, y: -0.3), isActive: true, tint: KitTint.tomatoes)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 18) {
                SpoonBallKit.HintPill(text: "Strike 1", systemImage: "circle.fill")
                // As `BattingControls` draws it: the whole Swing disc (108 pt), pressed while loading; its power is
                // the meter card top-right, not a ring under the thumb.
                SpoonBallKit.ActionButton("Let go", systemImage: "hand.tap.fill", tint: KitTint.tomatoes,
                                          size: SpoonBallLayout.discSize, showsPressed: true, onPress: {}, onRelease: {})
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        // The power meter, over the turn strip (`SpoonBallLayout.meterCard`; the app draws it on a solid capsule).
        .overlay(alignment: .topTrailing) {
            SpoonBallKit.MeterCard(caption: SpoonBallSwingMeter.caption(0.6), systemImage: "hand.tap.fill",
                                   size: SpoonBallLayout.turnStripSize) {
                SpoonBallKit.PowerBar(value: 0.6, marks: SpoonBallSwingMeter.barMarks)
            }
            // `KitScreen` pads its content 60 down.
            .offset(x: -(SpoonBallLayout.scoreboardSize.width + SpoonBallLayout.turnStripGap),
                    y: SpoonBallLayout.topMargin - 60)
        }
    }
}

#Preview("Kit: Meter cards") {
    let zones = SpoonBallKit.HoldMeter.Zones.pitch(.sizzler)
    return KitPage {
        HStack(alignment: .top, spacing: 28) {
            Specimen(title: "Swing, easy") {
                SpoonBallKit.MeterCard(caption: SpoonBallSwingMeter.caption(0.15), systemImage: "hand.tap.fill",
                                       size: SpoonBallLayout.turnStripSize) {
                    SpoonBallKit.PowerBar(value: 0.15, marks: SpoonBallSwingMeter.barMarks)
                }
            }
            Specimen(title: "Swing, full") {
                SpoonBallKit.MeterCard(caption: SpoonBallSwingMeter.caption(1), systemImage: "hand.tap.fill",
                                       size: SpoonBallLayout.turnStripSize) {
                    SpoonBallKit.PowerBar(value: 1, marks: SpoonBallSwingMeter.barMarks)
                }
            }
            Specimen(title: "Pitch, building") {
                SpoonBallKit.MeterCard(caption: "Hold", systemImage: Baseball.PitchKind.sizzler.symbol,
                                       size: SpoonBallPitchingLayout.timingMeterSize) {
                    SpoonBallKit.HoldMeter(value: 0.35, zones: zones, style: .bar, isHolding: true,
                                           trackWidth: 30, pointer: true)
                }
            }
            Specimen(title: "Pitch, in the gold") {
                SpoonBallKit.MeterCard(caption: "Now!", systemImage: Baseball.PitchKind.sizzler.symbol,
                                       size: SpoonBallPitchingLayout.timingMeterSize) {
                    SpoonBallKit.HoldMeter(value: zones.perfect.lowerBound + 0.01, zones: zones, style: .bar,
                                           isHolding: true, trackWidth: 30, pointer: true)
                }
            }
            Specimen(title: "Pitch, boiled over") {
                SpoonBallKit.MeterCard(caption: "Wild!", systemImage: Baseball.PitchKind.sizzler.symbol,
                                       size: SpoonBallPitchingLayout.timingMeterSize) {
                    SpoonBallKit.HoldMeter(value: 0.98, zones: zones, style: .bar, trackWidth: 30, pointer: true)
                }
            }
        }
    }
}

/// The real pitching controls (`PitchingControls`) over grass on an 852 x 393 phone, in the mode `level`
/// defaults to (this phone's "How I pitch" pick is cleared first, so each preview shows its level's default).
/// Touch them: the stick aims, the right half winds up or takes the drawn shape (nothing is sent anywhere).
private struct KitPitchingScreen: View {
    @State private var client: BaseballClient
    private let view: Baseball.PublicView

    init(level: SpoonBallDifficulty, kind: Baseball.PitchKind) {
        UserDefaults.standard.removeObject(forKey: SpoonBallPitchMode.storageKey(for: level))
        let state = Baseball.initialState(players: .sample(2), seed: 7,
                                          settings: [SpoonBallDifficulty.setting.id: level.rawValue])
        let view = Baseball.publicView(state)
        let client = BaseballClient(me: view.pitcher ?? PlayerID("p2"))
        client.receive(view, at: 0)
        client.resetAimIfNeeded()
        client.startAiming()
        client.placeTarget(Vec2(0.4, 0.3), at: 0)
        client.pitchKind = kind
        self.view = view
        _client = State(initialValue: client)
    }

    var body: some View {
        ZStack {
            KitGrass()
            PitchingControls(client: client, clock: SystemClock(), view: view,
                             tint: SpoonBallColors.style(1).control, mirrored: true,
                             onWindUp: { client.beginWindUp(at: SystemClock().now()) },
                             onLetGo: { _ = client.throwPitch(at: SystemClock().now()) },
                             onDrawn: { _ in }, onAccessibleThrow: {})
        }
        .frame(width: 852, height: 393)
    }
}

#Preview("Screen: Pitching, hold and let go (Easy)", traits: .landscapeLeft) {
    KitPitchingScreen(level: .easy, kind: .sizzler)
}

#Preview("Screen: Pitching, draw it (Pro)", traits: .landscapeLeft) {
    KitPitchingScreen(level: .pro, kind: .swirl)
}

#Preview("Screen: Fielding", traits: .landscapeLeft) {
    KitScreen {
        HStack(alignment: .bottom) {
            SpoonBallKit.ThumbStickFace(value: CGPoint(x: 0.7, y: -0.4), isActive: true, tint: KitTint.tomatoes)
            Spacer()
            // As `StickFieldingControls` places it (`SpoonBallActionLayout`): one button, Catch, or Dive (butter)
            // when the run comes up just short.
            HStack(alignment: .bottom, spacing: 40) {
                SpoonBallKit.ActionButton("Dive", systemImage: "figure.fall", tint: SpoonBallKit.Palette.best,
                                          progress: 0.9, window: 0.88...1) {}
                SpoonBallKit.ActionButton("Catch", systemImage: "hand.raised.fill", tint: KitTint.tomatoes,
                                          progress: 0.9, window: 0.88...1) {}
            }
            .padding(SpoonBallActionLayout.margin - 12)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

#Preview("Screen: Fielding, throw", traits: .landscapeLeft) {
    KitScreen {
        HStack(alignment: .bottom) {
            SpoonBallKit.HintPill(text: "Throw it!", systemImage: "baseball.fill")
            Spacer()
            SpoonBallKit.BasePicker(bases: [.init(.first, look: .live), .init(.second, look: .best),
                                            .init(.third, look: .empty), .init(.home, look: .live)],
                                    tint: KitTint.tomatoes, onPick: { _ in })
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

#Preview("Screen: Running", traits: .landscapeLeft) {
    KitScreen {
        // As `RunnerPad` places them with the ball in play (`SpoonBallActionLayout`): the picker under the left
        // thumb (a runner waiting on the bag, with its badge), the hint over Run and Back under the right.
        HStack(alignment: .bottom) {
            SpoonBallKit.BasePicker(bases: [.init(.home, look: .live, title: "Bat", badge: "figure.run"),
                                            .init(.first, look: .selected, badge: "hourglass"),
                                            .init(.second, look: .empty), .init(.third, look: .empty)],
                                    centre: SpoonBallKit.BasePicker.Centre("All", isSelected: false),
                                    tint: KitTint.basils, buttonSide: SpoonBallActionLayout.runnerBase,
                                    onPick: { _ in }, showsBest: false)
                .padding(.bottom, SpoonBallActionLayout.pickerBottom - 10)
            Spacer()
            VStack(alignment: .trailing, spacing: SpoonBallActionLayout.hintGap) {
                SpoonBallKit.HintPill(text: "Wait at 1st for the catch", systemImage: "eye.fill", tint: KitTint.basils,
                                      lines: 2)
                    .frame(width: SpoonBallActionLayout.primarySide + SpoonBallActionLayout.runGap
                                + SpoonBallActionLayout.backSide,
                           height: SpoonBallActionLayout.hintHeight, alignment: .trailing)
                HStack(alignment: .bottom, spacing: SpoonBallActionLayout.runGap) {
                    SpoonBallKit.ActionButton("Back", systemImage: "arrow.left", emphasis: .secondary,
                                              tint: KitTint.basils, size: SpoonBallActionLayout.backSide) {}
                        .disabled(true)
                        .padding(.bottom, SpoonBallActionLayout.backLift)
                    SpoonBallKit.ActionButton("Run", systemImage: "arrow.right", tint: KitTint.basils,
                                              spoken: "Runner on 1st: run to 2nd") {}
                }
            }
            .padding(.trailing, SpoonBallActionLayout.runMargin - 12)
            .padding(.bottom, SpoonBallActionLayout.runMargin - 10)
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}
#endif
