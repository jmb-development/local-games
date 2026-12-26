#if os(iOS)
import SwiftUI
import GameCore
import RealtimeKit

/// The flat portrait, drawn before the tiny people took over the round ones (`AvatarPortrait`): only Splat Pack's fighters
/// still wear it as their heads. It draws an `AvatarLook` as a head-and-shoulders character on a disc of the player's color: a sticker-cute
/// style with soft vinyl-toy shading (lit from the top left, a specular highlight, a contact shadow under the
/// head) so it sits comfortably next to the 3D racing scene. Pure vector drawing in one `Canvas`, so it is cheap
/// at every size from a 24 pt strip badge to a 200 pt editor preview.
public struct FlatAvatarPortrait: View {
    public let look: AvatarLook
    /// Palette index of the disc behind the character (the player's color).
    public let colorIndex: Int
    /// False draws the character without the colored disc (for placing it on other backgrounds).
    public var showsDisc: Bool = true

    public init(look: AvatarLook, colorIndex: Int, showsDisc: Bool = true) {
        self.look = look
        self.colorIndex = colorIndex
        self.showsDisc = showsDisc
    }

    public var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
            AvatarPainter(look: look, disc: PlayerPalette.colors[PlayerTint.wrappedIndex(colorIndex)],
                          showsDisc: showsDisc, side: side, origin: origin).paint(&context)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension AvatarPalettes {
    static var skins: [Color] { skinRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
    static var hairColors: [Color] { hairRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
    static var shirts: [Color] { shirtRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
}

/// The drawing, in unit coordinates (0...1 across the square) scaled by `side`.
struct AvatarPainter {
    typealias RGB = (r: Double, g: Double, b: Double)

    let look: AvatarLook
    let disc: RGB
    let showsDisc: Bool
    let side: CGFloat
    let origin: CGPoint

    static let ink: RGB = (0.17, 0.12, 0.12)

    // MARK: Geometry (unit space)

    /// The head's box for the chosen head shape, in the 3D head's proportions (`ToyFigure.Person.headHalf`), so
    /// each shape reads as itself even under a cap: a round ball, a blocky soft square, a long oval, a broad flat
    /// head.
    var headRect: CGRect {
        let (w, h): (CGFloat, CGFloat) = {
            switch look.head {
            case 1: return (0.52, 0.48)   // soft square
            case 2: return (0.42, 0.58)   // tall
            case 3: return (0.60, 0.44)   // wide
            default: return (0.50, 0.50)  // round
            }
        }()
        return CGRect(x: 0.5 - w / 2, y: 0.47 - h / 2 - 0.02, width: w, height: h)
    }

    func headPath(_ r: CGRect) -> Path {
        look.head == 1 ? Path(roundedRect: u(r), cornerRadius: u(0.12), style: .continuous) : Path(ellipseIn: u(r))
    }

    // MARK: Painting

    func paint(_ ctx: inout GraphicsContext) {
        let disc = Path(ellipseIn: u(CGRect(x: 0, y: 0, width: 1, height: 1)))
        if showsDisc {
            ctx.fill(disc, with: shaded(self.disc, in: CGRect(x: 0, y: 0, width: 1, height: 1), light: 0.18, dark: 0.18))
        }
        var inner = ctx
        if showsDisc { inner.clip(to: disc) }
        // Frame the character a little tighter than its drawing space so the face stays readable at the 24 pt
        // badge size: scale up around a point just below the chin.
        let pivot = up(0.5, 0.66)
        inner.translateBy(x: pivot.x, y: pivot.y)
        inner.scaleBy(x: 1.15, y: 1.15)
        inner.translateBy(x: -pivot.x, y: -pivot.y)

        let head = headRect
        let hair = AvatarPalettes.hairRGB[look.hairColor]
        let skin = AvatarPalettes.skinRGB[look.skin]

        hairBack(&inner, head, hair)
        shoulders(&inner, head)
        neck(&inner, head, skin)
        if look.extra == 4 { headphonesBand(&inner, head) }
        headWithShading(&inner, head, skin)
        face(&inner, head)
        hairFront(&inner, head, hair)
        extras(&inner, head)

        if showsDisc {
            // A thin bright rim makes the disc read as a glossy token.
            ctx.stroke(disc.strokedPath(StrokeStyle(lineWidth: max(1, side * 0.025))).applying(.identity),
                       with: .color(.white.opacity(0.35)))
        }
    }

    private func shoulders(_ ctx: inout GraphicsContext, _ head: CGRect) {
        let top: CGFloat = head.maxY + 0.05
        var p = Path()
        p.move(to: up(0.06, 1.05))
        p.addCurve(to: up(0.5, top), control1: up(0.08, top + 0.02), control2: up(0.26, top))
        p.addCurve(to: up(0.94, 1.05), control1: up(0.74, top), control2: up(0.92, top + 0.02))
        p.closeSubpath()
        let shirt = AvatarPalettes.shirtRGB[look.shirt]
        ctx.fill(p, with: shaded(shirt, in: CGRect(x: 0.06, y: top, width: 0.88, height: 1.05 - top), light: 0.22, dark: 0.22))
        // Collar: a soft V in a darker shade of the shirt.
        var collar = Path()
        collar.move(to: up(0.42, top + 0.005))
        collar.addQuadCurve(to: up(0.58, top + 0.005), control: up(0.5, top + 0.10))
        ctx.stroke(collar, with: .color(color(mix(shirt, (0, 0, 0), 0.25))), style: StrokeStyle(lineWidth: u(0.018), lineCap: .round))
    }

    private func neck(_ ctx: inout GraphicsContext, _ head: CGRect, _ skin: RGB) {
        let r = CGRect(x: 0.44, y: head.maxY - 0.06, width: 0.12, height: 0.13)
        ctx.fill(Path(roundedRect: u(r), cornerRadius: u(0.05)), with: .color(color(mix(skin, (0, 0, 0), 0.14))))
    }

    private func headWithShading(_ ctx: inout GraphicsContext, _ head: CGRect, _ skin: RGB) {
        // Ears first so the head overlaps them.
        let earSize: CGFloat = head.width * 0.22
        for x in [head.minX - earSize * 0.35, head.maxX - earSize * 0.65] {
            let ear = Path(ellipseIn: u(CGRect(x: x, y: head.midY - earSize * 0.5, width: earSize, height: earSize * 1.1)))
            ctx.fill(ear, with: .color(color(mix(skin, (0, 0, 0), 0.08))))
        }
        let path = headPath(head)
        // Contact shadow on the neck and shirt, then the head itself.
        var shadowed = ctx
        shadowed.addFilter(.shadow(color: DesignTokens.shadowWarm.color.opacity(0.28), radius: u(0.03), x: 0, y: u(0.025)))
        shadowed.fill(path, with: shaded(skin, in: head, light: 0.20, dark: 0.16))
        // Specular highlight: the vinyl-toy sheen.
        let hl = CGRect(x: head.minX + head.width * 0.16, y: head.minY + head.height * 0.10,
                        width: head.width * 0.30, height: head.height * 0.18)
        ctx.fill(Path(ellipseIn: u(hl)), with: .linearGradient(
            Gradient(colors: [.white.opacity(0.45), .white.opacity(0)]),
            startPoint: up(hl.midX, hl.minY), endPoint: up(hl.midX, hl.maxY)))
    }

    /// Where the face's features go: the eyes (the viewer's left and right) and their size, the mouth, the cheeks,
    /// the brows, the lower face a beard covers, and a reference size for the small marks. The portrait lays it
    /// out on its head (`layout(_:)`); the 3D figure's texture lays it out on the face square of its atlas
    /// (`ToyFigureFace`), so the icon and the figure are clearly the same person.
    struct FaceLayout {
        var left: CGPoint
        var right: CGPoint
        var eyeR: CGFloat
        var mouth: CGPoint
        var mw: CGFloat
        var lineW: CGFloat
        var cheekY: CGFloat
        var cheekDX: CGFloat
        var cheekR: CGFloat
        var browY: CGFloat
        /// The head's outline (the beard follows it) and the size the freckles are spaced by.
        var outline: Path
        var unit: CGFloat
        /// The 3D face (bolder lines; the glasses are 3D, so not painted).
        var figure = false

        var midX: CGFloat { (left.x + right.x) / 2 }
    }

    /// The portrait's face on head `h`, laid out like the 3D figure's (`ToyFigure.paintedEye`, `face(head:)`):
    /// the eyes a little below the head's middle and the same distance apart on every head, the mouth below them
    /// with room for a nose, all measured from the head's middle, so a tall head has a long chin and a wide one a
    /// broad face round the same features.
    func layout(_ h: CGRect) -> FaceLayout {
        let eyeY = h.midY + Self.eyeDrop
        let dx: CGFloat = 0.095
        return FaceLayout(left: CGPoint(x: h.midX - dx, y: eyeY), right: CGPoint(x: h.midX + dx, y: eyeY),
                          eyeR: 0.0275, mouth: CGPoint(x: h.midX, y: h.midY + Self.mouthDrop),
                          mw: 0.08, lineW: 0.0175, cheekY: h.midY + 0.085,
                          cheekDX: h.width * 0.31, cheekR: 0.0425, browY: eyeY - 0.068,
                          outline: headPath(h), unit: h.width)
    }

    /// How far below the head's middle the eyes and the mouth sit (unit space; the round head is 0.5 across).
    /// The 3D face's (`ToyFigure.paintedEye`, `paintedMouth`) on the portrait's round head (radius 0.25): the
    /// eyes just below the middle, the mouth about half way from there to the chin.
    static let eyeDrop = CGFloat(-ToyFigure.paintedEye.y) * 0.25
    static let mouthDrop = CGFloat(-ToyFigure.paintedMouth) * 0.25

    private func face(_ ctx: inout GraphicsContext, _ h: CGRect) {
        face(&ctx, layout(h))
    }

    /// The eyes, brows, mouth, cheeks, freckles and facial hair, laid out by `f`.
    func face(_ ctx: inout GraphicsContext, _ f: FaceLayout) {
        let ink = color(Self.ink)
        let eyeR = f.eyeR
        let left = f.left, right = f.right, eyeY = f.left.y

        func dot(_ c: CGPoint, _ r: CGFloat) {
            ctx.fill(Path(ellipseIn: u(CGRect(x: c.x - r, y: c.y - r * 1.15, width: r * 2, height: r * 2.3))), with: .color(ink))
            // Catch-light.
            ctx.fill(Path(ellipseIn: u(CGRect(x: c.x - r * 0.15, y: c.y - r * 0.85, width: r * 0.7, height: r * 0.7))),
                     with: .color(.white.opacity(0.9)))
        }
        func arc(_ c: CGPoint, up isUp: Bool) {
            var p = Path()
            p.move(to: up(c.x - eyeR * 1.3, c.y))
            p.addQuadCurve(to: up(c.x + eyeR * 1.3, c.y), control: up(c.x, c.y + (isUp ? -eyeR * 2 : eyeR * 1.4)))
            ctx.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: u(eyeR * (f.figure ? 0.9 : 0.75)), lineCap: .round))
        }

        // Facial hair under everything else on the lower face (the mouth shows over a beard).
        facialHair(&ctx, f)

        switch look.eyes {
        case 1: arc(left, up: true); arc(right, up: true)
        case 2: arc(left, up: false); arc(right, up: false)
        case 3:
            for c in [left, right] {
                let r = eyeR * 1.7
                ctx.fill(Path(ellipseIn: u(CGRect(x: c.x - r, y: c.y - r * 1.1, width: r * 2, height: r * 2.2))), with: .color(.white))
                dot(CGPoint(x: c.x, y: c.y + r * 0.15), eyeR * 0.95)
            }
        case 4: dot(left, eyeR); arc(right, up: true)
        case 6:
            // Dots with two lashes flicking up from each eye's outer corner.
            for (c, out) in [(left, CGFloat(-1)), (right, CGFloat(1))] {
                dot(c, eyeR)
                var lashes = Path()
                for (k, tilt) in [(CGFloat(0), CGFloat(0.55)), (CGFloat(1), CGFloat(0.95))] {
                    let a = CGPoint(x: c.x + out * eyeR * (0.55 + k * 0.3), y: c.y - eyeR * (1.0 - k * 0.35))
                    lashes.move(to: up(a.x, a.y))
                    lashes.addLine(to: up(a.x + out * eyeR * 0.7 * tilt, a.y - eyeR * 0.7 * (1.2 - tilt)))
                }
                ctx.stroke(lashes, with: .color(ink),
                           style: StrokeStyle(lineWidth: u(eyeR * (f.figure ? 0.45 : 0.35)), lineCap: .round))
            }
        case 7:
            // Tall bean eyes, a toy's classic, each with a catch-light.
            for c in [left, right] {
                let w = eyeR * 1.4, hh = eyeR * 3.0
                ctx.fill(Path(roundedRect: u(CGRect(x: c.x - w / 2, y: c.y - hh / 2, width: w, height: hh)),
                              cornerRadius: u(w / 2)), with: .color(ink))
                ctx.fill(Path(ellipseIn: u(CGRect(x: c.x - w * 0.12, y: c.y - hh * 0.36, width: w * 0.42, height: w * 0.42))),
                         with: .color(.white.opacity(0.9)))
            }
        case 8:
            // Focused: the dot with a straight lid across its top, level and steady.
            let skin = color(AvatarPalettes.skinRGB[look.skin])
            for c in [left, right] {
                dot(CGPoint(x: c.x, y: c.y + eyeR * 0.15), eyeR)
                let lid = c.y - eyeR * 0.3
                ctx.fill(Path(u(CGRect(x: c.x - eyeR * 1.3, y: lid - eyeR * 1.4, width: eyeR * 2.6, height: eyeR * 1.4))),
                         with: .color(skin))
                var line = Path()
                line.move(to: up(c.x - eyeR * 1.25, lid))
                line.addLine(to: up(c.x + eyeR * 1.25, lid))
                ctx.stroke(line, with: .color(ink),
                           style: StrokeStyle(lineWidth: u(eyeR * (f.figure ? 0.7 : 0.55)), lineCap: .round))
            }
        case 5:
            let w = min(eyeR * 4.5, (right.x - left.x) * 0.92), hh = eyeR * 2.4
            var shades = Path()
            for c in [left, right] {
                shades.addRoundedRect(in: u(CGRect(x: c.x - w / 2, y: c.y - hh / 2, width: w, height: hh)),
                                      cornerSize: CGSize(width: u(hh * 0.45), height: u(hh * 0.45)))
            }
            ctx.fill(shades, with: .linearGradient(Gradient(colors: [Color(white: 0.25), Color(white: 0.05)]),
                                                   startPoint: up(f.midX, eyeY - hh / 2), endPoint: up(f.midX, eyeY + hh / 2)))
            var bridge = Path()
            bridge.move(to: up(left.x + w / 2, eyeY - hh * 0.15))
            bridge.addLine(to: up(right.x - w / 2, eyeY - hh * 0.15))
            ctx.stroke(bridge, with: .color(Color(white: 0.1)), style: StrokeStyle(lineWidth: u(eyeR * 0.22)))
            ctx.fill(Path(roundedRect: u(CGRect(x: left.x - w * 0.35, y: eyeY - hh * 0.35, width: w * 0.25, height: hh * 0.18)),
                          cornerRadius: u(eyeR * 0.07)), with: .color(.white.opacity(0.5)))
        default: dot(left, eyeR); dot(right, eyeR)
        }

        brows(&ctx, f)

        // A small nose between the eyes and the mouth, a shade of the skin (the figure's is a 3D bump instead).
        if !f.figure {
            let skin = AvatarPalettes.skinRGB[look.skin]
            let ny = eyeY + (f.mouth.y - eyeY) * 0.42, nw = eyeR * 1.4, nh = eyeR * 1.0
            ctx.fill(Path(ellipseIn: u(CGRect(x: f.midX - nw / 2, y: ny - nh / 2, width: nw, height: nh))),
                     with: .color(color(mix(skin, (0, 0, 0), 0.12))))
        }

        // Mouth.
        let mx = f.mouth.x, my = f.mouth.y
        let mw = f.mw
        let lineW = u(f.lineW)
        switch look.mouth {
        case 1:
            var p = Path()
            p.move(to: up(mx - mw, my - mw * 0.2))
            p.addQuadCurve(to: up(mx + mw, my - mw * 0.2), control: up(mx, my + mw * 1.3))
            p.closeSubpath()
            ctx.fill(p, with: .color(Color(red: 0.45, green: 0.12, blue: 0.14)))
            var teeth = Path()
            teeth.move(to: up(mx - mw * 0.82, my - mw * 0.12))
            teeth.addLine(to: up(mx + mw * 0.82, my - mw * 0.12))
            ctx.stroke(teeth, with: .color(.white), style: StrokeStyle(lineWidth: u(mw * 0.3), lineCap: .round))
        case 2:
            let r = mw * 0.42
            ctx.fill(Path(ellipseIn: u(CGRect(x: mx - r, y: my - r * 0.9, width: r * 2, height: r * 2.3))),
                     with: .color(Color(red: 0.45, green: 0.12, blue: 0.14)))
        case 3:
            var p = Path()
            p.move(to: up(mx - mw * 0.8, my + mw * 0.05))
            p.addQuadCurve(to: up(mx + mw * 0.9, my - mw * 0.35), control: up(mx + mw * 0.3, my + mw * 0.55))
            ctx.stroke(p, with: .color(.init(red: 0.3, green: 0.12, blue: 0.12)), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
        case 4:
            var p = Path()
            p.move(to: up(mx - mw * 0.6, my + mw * 0.1))
            p.addLine(to: up(mx + mw * 0.6, my + mw * 0.1))
            ctx.stroke(p, with: .color(.init(red: 0.3, green: 0.12, blue: 0.12)), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
        case 5:
            let r = mw * 0.45
            ctx.fill(Path(ellipseIn: u(CGRect(x: mx - r * 0.2, y: my + mw * 0.15, width: r * 1.6, height: r * 1.7))),
                     with: .color(Color(red: 0.95, green: 0.45, blue: 0.55)))
            fallthrough
        default:
            var p = Path()
            p.move(to: up(mx - mw, my - mw * 0.15))
            p.addQuadCurve(to: up(mx + mw, my - mw * 0.15), control: up(mx, my + mw * 0.9))
            ctx.stroke(p, with: .color(.init(red: 0.3, green: 0.12, blue: 0.12)), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
        }

        // Rosy cheeks on every face (stronger with the Blush extra).
        let cheek = look.extra == 3 ? 0.55 : 0.18
        for x in [f.midX - f.cheekDX, f.midX + f.cheekDX] {
            let r = f.cheekR
            ctx.fill(Path(ellipseIn: u(CGRect(x: x - r, y: f.cheekY - r * 0.6, width: r * 2, height: r * 1.2))),
                     with: .color(Color(red: 0.98, green: 0.45, blue: 0.48).opacity(cheek)))
        }
        if look.extra == 2 { freckles(&ctx, f) }
        if look.extra == 8 { plaster(&ctx, f) }
    }

    /// A sticking plaster across one cheek: a cream strip, a darker pad in its middle and two dots each side.
    private func plaster(_ ctx: inout GraphicsContext, _ f: FaceLayout) {
        var c = ctx
        let centre = up(f.midX - f.cheekDX * 0.95, f.cheekY - f.cheekR * 0.4)
        c.translateBy(x: centre.x, y: centre.y)
        c.rotate(by: .degrees(-24))
        let w = u(f.cheekR * 2.6), h = u(f.cheekR * 0.95)
        c.fill(Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: h * 0.45),
               with: .color(Color(red: 0.96, green: 0.87, blue: 0.72)))
        c.fill(Path(roundedRect: CGRect(x: -w * 0.16, y: -h * 0.34, width: w * 0.32, height: h * 0.68), cornerRadius: h * 0.2),
               with: .color(Color(red: 0.88, green: 0.74, blue: 0.58)))
        for x in [-w * 0.34, w * 0.34] {
            c.fill(Path(ellipseIn: CGRect(x: x - h * 0.07, y: -h * 0.07, width: h * 0.14, height: h * 0.14)),
                   with: .color(Color(red: 0.78, green: 0.62, blue: 0.48)))
        }
    }

    private func freckles(_ ctx: inout GraphicsContext, _ f: FaceLayout) {
        for (dx, dy) in [(-0.30, 0.0), (-0.24, 0.04), (-0.34, 0.05), (0.30, 0.0), (0.24, 0.04), (0.34, 0.05)] {
            let r = f.unit * 0.016
            let c = CGPoint(x: f.midX + f.cheekDX / 0.31 * dx, y: f.cheekY + f.unit * dy)
            ctx.fill(Path(ellipseIn: u(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))),
                     with: .color(Color(red: 0.55, green: 0.32, blue: 0.22).opacity(0.8)))
        }
    }

    /// The brows, in the hair's colour taken toward ink (so fair brows still show): soft arcs, bold bars, or
    /// raised arcs higher and tipped out.
    private func brows(_ ctx: inout GraphicsContext, _ f: FaceLayout) {
        guard look.brows > 0 else { return }
        let tint = color(mix(AvatarPalettes.hairRGB[look.hairColor], Self.ink, 0.35))
        let w = f.eyeR * 1.5
        for (c, side) in [(f.left, CGFloat(-1)), (f.right, CGFloat(1))] {
            let y = f.browY - (look.brows == 3 ? f.eyeR * 0.45 : 0)
            var p = Path()
            switch look.brows {
            case 2:
                p.move(to: up(c.x - w, y + f.eyeR * 0.1))
                p.addLine(to: up(c.x + w, y + f.eyeR * 0.1))
                ctx.stroke(p, with: .color(tint), style: StrokeStyle(lineWidth: u(f.eyeR * 0.75), lineCap: .round))
            case 3:
                p.move(to: up(c.x - w * side, y + f.eyeR * 0.35))
                p.addQuadCurve(to: up(c.x + w * side, y - f.eyeR * 0.1), control: up(c.x, y - f.eyeR * 0.45))
                ctx.stroke(p, with: .color(tint), style: StrokeStyle(lineWidth: u(f.eyeR * 0.45), lineCap: .round))
            default:
                p.move(to: up(c.x - w, y + f.eyeR * 0.25))
                p.addQuadCurve(to: up(c.x + w, y + f.eyeR * 0.25), control: up(c.x, y - f.eyeR * 0.35))
                ctx.stroke(p, with: .color(tint), style: StrokeStyle(lineWidth: u(f.eyeR * 0.45), lineCap: .round))
            }
        }
    }

    /// Stubble (a faint shadow over the lower face), a moustache over the mouth, or a beard round the jaw, in the
    /// hair's colour.
    private func facialHair(_ ctx: inout GraphicsContext, _ f: FaceLayout) {
        guard look.facialHair > 0 else { return }
        let hair = AvatarPalettes.hairRGB[look.hairColor]
        let mx = f.mouth.x, my = f.mouth.y, mw = f.mw
        switch look.facialHair {
        case 1, 3:
            var jaw = ctx
            jaw.clip(to: f.outline)
            // Below the cheeks: from just under the cheeks' middle down off the chin.
            let top = f.cheekY + f.cheekR * 0.5
            jaw.clip(to: Path(u(CGRect(x: -2, y: top, width: 5, height: 5))))
            if look.facialHair == 1 {
                jaw.fill(f.outline, with: .color(color(hair).opacity(0.3)))
            } else {
                jaw.fill(f.outline, with: .color(color(mix(hair, Self.ink, 0.1))))
                // Keep the lips clear: a skin-toned gap round the mouth.
                let gap = CGRect(x: mx - mw * 1.1, y: my - mw * 0.45, width: mw * 2.2, height: mw * 0.95)
                ctx.fill(Path(ellipseIn: u(gap)), with: .color(color(AvatarPalettes.skinRGB[look.skin])))
            }
        case 4:
            // A goatee: a rounded tuft on the chin and a thin line from it up to the lip.
            let tint = color(mix(hair, Self.ink, 0.1))
            ctx.fill(Path(roundedRect: u(CGRect(x: mx - mw * 0.42, y: my + mw * 0.45, width: mw * 0.84, height: mw * 0.75)),
                          cornerRadius: u(mw * 0.36)), with: .color(tint))
            var line = Path()
            line.move(to: up(mx, my + mw * 0.2))
            line.addLine(to: up(mx, my + mw * 0.55))
            ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: u(mw * 0.22), lineCap: .round))
        default:
            var p = Path()
            for s in [CGFloat(-1), 1] {
                p.addEllipse(in: u(CGRect(x: mx + s * mw * 0.5 - mw * 0.55, y: my - mw * 0.75, width: mw * 1.1,
                                          height: mw * 0.5)))
            }
            ctx.fill(p, with: .color(color(mix(hair, Self.ink, 0.1))))
        }
    }

    // MARK: Hair

    /// Hair behind the head and shoulders: long hair's fall (shorter for a bob), a ponytail out to one side, big
    /// curls' round mass, a low bun.
    private func hairBack(_ ctx: inout GraphicsContext, _ h: CGRect, _ hair: RGB) {
        let cut = look.cutIndex
        switch (look.hair, cut) {
        case (3, 0), (3, 3):
            let deep: CGFloat = cut == 3 ? 0.78 : 1.05
            let r = CGRect(x: h.minX - h.width * 0.08, y: h.minY + h.height * 0.05, width: h.width * 1.16,
                           height: h.height * deep)
            ctx.fill(Path(roundedRect: u(r), cornerRadius: u(h.width * (cut == 3 ? 0.3 : 0.4)), style: .continuous),
                     with: shaded(hair, in: r, light: 0.15, dark: 0.25))
        case (3, 1):
            // A ponytail swinging out from behind to the viewer's right.
            var p = Path()
            p.move(to: up(h.maxX - h.width * 0.1, h.minY + h.height * 0.25))
            p.addQuadCurve(to: up(h.maxX + h.width * 0.12, h.maxY + h.height * 0.05),
                           control: up(h.maxX + h.width * 0.28, h.minY + h.height * 0.35))
            p.addQuadCurve(to: up(h.maxX - h.width * 0.04, h.minY + h.height * 0.45),
                           control: up(h.maxX + h.width * 0.02, h.midY + h.height * 0.2))
            p.closeSubpath()
            ctx.fill(p, with: shaded(hair, in: h, light: 0.2, dark: 0.25))
        case (2, 1):
            let r = h.insetBy(dx: -h.width * 0.2, dy: -h.height * 0.14).offsetBy(dx: 0, dy: h.height * 0.08)
            ctx.fill(Path(ellipseIn: u(r)), with: shaded(hair, in: r, light: 0.2, dark: 0.25))
        case (4, 3):
            let r = h.width * 0.17
            let bun = CGRect(x: h.maxX - r * 1.3, y: h.maxY - h.height * 0.38 - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: u(bun)), with: shaded(hair, in: bun, light: 0.25, dark: 0.22))
        default:
            break
        }
    }

