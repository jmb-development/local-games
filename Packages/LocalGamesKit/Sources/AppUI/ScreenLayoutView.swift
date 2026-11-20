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

public extension View {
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
