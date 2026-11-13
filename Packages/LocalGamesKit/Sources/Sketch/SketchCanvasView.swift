#if os(iOS)
import SwiftUI
import GameCore
import AppUI

/// The drawer's paper and one-finger drawing gesture. The line under the finger lives here, in this view's own
/// state, and is drawn on a layer of its own: a touch moving redraws only that line, never the finished strokes
/// under it and never the rest of the screen (the parent keeps the pad in a plain class and is told only when a
/// line starts and ends).
struct SketchDrawingSurface: View {
    /// Finished strokes on the page (without the line under the finger).
    let strokes: [SketchStroke]
    /// The tool for the next line (the eraser is `.eraser`).
    let ink: SketchInk
    let brush: SketchBrush
    let canDraw: Bool
    /// A line starts here; false when the page can't take one (no ink, not drawing any more).
    let onBegin: (SketchPoint) -> Bool
    let onMove: (SketchPoint) -> Void
    let onEnd: () -> Void

    @State private var side: CGFloat = 1
    @State private var drawing = false
    /// The line under the finger, as fractions of the side.
    @State private var live: [CGPoint] = []

    var body: some View {
        let points = live
        let ink = ink, brush = brush
        SketchSheet {
            ZStack {
                SketchInkLayer(strokes: strokes).equatable()
                Canvas { context, size in
                    SketchInkLayer.drawLive(points, ink: ink, brush: brush, in: &context, side: min(size.width, size.height))
                }
                .allowsHitTesting(false)
            }
        }
        .onGeometryChange(for: CGFloat.self) { min($0.size.width, $0.size.height) } action: { side = max(1, $0) }
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    let x = min(max(value.location.x / side, 0), 1), y = min(max(value.location.y / side, 0), 1)
                    let point = SketchCanvas.quantise(x: x, y: y)
                    if drawing {
                        // Skip sub-point jitter; the pad thins the points it sends on its own.
                        if let last = live.last, abs(last.x - x) * side < 0.5, abs(last.y - y) * side < 0.5 { return }
                        live.append(CGPoint(x: x, y: y))
                        onMove(point)
                    } else if onBegin(point) {
                        drawing = true
                        live = [CGPoint(x: x, y: y)]
                    }
                }
                .onEnded { _ in
                    guard drawing else { return }
                    drawing = false
                    // The finished line moves to the parent's page in this same update, so it never blinks.
                    live = []
                    onEnd()
                },
            isEnabled: canDraw || drawing)
    }
}

// MARK: - Toolbar

