#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

/// An `AvatarLook` as a round picture on a disc of the player's colour: the head and shoulders of the very person who plays
/// for them in the games (`TinyPortrait`). A picture takes a few hundredths of a second to draw, so it is drawn off the main
/// thread and kept (`AvatarPictures`); until it is there the disc stands empty, and a changed look keeps the old picture
/// until the new one is ready.
public struct AvatarPortrait: View {
    public let look: AvatarLook
    /// Palette index of the disc behind the character (the player's color).
    public let colorIndex: Int
    /// Drawn finer, for a portrait more than about 70 points across.
    public let isLarge: Bool
    @State private var picture: CGImage?

    public init(look: AvatarLook, colorIndex: Int, isLarge: Bool = false) {
        self.look = look
        self.colorIndex = colorIndex
        self.isLarge = isLarge
    }

    public var body: some View {
        let key = AvatarPictures.key(look, isLarge: isLarge)
        let disc = PlayerPalette.colors[PlayerTint.wrappedIndex(colorIndex)]
        let colour = Color(red: disc.r, green: disc.g, blue: disc.b)
        Circle()
            .fill(LinearGradient(colors: [colour.mix(with: .white, by: 0.18), colour, colour.mix(with: .black, by: 0.16)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay {
                if let picture = AvatarPictures.kept(key) ?? picture {
                    Image(decorative: picture, scale: 1)
                        .resizable()
                        .interpolation(.high)
                }
            }
            .clipShape(.circle)
            .overlay {
                // A thin bright rim makes the disc read as a glossy token.
                GeometryReader { space in
                    Circle().strokeBorder(.white.opacity(0.35), lineWidth: max(1, space.size.width * 0.025))
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .task(id: key) {
                if let made = await AvatarPictures.picture(look, isLarge: isLarge), !Task.isCancelled { picture = made }
            }
            .accessibilityHidden(true)
    }
}

/// The portraits drawn so far, the most recent ones kept.
@MainActor
public enum AvatarPictures {
    private static let pictures: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 40 << 20
        return cache
    }()
    private static var drawing: [String: Task<TinyPortrait.Picture, Never>] = [:]
    /// How many are drawn at once, and those waiting for their turn: a tap in the avatar maker changes every option's
    /// picture, and the person on the turntable has to come first.
    private static let atOnce = 2
    private static var busy = 0
    private static var waiting: [CheckedContinuation<Void, Never>] = []

    nonisolated static func key(_ look: AvatarLook, isLarge: Bool) -> String { TinyPortrait.key(look) + (isLarge ? "-large" : "") }

    static func kept(_ key: String) -> CGImage? { pictures.object(forKey: key as NSString) }

    /// Draws `look`'s picture at once if it hasn't been, for a view that is about to be made into an image and can't wait.
    public static func draw(_ look: AvatarLook) {
        let key = key(look, isLarge: false)
        guard kept(key) == nil else { return }
        keep(TinyPortrait.picture(look, colours(look), size: 192), key)
    }

    private static func colours(_ look: AvatarLook) -> TinyPaint.Colours { .person(look, paint: AvatarPalettes.shirt(look.shirt)) }

    @discardableResult
    private static func keep(_ picture: TinyPortrait.Picture, _ key: String) -> CGImage? {
        guard let made = image(picture) else { return nil }
        pictures.setObject(made, forKey: key as NSString, cost: picture.rgba.count)
        return made
    }

    /// `look`'s picture, drawn soon if it hasn't been; nil when the view that asked went away meanwhile. Asked for twice at
    /// once, it is drawn once.
    static func picture(_ look: AvatarLook, isLarge: Bool) async -> CGImage? {
        let key = key(look, isLarge: isLarge)
        if let hit = kept(key) { return hit }
        let takesTurn = drawing[key] == nil
        if takesTurn {
            if busy < atOnce { busy += 1 } else { await withCheckedContinuation { waiting.append($0) } }
        }
        defer {
            // The turn goes to whoever asked last: the screen has changed since the others did.
            if takesTurn { if let next = waiting.popLast() { next.resume() } else { busy -= 1 } }
        }
        if let hit = kept(key) { return hit }
        if Task.isCancelled { return nil }
        let colours = colours(look), size = isLarge ? 288 : 192
        let task = drawing[key] ?? Task.detached(priority: .userInitiated) { TinyPortrait.picture(look, colours, size: size) }
        drawing[key] = task
        let drawn = await task.value
        drawing[key] = nil
        return kept(key) ?? keep(drawn, key)
    }

    /// `picture` for the screen.
    public static func image(_ picture: TinyPortrait.Picture) -> CGImage? {
        var bytes = picture.rgba
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return bytes.withUnsafeMutableBytes { pixels in
            CGContext(data: pixels.baseAddress, width: picture.width, height: picture.height, bitsPerComponent: 8,
                      bytesPerRow: picture.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }
}
#endif
