#if os(iOS)
import RealityKit
import SwiftUI
import UIKit
import AppUI

/// Words and numbers in the scene: the die's faces, "+3" over someone's head.
@MainActor
enum StageText {
    private static var cards: [String: ModelEntity] = [:]

    /// `text` in white on a clear ground, square, for a decal to tint.
    static func decal(_ text: String) -> TextureResource? {
        KitchenTextures.cached("text-\(text)") { ctx, s in
            let base = UIFont.systemFont(ofSize: s * 0.72, weight: .heavy)
            let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: s * 0.72) } ?? base
            let drawn = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white])
            let size = drawn.size()
            // Text draws from the top down; this context runs from the bottom up.
            ctx.translateBy(x: 0, y: s)
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            drawn.draw(at: CGPoint(x: (s - size.width) / 2, y: (s - size.height) / 2))
            UIGraphicsPopContext()
        }
    }

    /// `text` in `colour` with a cream edge, `height` tall and facing the camera. Nil if it can't be drawn.
    static func card(_ text: String, colour: HexColor, height: Float) -> ModelEntity? {
        let key = "\(text)-\(colour.rgb)-\(height)"
        if let hit = cards[key] { return hit.clone(recursive: true) }
        let words = Text(text).font(.system(size: 60, weight: .heavy, design: .rounded)).lineLimit(1).fixedSize()
        let content = ZStack {
            // A cream edge all round, so it reads over anything.
            ForEach(0..<12, id: \.self) { k in
                let a = Double(k) / 12 * 2 * .pi
                words.foregroundStyle(KitchenPalette.chalk.color).offset(x: cos(a) * 5, y: sin(a) * 5)
            }
            words.foregroundStyle(colour.color)
        }
        .padding(8)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage, let texture = KitchenTextures.texture(image) else { return nil }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        let width = height * Float(image.width) / Float(max(image.height, 1))
        let card = ModelEntity(mesh: .generatePlane(width: width, height: height), materials: [material])
        card.name = "words"
        card.facesCamera()
        card.components.set(DynamicLightShadowComponent(castsShadow: false))
        cards[key] = card
        return card.clone(recursive: true)
    }
}
#endif
