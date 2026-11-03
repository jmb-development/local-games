#if os(iOS)
import SwiftUI
import GameCore

/// Draws an `AvatarLook` as a head-and-shoulders character on a disc of the player's color: a sticker-cute
/// style with soft vinyl-toy shading (lit from the top left, a specular highlight, a contact shadow under the
/// head) so it sits comfortably next to the 3D racing scene. Pure vector drawing in one `Canvas`, so it is cheap
/// at every size from a 24 pt strip badge to a 200 pt editor preview.
public struct AvatarPortrait: View {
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

/// The avatar's skin, hair and shirt colors as (red, green, blue) in 0...1, shared by the painter and the
/// builder's swatches. Counts match `AvatarLook.skinCount`, `hairColorCount` and `shirtColorCount`.
enum AvatarPalettes {
    typealias RGB = (r: Double, g: Double, b: Double)


    static let skinRGB: [RGB] = [
        (1.00, 0.87, 0.77), (0.98, 0.80, 0.66), (0.93, 0.72, 0.55), (0.84, 0.62, 0.45),
        (0.72, 0.50, 0.34), (0.58, 0.39, 0.26), (0.45, 0.29, 0.19), (0.33, 0.21, 0.14),
    ]
    static let hairRGB: [RGB] = [
        (0.13, 0.11, 0.11), (0.30, 0.19, 0.12), (0.52, 0.33, 0.18), (0.62, 0.22, 0.14),
        (0.93, 0.76, 0.40), (0.86, 0.86, 0.84), (0.95, 0.50, 0.68), (0.20, 0.66, 0.70),
    ]
    static let shirtRGB: [RGB] = [
        (0.92, 0.33, 0.30), (0.98, 0.58, 0.20), (0.97, 0.80, 0.25), (0.35, 0.78, 0.42), (0.18, 0.68, 0.64),
        (0.27, 0.56, 0.92), (0.45, 0.38, 0.85), (0.92, 0.45, 0.70), (0.95, 0.95, 0.95), (0.22, 0.24, 0.30),
    ]

    static var skins: [Color] { skinRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
    static var hairColors: [Color] { hairRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
    static var shirts: [Color] { shirtRGB.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }
}

/// The drawing, in unit coordinates (0...1 across the square) scaled by `side`.
private struct AvatarPainter {
    typealias RGB = (r: Double, g: Double, b: Double)

    let look: AvatarLook
    let disc: RGB
    let showsDisc: Bool
    let side: CGFloat
    let origin: CGPoint

    static let ink: RGB = (0.17, 0.12, 0.12)

    // MARK: Geometry (unit space)

    /// The head's box for the chosen head shape.
    var headRect: CGRect {
        let (w, h): (CGFloat, CGFloat) = {
            switch look.head {
            case 1: return (0.48, 0.47)   // soft square
            case 2: return (0.44, 0.53)   // tall
            case 3: return (0.56, 0.46)   // wide
            default: return (0.50, 0.50)  // round
            }
        }()
        return CGRect(x: 0.5 - w / 2, y: 0.47 - h / 2 - 0.02, width: w, height: h)
    }

    func headPath(_ r: CGRect) -> Path {
        look.head == 1 ? Path(roundedRect: u(r), cornerRadius: u(0.17), style: .continuous) : Path(ellipseIn: u(r))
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

        if look.hair == 3 { longHairBack(&inner, head, hair) }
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

    private func face(_ ctx: inout GraphicsContext, _ h: CGRect) {
        let ink = color(Self.ink)
        let eyeY = h.minY + h.height * 0.54
        let dx = h.width * 0.19
        let eyeR = h.width * 0.055
        let left = CGPoint(x: h.midX - dx, y: eyeY), right = CGPoint(x: h.midX + dx, y: eyeY)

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
            ctx.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: u(eyeR * 0.75), lineCap: .round))
        }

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
        case 5:
            let w = h.width * 0.25, hh = h.height * 0.13
            var shades = Path()
            for c in [left, right] {
                shades.addRoundedRect(in: u(CGRect(x: c.x - w / 2, y: c.y - hh / 2, width: w, height: hh)),
                                      cornerSize: CGSize(width: u(hh * 0.45), height: u(hh * 0.45)))
            }
            ctx.fill(shades, with: .linearGradient(Gradient(colors: [Color(white: 0.25), Color(white: 0.05)]),
                                                   startPoint: up(0.5, eyeY - hh / 2), endPoint: up(0.5, eyeY + hh / 2)))
            var bridge = Path()
            bridge.move(to: up(left.x + w / 2, eyeY - hh * 0.15))
            bridge.addLine(to: up(right.x - w / 2, eyeY - hh * 0.15))
            ctx.stroke(bridge, with: .color(Color(white: 0.1)), style: StrokeStyle(lineWidth: u(0.012)))
            ctx.fill(Path(roundedRect: u(CGRect(x: left.x - w * 0.35, y: eyeY - hh * 0.35, width: w * 0.25, height: hh * 0.18)),
                          cornerRadius: u(0.004)), with: .color(.white.opacity(0.5)))
        default: dot(left, eyeR); dot(right, eyeR)
        }

