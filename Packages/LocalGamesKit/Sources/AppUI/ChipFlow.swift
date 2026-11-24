import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Rows of chips, left to right, starting a new row when the next chip would not fit. The arithmetic behind
/// `ChipFlow`, kept apart from SwiftUI so it can be tested anywhere.
public enum ChipRows {
    /// Where each chip goes (top-left corners) and the size of the whole block. `sizes` are the chips' natural
    /// sizes; `fitted` gives a chip wider than the row its size when offered the row's width. Rows are as tall as
    /// their tallest chip.
    public static func arrange(sizes: [CGSize], width: CGFloat, spacing: CGFloat, lineSpacing: CGFloat,
                               fitted: (Int) -> CGSize = { _ in .zero }) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for (i, natural) in sizes.enumerated() {
            var size = natural
            if size.width > width {
                size = fitted(i)
                size.width = min(size.width, width)
            }
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: y + rowHeight))
    }
}

#if os(iOS)
import SwiftUI

/// Lays chips out left to right, starting a new row when the next one would not fit (a chip wider than the row
/// gets the row's width). Rows are as tall as their tallest chip.
public struct ChipFlow: Layout {
    public var spacing: CGFloat
    public var lineSpacing: CGFloat

    public init(spacing: CGFloat, lineSpacing: CGFloat) {
        self.spacing = spacing
        self.lineSpacing = lineSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The width the rows were measured for (the bounds can be a rounding step narrower than the widest row).
        let frames = arrange(width: proposal.width ?? bounds.width, subviews: subviews).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        ChipRows.arrange(sizes: subviews.map { $0.sizeThatFits(.unspecified) }, width: width, spacing: spacing,
                         lineSpacing: lineSpacing) { i in
            subviews[i].sizeThatFits(ProposedViewSize(width: width, height: nil))
        }
    }
}
#endif
