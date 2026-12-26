#if os(iOS)
import SwiftUI
import GameCore
import AppUI
import RealtimeKit

// The arena (spec 7): a toy fight on a cross-section of a kitchen counter, drawn every display frame on one
// SwiftUI `Canvas` from the client's frame. Layers, back to front (7.3): the wall and far kitchen (bitmaps, with
// parallax), the static pieces (one bitmap), splats, moving pieces (sprites), hazards and perk objects, contact
// shadows, figures, the counter's front lip over their feet, peas and pops, my aim arc; then health bars, ammo
// pips and name tags in screen points so they stay crisp. Everything that can be built once is: bitmaps on a
// background queue when the map changes, blob paths, gradients, avatar and name symbols. The renderer keeps
// only small per-seat numbers between frames (landing times, roll starts, pop ages) in fixed arrays.

/// The arena: map, fighters, peas, splats. Fills the space it is given, edge to edge.
struct DuelArenaView: View {
    let client: DuelClient
    let clock: any GameClock
    let me: PlayerID
    let players: [PlayerInfo]
    let safeInsets: ScreenInsets
    let detail: DuelDetail
    @State private var renderer = DuelRenderer()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(client: DuelClient, clock: any GameClock, me: PlayerID, players: [PlayerInfo], safeInsets: ScreenInsets,
         detail: DuelDetail) {
        self.client = client
        self.clock = clock
        self.me = me
        self.players = players
        self.safeInsets = safeInsets
        self.detail = detail
    }

    var body: some View {
        // 120 Hz only on the high tier (spec 7.5); otherwise at most 60.
        let interval: Double? = detail.maxFramesPerSecond >= 120 ? nil : 1.0 / 60
        TimelineView(.animation(minimumInterval: interval, paused: false)) { timeline in
            // The canvas must take something from the timeline that changes every tick. With nothing new going in,
            // SwiftUI sees the same canvas as last tick and does not draw it again (one frame, then a still picture
            // until something else on the screen changes).
            let tick = timeline.date.timeIntervalSinceReferenceDate
            Canvas(opaque: true) { ctx, size in
                renderer.tick = tick
                // Paced by the timeline's own frame times, not by when this closure happened to run.
                let now = client.renderTime(wall: clock.now(), displayTime: tick)
                renderer.draw(&ctx, size: size, client: client, now: now, me: me, players: players,
                              safe: safeInsets, detail: detail, reduceMotion: reduceMotion)
            } symbols: {
                ForEach(players) { player in
                    // The character's head and face, without the portrait's disc (the fighters clip its shoulders).
                    FlatAvatarPortrait(look: player.displayLook, colorIndex: player.colorIndex, showsDisc: false)
                        .frame(width: DuelRenderer.headSymbolSize, height: DuelRenderer.headSymbolSize)
                        .tag(DuelSymbol.head(player.id))
                    DuelNameTag(name: player.name)
                        .tag(DuelSymbol.name(player.id))
                    Image(systemName: PlayerTint.markSymbol(forIndex: player.colorIndex))
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(DuelInk.chalk)
                        .tag(DuelSymbol.mark(player.id))
                }
            }
        }
        .onAppear {
            DuelAssets.shared.arenaAppeared(renderer)
            renderer.prepare(view: client.latest, detail: detail)
        }
        .onDisappear { DuelAssets.shared.arenaDisappeared(renderer) }
        .accessibilityLabel(Text("Arena"))
    }
}

/// Canvas symbol tags.
enum DuelSymbol: Hashable {
    case head(PlayerID)
    case name(PlayerID)
    case mark(PlayerID)
}

/// A rival's name as a chalk pill (a canvas symbol, laid out once).
struct DuelNameTag: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.caption2.weight(.bold))
            .fontDesign(.rounded)
            .lineLimit(1)
            .foregroundStyle(DuelInk.ink)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(DuelInk.chalk.opacity(0.92), in: .capsule)
            .fixedSize()
    }
}

