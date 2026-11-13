import Foundation
import AppUI
import RealtimeKit
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// The room behind the fight (spec 7.3 layers 1 and 2): the kitchen wall with its own finish per map (panelling,
// pantry boards, square tiles, brick tiles), a window on the left that lights the room, and the far kitchen in soft
// silhouettes tinted toward the wall: an open shelf with crockery and the backdrop kettle, hanging utensils, far
// cupboards and the floor far below the counter, so falling off reads as a drop. Painted once per map and tier;
// the canvas draws it with parallax (the wall moves at 0.8 of the play plane, the far kitchen at 0.9 on high).
// It is soft on purpose (a low resolution, like a far focus); past its edges it fades into the plain wall colour
// the canvas fills the screen with.

public enum DuelBackdrop {
    public enum Layer: Sendable { case both, wall, far }

    /// How fast each layer moves with the camera (1 = with the play plane).
    public static let wallParallax: Double = 0.80
    public static let farParallax: Double = 0.90
    /// How far the backdrop reaches round the map, world units.
    public static let reach = Vec2(520, 420)
    public static let reachBelow: Double = 320
    /// Silhouettes are this much of the way to the wall colour.
    public static let farTint: Double = 0.46

    /// The base colour the screen is filled with before anything else (the backdrop's edges fade into it).
    public static let base = KitchenPalette.wall

    /// What the backdrop covers, world units.
    public static func region(_ map: MapBuild) -> AABB {
        AABB(min: Vec2(-reach.x, -reach.y), max: Vec2(map.size.x + reach.x, map.size.y + reachBelow))
    }

    /// The counter's standing height: the top of the widest slab (the bottom of the map when there is none).
    public static func counterTop(_ map: MapBuild) -> Double {
        var best: Box?
        for (i, b) in map.boxes.enumerated() where map.boxKinds[i] == .slab && b.width > b.height {
            if best == nil || b.width > best!.width { best = b }
        }
        return best?.min.y ?? map.size.y
    }

    /// Where a layer is drawn for a camera at `center`: its own coordinates shifted by this (it lags the camera).
    public static func shift(cameraCenter c: Vec2, map: MapBuild, parallax: Double) -> Vec2 {
        guard c.isFinite else { return .zero }
        return (c - map.size * 0.5) * (1 - parallax)
    }

    /// The parallax of the layer the kettle sits in, for this tier.
    public static func kettleParallax(_ detail: DuelDetail) -> Double { detail.backdropLayers > 1 ? farParallax : wallParallax }

    /// The far shelf the backdrop kettle stands on: its left x, right x and standing y (layer coordinates).
    static func farShelf(_ map: MapBuild) -> (x0: Double, x1: Double, y: Double) {
        let w = map.size.x
        // The pantry's shelves fill its middle, so its far shelf sits above them.
        if map.def.id == .shelfStack { return (w * 0.6, w * 0.96, -34) }
        // The Hob's hood fills the middle above the rail, so its far shelf sits to the right of the chimney.
        if map.def.id == .hob { return (w * 0.68, w * 0.98, counterTop(map) - 262) }
        return (w * 0.58, w * 0.94, counterTop(map) - 250)
    }

    /// The tip of the backdrop kettle's spout (layer coordinates): where its steam rises when the kettle boils.
    public static func kettleSpout(_ map: MapBuild) -> Vec2 {
        let shelf = farShelf(map)
        let kx = shelf.x0 + (shelf.x1 - shelf.x0) * 0.62
        return Vec2(kx - 36, shelf.y - 36)
    }

    static func far(_ hex: HexColor) -> HexColor { hex.mixed(with: base, amount: farTint) }

    /// The kitchen floor's line, far below the map (layer coordinates).
    public static func floorLine(_ map: MapBuild) -> Double { map.size.y + 190 }

    #if canImport(CoreGraphics)
    /// The backdrop bitmap for `layer` (`.both` = wall and far kitchen in one, `.far` = silhouettes only, on clear).
    public static func render(map: MapBuild, detail: DuelDetail, layer: Layer) -> DuelBitmap? {
        let area = region(map)
        let ppu = min(detail.backdropPixelsPerUnit, Double(detail.bitmapCap) / max(area.width, area.height))
        return DuelPaint.render(area, pixelsPerUnit: ppu) { p in
            if layer != .far { wall(p, map: map, area: area, detail: detail) }
            if layer != .wall { farKitchen(p, map: map, detail: detail) }
            if layer != .far { fadeEdges(p, area: area) }
        }
    }