    /// The hair (or hat) over the top of the head and its cut, clipped so it never covers the face.
    private func hairFront(_ ctx: inout GraphicsContext, _ h: CGRect, _ hair: RGB) {
        let cap = CGRect(x: h.minX - h.width * 0.04, y: h.minY - h.height * 0.05, width: h.width * 1.08, height: h.height * 1.02)
        func topClip(_ fraction: CGFloat) -> GraphicsContext {
            var c = ctx
            c.clip(to: Path(u(CGRect(x: 0, y: 0, width: 1, height: h.minY + h.height * fraction))))
            return c
        }
        let fill = shaded(hair, in: cap, light: 0.25, dark: 0.22)
        let cut = look.cutIndex
        func puffs(_ count: Int, radius r: CGFloat, ring: CGFloat, from a0: Double = 1, to a1: Double = 2) {
            for i in 0..<count {
                let a = Double.pi * (a0 + (a1 - a0) * Double(i) / Double(max(count - 1, 1)))
                let cx = h.midX + CGFloat(cos(a)) * h.width * ring
                let cy = h.minY + h.height * 0.36 + CGFloat(sin(a)) * h.height * (ring - 0.04)
                let puff = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: u(puff)), with: shaded(hair, in: puff, light: 0.3, dark: 0.2))
            }
        }
        func bun(_ centre: CGPoint, _ r: CGFloat) {
            let b = CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: u(b)), with: shaded(hair, in: b, light: 0.25, dark: 0.22))
        }
        switch look.hair {
        case 1, 3, 4: // short, long (front), bun, and their cuts
            if look.hair == 1, cut == 2 {
                // Crop: close over the top, no fringe.
                topClip(0.27).fill(headPathScaled(cap.insetBy(dx: h.width * 0.02, dy: 0)), with: fill)
                return
            }
            let c = topClip(0.36)
            c.fill(headPathScaled(cap), with: fill)
            if look.hair == 1, cut == 1 {
                sweptFringe(&ctx, h, hair)
            } else if (look.hair == 1 || look.hair == 3) && cut == 3 {
                bangs(&ctx, h, hair)
            } else if look.hair == 4 {
                switch cut {
                case 1:
                    bun(up(h.minX + h.width * 0.12, h.minY + h.height * 0.04), h.width * 0.15)
                    bun(up(h.maxX - h.width * 0.12, h.minY + h.height * 0.04), h.width * 0.15)
                case 2: bun(up(h.midX, h.minY - h.width * 0.2), h.width * 0.14)
                case 3: break
                default: bun(up(h.midX, h.minY - h.width * 0.09), h.width * 0.2)
                }
            } else {
                fringe(&ctx, h, hair)
            }
            if look.hair == 3, cut == 2 {
                // Braids: a plait down each side beside the face.
                for x in [h.minX - h.width * 0.02, h.maxX - h.width * 0.1] {
                    for k in 0..<4 {
                        let r = h.width * (0.07 - CGFloat(k) * 0.004)
                        let y = h.minY + h.height * (0.42 + CGFloat(k) * 0.16)
                        let seg = CGRect(x: x, y: y, width: r * 1.7, height: r * 2.1)
                        ctx.fill(Path(ellipseIn: u(seg)), with: shaded(hair, in: seg, light: 0.25, dark: 0.22))
                    }
                }
            }
        case 2: // curly: a ring of puffs over the top, and its cuts
            switch cut {
            case 1: puffs(8, radius: h.width * 0.19, ring: 0.5, from: 0.95, to: 2.05)
            case 2:
                puffs(11, radius: h.width * 0.1, ring: 0.48, from: 0.95, to: 2.05)
                puffs(7, radius: h.width * 0.1, ring: 0.34, from: 1.1, to: 1.9)
            case 3:
                topClip(0.27).fill(headPathScaled(cap.insetBy(dx: h.width * 0.02, dy: 0)), with: fill)
                puffs(5, radius: h.width * 0.14, ring: 0.4, from: 1.2, to: 1.8)
            default: puffs(7, radius: h.width * 0.15, ring: 0.46)
            }
        case 5: // mohawk
            let tall: CGFloat = cut == 1 ? 0.3 : 0.45
            if cut == 1 { topClip(0.25).fill(headPathScaled(cap.insetBy(dx: h.width * 0.03, dy: 0)), with: fill) }
            let r = CGRect(x: h.midX - h.width * 0.09, y: h.minY - h.height * (tall - 0.25), width: h.width * 0.18,
                           height: h.height * tall)
            ctx.fill(Path(roundedRect: u(r), cornerRadius: u(h.width * 0.09), style: .continuous),
                     with: shaded(hair, in: r, light: 0.3, dark: 0.2))
        case 6: // spiky, or messy
            let c = topClip(0.3)
            c.fill(headPathScaled(cap), with: fill)
            var spikes = Path()
            let n = 5
            for i in 0..<n {
                let x0 = h.minX + h.width * (0.1 + 0.8 * CGFloat(i) / CGFloat(n))
                let x1 = x0 + h.width * 0.8 / CGFloat(n)
                let base = h.minY + h.height * (i == 0 || i == n - 1 ? 0.14 : 0.06)
                // Messy: shorter tufts leaning every which way.
                let lean = cut == 1 ? h.width * [0.06, -0.05, 0.08, -0.07, 0.04][i] : 0
                let tip = cut == 1 ? h.minY - h.height * [0.02, 0.08, 0.0, 0.06, 0.03][i] : h.minY - h.height * 0.14
                spikes.move(to: up(x0, base))
                spikes.addLine(to: up((x0 + x1) / 2 + lean, tip))
                spikes.addLine(to: up(x1, base))
                spikes.closeSubpath()
            }
            ctx.fill(spikes, with: fill)
            if cut == 1 { sweptFringe(&ctx, h, hair) }
        case 7: // cap: crown in the shirt color, brim pointing forward
            let shirt = AvatarPalettes.shirtRGB[AvatarPalettes.hatIndex(look)]
            let c = topClip(0.34)
            c.fill(headPathScaled(cap), with: shaded(shirt, in: cap, light: 0.25, dark: 0.2))
            let brim = CGRect(x: h.minX + h.width * 0.05, y: h.minY + h.height * 0.27, width: h.width * 0.9, height: h.height * 0.1)
            ctx.fill(Path(roundedRect: u(brim), cornerRadius: u(h.height * 0.05)),
                     with: .color(color(mix(shirt, (0, 0, 0), 0.25))))
            let button = CGRect(x: h.midX - h.width * 0.04, y: cap.minY - h.width * 0.02, width: h.width * 0.08, height: h.width * 0.06)
            ctx.fill(Path(ellipseIn: u(button)), with: .color(color(shirt)))
        case 8: // beanie with a rib band and a pom
            let shirt = AvatarPalettes.shirtRGB[AvatarPalettes.hatIndex(look)]
            let c = topClip(0.4)
            c.fill(headPathScaled(cap), with: shaded(shirt, in: cap, light: 0.25, dark: 0.2))
            let band = CGRect(x: cap.minX, y: h.minY + h.height * 0.29, width: cap.width, height: h.height * 0.12)
            ctx.fill(Path(roundedRect: u(band), cornerRadius: u(h.height * 0.05)), with: .color(color(mix(shirt, (0, 0, 0), 0.18))))
            let r = h.width * 0.1
            let pom = CGRect(x: h.midX - r, y: cap.minY - r * 1.2, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: u(pom)), with: shaded(mix(shirt, (1, 1, 1), 0.35), in: pom, light: 0.3, dark: 0.15))
        default:
            break
        }
    }

    /// A side part: a long lock swept from the viewer's right across the forehead.
    private func sweptFringe(_ ctx: inout GraphicsContext, _ h: CGRect, _ hair: RGB) {
        var p = Path()
        p.move(to: up(h.maxX - h.width * 0.08, h.minY + h.height * 0.18))
        p.addQuadCurve(to: up(h.minX + h.width * 0.1, h.minY + h.height * 0.42),
                       control: up(h.midX + h.width * 0.05, h.minY + h.height * 0.2))
        p.addQuadCurve(to: up(h.midX + h.width * 0.25, h.minY + h.height * 0.3),
                       control: up(h.midX - h.width * 0.05, h.minY + h.height * 0.42))
        p.closeSubpath()
        ctx.fill(p, with: shaded(hair, in: h, light: 0.3, dark: 0.15))
    }

    /// A straight fringe of locks across the forehead, its edge scalloped.
    private func bangs(_ ctx: inout GraphicsContext, _ h: CGRect, _ hair: RGB) {
        var p = Path()
        let top = h.minY + h.height * 0.18, n = 5
        p.move(to: up(h.minX + h.width * 0.1, top))
        for i in 0..<n {
            let x0 = h.minX + h.width * (0.1 + 0.8 * CGFloat(i) / CGFloat(n))
            let x1 = x0 + h.width * 0.8 / CGFloat(n)
            p.addQuadCurve(to: up(x1, h.minY + h.height * 0.38), control: up((x0 + x1) / 2, h.minY + h.height * 0.46))
        }
        p.addLine(to: up(h.maxX - h.width * 0.1, top))
        p.closeSubpath()
        ctx.fill(p, with: .color(color(hair)))
    }

    private func fringe(_ ctx: inout GraphicsContext, _ h: CGRect, _ hair: RGB) {
        // A soft swoop across the forehead so short hair doesn't look like a helmet.
        var p = Path()
        p.move(to: up(h.minX + h.width * 0.08, h.minY + h.height * 0.34))
        p.addQuadCurve(to: up(h.midX + h.width * 0.18, h.minY + h.height * 0.30), control: up(h.midX - h.width * 0.1, h.minY + h.height * 0.48))
        p.addQuadCurve(to: up(h.maxX - h.width * 0.06, h.minY + h.height * 0.36), control: up(h.maxX - h.width * 0.15, h.minY + h.height * 0.40))
        p.addLine(to: up(h.maxX - h.width * 0.06, h.minY + h.height * 0.2))
        p.addLine(to: up(h.minX + h.width * 0.08, h.minY + h.height * 0.2))
        p.closeSubpath()
        ctx.fill(p, with: .color(color(hair)))
    }

    private func headPathScaled(_ r: CGRect) -> Path {
        look.head == 1 ? Path(roundedRect: u(r), cornerRadius: u(0.19), style: .continuous) : Path(ellipseIn: u(r))
    }

    // MARK: Extras

    private func headphonesBand(_ ctx: inout GraphicsContext, _ h: CGRect) {
        var band = Path()
        band.addArc(center: up(h.midX, h.midY), radius: u(h.width * 0.58), startAngle: .degrees(195), endAngle: .degrees(345), clockwise: false)
        ctx.stroke(band, with: .color(Color(white: 0.2)), style: StrokeStyle(lineWidth: u(h.width * 0.07), lineCap: .round))
    }

    private func extras(_ ctx: inout GraphicsContext, _ h: CGRect) {
        switch look.extra {
        case 1: // glasses, centred on the eyes (`layout`), the bridge just above their line, over the nose
            let f = layout(h)
            let r: CGFloat = 0.06
            let y = f.left.y
            var p = Path()
            for c in [f.left, f.right] {
                p.addEllipse(in: u(CGRect(x: c.x - r, y: y - r, width: r * 2, height: r * 2)))
            }
            p.move(to: up(f.left.x + r, y - r * 0.2))
            p.addQuadCurve(to: up(f.right.x - r, y - r * 0.2), control: up(f.midX, y - r * 0.55))
            ctx.stroke(p, with: .color(Color(white: 0.15)), style: StrokeStyle(lineWidth: u(0.015)))
        case 4: // headphone cups
            for x in [h.minX - h.width * 0.06, h.maxX - h.width * 0.12] {
                let cup = CGRect(x: x, y: h.midY - h.height * 0.12, width: h.width * 0.18, height: h.height * 0.26)
                ctx.fill(Path(roundedRect: u(cup), cornerRadius: u(h.width * 0.07)),
                         with: shaded((0.22, 0.22, 0.25), in: cup, light: 0.3, dark: 0.2))
            }
        case 6: // headband across the forehead, in the hat colour
            let tint = AvatarPalettes.shirtRGB[AvatarPalettes.hatIndex(look)]
            var p = Path()
            p.move(to: up(h.minX + h.width * 0.02, h.minY + h.height * 0.36))
            p.addQuadCurve(to: up(h.maxX - h.width * 0.02, h.minY + h.height * 0.36),
                           control: up(h.midX, h.minY + h.height * 0.25))
            ctx.stroke(p, with: .color(color(tint)), style: StrokeStyle(lineWidth: u(h.height * 0.09), lineCap: .round))
        case 7: // earrings: a gold bead under each ear
            let r = h.width * 0.035
            for x in [h.minX - h.width * 0.02, h.maxX + h.width * 0.02] {
                let bead = CGRect(x: x - r, y: h.midY + h.height * 0.1, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: u(bead)), with: shaded((0.97, 0.78, 0.20), in: bead, light: 0.4, dark: 0.2))
            }
        case 5: // crown
            let w = h.width * 0.42, base = h.minY - h.height * 0.02, top = base - h.height * 0.2
            var p = Path()
            p.move(to: up(h.midX - w / 2, base))
            p.addLine(to: up(h.midX - w / 2, top + h.height * 0.04))
            p.addLine(to: up(h.midX - w / 4, base - h.height * 0.09))
            p.addLine(to: up(h.midX, top))
            p.addLine(to: up(h.midX + w / 4, base - h.height * 0.09))
            p.addLine(to: up(h.midX + w / 2, top + h.height * 0.04))
            p.addLine(to: up(h.midX + w / 2, base))
            p.closeSubpath()
            ctx.fill(p, with: shaded((0.97, 0.78, 0.20), in: CGRect(x: h.midX - w / 2, y: top, width: w, height: base - top),
                                     light: 0.35, dark: 0.2))
        default:
            break
        }
    }

    // MARK: Helpers

    func u(_ v: CGFloat) -> CGFloat { v * side }
    func u(_ r: CGRect) -> CGRect {
        CGRect(x: origin.x + r.minX * side, y: origin.y + r.minY * side, width: r.width * side, height: r.height * side)
    }
    func up(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * side, y: origin.y + y * side) }

    func color(_ c: RGB) -> Color { Color(red: c.r, green: c.g, blue: c.b) }
    func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
        (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
    }

    /// Vinyl shading: a radial gradient lit from the top left, lighter in the highlight, darker at the far edge.
    func shaded(_ base: RGB, in r: CGRect, light: Double, dark: Double) -> GraphicsContext.Shading {
        .radialGradient(Gradient(stops: [
            .init(color: color(mix(base, (1, 1, 1), light)), location: 0),
            .init(color: color(base), location: 0.55),
            .init(color: color(mix(base, (0, 0, 0), dark)), location: 1),
        ]), center: up(r.minX + r.width * 0.35, r.minY + r.height * 0.3), startRadius: 0,
           endRadius: u(max(r.width, r.height) * 0.85))
    }
}