/// Fixed scene colours (the scene never goes dark), worked out once.
enum DuelInk {
    static let wall = DuelBackdrop.base.color
    static let chalk = KitchenPalette.chalk.color
    static let ink = KitchenPalette.contact.color
    static let shadow = KitchenPalette.contact.color
    static let butter = KitchenPalette.butter.color
    static let tomato = KitchenPalette.tomato.color
    static let syrup = KitchenPalette.syrup.color
    static let leaf = KitchenPalette.leaf.color
    static let cookie = KitchenPalette.cookie.color
    static let steam = KitchenPalette.chalk.mixed(with: KitchenPalette.windowSky, amount: 0.25).color
    static let pepper = KitchenPalette.contact.mixed(with: KitchenPalette.stone, amount: 0.35).color
    static let frost = KitchenPalette.glass.mixed(with: KitchenPalette.windowSky, amount: 0.5).color
    static let frostEdge = KitchenPalette.windowSky.mixed(with: KitchenPalette.contact, amount: 0.35).color
    static let bubble = DuelPalette.bubble.dark.color
    static let wood = KitchenPalette.woodLight.color
    static let woodEdge = KitchenPalette.woodDark.color
    static let woodPale = KitchenPalette.woodRaw.color
    static let melon = KitchenPalette.leaf.mixed(with: KitchenPalette.felt, amount: 0.4).color
    static let melonStripe = KitchenPalette.felt.mixed(with: KitchenPalette.contact, amount: 0.2).color
    static let seed = KitchenPalette.chocolate.color
    static let heat = KitchenPalette.tomato.mixed(with: KitchenPalette.butter, amount: 0.3).color
    static let fallback = KitchenPalette.leaf.color

    /// Player colours by palette index: bright (fills) and deep (edges, bars). Fixed shades.
    static let bright: [Color] = (0..<PlayerPalette.count).map { Color(paletteIndex: $0) }
    static let deep: [Color] = (0..<PlayerPalette.count).map { Color(buttonPaletteIndex: $0) }
    /// The characters' skin tones, as the 3D figures and the portrait paint them (`ToyFigurePalette.person`).
    static let skins: [Color] = (0..<AvatarLook.skinCount).map { i in
        var look = AvatarLook()
        look[.skin] = i
        return ToyFigurePalette(key: "duel", paint: KitchenPalette.chalk, deep: KitchenPalette.chalk).person(look).skin.color
    }
    static let brightHex: [HexColor] = (0..<PlayerPalette.count).map { PlayerTint(index: $0).hex }
    /// The lacquered body of a figure: light top-left to deep bottom-right, per palette index.
    static let lacquer: [Gradient] = (0..<PlayerPalette.count).map { i in
        let b = brightHex[i]
        let d = HexColor(PlayerTint.deepHex[i % PlayerTint.deepHex.count])
        return Gradient(stops: [.init(color: b.mixed(with: KitchenPalette.chalk, amount: 0.35).color, location: 0),
                                .init(color: b.color, location: 0.45),
                                .init(color: d.color, location: 1)])
    }
    /// A pea as a glossy bead, per palette index.
    static let bead: [Gradient] = (0..<PlayerPalette.count).map { i in
        let b = brightHex[i]
        let d = HexColor(PlayerTint.deepHex[i % PlayerTint.deepHex.count])
        return Gradient(stops: [.init(color: b.mixed(with: KitchenPalette.chalk, amount: 0.6).color, location: 0),
                                .init(color: b.color, location: 0.45),
                                .init(color: d.color, location: 1)])
    }
    static let softShadow = Gradient(colors: [KitchenPalette.contact.color.opacity(0.32), KitchenPalette.contact.color.opacity(0.12),
                                              KitchenPalette.contact.color.opacity(0)])
    static let heatGlow = Gradient(colors: [KitchenPalette.butter.color.opacity(0.75), KitchenPalette.tomato.color.opacity(0.45),
                                            KitchenPalette.tomato.color.opacity(0)])
    static let warmGlow = Gradient(colors: [KitchenPalette.tomato.color.opacity(0.35), KitchenPalette.tomato.color.opacity(0)])
    static let flame = Gradient(colors: [KitchenPalette.butter.color, KitchenPalette.tomato.color])