    // MARK: The wall

    static func wall(_ p: DuelPaint, map: MapBuild, area: AABB, detail: DuelDetail) {
        let top = counterTop(map)
        let full = CGPath(rect: DuelPaint.rect(area.min.x, area.min.y, area.max.x, area.max.y), transform: nil)
        p.gradient(full, [(KitchenPalette.wallZenith, 1, 0), (KitchenPalette.wall, 1, 0.55), (KitchenPalette.plaster, 1, 1)],
                   from: Vec2(0, area.min.y), to: Vec2(0, top))
        let x0 = area.min.x, x1 = area.max.x
        switch map.def.id {
        case .tableEdge, .practice:
            // Plaster above, painted panelling below a rail.
            let railY = top - 118
            let panel = DuelPaint.rect(x0, railY, x1, area.max.y)
            p.fill(panel, KitchenPalette.cabinetCream.mixed(with: KitchenPalette.wall, amount: 0.3))
            var x = x0
            while x < x1 {
                p.line(Vec2(x, railY + 6), Vec2(x, area.max.y), KitchenPalette.grout, 0.55, width: 1.2)
                x += 28
            }
            p.fill(DuelPaint.rect(x0, railY, x1, railY + 6), KitchenPalette.woodRaw.mixed(with: KitchenPalette.wall, amount: 0.3))
            p.fill(DuelPaint.rect(x0, railY + 6, x1, railY + 8), DuelMaterial.ink, 0.08)
        case .shelfStack:
            // Pantry boards, top to bottom.
            let wood = KitchenPalette.woodRaw.mixed(with: KitchenPalette.wall, amount: 0.45)
            p.fill(DuelPaint.rect(x0, area.min.y, x1, area.max.y), wood)
            var x = x0
            var k = 0
            while x < x1 {
                p.fill(DuelPaint.rect(x, area.min.y, x + 32, area.max.y), k.isMultiple(of: 2) ? DuelMaterial.chalk : DuelMaterial.ink,
                       k.isMultiple(of: 2) ? 0.05 : 0.03)
                p.line(Vec2(x, area.min.y), Vec2(x, area.max.y), KitchenPalette.woodRaw.mixed(with: DuelMaterial.ink, amount: 0.3), 0.35, width: 1)
                x += 32
                k += 1
            }
        case .dishRack:
            tiles(p, x0: x0, x1: x1, y0: top - 168, y1: area.max.y, w: 26, h: 26, brick: false,
                  colour: KitchenPalette.ceramic.mixed(with: KitchenPalette.glazes[3], amount: 0.12))
        case .hob:
            tiles(p, x0: x0, x1: x1, y0: top - 190, y1: area.max.y, w: 34, h: 15, brick: true,
                  colour: KitchenPalette.ceramic.mixed(with: KitchenPalette.glazes[0], amount: 0.1))
        }
        window(p, map: map, top: top, detail: detail)
    }

    static func tiles(_ p: DuelPaint, x0: Double, x1: Double, y0: Double, y1: Double, w: Double, h: Double, brick: Bool, colour: HexColor) {
        p.fill(DuelPaint.rect(x0, y0, x1, y1), colour)
        var row = 0
        var y = y0
        while y < y1 {
            p.line(Vec2(x0, y), Vec2(x1, y), KitchenPalette.grout, 0.8, width: 1.1)
            p.line(Vec2(x0, y + 1.2), Vec2(x1, y + 1.2), DuelMaterial.chalk, 0.35, width: 0.6)
            var x = x0 + (brick && row % 2 == 1 ? w / 2 : 0)
            while x < x1 {
                p.line(Vec2(x, y), Vec2(x, min(y + h, y1)), KitchenPalette.grout, 0.8, width: 1.1)
                x += w
            }
            y += h
            row += 1
        }
        p.fill(DuelPaint.rect(x0, y0 - 3, x1, y0), KitchenPalette.ceramic.mixed(with: KitchenPalette.grout, amount: 0.4))
    }

