import Foundation
import AppUI

/// Sizes for the Sketch screen on big screens (iPad), kept out of the SwiftUI files so they are tested on Linux.
///
/// The drawing itself never depends on these: every point is a fraction of a square page (`SketchCanvas`) and every
/// brush width a fraction of its side (`SketchBrush.width`), and the page is always drawn square
/// (`.aspectRatio(1, contentMode: .fit)`), so a drawing made on an iPad looks the same on an iPhone and back. These
/// only decide how big that square is on the screen. Every value here is the phone's own below iPad sizes.
public enum SketchLayout {
    /// The widest the table's stage gets, side gutters included. The page is square and fits the stage, so this caps
    /// the paper at about 790 pt: on an upright 13-inch iPad (1032 pt wide) the paper fills most of the width instead
    /// of sitting in a phone-sized 528 pt column with wood all round, and kids get room to draw. Phones (440 pt at
    /// most) never reach it, and a squarer or shorter frame (1032 × 1032, a landscape 11-inch's 820 × 820) is limited
    /// by its height first, since the page fits the space left above the tray.
    public static let stageMaxWidth: Double = 820

    /// The finished drawing's side at the reveal on a phone (and in any narrow window).
    public static let phoneRevealPaper: Double = 250

    /// The largest the finished drawing gets at the reveal on a big screen.
    public static let maxRevealPaper: Double = 420

    /// The finished drawing's side at the reveal, for a table area of `tableWidth` × `tableHeight` points.
    ///
    /// A phone's table (440 pt wide at most), and a narrow Split View or Stage Manager window, keep the phone's
    /// 250 pt. A table at least 600 pt wide (an iPad) shows the drawing at 40 % of the table's height, between
    /// 250 and 420 pt, so it is not a postage stamp on a 13-inch screen yet the word, the drawing and a few
    /// scorers still fit on a squarer frame (the reveal scrolls when eight players' points don't).
    public static func revealPaperSide(tableWidth: Double, tableHeight: Double) -> Double {
        guard tableWidth >= ScreenLayout.bigShortSide, tableHeight > 0 else { return phoneRevealPaper }
        return min(maxRevealPaper, max(phoneRevealPaper, (tableHeight * 0.4).rounded()))
    }
}