    static func bright(_ index: Int?) -> Color { index.map { bright[PlayerTint.wrappedIndex($0)] } ?? fallback }
    static func deep(_ index: Int?) -> Color {
        index.map { deep[PlayerTint.wrappedIndex($0)] } ?? KitchenPalette.leaf.mixed(with: KitchenPalette.chocolate, amount: 0.35).color
    }
}

/// Draws the arena each frame and keeps what one frame needs from the last: the eased camera, per-seat motion
/// clocks, pop and splat ages, and the bitmaps for the current map. Touched only from the canvas's drawing on
/// the main thread.
final class DuelRenderer {
    /// The fighters' heads are drawn 22.6 u across (`headRect`): about 34 to 45 pt at the arena's zooms, so the
    /// symbol is laid out a little larger and drawn down.
    static let headSymbolSize: CGFloat = 48
    static let seats = 16

    /// The timeline tick this frame is drawn for (see `DuelArenaView`).
    var tick = 0.0

    // Camera.
    var camera: DuelCamera?
    var lastTime: Double?
    var points: [Vec2] = []
    /// The current map's play area (`DuelCamera.playArea`), worked out once per map.
    var playArea: AABB?

    // Round and map.
    var round = -1
    var mapID: MapID?
    var mirror = false
    var wide = false
    var roundStart = 0.0
    var assetKey: DuelAssets.MapKey?
    var wallImage: (Image, AABB)?
    var farImage: (Image, AABB)?
    var terrainImage: (Image, AABB)?
    var lipPath = Path()
    var spriteImages: [DuelSpriteKey: (Image, AABB)] = [:]
    var patchShapes: [Int: Path] = [:]

    // Per seat (fixed arrays, no allocation per frame).
    var wasGrounded = [Bool](repeating: true, count: DuelRenderer.seats)
    var lastVy = [Double](repeating: 0, count: DuelRenderer.seats)
    var landAt = [Double](repeating: -10, count: DuelRenderer.seats)
    var landSpeed = [Double](repeating: 0, count: DuelRenderer.seats)
    var rollStart = [Double](repeating: -10, count: DuelRenderer.seats)
    var wasRolling = [Bool](repeating: false, count: DuelRenderer.seats)
    var animClock = [Double](repeating: 0, count: DuelRenderer.seats)
    var lastAmmo = [Int](repeating: 0, count: DuelRenderer.seats)
    var flickAt = [Double](repeating: -10, count: DuelRenderer.seats)
    /// Palette index of each seat this frame (-1 = nobody).
    var paletteOfSeat = [Int](repeating: -1, count: DuelRenderer.seats)
    /// Each seat's character's skin tone (`AvatarLook.skin`), for the hands.
    var skinOfSeat = [Int](repeating: 0, count: DuelRenderer.seats)
    /// Computer players' generated looks' skin tones, worked out once (`PlayerInfo.displayLook` builds the look).
    var generatedSkin: [PlayerID: Int] = [:]

    // Pops and splats.
    var popKeys: [Int] = []
    var popBorn: [Double] = []
    var popKeysNext: [Int] = []
    var popBornNext: [Double] = []
    var patchBorn: [Int: Double] = [:]

    // Camera push.
    var nudgeAt = -10.0
    var nudgeDir = Vec2(1, 0)
    var nudgeSize = 0.0

    init() {
        points.reserveCapacity(8)
        popKeys.reserveCapacity(16)
        popBorn.reserveCapacity(16)
        popKeysNext.reserveCapacity(16)
        popBornNext.reserveCapacity(16)
    }

    /// Starts building the bitmaps for the view's map before the first frame needs them.
    func prepare(view: PerkDuel.PublicView?, detail: DuelDetail) {
        guard let view else { return }
        let key = DuelAssets.MapKey(map: view.map, mirror: view.mirror, wide: view.wide, tier: detail.tier)
        // Back on screen with this map's pictures still in hand: nothing to build.
        if key == assetKey, terrainImage != nil { return }
        DuelAssets.shared.prepare(key)
    }