    /// The window on the left: sky, glazing bars, a sill, and its warm light falling on the wall.
    static func window(_ p: DuelPaint, map: MapBuild, top: Double, detail: DuelDetail) {
        let pantry = map.def.id == .shelfStack
        let w = pantry ? 104.0 : 150.0, h = pantry ? 120.0 : 182.0
        let cx = map.size.x * (pantry ? 0.3 : 0.2)
        // The Hob's spice shelf is under the window, so its window sits higher.
        let y1 = pantry ? -16.0 : (map.def.id == .hob ? top - 204 : top - 150), y0 = y1 - h
        // Light on the wall first, falling down and to the right of the window.
        p.glow(at: Vec2(cx + w * 0.7, y1 + 90), radius: 340, KitchenPalette.window, 0.55, squash: 0.7)
        let frame = DuelPaint.round(DuelPaint.rect(cx - w / 2 - 8, y0 - 8, cx + w / 2 + 8, y1 + 8), 3)
        p.fill(frame, KitchenPalette.cabinetCream.mixed(with: KitchenPalette.woodRaw, amount: 0.25))
        let glass = DuelPaint.rect(cx - w / 2, y0, cx + w / 2, y1)
        p.gradient(CGPath(rect: glass, transform: nil),
                   [(KitchenPalette.windowSky, 1, 0), (KitchenPalette.windowSky.mixed(with: KitchenPalette.window, amount: 0.5), 1, 0.6),
                    (KitchenPalette.window, 1, 1)], from: Vec2(cx, y0), to: Vec2(cx, y1))
        // Soft far trees through the glass.
        p.ctx.saveGState()
        p.ctx.clip(to: glass)
        p.fillEllipse(DuelPaint.rect(cx - w / 2 - 20, y1 - 52, cx + 10, y1 + 30), KitchenPalette.leaf.mixed(with: KitchenPalette.windowSky, amount: 0.6))
        p.fillEllipse(DuelPaint.rect(cx - 10, y1 - 40, cx + w / 2 + 30, y1 + 36), KitchenPalette.leaf.mixed(with: KitchenPalette.windowSky, amount: 0.68))
        p.fill(DuelPaint.rect(cx - w / 2, y0, cx + w / 2, y0 + h * 0.12), KitchenPalette.chalk, 0.25)
        p.ctx.restoreGState()
        p.line(Vec2(cx, y0), Vec2(cx, y1), KitchenPalette.cabinetCream, 1, width: 5)
        p.line(Vec2(cx - w / 2, (y0 + y1) / 2), Vec2(cx + w / 2, (y0 + y1) / 2), KitchenPalette.cabinetCream, 1, width: 5)
        p.fill(DuelPaint.round(DuelPaint.rect(cx - w / 2 - 16, y1 + 6, cx + w / 2 + 16, y1 + 14), 2),
               KitchenPalette.cabinetCream.mixed(with: KitchenPalette.woodRaw, amount: 0.35))
        p.fill(DuelPaint.rect(cx - w / 2 - 14, y1 + 14, cx + w / 2 + 14, y1 + 18), DuelMaterial.ink, 0.07)
        if !pantry {
            // A small pot of herbs on the sill.
            let pot = DuelPaint.round(DuelPaint.rect(cx + w / 2 - 34, y1 - 10, cx + w / 2 - 14, y1 + 6), 2)
            p.fill(pot, KitchenPalette.terracottaPot.mixed(with: KitchenPalette.wall, amount: 0.2))
            for k in 0..<5 {
                let a = -Double.pi / 2 + (Double(k) - 2) * 0.32
                let base = Vec2(cx + w / 2 - 24, y1 - 9)
                p.line(base, base + Vec2(cos(a), sin(a)) * (14 + Double(k % 2) * 5), KitchenPalette.leaf.mixed(with: KitchenPalette.wall, amount: 0.25), 1, width: 2.2)
            }
        }
    }

    // MARK: The far kitchen