extension AvatarPainter {
    /// The 3D figure's painted face (`ToyFigure.Atlas`): the same face as the portrait (`face(_:_:)`, the same
    /// eyes, brows, mouth, cheeks, freckles and facial hair) laid out on the front of the figure's head, drawn into
    /// the square of side `side` at `origin` (the atlas's face square). The head's front is seen straight on, so
    /// the figure's right is the square's left. The features keep the portrait's proportions to the head (the eyes
    /// a little bolder, `ToyFigure.paintedEyeRadius`, so a deep fielder's are still a few pixels; the lines a
    /// touch thicker so they survive the texture's mipmaps), and are placed by `ToyFigure.face(head:)` so the brim clears the
    /// eyes on every head. The ground (skin) is the caller's.
    static func paintFigureFace(_ ctx: inout GraphicsContext, look: AvatarLook, origin: CGPoint, side: CGFloat) {
        let painter = AvatarPainter(look: look, disc: (0, 0, 0), showsDisc: false, side: side, origin: origin)
        let R = CGFloat(ToyFigure.Atlas.faceRadius)
        let placed = ToyFigure.face(head: look.head)
        func at(_ z: Float, _ y: Float) -> CGPoint { CGPoint(x: 0.5 - CGFloat(z) * R, y: 0.5 - CGFloat(y) * R) }
        let eyeY = at(0, placed.eye.y).y, mouthY = at(0, placed.mouth).y
        let layout = FaceLayout(left: at(placed.eye.x, placed.eye.y), right: at(-placed.eye.x, placed.eye.y),
                                eyeR: CGFloat(ToyFigure.paintedEyeRadius) * R, mouth: CGPoint(x: 0.5, y: mouthY),
                                mw: 0.3 * R, lineW: 0.08 * R, cheekY: (eyeY + mouthY) / 2 + 0.03 * R,
                                cheekDX: 0.62 * R, cheekR: 0.17 * R, browY: at(0, placed.brow).y,
                                outline: Path(ellipseIn: painter.u(CGRect(x: 0.5 - R, y: 0.5 - R, width: 2 * R,
                                                                          height: 2 * R))),
                                unit: 3 * R, figure: true)
        painter.face(&ctx, layout)
    }
}
#endif