    func palette(_ seat: Int) -> Int? {
        guard seat >= 0, seat < DuelRenderer.seats else { return nil }
        let p = paletteOfSeat[seat]
        return p >= 0 ? p : nil
    }

    // MARK: Frame

    func draw(_ ctx: inout GraphicsContext, size: CGSize, client: DuelClient, now: Double, me: PlayerID, players: [PlayerInfo],
              safe: ScreenInsets, detail: DuelDetail, reduceMotion: Bool) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(DuelInk.wall))
        guard size.width > 1, size.height > 1, let frame = client.frame(at: now) else { return }
        let view = frame.view
        let world = frame.world
        let map = world.map
        let screen = Vec2(Double(size.width), Double(size.height))
        let dt = min(max(now - (lastTime ?? now), 0), 0.25)
        lastTime = now

        let cut = view.round != round || view.map != mapID || view.mirror != mirror || view.wide != wide
        if cut { startRound(view, detail: detail, now: now) }
        loadAssets(detail: detail)
        var mySeat: Int?
        for (k, f) in view.fighters.enumerated() where f.id == me && k < view.seatList.count { mySeat = view.seatList[k] }
        updateSeats(view, players: players, client: client, now: now, dt: dt, mySeat: mySeat, myBody: frame.myBody)

        // Camera: every fighter in play, plus the point 0.35 s along my arc while I aim.
        points.removeAll(keepingCapacity: true)
        for f in view.fighters where f.alive && !map.hasFallen(pos: f.position) { points.append(f.position) }
        if let arc = frame.aimArc, !arc.isEmpty { points.append(arc[min(7, arc.count - 1)]) }
        if points.isEmpty { for s in map.spawns { points.append(s - Vec2(0, PerkDuel.Tuning.bodyHalf.y)) } }
        if playArea == nil { playArea = DuelCamera.playArea(map) }
        // Only someone in play makes the camera hurry; the look-ahead point below just widens the view.
        let urgent = camera.map { DuelCamera.losesPoint(points, camera: $0, screen: screen, safe: safe) } ?? false
        if let body = frame.myBody, let seat = mySeat, let k = view.seatList.firstIndex(of: seat), k < view.fighters.count,
           view.fighters[k].alive, !map.hasFallen(pos: view.fighters[k].position),
           let lead = DuelCamera.leadPoint(position: view.fighters[k].position, velocity: body.vel, bounds: playArea) {
            points.append(lead)
        }
        let target = DuelCamera.solve(points: points, screen: screen, safe: safe, bounds: playArea)
        let cam = DuelCamera.eased(from: cut ? nil : camera, to: target, dt: dt, reduceMotion: reduceMotion, urgent: urgent)
        camera = cam
        client.drawnCamera = (cam, screen, safe)

        // The push on a hit involving me (never a shake; off under Reduce Motion).
        noticeHits(view, mySeat: mySeat, now: now)
        var push = Vec2.zero
        var roll = 0.0
        if !reduceMotion {
            let k = DuelMotion.nudge(age: now - nudgeAt)
            push = nudgeDir * (nudgeSize * k)
            roll = DuelMotion.nudgeRoll * k * (nudgeDir.x >= 0 ? 1 : -1) * (nudgeSize / DuelMotion.nudgeKnockout)
        }

        let frameCenter = DuelCamera.frameRect(screen: screen, safe: safe).center
        var w = ctx
        w.translateBy(x: frameCenter.x + push.x, y: frameCenter.y + push.y)
        if roll != 0 { w.rotate(by: .radians(roll)) }
        w.scaleBy(x: cam.scale, y: cam.scale)
        w.translateBy(x: -cam.center.x, y: -cam.center.y)
        let visible = cam.visibleWorld(screen: screen, safe: safe)
        let scene = DuelScene(view: view, world: world, map: map, camera: cam, screen: screen, safe: safe, push: push,
                              visible: visible, now: now, detail: detail, mySeat: mySeat, myBody: frame.myBody,
                              reduceMotion: reduceMotion)

        drawBackdrop(&w, scene)
        drawTerrain(&w, scene)
        drawPatches(&w, scene)
        drawMovingTerrain(&w, scene)
        drawHazards(&w, scene)
        drawObjects(&w, scene)
        drawShadows(&w, scene)
        drawFighters(&w, scene, client: client)
        drawLip(&w, scene)
        drawPeas(&w, scene, shots: frame.shots)
        drawPops(&w, scene)
        drawAimArc(&w, scene, arc: frame.aimArc)
        drawLabels(&ctx, scene, me: me)
    }

    /// A new round (or map): the camera cuts, per-seat clocks reset, bitmaps for the map are built.
    func startRound(_ view: PerkDuel.PublicView, detail: DuelDetail, now: Double) {
        round = view.round
        mapID = view.map
        mirror = view.mirror
        wide = view.wide
        roundStart = now
        camera = nil
        playArea = nil
        for i in 0..<DuelRenderer.seats {
            wasGrounded[i] = true
            landAt[i] = -10
            rollStart[i] = -10
            wasRolling[i] = false
            flickAt[i] = -10
            lastAmmo[i] = 0
        }
        popKeys.removeAll(keepingCapacity: true)
        popBorn.removeAll(keepingCapacity: true)
        patchBorn.removeAll(keepingCapacity: true)
        let key = DuelAssets.MapKey(map: view.map, mirror: view.mirror, wide: view.wide, tier: detail.tier)
        if key != assetKey {
            assetKey = key
            wallImage = nil
            farImage = nil
            terrainImage = nil
            let map = MapBuild.cached(view.map, mirror: view.mirror, wide: view.wide)
            var lips = Path()
            for r in DuelTerrainArt.lipRects(map) {
                lips.addRect(CGRect(x: r.min.x, y: r.min.y, width: r.width, height: r.height))
            }
            lipPath = lips
            DuelAssets.shared.prepare(key)
        }
    }

    /// Picks up the map's bitmaps once the background build has finished.
    func loadAssets(detail: DuelDetail) {
        guard terrainImage == nil, let key = assetKey, let set = DuelAssets.shared.mapSet(key) else { return }
        func wrap(_ b: DuelBitmap?) -> (Image, AABB)? {
            guard let b else { return nil }
            return (Image(decorative: b.image, scale: 1), b.rect)
        }
        wallImage = wrap(set.wall)
        farImage = wrap(set.far)
        terrainImage = wrap(set.terrain)
    }

    /// Per-seat bookkeeping: colours, landings, roll starts, flicks, and the animation clocks (held for 50 ms on a
    /// hit; positions never pause).
    func updateSeats(_ view: PerkDuel.PublicView, players: [PlayerInfo], client: DuelClient, now: Double, dt: Double,
                     mySeat: Int?, myBody: DuelBody?) {
        for i in 0..<DuelRenderer.seats { paletteOfSeat[i] = -1 }
        for (k, f) in view.fighters.enumerated() where k < view.seatList.count {
            let seat = view.seatList[k]
            guard seat >= 0, seat < DuelRenderer.seats else { continue }
            var palette = seat
            var skin = 0
            for p in players where p.id == f.id {
                palette = p.colorIndex
                if let look = p.look {
                    skin = look.skin
                } else if let known = generatedSkin[p.id] {
                    skin = known
                } else {
                    skin = p.displayLook.skin
                    generatedSkin[p.id] = skin
                }
                break
            }
            paletteOfSeat[seat] = palette
            skinOfSeat[seat] = min(max(skin, 0), DuelInk.skins.count - 1)
            // My own figure moves by the prediction, so its landings and rolls are read from the predicted body.
            let body = seat == mySeat ? myBody : nil
            let grounded = body?.grounded ?? f.isGrounded
            let rolling = body?.isRolling ?? f.isRolling
            if grounded && !wasGrounded[seat] {
                landAt[seat] = now
                landSpeed[seat] = max(lastVy[seat], 0)
            }
            wasGrounded[seat] = grounded
            lastVy[seat] = body?.vel.y ?? f.vy
            if rolling && !wasRolling[seat] { rollStart[seat] = now }
            wasRolling[seat] = rolling
            if f.ammo < lastAmmo[seat] { flickAt[seat] = now }
            lastAmmo[seat] = f.ammo
            let flash = client.flash(seat: seat, at: now)
            let paused = flash > 1 - DuelMotion.hitPause / 0.18
            if !paused { animClock[seat] += dt }
        }
    }

    /// Starts the camera push when a hit pop lands on my figure or I am knocked out.
    func noticeHits(_ view: PerkDuel.PublicView, mySeat: Int?, now: Double) {
        guard let mySeat, let mine = view.fighter(seat: mySeat) else { return }
        for pop in view.pops where !popKeys.contains(DuelRenderer.popKey(pop)) {
            switch pop.kind {
            case .hit where pop.position.distance(to: mine.position) < 26:
                nudgeAt = now
                nudgeSize = DuelMotion.nudgeHit
                let away = mine.velocity.length > 1 ? mine.velocity.normalized : (mine.position - pop.position).normalized
                nudgeDir = away.isFinite && away.length > 0 ? away : Vec2(1, 0)
            case .knockout where pop.data == mySeat:
                nudgeAt = now
                nudgeSize = DuelMotion.nudgeKnockout
                nudgeDir = Vec2(0, 1)
            default:
                break
            }
        }
    }

    static func popKey(_ pop: PerkDuel.PopView) -> Int {
        let x = Int(pop.x.rounded()) & 0xFFF, y = Int(pop.y.rounded()) & 0xFFF
        return ((pop.kind.rawValue * 4096 + x) * 4096 + y) * 64 + ((pop.data ?? 0) & 63)
    }

    // MARK: Backdrop and terrain

    func drawBackdrop(_ w: inout GraphicsContext, _ s: DuelScene) {
        if let (image, rect) = wallImage {
            let shift = DuelBackdrop.shift(cameraCenter: s.camera.center, map: s.map, parallax: DuelBackdrop.wallParallax)
            w.draw(image, in: cgRect(rect, offset: shift))
        }
        if let (image, rect) = farImage {
            let shift = DuelBackdrop.shift(cameraCenter: s.camera.center, map: s.map, parallax: DuelBackdrop.farParallax)
            w.draw(image, in: cgRect(rect, offset: shift))
        }
        if s.view.kettleBoiling { drawKettleSteam(&w, s) }
    }

    func drawTerrain(_ w: inout GraphicsContext, _ s: DuelScene) {
        if let (image, rect) = terrainImage {
            w.draw(image, in: cgRect(rect))
            return
        }
        // Until the bitmap is ready (a frame or two after a map change): plain shapes.
        let map = s.map
        for b in map.boxes {
            w.fill(Path(roundedRect: CGRect(x: b.min.x, y: b.min.y, width: b.width, height: b.height), cornerRadius: 2),
                   with: .color(DuelInk.woodPale))
        }
        for p in map.planks {
            var line = Path()
            line.move(to: p.a.cgPoint)
            line.addLine(to: p.b.cgPoint)
            w.stroke(line, with: .color(DuelInk.wood), lineWidth: 4)
        }
        for b in map.balls {
            w.fill(Path(ellipseIn: CGRect(x: b.center.x - b.radius, y: b.center.y - b.radius, width: b.radius * 2,
                                          height: b.radius * 2)), with: .color(DuelInk.woodPale))
        }
    }

    /// The counter's front lip, redrawn over the figures' feet (layer 12).
    func drawLip(_ w: inout GraphicsContext, _ s: DuelScene) {
        guard let (image, rect) = terrainImage else { return }
        var c = w
        c.clip(to: lipPath)
        c.draw(image, in: cgRect(rect))
    }

    /// Moving pieces from sprites: tippables turned about their pivot, loose bodies rolled, crumbly pieces by damage.
    func drawMovingTerrain(_ w: inout GraphicsContext, _ s: DuelScene) {
        let map = s.map
        let dyn = s.world.dyn
        let ppu = s.detail.pixelsPerUnit
        for (i, d) in map.dynamic.enumerated() {
            switch d.role {
            case .tippable:
                guard let key = DuelSpriteKey.piece(d.kind, length: d.halfLength * 2, pixelsPerUnit: ppu) else { continue }
                stamp(&w, key, at: d.home, angle: i < dyn.angle.count ? dyn.angle[i] : 0)
            case .looseBall, .looseBox:
                guard i < dyn.loosePos.count, dyn.looseGone[i] <= 0 else { continue }
                let p = dyn.loosePos[i]
                guard s.isVisible(p, margin: 40), let key = DuelSpriteKey.piece(d.kind, pixelsPerUnit: ppu) else { continue }
                let turn = d.role == .looseBall && d.radius > 0 ? (p.x - d.home.x) / d.radius : 0
                stamp(&w, key, at: p, angle: turn)
            case .crumblyPlank:
                guard i < dyn.hitPoints.count, dyn.hitPoints[i] > 0,
                      let key = DuelSpriteKey.piece(d.kind, hitPoints: dyn.hitPoints[i], length: d.end.x - d.home.x, pixelsPerUnit: ppu)
                else { continue }
                stamp(&w, key, at: (d.home + d.end) * 0.5, angle: 0)
            case .crumblyBox:
                guard i < dyn.hitPoints.count, dyn.hitPoints[i] > 0,
                      let key = DuelSpriteKey.piece(d.kind, hitPoints: dyn.hitPoints[i], pixelsPerUnit: ppu) else { continue }
                stamp(&w, key, at: d.home, angle: 0)
            }
        }
        // Crumbs.
        if !s.view.crumbs.isEmpty {
            let key = DuelSpriteKey(kind: .crumb, pixelsPerUnit: ppu)
            for (k, c) in s.view.crumbs.enumerated() where s.isVisible(c, margin: 10) {
                let bob = s.reduceMotion ? 0 : sin(s.now * 3 + Double(k)) * 0.8
                stamp(&w, key, at: c + Vec2(0, -5 + bob), angle: Double(k) * 0.9)
            }
        }
    }

    /// Draws the sprite for `key` with its anchor at `p`, turned by `angle`.
    func stamp(_ w: inout GraphicsContext, _ key: DuelSpriteKey, at p: Vec2, angle: Double, opacity: Double = 1) {
        guard let (image, rect) = sprite(key) else { return }
        var c = w
        c.translateBy(x: p.x, y: p.y)
        if angle != 0 { c.rotate(by: .radians(angle)) }
        if opacity < 1 { c.opacity *= opacity }
        c.draw(image, in: cgRect(rect))
    }

    func sprite(_ key: DuelSpriteKey) -> (Image, AABB)? {
        if let hit = spriteImages[key] { return hit }
        guard let made = DuelAssets.shared.sprite(key) else { return nil }
        if spriteImages.count > 64 { spriteImages.removeAll(keepingCapacity: true) }
        let entry = (Image(decorative: made.image, scale: 1), made.rect)
        spriteImages[key] = entry
        return entry
    }

    func cgRect(_ r: AABB, offset: Vec2 = .zero) -> CGRect {
        CGRect(x: r.min.x + offset.x, y: r.min.y + offset.y, width: r.width, height: r.height)
    }
}

/// What every layer of one frame reads.
struct DuelScene {
    let view: PerkDuel.PublicView
    let world: World
    let map: MapBuild
    let camera: DuelCamera
    let screen: Vec2
    let safe: ScreenInsets
    /// The camera push this frame, points.
    let push: Vec2
    let visible: AABB
    let now: Double
    let detail: DuelDetail
    let mySeat: Int?
    /// My predicted body (its velocity, footing and roll drive my figure's pose).
    let myBody: DuelBody?
    let reduceMotion: Bool

    var scale: Double { camera.scale }

    /// Screen point (for labels drawn in points).
    func toScreen(_ p: Vec2) -> CGPoint { (camera.toScreen(p, screen: screen, safe: safe) + push).cgPoint }

    func isVisible(_ p: Vec2, margin: Double) -> Bool {
        p.x > visible.min.x - margin && p.x < visible.max.x + margin && p.y > visible.min.y - margin && p.y < visible.max.y + margin
    }
}
#endif