    static func farKitchen(_ p: DuelPaint, map: MapBuild, detail: DuelDetail) {
        let top = counterTop(map)
        let w = map.size.x, h = map.size.y
        let soft = detail.softBackdrop
        // A skirting board and the floor far below the counter, so falling off reads as a drop.
        let floorY = floorLine(map)
        p.fill(DuelPaint.rect(-reach.x, floorY - 16, w + reach.x, floorY), far(KitchenPalette.cabinetCream.mixed(with: KitchenPalette.woodRaw, amount: 0.3)))
        p.fill(DuelPaint.rect(-reach.x, floorY - 17, w + reach.x, floorY - 15), far(KitchenPalette.contact), 0.25)
        let floor = CGPath(rect: DuelPaint.rect(-reach.x, floorY, w + reach.x, h + reachBelow), transform: nil)
        p.gradient(floor, [(far(KitchenPalette.woodDark), 1, 0), (far(KitchenPalette.woodLight), 1, 0.35),
                           (far(KitchenPalette.woodLight.mixed(with: KitchenPalette.wall, amount: 0.3)), 1, 1)],
                   from: Vec2(0, floorY), to: Vec2(0, h + reachBelow))
        var fy = floorY + 10
        var gap = 12.0
        while fy < h + reachBelow {
            p.line(Vec2(-reach.x, fy), Vec2(w + reach.x, fy), far(KitchenPalette.woodDark), 0.35, width: 1)
            fy += gap
            gap *= 1.35
        }
        // An open shelf with crockery on the right, and the kettle that whistles at the end of a round.
        let shelf = farShelf(map)
        silhouette(p, soft: soft) {
            let board = DuelPaint.rect(shelf.x0, shelf.y, shelf.x1, shelf.y + 7)
            p.fill(board, far(KitchenPalette.woodLight))
            for bx in [shelf.x0 + 14, shelf.x1 - 14] {
                p.fill(DuelPaint.rect(bx - 2.5, shelf.y + 7, bx + 2.5, shelf.y + 26), far(KitchenPalette.woodDark))
            }
            let span = shelf.x1 - shelf.x0
            // Bowls stacked, a jar, a jug.
            let bowlX = shelf.x0 + span * 0.12
            for k in 0..<3 {
                let y = shelf.y - Double(k) * 9
                p.fill(DuelPaint.round(DuelPaint.rect(bowlX - 22 + Double(k) * 2, y - 9, bowlX + 22 - Double(k) * 2, y), 5),
                       far(KitchenPalette.glazes[k % 4].mixed(with: KitchenPalette.stoneware, amount: 0.4)))
            }
            let jarX = shelf.x0 + span * 0.33
            p.fill(DuelPaint.round(DuelPaint.rect(jarX - 12, shelf.y - 40, jarX + 12, shelf.y), 4), far(KitchenPalette.glass.mixed(with: KitchenPalette.syrup, amount: 0.3)))
            p.fill(DuelPaint.rect(jarX - 13, shelf.y - 46, jarX + 13, shelf.y - 38), far(KitchenPalette.woodLight))
            kettleShape(p, at: Vec2(shelf.x0 + span * 0.62, shelf.y))
            let jugX = shelf.x0 + span * 0.88
            p.fill(DuelPaint.round(DuelPaint.rect(jugX - 13, shelf.y - 34, jugX + 13, shelf.y), 5), far(KitchenPalette.ceramic))
        }
        // Hanging utensils on a rail on the left half, and a pendant lamp (not in the pantry, whose shelves fill
        // that space and must not be confused with them).
        // Not on the Hob either: its real rail and hood are there.
        guard map.def.id != .shelfStack, map.def.id != .hob else { return }
        let railY = top - 240
        let rx0 = w * 0.3, rx1 = w * 0.5
        silhouette(p, soft: soft) {
            p.line(Vec2(rx0, railY), Vec2(rx1, railY), far(KitchenPalette.steelBrushed), 1, width: 3)
            for k in 0..<4 {
                let ux = rx0 + 16 + Double(k) * (rx1 - rx0 - 32) / 3
                p.line(Vec2(ux, railY), Vec2(ux, railY + 46), far(KitchenPalette.woodDark), 1, width: 3)
                switch k {
                case 0: p.fillEllipse(DuelPaint.rect(ux - 6, railY + 44, ux + 6, railY + 62), far(KitchenPalette.woodLight))
                case 1: p.fillEllipse(DuelPaint.rect(ux - 9, railY + 44, ux + 9, railY + 70), far(KitchenPalette.steelBrushed))
                case 2: p.fill(DuelPaint.round(DuelPaint.rect(ux - 8, railY + 44, ux + 8, railY + 64), 2), far(KitchenPalette.steelBrushed))
                default: p.fillEllipse(DuelPaint.rect(ux - 11, railY + 44, ux + 11, railY + 62), far(KitchenPalette.castIron.mixed(with: KitchenPalette.wall, amount: 0.2)))
                }
            }
            let lx = w * 0.52, ly = -reach.y
            p.line(Vec2(lx, ly), Vec2(lx, top - 330), far(KitchenPalette.contact), 1, width: 1.5)
            let shade = CGMutablePath()
            shade.move(to: CGPoint(x: lx - 34, y: top - 300))
            shade.addQuadCurve(to: CGPoint(x: lx + 34, y: top - 300), control: CGPoint(x: lx, y: top - 352))
            shade.closeSubpath()
            p.fill(shade, far(KitchenPalette.glazes[0].mixed(with: KitchenPalette.stoneware, amount: 0.3)))
        }
        p.glow(at: Vec2(w * 0.52, top - 296), radius: 120, KitchenPalette.keyLight, 0.4, squash: 0.8)
    }

