#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

/// A tiny person drawn from the side for a flat game (Splat Pack): every frame of `TinyPortrait.sprites`, going to the
/// viewer's right, and the same shapes in plain white for a flash.
public struct TinySpriteSheet {
    /// By `TinyPortrait.Frame`.
    public let frames: [Image]
    public let flashes: [Image]
    /// The colours of the arm that the game draws itself.
    public let sleeve: Color
    public let sleeveShade: Color
    public let forearm: Color
    public let hand: Color

    /// `look` in `kit`, drawn off the main thread, `scale` pixels to the figure's unit.
    @MainActor
    public static func make(_ look: AvatarLook, kit: TinyPersonKit, scale: Float) async -> TinySpriteSheet {
        let colours = kit.colours(look, inScene: false), mark = kit.mark
        let pictures = await Task.detached(priority: .userInitiated) {
            let frames = TinyPortrait.sprites(look, colours, mark: mark, scale: scale)
            return (frames, frames.map(\.white))
        }.value
        func images(_ pictures: [TinyPortrait.Picture]) -> [Image] {
            pictures.compactMap { AvatarPictures.image($0).map { Image(decorative: $0, scale: 1) } }
        }
        func colour(_ s: TinyPerson.Swatch, _ light: Float = 1) -> Color {
            let c = colours[s] * light
            return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
        }
        return TinySpriteSheet(frames: images(pictures.0), flashes: images(pictures.1), sleeve: colour(.shirt),
                               sleeveShade: colour(.shirt, 0.68), forearm: colour(look.undershirt > 0 ? .under : .skin), hand: colour(.skin))
    }
}
#endif
