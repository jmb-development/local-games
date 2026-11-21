#if os(iOS)
import SwiftUI

/// An extra button a game puts in the in-game "..." menu (landscape games), such as Spoon Ball's test-build
/// "Felt weird" mark. Declared from inside the game's view with `.gameMenuItems(_:)`; two items are the same while
/// their id and title are (the action is not compared).
public struct GameMenuItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let systemImage: String
    public let action: @MainActor @Sendable () -> Void

    public init(id: String, title: String, systemImage: String, action: @escaping @MainActor @Sendable () -> Void) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    public static func == (a: GameMenuItem, b: GameMenuItem) -> Bool { a.id == b.id && a.title == b.title }
}

/// The game's extra menu items, gathered by the game container.
public struct GameMenuItemsPreferenceKey: PreferenceKey {
    public static let defaultValue: [GameMenuItem] = []
    public static func reduce(value: inout [GameMenuItem], nextValue: () -> [GameMenuItem]) {
        value += nextValue()
    }
}

public extension View {
    /// Adds `items` to the in-game "..." menu (after How to play and the game's choices).
    func gameMenuItems(_ items: [GameMenuItem]) -> some View {
        preference(key: GameMenuItemsPreferenceKey.self, value: items)
    }
}
#endif
