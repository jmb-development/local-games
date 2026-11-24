#if os(iOS)
import Foundation
import GameCore
import RealityKit
import RealtimeKit
import SwiftUI
import UIKit

/// A person figure's one material: the figure's atlas (`ToyFigure.Atlas`) painted for its palette and look (the
/// colour cells on the left, the face on the right, drawn by the portrait's own painter,
/// `AvatarPainter.paintFigureFace`), with the cells' roughness and clearcoat (the face square lacquered like the
/// skin). One small texture a figure, made once for each distinct look and palette and then shared by every
/// figure that looks the same; the roughness and clearcoat textures are shared by every person.
@MainActor
public enum ToyFigureFace {
    private static var materials: [String: any RealityKit.Material] = [:]
    private static var values: [String: TextureResource] = [:]

    /// The face square's side in pixels for the graphics tier: the atlas is twice as wide. A deep fielder's head
    /// is a few points across and the batter's, in the closest shot, about 60 points: 128 covers that on the
    /// standard tier (mipmapped below it), 256 on the high one.
    static var side: Int {
        switch GraphicsSettings.profile.tier {
        case .low: return 64
        case .standard: return 128
        case .high: return 256
        }
    }

    /// Names the painted face's look in the caches: everything the face square shows.
    static func faceKey(_ look: AvatarLook) -> String {
        "f\(look.head)-\(look.skin)-\(look.eyes)-\(look.mouth)-\(look.hairColor)-\(look.extra)-\(look.brows)-\(look.facialHair)"
    }

    /// The material for a figure in `palette` (already worn by the person: `ToyFigurePalette.person`) with
    /// `look`'s face. Falls back to the palette's plain toy paint if the texture cannot be made.
    public static func material(_ palette: ToyFigurePalette, look: AvatarLook) -> any RealityKit.Material {
        let key = "person-\(palette.key)-\(faceKey(look))-\(side)"
        if let hit = materials[key] { return hit }
        guard let image = atlas(palette, look: look, side: side),
              let texture = try? TextureResource(image: image, withName: key, options: .init(semantic: .color))
        else { return KitchenMaterial.toyPaint(palette.paint) }
        let material = KitchenMaterial.palette(texture,
                                               roughness: cellValues("rough", ToyFigurePalette.personRoughness),
                                               clearcoat: cellValues("coat", ToyFigurePalette.personClearcoat),
                                               key: key)
        materials[key] = material
        return material
    }

    /// The atlas as an image, `side` tall and twice as wide: the cells, then the face square in the skin with the
    /// face painted on it.
    static func atlas(_ palette: ToyFigurePalette, look: AvatarLook, side: Int) -> CGImage? {
        let colours = palette.atlasColours
        let skin = palette.skin.color
        let canvas = Canvas { ctx, size in
            let half = size.width / 2
            let cw = half / CGFloat(ToyFigure.Atlas.columns), ch = size.height / CGFloat(ToyFigure.Atlas.rows)
            for (i, colour) in colours.enumerated() {
                let col = i % ToyFigure.Atlas.columns, row = i / ToyFigure.Atlas.columns
                ctx.fill(Path(CGRect(x: CGFloat(col) * cw, y: CGFloat(row) * ch, width: cw, height: ch)),
                         with: .color(colour.color))
            }
            let square = CGRect(x: half, y: 0, width: half, height: size.height)
            ctx.fill(Path(square), with: .color(skin))
            var face = ctx
            face.clip(to: Path(square))
            AvatarPainter.paintFigureFace(&face, look: look, origin: square.origin, side: square.height)
        }
        .frame(width: CGFloat(side * 2), height: CGFloat(side))
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 1
        renderer.isOpaque = true
        return renderer.cgImage
    }

    /// A raw (linear) texture of one value a cell, the face square holding the skin's: a person's roughness or
    /// clearcoat. Small (each cell four pixels square), so sampling a cell's middle or anywhere in the face is
    /// exact.
    private static func cellValues(_ name: String, _ value: (ToyFigure.Swatch) -> Float) -> TextureResource? {
        if let hit = values[name] { return hit }
        let cell = 4, cols = ToyFigure.Atlas.columns, rows = ToyFigure.Atlas.rows
        let w = cell * cols * 2, h = cell * rows
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let swatch: ToyFigure.Swatch = x >= w / 2 ? .skin
                    : ToyFigure.Swatch(rawValue: (y / cell) * cols + x / cell) ?? .paint
                let v = UInt8(min(max(value(swatch), 0), 1) * 255 + 0.5)
                let i = (y * w + x) * 4
                bytes[i] = v
                bytes[i + 1] = v
                bytes[i + 2] = v
            }
        }
        let space = CGColorSpace(name: CGColorSpace.linearSRGB) ?? CGColorSpaceCreateDeviceRGB()
        let image = bytes.withUnsafeMutableBytes { raw -> CGImage? in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
        guard let image,
              let texture = try? TextureResource(image: image, withName: "toy-person-\(name)",
                                                 options: .init(semantic: .raw))
        else { return nil }
        values[name] = texture
        return texture
    }
}
#endif