/// The drawer's tray: felt-tip colours and the eraser on a strip of paper (so every colour reads in dark mode
/// too), three nib sizes, the ink left, undo, clear and "show the word". Opaque crockery, never glass.
struct SketchToolbar: View {
    @Binding var ink: SketchInk
    @Binding var brush: SketchBrush
    @Binding var erasing: Bool
    let inkLeft: Int
    let canUndo: Bool
    let onUndo: () -> Void
    let onClear: () -> Void
    let onGiveUp: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: AppTheme.Spacing.xs) {
            palette
            HStack(spacing: AppTheme.Spacing.xs) {
                nibs
                inkMeter
                Spacer(minLength: 0)
                SketchIconButton(systemImage: "arrow.uturn.backward", label: "Undo", action: onUndo)
                    .disabled(!canUndo)
                SketchIconButton(systemImage: "trash", label: "Clear the page", action: onClear)
                    .disabled(!canUndo)
                SketchIconButton(systemImage: "eye", label: "Give up and show the word", action: onGiveUp)
            }
        }
        .sensoryFeedback(.selection, trigger: ink)
        .sensoryFeedback(.selection, trigger: brush)
        .sensoryFeedback(.selection, trigger: erasing)
    }

    /// The colours and the eraser on a paper strip.
    private var palette: some View {
        HStack(spacing: 0) {
            ForEach(SketchInk.colours, id: \.self) { colour in
                let selected = !erasing && ink == colour
                Button {
                    ink = colour
                    erasing = false
                } label: {
                    Circle()
                        .fill(colour.color)
                        .glazeFinish(Circle())
                        .overlay { Circle().strokeBorder(KitchenPalette.contact.color.opacity(0.22), lineWidth: 1) }
                        .frame(width: 26, height: 26)
                        .shadow(color: AppTheme.Shadow.warm.opacity(selected ? 0.32 : 0.18), radius: selected ? 3 : 1.5,
                                y: selected ? 3 : 1)
                        .padding(3)
                        .overlay {
                            if selected {
                                Circle().strokeBorder(AppTheme.Ink.onFill, lineWidth: AppTheme.Stroke.selected)
                            }
                        }
                        .offset(y: selected && !reduceMotion ? -2 : 0)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(Text(colour.name))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Button {
                erasing = true
            } label: {
                Image(systemName: erasing ? "eraser.fill" : "eraser")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AppTheme.Ink.onFill)
                    .frame(width: 32, height: 32)
                    .overlay {
                        if erasing {
                            Circle().strokeBorder(AppTheme.Ink.onFill, lineWidth: AppTheme.Stroke.selected)
                        }
                    }
                    .contentTransition(.symbolEffect(.replace))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.pressable)
            .accessibilityLabel(Text("Eraser"))
            .accessibilityAddTraits(erasing ? .isSelected : [])
        }
        .padding(.horizontal, AppTheme.Spacing.xxs)
        .background(SketchLook.paper.color, in: .rect(cornerRadius: AppTheme.Radius.small, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.small, style: .continuous)
                .strokeBorder(KitchenPalette.contact.color.opacity(0.14), lineWidth: AppTheme.Stroke.hairline)
        }
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: ink)
        .animation(AppTheme.Motion.resolved(AppTheme.Motion.hop, reduceMotion: reduceMotion), value: erasing)
    }

    /// Three nib sizes on a paper capsule, each showing its dot in the current colour.
    private var nibs: some View {
        HStack(spacing: 0) {
            ForEach(SketchBrush.allCases, id: \.self) { nib in
                let selected = brush == nib
                let dot = 6 + CGFloat(nib.rawValue) * 6
                Button {
                    brush = nib
                } label: {
                    Circle()
                        .fill(erasing ? AppTheme.Ink.tertiary : ink.color)
                        .frame(width: dot, height: dot)
                        .frame(width: 40, height: 40)
                        .background(selected ? KitchenPalette.woodRaw.color.opacity(0.45) : .clear, in: .circle)
                        .contentShape(.circle)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(Text("\(nib.name) nib"))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 2)
        .background(SketchLook.paper.color, in: .capsule)
        .overlay { Capsule().strokeBorder(KitchenPalette.contact.color.opacity(0.14), lineWidth: AppTheme.Stroke.hairline) }
        .animation(AppTheme.Motion.state, value: brush)
    }

    @ViewBuilder
    private var inkMeter: some View {
        if inkLeft < 60 {
            VStack(spacing: 3) {
                Capsule()
                    .fill(AppTheme.Surface.oat)
                    .frame(width: 34, height: 6)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(inkLeft < 15 ? AppTheme.Accent.tomato : AppTheme.Accent.terracotta)
                            .frame(width: 34 * CGFloat(inkLeft) / 100, height: 6)
                    }
                Text(inkLeft == 0 ? "No ink" : "Ink")
                    .font(.caption2.weight(.bold))
                    .fontDesign(.rounded)
                    .foregroundStyle(inkLeft < 15 ? AppTheme.Accent.tomato : AppTheme.Ink.secondary)
            }
            .animation(AppTheme.Motion.state, value: inkLeft)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(inkLeft == 0 ? "Out of ink. Undo or clear to keep drawing." : "\(inkLeft) percent ink left"))
        }
    }
}

/// A round oat button with an ink symbol, 44 pt (undo, clear, show the word).
struct SketchIconButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isEnabled ? AppTheme.Ink.primary : AppTheme.Ink.tertiary)
                .frame(width: 44, height: 44)
                .background(AppTheme.Surface.oat, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text(label))
    }
}
#endif
