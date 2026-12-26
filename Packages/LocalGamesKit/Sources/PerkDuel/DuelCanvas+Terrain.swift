import Foundation
import AppUI
import RealtimeKit
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// The static kitchen pieces of a map, painted once into one bitmap per (map, mirror, tier) (spec 7.3 layers 3
// and 4): counters with cupboard doors, shelves on brackets, mugs, jars, tins, the pan and pot, the fork ladder,
// with a soft contact shade under every standing piece and the window's light across them. Moving pieces are
// sprites (`DuelSprites`); hazards and splats are drawn per frame. `lipRects` are the bands of every standing
// surface the canvas redraws over the figures' feet (layer 12), so a figure stands on the counter, not on a line.

public enum DuelTerrainArt {
    /// Height of a top surface's visible face above its standing line (it recedes into the room).
    public static let topFace: Double = 5
    /// The front lip redrawn over feet: from `lipAbove` above the standing line to `lipBelow` under it.
    public static let lipAbove: Double = 1
    public static let lipBelow: Double = 3

    /// What a map's bitmap covers: the map, every static piece, and room for edges, handles and hooks.
    public static func bounds(_ map: MapBuild) -> AABB {
        var lo = Vec2(0, 0), hi = map.size
        if map.def.id == .dishRack { hi.y += 50 }
        for b in map.boxes {
            lo = Vec2(min(lo.x, b.min.x), min(lo.y, b.min.y))
            hi = Vec2(max(hi.x, b.max.x), max(hi.y, b.max.y))
        }
        for p in map.planks {
            lo = Vec2(min(lo.x, p.a.x, p.b.x), min(lo.y, p.a.y, p.b.y))
            hi = Vec2(max(hi.x, p.a.x, p.b.x), max(hi.y, p.a.y, p.b.y))
        }
        // A chair's legs reach the kitchen floor far below.
        if map.planks.indices.contains(where: { map.plankKinds[$0] == .shelf && hasNothingBelow(map.planks[$0], map: map) }) {
            hi.y = max(hi.y, DuelBackdrop.floorLine(map) - 12)
        }
        return AABB(min: lo - Vec2(16, 80), max: hi + Vec2(16, 12))
    }

    /// The front-lip bands of every static standing surface (box tops and planks), world units.
    public static func lipRects(_ map: MapBuild) -> [AABB] {
        var out: [AABB] = []
        for (i, b) in map.boxes.enumerated() where b.width >= 8 {
            // A wall-like slab (much taller than wide) has no surface anyone stands on in front of.
            if map.boxKinds[i] == .slab && b.height > b.width * 3 { continue }
            out.append(AABB(min: Vec2(b.min.x, b.min.y - lipAbove), max: Vec2(b.max.x, b.min.y + lipBelow)))
        }
        for p in map.planks where abs(p.a.y - p.b.y) < 0.5 {
            out.append(AABB(min: Vec2(p.a.x, p.a.y - lipAbove), max: Vec2(p.b.x, p.a.y + lipBelow)))
        }
        return out
    }

    // MARK: Styles

    struct SlabStyle {
        var top: HexColor
        var body: HexColor
        var doors: Bool
        var grain: Bool
        var flecks: Bool
        var oven: Bool
        var boards: Bool
    }

    static func style(_ id: MapID) -> SlabStyle {
        switch id {
        case .tableEdge, .practice:
            return SlabStyle(top: DuelMaterial.wood, body: DuelMaterial.cabinet, doors: true, grain: true, flecks: false,
                             oven: false, boards: false)
        case .shelfStack:
            return SlabStyle(top: DuelMaterial.woodDeep, body: DuelMaterial.dark(DuelMaterial.woodDeep, 0.12), doors: false,
                             grain: true, flecks: false, oven: false, boards: true)
        case .dishRack:
            return SlabStyle(top: DuelMaterial.stone, body: DuelMaterial.cabinetCream, doors: true, grain: false,
                             flecks: true, oven: false, boards: false)
        case .hob:
            return SlabStyle(top: DuelMaterial.ceramic, body: DuelMaterial.dark(DuelMaterial.ceramic, 0.08), doors: false,
                             grain: false, flecks: false, oven: true, boards: false)
        }
    }

    /// True when no box or other plank lies anywhere under `plank` (a rail standing in open air: a chair's).
    static func hasNothingBelow(_ plank: Plank, map: MapBuild) -> Bool {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = max(plank.a.y, plank.b.y)
        for b in map.boxes where b.min.y > y && b.max.x > x0 && b.min.x < x1 { return false }
        for q in map.planks where q != plank && min(q.a.y, q.b.y) > y && max(q.a.x, q.b.x) > x0 && min(q.a.x, q.b.x) < x1 {
            return false
        }
        return true
    }

    // MARK: Painting

    #if canImport(CoreGraphics)
    /// The static terrain bitmap for `map` at the tier's resolution (`DuelDetail.terrainBitmap`).
    public static func render(map: MapBuild, detail: DuelDetail) -> DuelBitmap? {
        let area = bounds(map)
        let ppu = detail.terrainBitmap(covering: area.size).pixelsPerUnit
        return DuelPaint.render(area, pixelsPerUnit: ppu) { p in paint(p, map: map, area: area) }
    }

    static func paint(_ p: DuelPaint, map: MapBuild, area: AABB) {
        let st = style(map.def.id)
        // Behind everything: shelf brackets, the tap's riser, the ladle's handle.
        for (i, plank) in map.planks.enumerated() where map.plankKinds[i] == .shelf {
            switch fitting(plank, map: map) {
            case .hood: hoodCanopy(p, plank)
            case .rail: railHooks(p, plank, map: map)
            case .shelf:
                if hasNothingBelow(plank, map: map) { chair(p, plank, bottom: DuelBackdrop.floorLine(map)) } else { brackets(p, plank) }
            }
        }
        sinkBasin(p, map: map)
        for (i, plank) in map.planks.enumerated() where map.plankKinds[i] == .tap {
            tapRiser(p, plank, map: map)
        }
        for (i, ball) in map.balls.enumerated() where map.ballKinds[i] == .ladle {
            ladleHandle(p, ball, hookY: hookAbove(ball, map: map))
        }
        shelfDressing(p, map: map)
        wallShadows(p, map: map)
        // Counters and walls.
        for (i, b) in map.boxes.enumerated() where map.boxKinds[i] == .slab {
            if b.height > b.width * 3 { wall(p, b) } else { slab(p, b, st) }
        }
        for h in map.hazards where h.kind == .hobRing { hobRing(p, h) }
        // Contact shades under everything that stands on something.
        for (i, b) in map.boxes.enumerated() where map.boxKinds[i] != .slab {
            p.contactShade(x: b.center.x, y: b.max.y, width: b.width * 1.25)
        }
        for d in map.dynamic {
            switch d.role {
            case .crumblyBox: p.contactShade(x: d.home.x, y: d.home.y + d.half.y, width: d.half.x * 2.4)
            case .tippable where d.kind == .spoonSeesaw: p.contactShade(x: d.home.x, y: d.home.y + 12, width: 34)
            default: break
            }
        }
        // Standing pieces.
        for (i, b) in map.boxes.enumerated() {
            switch map.boxKinds[i] {
            case .slab: break
            case .mug: mug(p, b, handleRight: !map.mirror)
            case .jar: jar(p, b)
            case .saltShaker: shaker(p, b)
            case .glass: glass(p, b)
            case .uprightPlate: uprightPlate(p, b)
            case .tin: tin(p, b)
            case .pan: pan(p, b)
            case .pot: pot(p, b)
            case .kettle: kettle(p, b, spoutRight: spoutRight(map, b))
            case .sponge: sponge(p, b)
            case .butter: butter(p, b)
            case .plateOnCup: eggCup(p, b)
            default: plainBox(p, b)
            }
        }
        for (i, ball) in map.balls.enumerated() {
            switch map.ballKinds[i] {
            case .colander: colander(p, ball)
            default: ladle(p, ball)
            }
        }
        // Planks; the fork's rungs are drawn as one ladder.
        var forkRungs: [Plank] = []
        for (i, plank) in map.planks.enumerated() {
            switch map.plankKinds[i] {
            case .shelf:
                switch fitting(plank, map: map) {
                case .hood: hoodLip(p, plank)
                case .rail: rail(p, plank)
                case .shelf: shelf(p, plank)
                }
            case .knife: knife(p, plank, handleRight: map.mirror)
            case .tap: tap(p, plank, spoutRight: !map.mirror)
            case .rackSlat: slat(p, plank)
            case .panHandle: panHandle(p, plank, map: map)
            case .spatula: spatula(p, plank, out: i < map.plankOut.count ? map.plankOut[i] : 1)
            case .forkLadder: forkRungs.append(plank)
            default: shelf(p, plank)
            }
        }
        if !forkRungs.isEmpty { forkLadders(p, forkRungs) }
        // The spoon see-saw's cork (its spoon is a sprite).
        for d in map.dynamic where d.kind == .spoonSeesaw {
            let r = DuelPaint.round(DuelPaint.rect(d.home.x - 9, d.home.y + 1, d.home.x + 9, d.home.y + 12), 3)
            p.solid(r, DuelMaterial.cork, bounds: r.boundingBox, edge: 0.7)
        }
        lightShaft(p, area: area)
    }

