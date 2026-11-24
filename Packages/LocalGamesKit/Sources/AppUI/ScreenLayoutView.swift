#if os(iOS)
import SwiftUI
import UIKit

public extension DeviceKind {
    /// The device the app runs on (an iPhone app running on a Mac counts as a phone).
    @MainActor static var current: DeviceKind {
        UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
    }
}

private struct ReadableColumn: ViewModifier {
    let maxWidth: Double
    let alignment: Alignment

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity, alignment: alignment)
    }
}

private struct ThumbReachPadding: ViewModifier {
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, ThumbReach.sideInset(width: size.width, height: size.height))
            .padding(.bottom, ThumbReach.bottomInset(width: size.width, height: size.height))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }
}

/// A shell sheet's size: the given detents on a phone (a bottom sheet), a page sheet on an iPad. On an iPad,
/// detents laid the content out for a taller sheet than the one drawn, so a pinned bottom bar (Start, Host)
/// floated about 150 pt above the sheet's bottom, over the rows, and the list ran on under the sheet's edge. A
/// page sheet (rather than the smaller form sheet, 580 x 660 on a 13-inch) shows a whole list like the difficulty
/// choices without scrolling.
private struct ShellSheetSizing: ViewModifier {
    let detents: Set<PresentationDetent>

    func body(content: Content) -> some View {
        if DeviceKind.current == .pad {
            content.presentationSizing(.page)
        } else {
            content.presentationDetents(detents)
        }
    }
}

public extension View {
    /// Sizes a shell sheet: `detents` on a phone, a page sheet on an iPad (see `ShellSheetSizing`).
    func shellSheetSizing(_ detents: Set<PresentationDetent> = [.large]) -> some View {
        modifier(ShellSheetSizing(detents: detents))
    }

    /// Keeps this content in a centred column no wider than `maxWidth` (`ScreenLayout.readableWidth` by default),
    /// so a phone-shaped screen does not stretch across an iPad. Has no effect on a phone, which is narrower.
    func readableColumn(maxWidth: Double = ScreenLayout.readableWidth, alignment: Alignment = .center) -> some View {
        modifier(ReadableColumn(maxWidth: maxWidth, alignment: alignment))
    }

    /// For a full-screen layer of touch controls: on a big screen (an iPad), moves the whole layer in from the side
    /// edges and up from the bottom, where the thumbs reach while holding the iPad by its sides
    /// (`ThumbReach`). No change on a phone.
    func thumbReach() -> some View {
        modifier(ThumbReachPadding())
    }
}
#endif
