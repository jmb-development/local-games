import GameCore
import AppUI

extension HoldEm: GameUI {
    #if os(iOS)
    @MainActor public static func makeView(_ context: GameViewContext<HoldEm>) -> some View {
        HoldEmTableView(context: context)
    }
    #endif
}