    /// Every piece casts a soft shadow onto the wall behind it, down and to the right (the window is upper left):
    /// a few widening, fading copies of its outline. This is most of the scene's sense of depth.
    static func wallShadows(_ p: DuelPaint, map: MapBuild) {
        let offset = Vec2(7, 9)
        for (spread, alpha) in [(7.0, 0.035), (4.0, 0.045), (1.5, 0.06)] {
            for b in map.boxes {
                let r = DuelPaint.rect(b.min.x + offset.x - spread, b.min.y + offset.y - spread, b.max.x + offset.x + spread,
                                       b.max.y + offset.y + spread)
                p.fill(DuelPaint.round(r, spread + 2), DuelMaterial.ink, alpha)
            }
            for q in map.planks {
                let r = DuelPaint.rect(min(q.a.x, q.b.x) + offset.x - spread, min(q.a.y, q.b.y) + offset.y - spread,
                                       max(q.a.x, q.b.x) + offset.x + spread, max(q.a.y, q.b.y) + 5 + offset.y + spread)
                p.fill(DuelPaint.round(r, spread + 2), DuelMaterial.ink, alpha)
            }
            for c in map.balls {
                let r = c.radius + spread
                p.fillEllipse(CGRect(x: c.center.x + offset.x - r, y: c.center.y + offset.y - r, width: r * 2, height: r * 2),
                              DuelMaterial.ink, alpha)
            }
        }
    }

    // MARK: Counters