    /// The backdrop kettle standing at `base` (its bottom centre), spout to the left.
    static func kettleShape(_ p: DuelPaint, at base: Vec2) {
        let body = CGMutablePath()
        body.move(to: CGPoint(x: base.x - 24, y: base.y))
        body.addCurve(to: CGPoint(x: base.x - 12, y: base.y - 38), control1: CGPoint(x: base.x - 32, y: base.y - 16),
                      control2: CGPoint(x: base.x - 22, y: base.y - 36))
        body.addLine(to: CGPoint(x: base.x + 12, y: base.y - 38))
        body.addCurve(to: CGPoint(x: base.x + 24, y: base.y), control1: CGPoint(x: base.x + 22, y: base.y - 36),
                      control2: CGPoint(x: base.x + 32, y: base.y - 16))
        body.closeSubpath()
        p.fill(body, far(KitchenPalette.terracottaPot.mixed(with: KitchenPalette.cabinetCream, amount: 0.35)))
        let spout = CGMutablePath()
        spout.move(to: CGPoint(x: base.x - 22, y: base.y - 12))
        spout.addQuadCurve(to: CGPoint(x: base.x - 36, y: base.y - 36), control: CGPoint(x: base.x - 34, y: base.y - 14))
        p.stroke(spout, far(KitchenPalette.terracottaPot.mixed(with: KitchenPalette.cabinetCream, amount: 0.35)), 1, width: 5)
        let handle = CGMutablePath()
        handle.move(to: CGPoint(x: base.x - 12, y: base.y - 38))
        handle.addQuadCurve(to: CGPoint(x: base.x + 12, y: base.y - 38), control: CGPoint(x: base.x, y: base.y - 58))
        p.stroke(handle, far(KitchenPalette.contact), 0.8, width: 3)
    }

    /// Draws `body` with soft edges when `soft` (a faint wider copy under it, like a far focus).
    static func silhouette(_ p: DuelPaint, soft: Bool, _ body: () -> Void) {
        if soft {
            p.ctx.saveGState()
            p.ctx.setAlpha(0.35)
            p.ctx.translateBy(x: 1.2, y: 1.2)
            body()
            p.ctx.translateBy(x: -2.4, y: -2.4)
            body()
            p.ctx.restoreGState()
        }
        body()
    }

    /// Fades the bitmap's outer band into the base colour, so the plain fill beyond it shows no seam.
    static func fadeEdges(_ p: DuelPaint, area: AABB) {
        let band = 140.0
        let sides: [(CGRect, Vec2, Vec2)] = [
            (DuelPaint.rect(area.min.x, area.min.y, area.min.x + band, area.max.y), Vec2(area.min.x, 0), Vec2(area.min.x + band, 0)),
            (DuelPaint.rect(area.max.x - band, area.min.y, area.max.x, area.max.y), Vec2(area.max.x, 0), Vec2(area.max.x - band, 0)),
            (DuelPaint.rect(area.min.x, area.min.y, area.max.x, area.min.y + band), Vec2(0, area.min.y), Vec2(0, area.min.y + band)),
            (DuelPaint.rect(area.min.x, area.max.y - band, area.max.x, area.max.y), Vec2(0, area.max.y), Vec2(0, area.max.y - band)),
        ]
        for (r, a, b) in sides {
            p.gradient(CGPath(rect: r, transform: nil), [(base, 1, 0), (base, 0, 1)], from: a, to: b)
        }
    }
    #endif
}
