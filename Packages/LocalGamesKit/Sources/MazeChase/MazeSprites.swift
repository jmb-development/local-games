#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

/// Arcade colours. The board is always dark (it reads as a screen inside the app in light and dark mode);
/// ghost colours come from the shared player palette where one fits.
enum MazePalette {
    static let board = Color(red: 0.03, green: 0.04, blue: 0.13)
    static let wall = Color(red: 0.22, green: 0.36, blue: 0.98)
    static let wallFlash = Color.white
    static let door = Color(red: 1.0, green: 0.72, blue: 0.86)
    static let dot = Color(red: 1.0, green: 0.86, blue: 0.72)
    static let pac = Color(red: 1.0, green: 0.86, blue: 0.12)
    static let frightened = Color(red: 0.18, green: 0.26, blue: 0.96)
    static let frightenedFace = Color(red: 1.0, green: 0.82, blue: 0.72)
    static let pupil = Color(red: 0.12, green: 0.22, blue: 0.86)
    static let popup = Color(red: 0.45, green: 0.95, blue: 1.0)
    static let danger = Color(paletteIndex: 0)

    static func ghost(_ kind: MazeChase.GhostKind) -> Color {
        switch kind {
        case .red: return Color(paletteIndex: 0)
        case .pink: return Color(paletteIndex: 7)
        case .blue: return Color(red: 0.30, green: 0.86, blue: 1.0)
        case .orange: return Color(paletteIndex: 5)
        }
    }
}