    static func slab(_ p: DuelPaint, _ b: Box, _ st: SlabStyle) {
        let x0 = b.min.x, x1 = b.max.x, y0 = b.min.y, y1 = b.max.y
        let board = min(9.0, b.height * 0.4)
        // The body under the top board.
        let body = DuelPaint.rect(x0 + 1, y0 + board, x1 - 1, y1)
        p.gradient(CGPath(rect: body, transform: nil),
                   [(DuelMaterial.dark(st.body, 0.12), 1, 0), (st.body, 1, 0.12), (DuelMaterial.dark(st.body, 0.1), 1, 1)],
                   from: Vec2(x0, y0 + board), to: Vec2(x0, y1))
        if st.boards {
            // Floorboards seen end on: a few thick planks.
            var y = y0 + board + 9
            while y < y1 - 2 {
                p.line(Vec2(x0 + 1, y), Vec2(x1 - 1, y), DuelMaterial.dark(st.body, 0.35), 0.55, width: 0.8)
                y += 11
            }
        }
        if st.doors && b.height > 40 {
            let n = max(1, Int(((x1 - x0) / 76).rounded()))
            let w = (x1 - x0 - 6) / Double(n)
            for k in 0..<n {
                let dx0 = x0 + 3 + Double(k) * w + 2, dx1 = dx0 + w - 4
                let door = DuelPaint.round(DuelPaint.rect(dx0, y0 + board + 5, dx1, y1 - 2), 2.5)
                p.solid(door, st.body, bounds: door.boundingBox, edge: 0.7, gloss: 0.18)
                let inset = DuelPaint.round(DuelPaint.rect(dx0 + 7, y0 + board + 13, dx1 - 7, y1 - 10), 2)
                p.stroke(inset, DuelMaterial.dark(st.body, 0.3), 0.5, width: 0.9)
                p.stroke(inset, DuelMaterial.light(st.body, 0.4), 0.35, width: 0.4)
                let kx = k.isMultiple(of: 2) ? dx1 - 9 : dx0 + 9
                p.ball(at: Vec2(kx, y0 + board + 16), radius: 2.4, DuelMaterial.woodPale, edge: 0.5)
            }
        }
        if st.oven && b.height > 50 {
            let w = min(x1 - x0 - 40, 260.0)
            let cx = (x0 + x1) / 2
            let door = DuelPaint.round(DuelPaint.rect(cx - w / 2, y0 + board + 22, cx + w / 2, y1 - 4), 4)
            p.solid(door, DuelMaterial.light(st.body, 0.05), bounds: door.boundingBox, edge: 0.8, gloss: 0.2)
            let window = DuelPaint.round(DuelPaint.rect(cx - w / 2 + 16, y0 + board + 34, cx + w / 2 - 16, y1 - 18), 6)
            p.gradient(window, [(DuelMaterial.iron, 0.85, 0), (DuelMaterial.dark(DuelMaterial.iron, 0.2), 0.9, 1)],
                       from: Vec2(cx, y0 + board + 34), to: Vec2(cx, y1 - 18))
            p.fill(DuelPaint.round(DuelPaint.rect(cx - w / 2 + 22, y0 + board + 38, cx - w / 2 + 70, y0 + board + 42), 2),
                   DuelMaterial.chalk, 0.18)
            p.line(Vec2(cx - w / 2 + 20, y0 + board + 28), Vec2(cx + w / 2 - 20, y0 + board + 28), DuelMaterial.steel, 1, width: 2.2)
            teaTowel(p, x: cx + w * 0.3, y: y0 + board + 28)
            // Knobs along the front.
            var kx = x0 + 22
            while kx < x1 - 16 {
                p.ball(at: Vec2(kx, y0 + board + 12), radius: 3.6, DuelMaterial.steel, edge: 0.5)
                kx += 34
            }
        }
        if st.flecks {
            for k in 0..<Int((x1 - x0) / 3) {
                let q = Vec2(x0 + DuelPaint.noise(k, 21) * (x1 - x0), y0 + 1 + DuelPaint.noise(k, 23) * (board - 2))
                p.fillEllipse(CGRect(x: q.x - 0.5, y: q.y - 0.4, width: 1, height: 0.8), KitchenStone.fleck, 0.6)
            }
        }
        // The top board: its receding face above the line, its front edge below.
        let face = DuelPaint.rect(x0, y0 - topFace, x1, y0)
        p.gradient(CGPath(rect: face, transform: nil),
                   [(DuelMaterial.dark(st.top, 0.1), 1, 0), (DuelMaterial.light(st.top, 0.12), 1, 1)],
                   from: Vec2(x0, y0 - topFace), to: Vec2(x0, y0))
        let front = DuelPaint.round(DuelPaint.rect(x0, y0, x1, y0 + board), 1.5)
        p.solid(front, st.top, bounds: front.boundingBox, edge: 0.8, gloss: 0.3)
        if st.grain {
            for k in 0..<3 {
                let y = y0 + 2 + Double(k) * (board - 3) / 2.5
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x0 + 3, y: y))
                var x = x0 + 3
                while x < x1 - 3 {
                    x += 24
                    path.addLine(to: CGPoint(x: min(x, x1 - 3), y: y + sin(x * 0.05 + Double(k)) * 0.5))
                }
                p.stroke(path, DuelMaterial.dark(st.top, 0.35), 0.3, width: 0.4)
            }
        }
        p.line(Vec2(x0 + 1.5, y0 + 0.4), Vec2(x1 - 1.5, y0 + 0.4), DuelMaterial.chalk, 0.55, width: 0.7)
        // Shade where the top board meets the body.
        p.fill(DuelPaint.rect(x0 + 1, y0 + board, x1 - 1, y0 + board + 2.5), DuelMaterial.ink, 0.12)
    }

    /// A tall cupboard side (a wall to cling to).
    static func wall(_ p: DuelPaint, _ b: Box) {
        let r = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.max.y), 2)
        p.solid(r, DuelMaterial.cabinetCream, bounds: r.boundingBox, edge: 0.8, gloss: 0.2)
        p.line(Vec2(b.max.x - 2, b.min.y + 2), Vec2(b.max.x - 2, b.max.y), DuelMaterial.ink, 0.12, width: 2)
    }

    static func plainBox(_ p: DuelPaint, _ b: Box) {
        let r = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.max.y), 2)
        p.solid(r, DuelMaterial.woodPale, bounds: r.boundingBox)
    }

    static func hobRing(_ p: DuelPaint, _ h: Hazard) {
        let r = DuelPaint.round(DuelPaint.rect(h.x0 + 4, h.y0 - 3, h.x1 - 4, h.y0 + 2), 2)
        p.fill(r, DuelMaterial.iron)
        p.line(Vec2(h.x0 + 6, h.y0 - 2.6), Vec2(h.x1 - 6, h.y0 - 2.6), DuelMaterial.steel, 0.45, width: 0.6)
        var x = h.x0 + 10
        while x < h.x1 - 8 {
            p.line(Vec2(x, h.y0 - 3), Vec2(x, h.y0 + 1.5), DuelMaterial.dark(DuelMaterial.iron, 0.3), 0.9, width: 0.8)
            x += 9
        }
    }

    // MARK: Standing pieces

    static func mug(_ p: DuelPaint, _ b: Box, handleRight: Bool) {
        let side = handleRight ? b.max.x : b.min.x, dir = handleRight ? 1.0 : -1.0
        let handle = CGMutablePath()
        handle.move(to: CGPoint(x: side - dir, y: b.min.y + 9))
        handle.addCurve(to: CGPoint(x: side - dir, y: b.max.y - 11), control1: CGPoint(x: side + dir * 13, y: b.min.y + 7),
                        control2: CGPoint(x: side + dir * 13, y: b.max.y - 9))
        p.stroke(handle, DuelMaterial.dark(DuelMaterial.mug, 0.4), 1, width: 5.2)
        p.stroke(handle, DuelMaterial.mug, 1, width: 3.6)
        let body = CGMutablePath()
        body.addRoundedRect(in: DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.max.y), cornerWidth: 4, cornerHeight: 4)
        p.cylinder(body, DuelMaterial.mug, bounds: body.boundingBox)
        p.fill(DuelPaint.rect(b.min.x + 1, b.min.y + 10, b.max.x - 1, b.min.y + 13), DuelMaterial.chalk, 0.55)
        rim(p, b, DuelMaterial.dark(DuelMaterial.mug, 0.45))
    }

    /// The open top of a vessel: a dark ellipse with a lit lip, inside the top face.
    static func rim(_ p: DuelPaint, _ b: Box, _ inside: HexColor) {
        let r = DuelPaint.rect(b.min.x + 1.5, b.min.y - topFace + 0.5, b.max.x - 1.5, b.min.y + 1.5)
        p.fillEllipse(r, DuelMaterial.light(inside, 0.1))
        p.fillEllipse(r.insetBy(dx: 2.2, dy: 1.2), inside)
        p.stroke(CGPath(ellipseIn: r, transform: nil), DuelMaterial.chalk, 0.6, width: 0.6)
    }

    static func jar(_ p: DuelPaint, _ b: Box) {
        let lidH = 7.0
        let body = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y + lidH - 1, b.max.x, b.max.y), 5)
        p.fill(body, DuelMaterial.glass, 0.6)
        let jam = DuelPaint.round(DuelPaint.rect(b.min.x + 2, b.min.y + lidH + 9, b.max.x - 2, b.max.y - 2), 4)
        p.cylinder(jam, DuelMaterial.jam, bounds: jam.boundingBox, shine: 0.25, edge: 0)
        p.cylinder(body, DuelMaterial.glass, bounds: body.boundingBox, shine: 0.7, edge: 0.7)
        p.fill(DuelPaint.round(DuelPaint.rect(b.min.x + 5, b.min.y + 20, b.max.x - 5, b.min.y + 34), 2), DuelMaterial.chalk, 0.85)
        p.line(Vec2(b.min.x + 9, b.min.y + 25), Vec2(b.max.x - 9, b.min.y + 25), DuelMaterial.glaze, 0.9, width: 1.4)
        p.line(Vec2(b.min.x + 11, b.min.y + 29), Vec2(b.max.x - 12, b.min.y + 29), DuelMaterial.ink, 0.25, width: 0.8)
        let lid = DuelPaint.round(DuelPaint.rect(b.min.x - 1, b.min.y, b.max.x + 1, b.min.y + lidH), 2)
        p.cylinder(lid, DuelMaterial.glaze, bounds: lid.boundingBox, shine: 0.5, edge: 0.7)
        for k in 0..<6 {
            let x = b.min.x + 2 + Double(k) * (b.width - 2) / 6
            p.line(Vec2(x, b.min.y + 1.5), Vec2(x, b.min.y + lidH - 1.5), DuelMaterial.dark(DuelMaterial.glaze, 0.3), 0.4, width: 0.5)
        }
    }

    static func shaker(_ p: DuelPaint, _ b: Box) {
        let capH = 10.0
        let body = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y + capH - 1, b.max.x, b.max.y), 3)
        let salt = DuelPaint.round(DuelPaint.rect(b.min.x + 1.5, b.min.y + capH + 7, b.max.x - 1.5, b.max.y - 1.5), 2)
        p.fill(body, DuelMaterial.glass, 0.55)
        p.cylinder(salt, DuelMaterial.chalk.mixed(with: DuelMaterial.stone, amount: 0.2), bounds: salt.boundingBox, shine: 0.3, edge: 0)
        p.cylinder(body, DuelMaterial.glass, bounds: body.boundingBox, shine: 0.75, edge: 0.6)
        let cap = CGMutablePath()
        cap.move(to: CGPoint(x: b.min.x, y: b.min.y + capH))
        cap.addLine(to: CGPoint(x: b.min.x, y: b.min.y + 4))
        cap.addQuadCurve(to: CGPoint(x: b.max.x, y: b.min.y + 4), control: CGPoint(x: b.center.x, y: b.min.y - 3))
        cap.addLine(to: CGPoint(x: b.max.x, y: b.min.y + capH))
        cap.closeSubpath()
        p.cylinder(cap, DuelMaterial.steel, bounds: cap.boundingBox, shine: 0.65, edge: 0.6)
        for k in -1...1 {
            p.fillEllipse(CGRect(x: b.center.x + Double(k) * 4 - 0.6, y: b.min.y + 2.2, width: 1.2, height: 1.2),
                          DuelMaterial.steelDeep)
        }
    }

    static func glass(_ p: DuelPaint, _ b: Box) {
        let body = CGMutablePath()
        body.move(to: CGPoint(x: b.min.x, y: b.min.y))
        body.addLine(to: CGPoint(x: b.max.x, y: b.min.y))
        body.addLine(to: CGPoint(x: b.max.x - 2, y: b.max.y))
        body.addLine(to: CGPoint(x: b.min.x + 2, y: b.max.y))
        body.closeSubpath()
        p.fill(body, DuelMaterial.glass, 0.45)
        p.fill(DuelPaint.rect(b.min.x + 2, b.min.y + 16, b.max.x - 2, b.max.y - 3), DuelMaterial.glass.mixed(with: KitchenSky.blue, amount: 0.3), 0.5)
        p.cylinder(body, DuelMaterial.glass, bounds: body.boundingBox, shine: 0.85, edge: 0.6)
        p.fill(DuelPaint.rect(b.min.x + 2.5, b.max.y - 4, b.max.x - 2.5, b.max.y - 1), DuelMaterial.glass, 0.8)
    }

    static func uprightPlate(_ p: DuelPaint, _ b: Box) {
        let r = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.max.y), b.width / 2)
        p.solid(r, DuelMaterial.ceramic, bounds: r.boundingBox, edge: 0.6, gloss: 0.4)
        p.line(Vec2(b.center.x - 1, b.min.y + 6), Vec2(b.center.x - 1, b.max.y - 6), DuelMaterial.glaze, 0.8, width: 1)
    }

    static func tin(_ p: DuelPaint, _ b: Box) {
        let body = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.max.y), 2)
        p.cylinder(body, DuelMaterial.steel, bounds: body.boundingBox, shine: 0.7)
        let label = DuelPaint.rect(b.min.x + 0.5, b.min.y + 9, b.max.x - 0.5, b.max.y - 8)
        p.cylinder(CGPath(rect: label, transform: nil), KitchenPalette.glazes[1].mixed(with: KitchenPalette.stoneware, amount: 0.5),
                   bounds: label, shine: 0.3, edge: 0)
        p.fill(DuelPaint.round(DuelPaint.rect(b.min.x + 7, b.min.y + 14, b.max.x - 7, b.max.y - 13), 1.5), DuelMaterial.chalk, 0.75)
        for y in [b.min.y + 3, b.max.y - 3] {
            p.line(Vec2(b.min.x + 1, y), Vec2(b.max.x - 1, y), DuelMaterial.steelDeep, 0.6, width: 0.6)
        }
    }

    static func pan(_ p: DuelPaint, _ b: Box) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: b.min.x, y: b.min.y))
        path.addLine(to: CGPoint(x: b.max.x, y: b.min.y))
        path.addLine(to: CGPoint(x: b.max.x - 7, y: b.max.y))
        path.addLine(to: CGPoint(x: b.min.x + 7, y: b.max.y))
        path.closeSubpath()
        p.cylinder(path, DuelMaterial.iron, bounds: path.boundingBox, shine: 0.18)
        p.fill(DuelPaint.round(DuelPaint.rect(b.min.x - 1, b.min.y - 1, b.max.x + 1, b.min.y + 2.5), 1.2), DuelMaterial.steel)
        p.line(Vec2(b.min.x + 2, b.min.y - 0.5), Vec2(b.max.x - 2, b.min.y - 0.5), DuelMaterial.chalk, 0.5, width: 0.5)
    }

    static func pot(_ p: DuelPaint, _ b: Box) {
        for side in [-1.0, 1.0] {
            let x = side < 0 ? b.min.x : b.max.x
            let loop = CGMutablePath()
            loop.addRoundedRect(in: DuelPaint.rect(x - 7, b.min.y + 8, x + 7, b.min.y + 15), cornerWidth: 3, cornerHeight: 3)
            p.stroke(loop, DuelMaterial.steelDeep, 1, width: 2.4)
        }
        let body = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.max.y), 3)
        p.cylinder(body, DuelMaterial.steel, bounds: body.boundingBox, shine: 0.7)
        p.fill(DuelPaint.round(DuelPaint.rect(b.min.x - 1.5, b.min.y - 1, b.max.x + 1.5, b.min.y + 3), 1.5), DuelMaterial.light(DuelMaterial.steel, 0.2))
        p.line(Vec2(b.min.x + 1, b.max.y - 6), Vec2(b.max.x - 1, b.max.y - 6), DuelMaterial.steelDeep, 0.5, width: 0.6)
    }

    static func spoutRight(_ map: MapBuild, _ b: Box) -> Bool {
        let vents = map.hazards.filter { $0.kind == .steamVent && abs(($0.x0 + $0.x1) / 2 - b.center.x) < 90 && $0.y1 > b.min.y - 4 }
        if let v = vents.first { return (v.x0 + v.x1) / 2 >= b.center.x }
        return !map.mirror
    }

    static func kettle(_ p: DuelPaint, _ b: Box, spoutRight: Bool) {
        let d = spoutRight ? 1.0 : -1.0
        let side = spoutRight ? b.max.x : b.min.x
        // Spout rising toward the vent side, handle arching over the top.
        let spout = CGMutablePath()
        spout.move(to: CGPoint(x: side - d * 6, y: b.max.y - 14))
        spout.addQuadCurve(to: CGPoint(x: side + d * 13, y: b.min.y + 14), control: CGPoint(x: side + d * 8, y: b.max.y - 12))
        p.stroke(spout, DuelMaterial.steelDeep, 1, width: 7)
        p.stroke(spout, DuelMaterial.steel, 1, width: 5)
        let handle = CGMutablePath()
        handle.move(to: CGPoint(x: b.min.x + 12, y: b.min.y + 4))
        handle.addCurve(to: CGPoint(x: b.max.x - 12, y: b.min.y + 4), control1: CGPoint(x: b.min.x + 12, y: b.min.y - 14),
                        control2: CGPoint(x: b.max.x - 12, y: b.min.y - 14))
        p.stroke(handle, DuelMaterial.rubber, 1, width: 4)
        let body = CGMutablePath()
        body.move(to: CGPoint(x: b.min.x + 4, y: b.max.y))
        body.addCurve(to: CGPoint(x: b.min.x + 14, y: b.min.y + 2), control1: CGPoint(x: b.min.x - 4, y: b.max.y - 22),
                      control2: CGPoint(x: b.min.x + 4, y: b.min.y + 6))
        body.addLine(to: CGPoint(x: b.max.x - 14, y: b.min.y + 2))
        body.addCurve(to: CGPoint(x: b.max.x - 4, y: b.max.y), control1: CGPoint(x: b.max.x - 4, y: b.min.y + 6),
                      control2: CGPoint(x: b.max.x + 4, y: b.max.y - 22))
        body.closeSubpath()
        p.cylinder(body, DuelMaterial.steel, bounds: body.boundingBox, shine: 0.75)
        p.solid(DuelPaint.round(DuelPaint.rect(b.center.x - 6, b.min.y - 3, b.center.x + 6, b.min.y + 3), 2.5),
                DuelMaterial.rubber, bounds: DuelPaint.rect(b.center.x - 6, b.min.y - 3, b.center.x + 6, b.min.y + 3), edge: 0.5, gloss: 0.15)
        p.fill(DuelPaint.rect(b.min.x + 2, b.max.y - 3, b.max.x - 2, b.max.y), DuelMaterial.steelDeep, 0.8)
    }

    static func sponge(_ p: DuelPaint, _ b: Box) {
        let pad = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.min.y + 6), 2)
        let foam = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y + 5, b.max.x, b.max.y), 3)
        p.solid(foam, DuelMaterial.sponge, bounds: foam.boundingBox, edge: 0.7, gloss: 0.25)
        for k in 0..<18 {
            let q = Vec2(b.min.x + 3 + DuelPaint.noise(k, 31) * (b.width - 6), b.min.y + 8 + DuelPaint.noise(k, 37) * (b.height - 10))
            let r = 0.6 + DuelPaint.noise(k, 41) * 0.9
            p.fillEllipse(CGRect(x: q.x - r, y: q.y - r, width: r * 2, height: r * 2), DuelMaterial.dark(DuelMaterial.sponge, 0.3), 0.55)
        }
        p.solid(pad, DuelMaterial.scourer, bounds: pad.boundingBox, edge: 0.7, gloss: 0.2)
    }

    static func butter(_ p: DuelPaint, _ b: Box) {
        let dish = DuelPaint.round(DuelPaint.rect(b.min.x - 5, b.max.y - 3, b.max.x + 5, b.max.y), 1.5)
        p.solid(dish, DuelMaterial.ceramic, bounds: dish.boundingBox, edge: 0.5)
        let block = DuelPaint.round(DuelPaint.rect(b.min.x, b.min.y, b.max.x, b.max.y - 2.5), 3)
        p.solid(block, DuelMaterial.butter, bounds: block.boundingBox, edge: 0.7, gloss: 0.55)
        let curl = CGMutablePath()
        curl.move(to: CGPoint(x: b.min.x + 10, y: b.min.y + 3))
        curl.addQuadCurve(to: CGPoint(x: b.max.x - 12, y: b.min.y + 4), control: CGPoint(x: b.center.x, y: b.min.y + 7))
        p.stroke(curl, DuelMaterial.dark(DuelMaterial.butter, 0.25), 0.5, width: 0.8)
    }

    static func eggCup(_ p: DuelPaint, _ b: Box) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: b.min.x - 3, y: b.min.y))
        path.addLine(to: CGPoint(x: b.max.x + 3, y: b.min.y))
        path.addQuadCurve(to: CGPoint(x: b.center.x + 2.5, y: b.min.y + 14), control: CGPoint(x: b.max.x + 2, y: b.min.y + 12))
        path.addLine(to: CGPoint(x: b.center.x + 2.5, y: b.max.y - 4))
        path.addLine(to: CGPoint(x: b.max.x, y: b.max.y))
        path.addLine(to: CGPoint(x: b.min.x, y: b.max.y))
        path.addLine(to: CGPoint(x: b.center.x - 2.5, y: b.max.y - 4))
        path.addLine(to: CGPoint(x: b.center.x - 2.5, y: b.min.y + 14))
        path.addQuadCurve(to: CGPoint(x: b.min.x - 3, y: b.min.y), control: CGPoint(x: b.min.x - 2, y: b.min.y + 12))
        path.closeSubpath()
        p.cylinder(path, DuelMaterial.glaze, bounds: path.boundingBox, shine: 0.5, edge: 0.6)
    }

    static func colander(_ p: DuelPaint, _ ball: Ball) {
        let c = ball.center, r = ball.radius
        let dome = CGMutablePath()
        dome.addArc(center: c.cgPoint, radius: CGFloat(r), startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
        dome.closeSubpath()
        p.cylinder(dome, DuelMaterial.steel, bounds: dome.boundingBox, shine: 0.6)
        for row in 0..<3 {
            let rr = r * (0.35 + 0.22 * Double(row))
            let n = 4 + row * 2
            for k in 0..<n {
                let a = Double.pi + Double.pi * (Double(k) + 0.5) / Double(n)
                let q = c + Vec2(cos(a) * rr, sin(a) * rr * 0.92)
                p.fillEllipse(CGRect(x: q.x - 1.1, y: q.y - 1.1, width: 2.2, height: 2.2), DuelMaterial.steelDeep, 0.75)
            }
        }
        p.fill(DuelPaint.round(DuelPaint.rect(c.x - r - 2, c.y - 2.5, c.x + r + 2, c.y), 1.2), DuelMaterial.steelDeep)
    }

    /// The ladle's handle up to its hook: on the rail above it when there is one, else 56 u up the wall.
    static func ladleHandle(_ p: DuelPaint, _ ball: Ball, hookY: Double?) {
        let top = ball.center.y - ball.radius
        let end = hookY.map { $0 + 3 } ?? top - 56
        p.line(Vec2(ball.center.x + 4, top + 2), Vec2(ball.center.x + 2, end), DuelMaterial.steelDeep, 1, width: 3.4)
        p.line(Vec2(ball.center.x + 4, top + 2), Vec2(ball.center.x + 2, end), DuelMaterial.steel, 1, width: 2)
        let hook = CGMutablePath()
        hook.addArc(center: CGPoint(x: ball.center.x - 1, y: end - 1), radius: 3, startAngle: 0, endAngle: .pi * 1.2, clockwise: true)
        p.stroke(hook, DuelMaterial.steelDeep, 1, width: 1.6)
    }

    /// The y of a shelf plank the ladle hangs from: over its centre and at most 50 u above its bowl.
    static func hookAbove(_ ball: Ball, map: MapBuild) -> Double? {
        var best: Double?
        for (i, q) in map.planks.enumerated() where map.plankKinds[i] == .shelf {
            let y = q.a.y, top = ball.center.y - ball.radius
            guard min(q.a.x, q.b.x) < ball.center.x, max(q.a.x, q.b.x) > ball.center.x, y < top, top - y <= 50 else { continue }
            if best == nil || y > best! { best = y }
        }
        return best
    }

    static func ladle(_ p: DuelPaint, _ ball: Ball) {
        p.ball(at: ball.center, radius: ball.radius, DuelMaterial.steel, edge: 0.8)
        let mouth = DuelPaint.rect(ball.center.x - ball.radius + 2, ball.center.y - ball.radius * 0.35 - 2,
                                   ball.center.x + ball.radius - 2, ball.center.y - ball.radius * 0.35 + 3)
        p.fillEllipse(mouth, DuelMaterial.steelDeep, 0.65)
    }

    // MARK: Planks

    static func shelf(_ p: DuelPaint, _ plank: Plank) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let face = DuelPaint.rect(x0, y - topFace + 1.5, x1, y)
        p.fill(face, DuelMaterial.dark(DuelMaterial.wood, 0.05))
        let board = DuelPaint.round(DuelPaint.rect(x0, y, x1, y + 5), 1.2)
        p.solid(board, DuelMaterial.wood, bounds: board.boundingBox, edge: 0.7, gloss: 0.35)
        p.line(Vec2(x0 + 1, y + 0.3), Vec2(x1 - 1, y + 0.3), DuelMaterial.chalk, 0.5, width: 0.5)
        p.fill(DuelPaint.rect(x0 + 2, y + 5, x1 - 2, y + 7), DuelMaterial.ink, 0.1)
    }

    static func brackets(_ p: DuelPaint, _ plank: Plank) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let length = x1 - x0
        let xs: [Double] = length > 90 ? [x0 + length * 0.16, x1 - length * 0.16] : [(x0 + x1) / 2]
        for x in xs {
            let br = CGMutablePath()
            br.move(to: CGPoint(x: x - 2, y: y + 4))
            br.addLine(to: CGPoint(x: x + 2, y: y + 4))
            br.addLine(to: CGPoint(x: x + 2, y: y + 20))
            br.addQuadCurve(to: CGPoint(x: x - 2, y: y + 22), control: CGPoint(x: x, y: y + 23))
            br.closeSubpath()
            p.fill(br, DuelMaterial.dark(DuelMaterial.wood, 0.3))
        }
    }

    /// The back of a chair under its top rail: two posts to the floor and a lower slat.
    static func chair(_ p: DuelPaint, _ plank: Plank, bottom: Double) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        for x in [x0 + 5, x1 - 5] {
            let post = DuelPaint.round(DuelPaint.rect(x - 3.5, y + 2, x + 3.5, bottom), 2.5)
            p.cylinder(post, DuelMaterial.dark(DuelMaterial.wood, 0.08), bounds: post.boundingBox, shine: 0.35, edge: 0.6)
        }
        for dy in [34.0, 62.0] {
            let slat = DuelPaint.round(DuelPaint.rect(x0 + 3, y + dy, x1 - 3, y + dy + 6), 2)
            p.solid(slat, DuelMaterial.dark(DuelMaterial.wood, 0.05), bounds: slat.boundingBox, edge: 0.6)
        }
    }

    static func knife(_ p: DuelPaint, _ plank: Plank, handleRight: Bool) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let handleLen = min(34.0, (x1 - x0) * 0.32)
        let hx0 = handleRight ? x1 - handleLen : x0, hx1 = handleRight ? x1 : x0 + handleLen
        let bx0 = handleRight ? x0 : hx1, bx1 = handleRight ? hx0 : x1
        let r = DuelPaint.rect(bx0, y, bx1, y + 4.5)
        p.solid(CGPath(roundedRect: r, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil), DuelMaterial.steel, bounds: r, edge: 0.6, gloss: 0.5)
        p.line(Vec2(bx0 + 2, y + 3.6), Vec2(bx1 - 2, y + 3.6), DuelMaterial.chalk, 0.7, width: 0.5)
        let handle = DuelPaint.round(DuelPaint.rect(hx0, y - 0.5, hx1, y + 5.5), 2.4)
        p.solid(handle, DuelMaterial.woodDeep, bounds: handle.boundingBox, edge: 0.6, gloss: 0.25)
        for k in 0..<2 {
            let rx = hx0 + handleLen * (0.3 + 0.4 * Double(k))
            p.fillEllipse(CGRect(x: rx - 0.9, y: y + 1.6, width: 1.8, height: 1.8), DuelMaterial.steel)
        }
    }

    /// The tap's upright pipe: it stands on the nearest counter or rim beside the tap's wall end and joins the
    /// spout with an elbow.
    static func tapRiser(_ p: DuelPaint, _ plank: Plank, map: MapBuild) {
        let rightEnd = map.mirror
        let end = rightEnd ? max(plank.a.x, plank.b.x) : min(plank.a.x, plank.b.x)
        let y = plank.a.y
        var x = end + (rightEnd ? -3 : 3)
        var floor = y + 80
        var best = Double.infinity
        for b in map.boxes where b.min.y > y {
            let edge = rightEnd ? b.min.x + 8 : b.max.x - 8
            let d = abs(edge - end)
            if d < 50 && d < best && (rightEnd ? edge >= end - 50 : edge <= end + 50) {
                best = d
                x = edge
                floor = b.min.y
            }
        }
        let r = DuelPaint.round(DuelPaint.rect(x - 4, y, x + 4, floor), 3)
        p.cylinder(r, DuelMaterial.steel, bounds: r.boundingBox, shine: 0.7)
        let arm = DuelPaint.round(DuelPaint.rect(min(x, end), y, max(x, end) + 1, y + 6), 3)
        p.cylinder(arm, DuelMaterial.steel, bounds: arm.boundingBox, shine: 0.8)
        let foot = DuelPaint.round(DuelPaint.rect(x - 7, floor - 4, x + 7, floor), 1.5)
        p.solid(foot, DuelMaterial.steel, bounds: foot.boundingBox, edge: 0.5)
    }

    /// The Dish Rack's sink seen cut through: the back of a steel basin between the rim and the draining board,
    /// with water at the bottom. Behind the play plane: figures fall in front of it.
    static func sinkBasin(_ p: DuelPaint, map: MapBuild) {
        guard map.def.id == .dishRack else { return }
        let slabs = map.boxes.enumerated().filter { map.boxKinds[$0.offset] == .slab }.map(\.element).sorted { $0.min.x < $1.min.x }
        guard slabs.count >= 2 else { return }
        let left = slabs[0], right = slabs[1]
        let x0 = left.max.x, x1 = right.min.x
        guard x1 - x0 > 40 else { return }
        let top = max(left.min.y, right.min.y) + 4
        let bottom = map.size.y + 46
        let basin = CGMutablePath()
        basin.move(to: CGPoint(x: x0, y: top))
        basin.addLine(to: CGPoint(x: x0 + 6, y: bottom - 18))
        basin.addQuadCurve(to: CGPoint(x: x0 + 26, y: bottom), control: CGPoint(x: x0 + 7, y: bottom))
        basin.addLine(to: CGPoint(x: x1 - 26, y: bottom))
        basin.addQuadCurve(to: CGPoint(x: x1 - 6, y: bottom - 18), control: CGPoint(x: x1 - 7, y: bottom))
        basin.addLine(to: CGPoint(x: x1, y: top))
        basin.closeSubpath()
        p.gradient(basin, [(DuelMaterial.dark(DuelMaterial.steel, 0.18), 1, 0), (DuelMaterial.steel, 1, 0.5),
                           (DuelMaterial.dark(DuelMaterial.steel, 0.25), 1, 1)], from: Vec2(x0, top), to: Vec2(x1, top))
        p.stroke(basin, DuelMaterial.steelDeep, 0.8, width: 0.8)
        let water = DuelPaint.round(DuelPaint.rect(x0 + 8, bottom - 26, x1 - 8, bottom - 2), 10)
        p.fill(water, KitchenSky.blue.mixed(with: DuelMaterial.steel, amount: 0.3), 0.85)
        p.line(Vec2(x0 + 14, bottom - 25), Vec2(x1 - 14, bottom - 25), DuelMaterial.chalk, 0.7, width: 1)
        p.fillEllipse(DuelPaint.rect((x0 + x1) / 2 - 9, bottom - 6, (x0 + x1) / 2 + 9, bottom - 1), DuelMaterial.steelDeep)
    }

    static func tap(_ p: DuelPaint, _ plank: Plank, spoutRight: Bool) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let pipe = DuelPaint.round(DuelPaint.rect(x0, y, x1, y + 6), 3)
        p.cylinder(pipe, DuelMaterial.steel, bounds: pipe.boundingBox, shine: 0.8)
        let tipX = spoutRight ? x1 : x0
        let nozzle = DuelPaint.round(DuelPaint.rect(tipX - 4, y + 2, tipX + 4, y + 14), 2.5)
        p.cylinder(nozzle, DuelMaterial.steel, bounds: nozzle.boundingBox, shine: 0.7)
        p.fill(DuelPaint.round(DuelPaint.rect(tipX - 3, y + 12, tipX + 3, y + 14), 1), DuelMaterial.steelDeep)
    }

    static func slat(_ p: DuelPaint, _ plank: Plank) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let bar = DuelPaint.round(DuelPaint.rect(x0, y, x1, y + 3.6), 1.8)
        p.solid(bar, DuelMaterial.chalk.mixed(with: DuelMaterial.steel, amount: 0.5), bounds: bar.boundingBox, edge: 0.6, gloss: 0.5)
        for x in [x0 + 4, x1 - 4] {
            p.line(Vec2(x, y + 3.6), Vec2(x, y + 9), DuelMaterial.steelDeep, 0.6, width: 1.2)
        }
    }

    static func panHandle(_ p: DuelPaint, _ plank: Plank, map: MapBuild) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let bar = DuelPaint.round(DuelPaint.rect(x0 - 2, y, x1, y + 5), 2.5)
        p.cylinder(bar, DuelMaterial.iron, bounds: bar.boundingBox, shine: 0.22)
        // The far end, away from the pan, has a hanging hole.
        let farRight = !map.mirror
        let hx = farRight ? x1 - 7 : x0 + 7
        p.fillEllipse(CGRect(x: hx - 2, y: y + 1, width: 4, height: 3), DuelMaterial.dark(DuelMaterial.iron, 0.4))
    }

    static func spatula(_ p: DuelPaint, _ plank: Plank, out: Double) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let bladeRight = out >= 0
        let length = x1 - x0
        let bx0 = bladeRight ? x0 + length * 0.38 : x0, bx1 = bladeRight ? x1 : x1 - length * 0.38
        let hx0 = bladeRight ? x0 - 30 : bx1, hx1 = bladeRight ? bx0 : x1 + 30
        let handle = DuelPaint.round(DuelPaint.rect(hx0, y + 0.5, hx1, y + 4), 1.6)
        p.solid(handle, DuelMaterial.wood, bounds: handle.boundingBox, edge: 0.6)
        let blade = DuelPaint.round(DuelPaint.rect(bx0, y, bx1, y + 3.4), 1.6)
        p.solid(blade, DuelMaterial.silicone, bounds: blade.boundingBox, edge: 0.6, gloss: 0.45)
        var x = bx0 + 6
        while x < bx1 - 4 {
            p.line(Vec2(x, y + 0.8), Vec2(x + 3, y + 0.8), DuelMaterial.dark(DuelMaterial.silicone, 0.3), 0.6, width: 0.7)
            x += 8
        }
    }

    static func forkLadders(_ p: DuelPaint, _ rungs: [Plank]) {
        // Group rungs by their centre x (one fork each).
        var groups: [[Plank]] = []
        for r in rungs.sorted(by: { $0.a.y > $1.a.y }) {
            let cx = (r.a.x + r.b.x) / 2
            if let k = groups.firstIndex(where: { abs(($0[0].a.x + $0[0].b.x) / 2 - cx) < 2 }) {
                groups[k].append(r)
            } else {
                groups.append([r])
            }
        }
        for g in groups {
            let low = g[0], high = g[g.count - 1]
            let x0 = min(low.a.x, low.b.x), x1 = max(low.a.x, low.b.x), cx = (x0 + x1) / 2
            let base = low.a.y + 26
            // The handle down to the floor, the two outer tines up past the top rung.
            let stem = DuelPaint.round(DuelPaint.rect(cx - 3, low.a.y, cx + 3, base), 2)
            p.cylinder(stem, DuelMaterial.steel, bounds: stem.boundingBox, shine: 0.7)
            for x in [x0 + 1.5, x1 - 1.5] {
                let rail = DuelPaint.round(DuelPaint.rect(x - 1.6, high.a.y - 10, x + 1.6, low.a.y + 3), 1.6)
                p.cylinder(rail, DuelMaterial.steel, bounds: rail.boundingBox, shine: 0.6, edge: 0.5)
            }
            for x in [cx - 4.5, cx + 4.5] {
                let tine = DuelPaint.round(DuelPaint.rect(x - 1.2, high.a.y - 8, x + 1.2, low.a.y), 1.2)
                p.cylinder(tine, DuelMaterial.steel, bounds: tine.boundingBox, shine: 0.5, edge: 0.4)
            }
            for r in g {
                let bar = DuelPaint.round(DuelPaint.rect(x0, r.a.y, x1, r.a.y + 3), 1.5)
                p.solid(bar, DuelMaterial.steel, bounds: bar.boundingBox, edge: 0.6, gloss: 0.6)
            }
        }
    }

    // MARK: Hob fittings

    /// What a shelf plank is drawn as: the Hob's extractor hood lip (its highest shelf), a utensil rail (a shelf
    /// with the ladle hanging under it), or a wooden shelf on brackets.
    enum Fitting { case shelf, hood, rail }

    static func fitting(_ plank: Plank, map: MapBuild) -> Fitting {
        if map.balls.indices.contains(where: { map.ballKinds[$0] == .ladle && hookAbove(map.balls[$0], map: map) == plank.a.y
                                                && map.balls[$0].center.x > min(plank.a.x, plank.b.x)
                                                && map.balls[$0].center.x < max(plank.a.x, plank.b.x) }) {
            return .rail
        }
        guard map.def.id == .hob else { return .shelf }
        let highest = map.planks.indices.filter { map.plankKinds[$0] == .shelf }.map { map.planks[$0].a.y }.min()
        return highest == plank.a.y ? .hood : .shelf
    }

    /// The extractor hood above its lip: a steel canopy narrowing to a chimney that fades into the wall, with a
    /// filter under the lip and the hood light falling on the hob below.
    static func hoodCanopy(_ p: DuelPaint, _ plank: Plank) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let cx = (x0 + x1) / 2
        let rise = 60.0, inset = 46.0
        p.glow(at: Vec2(cx, y + 40), radius: (x1 - x0) * 0.55, KitchenPalette.window, 0.32, squash: 0.45)
        // The chimney fades out before the bitmap's top edge (80 u above the map), so no hard line shows when the
        // camera is zoomed out.
        let chimneyTop = min(y - rise - 40, max(y - rise - 150, -70))
        let chimney = DuelPaint.rect(cx - 46, chimneyTop, cx + 46, y - rise + 2)
        p.gradient(CGPath(rect: chimney, transform: nil),
                   [(DuelMaterial.steel, 0, 0), (DuelMaterial.light(DuelMaterial.steel, 0.1), 0.85, 0.6),
                    (DuelMaterial.steel, 1, 1)], from: Vec2(cx, chimneyTop), to: Vec2(cx, y - rise))
        for side in [-46.0, 46.0] {
            p.line(Vec2(cx + side, (chimneyTop + y - rise) / 2), Vec2(cx + side, y - rise), DuelMaterial.steelDeep, 0.3, width: 0.8)
        }
        let canopy = CGMutablePath()
        canopy.move(to: CGPoint(x: x0 + 2, y: y - 4))
        canopy.addLine(to: CGPoint(x: x0 + inset, y: y - rise))
        canopy.addLine(to: CGPoint(x: x1 - inset, y: y - rise))
        canopy.addLine(to: CGPoint(x: x1 - 2, y: y - 4))
        canopy.closeSubpath()
        p.cylinder(canopy, DuelMaterial.steel, bounds: canopy.boundingBox, shine: 0.75, edge: 0.7)
        // Brushed lines and the seam where the canopy meets the chimney.
        for k in 1..<5 {
            let t = Double(k) / 5
            p.line(Vec2(x0 + 2 + (inset - 2) * t, y - 4 - (rise - 4) * t), Vec2(x1 - 2 - (inset - 2) * t, y - 4 - (rise - 4) * t),
                   DuelMaterial.chalk, 0.12, width: 0.6)
        }
        p.fill(DuelPaint.rect(cx - 48, y - rise - 3, cx + 48, y - rise + 1), DuelMaterial.steelDeep, 0.6)
    }

    /// The hood's front lip (a ledge): a steel band with the filter mesh under it and a lamp at each end.
    static func hoodLip(_ p: DuelPaint, _ plank: Plank) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let filter = DuelPaint.rect(x0 + 8, y + 5, x1 - 8, y + 9)
        p.fill(filter, DuelMaterial.steelDeep, 0.85)
        var x = x0 + 12
        while x < x1 - 10 {
            p.line(Vec2(x, y + 5), Vec2(x, y + 9), DuelMaterial.steel, 0.6, width: 0.6)
            x += 5
        }
        for lx in [x0 + 30, x1 - 30] {
            p.fillEllipse(DuelPaint.rect(lx - 7, y + 7, lx + 7, y + 11), KitchenPalette.butter.mixed(with: DuelMaterial.chalk, amount: 0.5))
        }
        p.fill(DuelPaint.rect(x0, y - topFace + 1.5, x1, y), DuelMaterial.dark(DuelMaterial.steel, 0.08))
        let band = DuelPaint.round(DuelPaint.rect(x0, y, x1, y + 6), 1.5)
        p.cylinder(band, DuelMaterial.steel, bounds: band.boundingBox, shine: 0.85, edge: 0.7)
        p.line(Vec2(x0 + 1, y + 0.4), Vec2(x1 - 1, y + 0.4), DuelMaterial.chalk, 0.7, width: 0.6)
    }

    /// The utensil rail: a round steel bar on two wall posts.
    static func rail(_ p: DuelPaint, _ plank: Plank) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        let bar = DuelPaint.round(DuelPaint.rect(x0, y - 1, x1, y + 4.5), 2.75)
        p.cylinder(bar, DuelMaterial.steel, bounds: bar.boundingBox, shine: 0.85, edge: 0.7)
        for ex in [x0 + 3, x1 - 3] {
            p.ball(at: Vec2(ex, y + 1.8), radius: 4, DuelMaterial.steel, edge: 0.7)
        }
    }

    /// Behind the rail: its wall posts, and a spatula and a whisk hanging from S-hooks beside the ladle.
    static func railHooks(_ p: DuelPaint, _ plank: Plank, map: MapBuild) {
        let x0 = min(plank.a.x, plank.b.x), x1 = max(plank.a.x, plank.b.x), y = plank.a.y
        for ex in [x0 + 3, x1 - 3] {
            p.fill(DuelPaint.round(DuelPaint.rect(ex - 3, y - 8, ex + 3, y + 4), 2), DuelMaterial.steelDeep, 0.8)
        }
        func hook(_ x: Double) {
            let s = CGMutablePath()
            s.addArc(center: CGPoint(x: x, y: y + 3), radius: 2.6, startAngle: .pi, endAngle: 0, clockwise: false)
            s.addArc(center: CGPoint(x: x + 5.2, y: y + 3), radius: 2.6, startAngle: .pi, endAngle: .pi * 2, clockwise: true)
            p.stroke(s, DuelMaterial.steelDeep, 1, width: 1.2)
        }
        let span = x1 - x0
        // Spatula: a wooden handle down to a silicone blade.
        let sx = x0 + span * 0.18
        hook(sx - 5)
        p.line(Vec2(sx, y + 6), Vec2(sx, y + 28), DuelMaterial.woodDeep, 1, width: 3)
        p.line(Vec2(sx, y + 6), Vec2(sx, y + 28), DuelMaterial.wood, 1, width: 1.8)
        let blade = DuelPaint.round(DuelPaint.rect(sx - 6, y + 27, sx + 6, y + 44), 2.5)
        p.solid(blade, DuelMaterial.silicone, bounds: blade.boundingBox, edge: 0.6, gloss: 0.4)
        for k in 0..<3 {
            p.line(Vec2(sx - 3 + Double(k) * 3, y + 31), Vec2(sx - 3 + Double(k) * 3, y + 41), DuelMaterial.dark(DuelMaterial.silicone, 0.3), 0.6, width: 0.8)
        }
        // Whisk: a steel handle and a balloon of wires.
        let wx = x1 - span * 0.18
        hook(wx - 5)
        let handle = DuelPaint.round(DuelPaint.rect(wx - 2, y + 6, wx + 2, y + 22), 2)
        p.cylinder(handle, DuelMaterial.steel, bounds: handle.boundingBox, shine: 0.7, edge: 0.6)
        for k in -2...2 {
            let loop = CGMutablePath()
            loop.move(to: CGPoint(x: wx - 1.5, y: y + 22))
            loop.addQuadCurve(to: CGPoint(x: wx + 1.5, y: y + 22), control: CGPoint(x: wx + Double(k) * 4.2, y: y + 54))
            p.stroke(loop, DuelMaterial.steelDeep, 0.9, width: 0.8)
        }
    }

    /// Small things at the back of the Hob's shelves, too small to stand on: spice jars beside the tall one, and
    /// two pot lids leaning on the wall at the far end of the shelf over the kettle.
    static func shelfDressing(_ p: DuelPaint, map: MapBuild) {
        guard map.def.id == .hob else { return }
        let spices: [HexColor] = [
            KitchenPalette.tomato.mixed(with: KitchenPalette.crust, amount: 0.35),
            KitchenPalette.butter.mixed(with: KitchenPalette.crust, amount: 0.25),
            KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.2),
            KitchenPalette.crust,
        ]
        for (i, q) in map.planks.enumerated() where map.plankKinds[i] == .shelf && fitting(q, map: map) == .shelf {
            let x0 = min(q.a.x, q.b.x), x1 = max(q.a.x, q.b.x), y = q.a.y
            let tall = map.boxes.enumerated().first { map.boxKinds[$0.offset] == .saltShaker && abs($0.element.max.y - y) < 0.5
                && $0.element.center.x > x0 && $0.element.center.x < x1 }?.element
            if let tall {
                // A row of four jars from the end away from the tall one.
                let fromLeft = tall.center.x > (x0 + x1) / 2
                for k in 0..<4 {
                    let jx = fromLeft ? x0 + 16 + Double(k) * 15 : x1 - 16 - Double(k) * 15
                    let h = 12.0 + Double((k * 5) % 3) * 2
                    let base = y - 2.5
                    let body = DuelPaint.round(DuelPaint.rect(jx - 4.5, base - h, jx + 4.5, base), 1.5)
                    p.fill(body, DuelMaterial.glass, 0.55)
                    p.fill(DuelPaint.round(DuelPaint.rect(jx - 3.5, base - h * 0.62, jx + 3.5, base - 1), 1), spices[k % spices.count])
                    p.cylinder(body, DuelMaterial.glass, bounds: body.boundingBox, shine: 0.7, edge: 0.5)
                    let lid = DuelPaint.round(DuelPaint.rect(jx - 5, base - h - 3, jx + 5, base - h + 0.5), 1)
                    p.cylinder(lid, k.isMultiple(of: 2) ? DuelMaterial.woodDeep : DuelMaterial.steel, bounds: lid.boundingBox, shine: 0.5, edge: 0.5)
                }
            } else if map.boxes.indices.contains(where: { map.boxKinds[$0] == .kettle && map.boxes[$0].center.x > x0 && map.boxes[$0].center.x < x1 }) {
                // Two lids on edge against the wall, seen face on: a steel disc with a rim and a knob.
                for (k, r) in [15.0, 11.5].enumerated() {
                    let lx = k == 0 ? x1 - 22 : x1 - 52
                    let c = Vec2(lx, y - 2.5 - r)
                    p.fillEllipse(DuelPaint.rect(c.x - r + 4, c.y - r + 5, c.x + r + 4, c.y + r + 5), DuelMaterial.ink, 0.08)
                    let disc = CGPath(ellipseIn: DuelPaint.rect(c.x - r, c.y - r, c.x + r, c.y + r), transform: nil)
                    p.cylinder(disc, DuelMaterial.steel, bounds: disc.boundingBox, shine: 0.75, edge: 0.6)
                    p.stroke(CGPath(ellipseIn: DuelPaint.rect(c.x - r + 2.5, c.y - r + 2.5, c.x + r - 2.5, c.y + r - 2.5), transform: nil),
                             DuelMaterial.steelDeep, 0.5, width: 0.7)
                    p.ball(at: c, radius: 3, DuelMaterial.rubber, edge: 0.6)
                }
            }
        }
    }

    /// A striped tea towel folded over the oven door's bar.
    static func teaTowel(_ p: DuelPaint, x: Double, y: Double) {
        let cloth = KitchenPalette.chalk.mixed(with: KitchenPalette.cabinetCream, amount: 0.3)
        let stripe = KitchenPalette.glazes[0].mixed(with: KitchenPalette.stoneware, amount: 0.2)
        let body = DuelPaint.round(DuelPaint.rect(x - 13, y - 2, x + 13, y + 38), 2)
        p.fill(DuelPaint.round(DuelPaint.rect(x - 10, y + 2, x + 16, y + 41), 2), DuelMaterial.ink, 0.08)
        p.solid(body, cloth, bounds: body.boundingBox, edge: 0.5, gloss: 0.12)
        for sy in [y + 24, y + 29] {
            p.fill(DuelPaint.rect(x - 13, sy, x + 13, sy + 2.5), stripe, 0.9)
        }
        let fold = DuelPaint.round(DuelPaint.rect(x - 13, y - 3, x + 13, y + 9), 2)
        p.solid(fold, DuelMaterial.dark(cloth, 0.06), bounds: fold.boundingBox, edge: 0.5, gloss: 0.1)
        p.fill(DuelPaint.rect(x - 13, y + 4, x + 13, y + 6), stripe, 0.9)
    }

    // MARK: Light

    /// The window's light falling across the pieces from the upper left: two soft warm bands, only where
    /// something is painted.
    static func lightShaft(_ p: DuelPaint, area: AABB) {
        p.ctx.saveGState()
        p.ctx.setBlendMode(.sourceAtop)
        let w = area.width
        for (start, width, alpha) in [(0.08, 150.0, 0.16), (0.34, 90.0, 0.11)] {
            let x = area.min.x + w * start
            let band = CGMutablePath()
            let drop = area.height
            band.move(to: CGPoint(x: x, y: area.min.y))
            band.addLine(to: CGPoint(x: x + width, y: area.min.y))
            band.addLine(to: CGPoint(x: x + width + drop * 0.7, y: area.max.y))
            band.addLine(to: CGPoint(x: x + drop * 0.7, y: area.max.y))
            band.closeSubpath()
            let mid = Vec2(x + width / 2, area.min.y)
            p.gradient(band, [(KitchenPalette.window, 0, 0), (KitchenPalette.window, alpha, 0.5), (KitchenPalette.window, 0, 1)],
                       from: mid - Vec2(width / 2, 0), to: mid + Vec2(width / 2, 0))
        }
        p.ctx.restoreGState()
    }
    #endif
}

/// Small extra tones used only by the painters (from `KitchenPalette`).
enum KitchenStone {
    static let fleck = KitchenPalette.stoneFleck
}

enum KitchenSky {
    static let blue = KitchenPalette.windowSky
}

