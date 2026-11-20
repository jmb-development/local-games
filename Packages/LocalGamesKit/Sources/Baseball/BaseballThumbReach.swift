#if os(iOS)
import SwiftUI
import AppUI

extension View {
    /// For a corner control laid over a full-screen controls layer (the aim pad, the Swing, Catch and Run discs):
    /// fills the layer, puts the control in `alignment`'s corner and, on a big screen (an iPad), moves it in from
    /// the side and up off the bottom where thumbs reach holding the iPad by its sides (`ThumbReach`). Only the
    /// control moves: the touch surfaces under it keep the whole screen. On a phone the insets are zero, so the
    /// control sits exactly where the overlay's alignment put it before.
    func spoonBallThumbReach(_ alignment: Alignment) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .thumbReach()
    }
}
#endif