        // Mouth.
        let my = h.minY + h.height * 0.77
        let mw = h.width * 0.16
        let lineW = u(h.width * 0.035)
        switch look.mouth {
        case 1:
            var p = Path()
            p.move(to: up(h.midX - mw, my - mw * 0.2))
            p.addQuadCurve(to: up(h.midX + mw, my - mw * 0.2), control: up(h.midX, my + mw * 1.3))
            p.closeSubpath()
            ctx.fill(p, with: .color(Color(red: 0.45, green: 0.12, blue: 0.14)))
            var teeth = Path()
            teeth.move(to: up(h.midX - mw * 0.82, my - mw * 0.12))
            teeth.addLine(to: up(h.midX + mw * 0.82, my - mw * 0.12))
            ctx.stroke(teeth, with: .color(.white), style: StrokeStyle(lineWidth: u(mw * 0.3), lineCap: .round))
        case 2:
            let r = mw * 0.42
            ctx.fill(Path(ellipseIn: u(CGRect(x: h.midX - r, y: my - r * 0.9, width: r * 2, height: r * 2.3))),
                     with: .color(Color(red: 0.45, green: 0.12, blue: 0.14)))
        case 3:
            var p = Path()
            p.move(to: up(h.midX - mw * 0.8, my + mw * 0.05))
            p.addQuadCurve(to: up(h.midX + mw * 0.9, my - mw * 0.35), control: up(h.midX + mw * 0.3, my + mw * 0.55))
            ctx.stroke(p, with: .color(.init(red: 0.3, green: 0.12, blue: 0.12)), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
        case 4:
            var p = Path()
            p.move(to: up(h.midX - mw * 0.6, my + mw * 0.1))
            p.addLine(to: up(h.midX + mw * 0.6, my + mw * 0.1))
            ctx.stroke(p, with: .color(.init(red: 0.3, green: 0.12, blue: 0.12)), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
        case 5:
            let r = mw * 0.45
            ctx.fill(Path(ellipseIn: u(CGRect(x: h.midX - r * 0.2, y: my + mw * 0.15, width: r * 1.6, height: r * 1.7))),
                     with: .color(Color(red: 0.95, green: 0.45, blue: 0.55)))
            fallthrough
        default:
            var p = Path()
            p.move(to: up(h.midX - mw, my - mw * 0.15))
            p.addQuadCurve(to: up(h.midX + mw, my - mw * 0.15), control: up(h.midX, my + mw * 0.9))
            ctx.stroke(p, with: .color(.init(red: 0.3, green: 0.12, blue: 0.12)), style: StrokeStyle(lineWidth: lineW, lineCap: .round))
        }

        // Rosy cheeks on every face (stronger with the Blush extra).
        let cheek = look.extra == 3 ? 0.55 : 0.18
        for x in [h.midX - h.width * 0.31, h.midX + h.width * 0.31] {
            let r = h.width * 0.085
            ctx.fill(Path(ellipseIn: u(CGRect(x: x - r, y: h.minY + h.height * 0.66 - r * 0.6, width: r * 2, height: r * 1.2))),
                     with: .color(Color(red: 0.98, green: 0.45, blue: 0.48).opacity(cheek)))
        }
    }

    // MARK: Hair

    private func longHairBack(_ ctx: inout GraphicsContext, _ h: CGRect, _ hair: RGB) {
        let r = CGRect(x: h.minX - h.width * 0.08, y: h.minY + h.height * 0.05, width: h.width * 1.16, height: h.height * 1.05)
        ctx.fill(Path(roundedRect: u(r), cornerRadius: u(h.width * 0.4), style: .continuous),
                 with: shaded(hair, in: r, light: 0.15, dark: 0.25))
    }

    /// The hair (or hat) over the top of the head, clipped so it never covers the face.
    private func hairFront(_ ctx: inout GraphicsContext, _ h: CGRect, _ hair: RGB) {
        let cap = CGRect(x: h.minX - h.width * 0.04, y: h.minY - h.height * 0.05, width: h.width * 1.08, height: h.height * 1.02)
        func topClip(_ fraction: CGFloat) -> GraphicsContext {
            var c = ctx
            c.clip(to: Path(u(CGRect(x: 0, y: 0, width: 1, height: h.minY + h.height * fraction))))
            return c
        }
        let fill = shaded(hair, in: cap, light: 0.25, dark: 0.22)
        switch look.hair {
        case 1, 3, 4: // short, long (front), bun
            let c = topClip(0.36)
            c.fill(headPathScaled(cap), with: fill)
            fringe(&ctx, h, hair)
            if look.hair == 4 {
                let r = h.width * 0.2
                let bun = CGRect(x: h.midX - r, y: h.minY - r * 1.45, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: u(bun)), with: shaded(hair, in: bun, light: 0.25, dark: 0.22))
            }
        case 2: // curly: a ring of puffs over the top
            let r = h.width * 0.15
            let count = 7
            for i in 0..<count {
                let a = Double.pi * (1.0 + Double(i) / Double(count - 1))
                let cx = h.midX + CGFloat(cos(a)) * h.width * 0.46
                let cy = h.minY + h.height * 0.36 + CGFloat(sin(a)) * h.height * 0.42
                let puff = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: u(puff)), with: shaded(hair, in: puff, light: 0.3, dark: 0.2))
            }
        case 5: // mohawk
            let r = CGRect(x: h.midX - h.width * 0.09, y: h.minY - h.height * 0.2, width: h.width * 0.18, height: h.height * 0.45)
            ctx.fill(Path(roundedRect: u(r), cornerRadius: u(h.width * 0.09), style: .continuous),
                     with: shaded(hair, in: r, light: 0.3, dark: 0.2))
        case 6: // spiky
            let c = topClip(0.3)
            c.fill(headPathScaled(cap), with: fill)
            var spikes = Path()
            let n = 5
            for i in 0..<n {
                let x0 = h.minX + h.width * (0.1 + 0.8 * CGFloat(i) / CGFloat(n))
                let x1 = x0 + h.width * 0.8 / CGFloat(n)
                let base = h.minY + h.height * (i == 0 || i == n - 1 ? 0.14 : 0.06)
                spikes.move(to: up(x0, base))
                spikes.addLine(to: up((x0 + x1) / 2, h.minY - h.height * 0.14))
                spikes.addLine(to: up(x1, base))
                spikes.closeSubpath()
            }
            ctx.fill(spikes, with: fill)
        case 7: // cap: crown in the shirt color, brim pointing forward
            let shirt = AvatarPalettes.shirtRGB[(look.shirt + 5) % AvatarPalettes.shirtRGB.count]
            let c = topClip(0.34)
            c.fill(headPathScaled(cap), with: shaded(shirt, in: cap, light: 0.25, dark: 0.2))
            let brim = CGRect(x: h.minX + h.width * 0.05, y: h.minY + h.height * 0.27, width: h.width * 0.9, height: h.height * 0.1)
            ctx.fill(Path(roundedRect: u(brim), cornerRadius: u(h.height * 0.05)),
                     with: .color(color(mix(shirt, (0, 0, 0), 0.25))))
            let button = CGRect(x: h.midX - h.width * 0.04, y: cap.minY - h.width * 0.02, width: h.width * 0.08, height: h.width * 0.06)
            ctx.fill(Path(ellipseIn: u(button)), with: .color(color(shirt)))
        case 8: // beanie with a rib band and a pom
            let shirt = AvatarPalettes.shirtRGB[(look.shirt + 3) % AvatarPalettes.shirtRGB.count]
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
        case 1: // glasses
            let r = h.width * 0.12
            let y = h.minY + h.height * 0.54
            var p = Path()
            for x in [h.midX - h.width * 0.19, h.midX + h.width * 0.19] {
                p.addEllipse(in: u(CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)))
            }
            p.move(to: up(h.midX - h.width * 0.07, y))
            p.addLine(to: up(h.midX + h.width * 0.07, y))
            ctx.stroke(p, with: .color(Color(white: 0.15)), style: StrokeStyle(lineWidth: u(h.width * 0.03)))
        case 2: // freckles
            for (dx, dy) in [(-0.30, 0.66), (-0.24, 0.70), (-0.34, 0.71), (0.30, 0.66), (0.24, 0.70), (0.34, 0.71)] {
                let r = h.width * 0.016
                let c = CGPoint(x: h.midX + h.width * dx, y: h.minY + h.height * dy)
                ctx.fill(Path(ellipseIn: u(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))),
                         with: .color(Color(red: 0.55, green: 0.32, blue: 0.22).opacity(0.8)))
            }
        case 4: // headphone cups
            for x in [h.minX - h.width * 0.06, h.maxX - h.width * 0.12] {
                let cup = CGRect(x: x, y: h.midY - h.height * 0.12, width: h.width * 0.18, height: h.height * 0.26)
                ctx.fill(Path(roundedRect: u(cup), cornerRadius: u(h.width * 0.07)),
                         with: shaded((0.22, 0.22, 0.25), in: cup, light: 0.3, dark: 0.2))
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
#endif