/// `Canvas` drawing for the maze. Positions are grid units with integers at square centres, so a square's centre
/// on screen is `(col + 0.5, row + 0.5) × tile`.
enum MazeDrawing {
    static func point(_ x: Double, _ y: Double, _ tile: CGFloat) -> CGPoint {
        CGPoint(x: CGFloat(x + 0.5) * tile, y: CGFloat(y + 0.5) * tile)
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect {
        CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
    }

    // MARK: Walls

    /// Rounded wall blocks joined to their neighbours, with a soft glow, plus the pink ghost-house door.
    static func walls(in context: inout GraphicsContext, tile t: CGFloat, color: Color) {
        let maze = MazeChase.Maze.classic
        func isWall(_ c: Int, _ r: Int) -> Bool { maze.kind(at: MazeChase.Cell(c, r)) == .wall }
        let inset = t * 0.2
        var blocks = Path()
        var joins = Path()
        for r in 0..<maze.height {
            for c in 0..<maze.width where isWall(c, r) {
                let x = CGFloat(c) * t, y = CGFloat(r) * t
                blocks.addRoundedRect(in: CGRect(x: x + inset, y: y + inset, width: t - 2 * inset, height: t - 2 * inset),
                                      cornerSize: CGSize(width: t * 0.22, height: t * 0.22))
                if isWall(c + 1, r) {
                    joins.addRect(CGRect(x: x + t / 2, y: y + inset, width: t, height: t - 2 * inset))
                }
                if isWall(c, r + 1) {
                    joins.addRect(CGRect(x: x + inset, y: y + t / 2, width: t - 2 * inset, height: t))
                }
                if isWall(c + 1, r) && isWall(c, r + 1) && isWall(c + 1, r + 1) {
                    joins.addRect(CGRect(x: x + t / 2, y: y + t / 2, width: t, height: t))
                }
            }
        }
        var glow = context
        glow.addFilter(.shadow(color: color.opacity(0.55), radius: t * 0.3))
        glow.fill(blocks, with: .color(color))
        context.fill(joins, with: .color(color))
        context.fill(blocks, with: .color(color))
        let d = maze.door
        let door = CGRect(x: CGFloat(d.col) * t, y: (CGFloat(d.row) + 0.42) * t, width: t, height: t * 0.16)
        context.fill(Path(roundedRect: door, cornerRadius: t * 0.08), with: .color(MazePalette.door))
    }

    // MARK: Dots

    static func dots(in context: inout GraphicsContext, snapshot: MazeChase.PublicView, tile t: CGFloat,
                     time: Double) {
        let maze = MazeChase.Maze.classic
        let left = MazeChase.PelletBits.bits(fromHex: snapshot.pellets, count: maze.pellets.count)
        var small = Path()
        let r = t * 0.11
        for (i, cell) in maze.pellets.enumerated() where left[i] {
            small.addEllipse(in: circle(point(Double(cell.col), Double(cell.row), t), r))
        }
        context.fill(small, with: .color(MazePalette.dot))
        // Power pellets pulse (and stand still while the round isn't running, like the arcade).
        let pulse = snapshot.phase == .playing ? CGFloat(0.8 + 0.2 * sin(time * 8)) : 1
        for i in snapshot.powers where maze.powerPellets.indices.contains(i) {
            let cell = maze.powerPellets[i]
            let c = point(Double(cell.col), Double(cell.row), t)
            context.fill(Path(ellipseIn: circle(c, t * 0.5 * pulse)), with: .color(MazePalette.dot.opacity(0.22)))
            context.fill(Path(ellipseIn: circle(c, t * 0.32 * pulse)), with: .color(MazePalette.dot))
        }
    }

    // MARK: Player

    /// A circle with a wedge cut out: `facing` is the mouth direction (radians, clockwise from +x on a y-down
    /// screen), `mouth` half the opening. Built from points so it never depends on arc winding conventions.
    static func pacPath(center: CGPoint, radius: CGFloat, facing: Double, mouth: Double) -> Path {
        var path = Path()
        let m = min(max(mouth, 0), Double.pi)
        guard m < Double.pi - 0.01, radius > 0 else { return path }
        let steps = 36
        let start = facing + m
        let sweep = 2 * Double.pi - 2 * m
        path.move(to: center)
        for i in 0...steps {
            let a = start + sweep * Double(i) / Double(steps)
            path.addLine(to: CGPoint(x: center.x + radius * CGFloat(cos(a)), y: center.y + radius * CGFloat(sin(a))))
        }
        path.closeSubpath()
        return path
    }

    static func player(in context: inout GraphicsContext, snapshot: MazeChase.PublicView, tile t: CGFloat) {
        let p = snapshot.pac
        let c = point(p.x, p.y, t)
        let radius = t * 0.47
        switch snapshot.phase {
        case .gameOver:
            return
        case .dying:
            // Opens up and shrinks away, then pops.
            let progress = MazeChase.dyingProgress(phaseTime: snapshot.phaseTime)
            if progress < 0.85 {
                let mouth = Easing.lerp(0.12 * Double.pi, Double.pi, Easing.easeIn(progress / 0.85))
                context.fill(pacPath(center: c, radius: radius, facing: -Double.pi / 2, mouth: mouth),
                             with: .color(MazePalette.pac))
            } else {
                let spread = CGFloat(Easing.remap(progress, from: 0.85, 1, to: 0.25, 0.6))
                var sparks = Path()
                for k in 0..<8 {
                    let a = Double(k) * Double.pi / 4
                    let dir = CGPoint(x: CGFloat(cos(a)), y: CGFloat(sin(a)))
                    sparks.move(to: CGPoint(x: c.x + dir.x * radius * spread, y: c.y + dir.y * radius * spread))
                    sparks.addLine(to: CGPoint(x: c.x + dir.x * radius * (spread + 0.3),
                                               y: c.y + dir.y * radius * (spread + 0.3)))
                }
                context.stroke(sparks, with: .color(MazePalette.pac),
                               style: StrokeStyle(lineWidth: max(1.5, t * 0.1), lineCap: .round))
            }
        case .ready:
            context.fill(Path(ellipseIn: circle(c, radius)), with: .color(MazePalette.pac))
        case .playing, .levelClear:
            let mouth = snapshot.phase == .levelClear ? 0.05 * Double.pi : MazeChase.mouthHalfAngle(phase: p.mouth)
            context.fill(pacPath(center: c, radius: radius, facing: p.dir.angle, mouth: mouth),
                         with: .color(MazePalette.pac))
        }
    }

    // MARK: Ghosts

    /// Dome on top, straight sides, and a zig-zag skirt that wiggles (`wiggle` flips which points are down).
    static func ghostBody(center c: CGPoint, radius r: CGFloat, wiggle: Bool) -> Path {
        var path = Path()
        let bottom = c.y + r * 0.95
        path.move(to: CGPoint(x: c.x - r, y: bottom))
        path.addLine(to: CGPoint(x: c.x - r, y: c.y))
        for i in 1...16 {
            let a = Double.pi + Double.pi * Double(i) / 16   // left → top → right on a y-down screen
            path.addLine(to: CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a))))
        }
        path.addLine(to: CGPoint(x: c.x + r, y: bottom))
        let segments = 6
        let step = 2 * r / CGFloat(segments)
        for i in 1...segments {
            let raised = (i % 2 == 1) != wiggle
            path.addLine(to: CGPoint(x: c.x + r - step * CGFloat(i), y: raised ? bottom - r * 0.3 : bottom))
        }
        path.closeSubpath()
        return path
    }

    static func eyes(in context: inout GraphicsContext, center c: CGPoint, radius r: CGFloat,
                     looking dir: MazeChase.Direction) {
        let look = CGPoint(x: CGFloat(dir.dx) * r * 0.12, y: CGFloat(dir.dy) * r * 0.12)
        for side: CGFloat in [-1, 1] {
            let eye = CGPoint(x: c.x + side * r * 0.36 + look.x, y: c.y - r * 0.18 + look.y)
            context.fill(Path(ellipseIn: CGRect(x: eye.x - r * 0.24, y: eye.y - r * 0.3, width: r * 0.48, height: r * 0.6)),
                         with: .color(.white))
            let pupil = CGPoint(x: eye.x + look.x * 1.1, y: eye.y + look.y * 1.1)
            context.fill(Path(ellipseIn: circle(pupil, r * 0.14)), with: .color(MazePalette.pupil))
        }
    }

    /// The frightened face: two little eyes and a wobbly mouth.
    static func scaredFace(in context: inout GraphicsContext, center c: CGPoint, radius r: CGFloat, color: Color) {
        for side: CGFloat in [-1, 1] {
            context.fill(Path(ellipseIn: circle(CGPoint(x: c.x + side * r * 0.32, y: c.y - r * 0.2), r * 0.12)),
                         with: .color(color))
        }
        var mouth = Path()
        let y = c.y + r * 0.32
        mouth.move(to: CGPoint(x: c.x - r * 0.6, y: y))
        for i in 1...6 {
            mouth.addLine(to: CGPoint(x: c.x - r * 0.6 + r * 0.2 * CGFloat(i), y: i % 2 == 1 ? y - r * 0.14 : y))
        }
        context.stroke(mouth, with: .color(color), style: StrokeStyle(lineWidth: max(1, r * 0.1), lineCap: .round,
                                                                      lineJoin: .round))
    }

    static func ghosts(in context: inout GraphicsContext, snapshot: MazeChase.PublicView, tile t: CGFloat,
                       time: Double) {
        switch snapshot.phase {
        case .dying, .levelClear, .gameOver: return   // the arcade clears the ghosts for these moments
        case .ready, .playing: break
        }
        let flashing = MazeChase.isFlashing(fright: snapshot.fright)
        let wiggle = Int(time * 8) % 2 == 0
        let r = t * 0.47
        for g in snapshot.ghosts {
            let c = point(g.x, g.y, t)
            switch g.look {
            case .normal:
                context.fill(ghostBody(center: c, radius: r, wiggle: wiggle), with: .color(MazePalette.ghost(g.kind)))
                eyes(in: &context, center: c, radius: r, looking: g.dir)
            case .frightened:
                context.fill(ghostBody(center: c, radius: r, wiggle: wiggle),
                             with: .color(flashing ? Color.white : MazePalette.frightened))
                scaredFace(in: &context, center: c, radius: r,
                           color: flashing ? MazePalette.danger : MazePalette.frightenedFace)
            case .eyes:
                eyes(in: &context, center: c, radius: r, looking: g.dir)
            }
        }
    }

    // MARK: Popup

    static func popup(in context: inout GraphicsContext, snapshot: MazeChase.PublicView, tile t: CGFloat) {
        guard let popup = snapshot.popup else { return }
        let text = Text("\(popup.points)")
            .font(.system(size: max(10, t * 0.7), weight: .heavy, design: .rounded))
            .foregroundStyle(MazePalette.popup)
        context.draw(text, at: point(popup.x, popup.y, t))
    }
}

/// The player's chomper as a `Shape`, for the lives counter.
struct PacIcon: Shape {
    func path(in rect: CGRect) -> Path {
        MazeDrawing.pacPath(center: CGPoint(x: rect.midX, y: rect.midY), radius: min(rect.width, rect.height) / 2,
                            facing: Double.pi, mouth: 0.22 * Double.pi)
    }
}
#endif
