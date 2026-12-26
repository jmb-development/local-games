import Foundation
#if canImport(Darwin)
import Darwin
#endif

// The app-wide graphics tier: one decision, made once from the device, that every 3D scene and the kitchen kit
// read. Everything expensive (shadow casting, material detail, transparency, haze, prop density, particle counts,
// 120 Hz) hangs off the tier's `GraphicsProfile`. The decision itself is a pure function of the device's model
// identifier so it is unit-tested; only `GraphicsSettings.deviceMachine()` touches the system.

/// How much graphics work a phone gets.
///
/// - `high`: iPhone 13 / 14 and newer (A15 and later). The full look.
/// - `standard`: iPhone 12 family (A14). PBR materials and shadows, with less detail and fewer props.
/// - `low`: iPhone 11 / SE 2 (A13) and anything unknown and small. Simple materials, contact shadows only.
public enum GraphicsTier: Int, CaseIterable, Comparable, Sendable, CustomStringConvertible {
    /// Cheapest: simple materials, no cast shadows, no haze or glass, fewer props and particles.
    case low = 0
    /// Reduced: full materials without the generated detail maps, shorter shadows, most props.
    case standard = 1
    /// Everything: detail maps, rim light, longest shadows, all props, 120 Hz where the screen has it.
    case high = 2

    public static func < (a: GraphicsTier, b: GraphicsTier) -> Bool { a.rawValue < b.rawValue }

    /// "low", "standard" or "high" (the override strings).
    public var name: String {
        switch self {
        case .low: return "low"
        case .standard: return "standard"
        case .high: return "high"
        }
    }

    public var description: String { name }

    /// Parses an override string: "low", "standard" or "high" (any case, surrounding spaces ignored), or the raw
    /// values "0", "1", "2". Nil for anything else.
    public init?(name: String) {
        switch name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low", "0": self = .low
        case "standard", "1": self = .standard
        case "high", "2": self = .high
        default: return nil
        }
    }

    /// The knobs for this tier.
    public var profile: GraphicsProfile { GraphicsProfile(tier: self) }

    /// The tier for a device, from its model identifier (`utsname.machine`, e.g. "iPhone13,3") and its memory in
    /// bytes (used only when the identifier is not recognised). Pure, so it is unit-tested.
    ///
    /// - iPhone: major 14 and up (iPhone 13, 14, SE 3 and every later phone) is `high`; 13 (the iPhone 12 family,
    ///   A14) is `standard`; 12 and below (iPhone 11, SE 2) is `low`.
    /// - iPad: major 14 and up `high`, 13 `standard`, below `low`.
    /// - A Mac running the iPhone app ("arm64" with no simulator model): `high`.
    /// - Anything else: 6 GB or more `high`, 4 GB or more `standard`, else `low`.
    public static func decide(machine: String, physicalMemory: UInt64 = 0) -> GraphicsTier {
        if let model = parse(machine: machine) {
            switch model.family {
            case "iPhone", "iPad":
                if model.major >= 14 { return .high }
                if model.major == 13 { return .standard }
                return .low
            default:
                break
            }
        }
        if machine == "arm64" { return .high }
        let gigabyte: UInt64 = 1 << 30
        if physicalMemory >= 6 * gigabyte - gigabyte / 2 { return .high }
        if physicalMemory >= 4 * gigabyte - gigabyte / 2 { return .standard }
        return .low
    }

    /// Splits "iPhone13,3" into ("iPhone", 13, 3). Nil when the string is not in that shape.
    public static func parse(machine: String) -> (family: String, major: Int, minor: Int)? {
        let letters = machine.prefix { $0.isLetter }
        guard !letters.isEmpty else { return nil }
        let rest = machine.dropFirst(letters.count)
        let parts = rest.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2, let major = Int(parts[0]), let minor = Int(parts[1]) else { return nil }
        return (String(letters), major, minor)
    }
}

/// What a graphics tier allows. Read it through `GraphicsSettings.profile` (or `tier.profile`); the kitchen kit
/// already applies the material, light, shadow, glass and haze parts itself, so scenes mostly need `particles`,
/// `props`, `castsKeyShadows` and `maxFramesPerSecond`.
public struct GraphicsProfile: Hashable, Sendable {
    /// How rich the kit's materials are.
    public enum MaterialQuality: Int, Comparable, Sendable {
        /// `SimpleMaterial` of the same colour and roughness (the old `KitchenMaterial.lite`).
        case simple = 0
        /// Physically based: clearcoat, sheen, generated colour textures.
        case standard = 1
        /// `standard` plus generated normal and roughness detail on cloth, wood, stone, plaster and tiles.
        case detailed = 2

        public static func < (a: MaterialQuality, b: MaterialQuality) -> Bool { a.rawValue < b.rawValue }
    }

    /// The tier this profile is for.
    public let tier: GraphicsTier
    /// Material richness.
    public let materials: MaterialQuality
    /// Whether the key light casts real shadows. Without them, contact shadows carry the grounding.
    public let castsKeyShadows: Bool
    /// The key shadow's range as a multiple of the rig's `span` (0 when there are no shadows).
    public let shadowRange: Float
    /// Whether the generated image-based light is installed.
    public let imageBasedLight: Bool
    /// Whether a soft warm rim light from behind the scene is added (no shadows), so toys separate from the table.
    public let rimLight: Bool
    /// Opacity of the soft contact shadows under pieces (stronger when there are no cast shadows).
    public let contactShadowOpacity: Float
    /// Fraction (0...1) of optional set-dressing props to show.
    public let propDensity: Double
    /// Fraction (0...1) of a particle or effect pool to use.
    public let particleScale: Double
    /// Whether see-through materials (glass jars, haze, light pools) are used. Off: opaque stand-ins.
    public let transparency: Bool
    /// Whether atmosphere (haze sheets and curtains, window light pools) is built.
    public let atmosphere: Bool
    /// Whether inverted-hull outlines may be used.
    public let outlines: Bool
    /// Side, in pixels, of generated detail textures (normal and roughness maps).
    public let detailTextureSize: Int
    /// The frame rate to ask for (120 only where the tier can hold it).
    public let maxFramesPerSecond: Int

    /// The profile for `tier`.
    public init(tier: GraphicsTier) {
        self.tier = tier
        switch tier {
        case .low:
            materials = .simple
            castsKeyShadows = false
            shadowRange = 0
            imageBasedLight = false
            rimLight = false
            contactShadowOpacity = 0.34
            propDensity = 0.45
            particleScale = 0.5
            transparency = false
            atmosphere = false
            outlines = false
            detailTextureSize = 128
            maxFramesPerSecond = 60
        case .standard:
            materials = .standard
            castsKeyShadows = true
            shadowRange = 1.1
            imageBasedLight = true
            rimLight = false
            contactShadowOpacity = 0.28
            propDensity = 0.75
            particleScale = 0.75
            transparency = true
            atmosphere = true
            outlines = false
            detailTextureSize = 256
            maxFramesPerSecond = 60
        case .high:
            let off = UserDefaults.standard.string(forKey: "KTGOff") ?? ""   // temporary
            materials = off == "materials" ? .simple : .detailed
            castsKeyShadows = off != "shadows"
            shadowRange = off == "shadows" ? 0 : 1.3
            imageBasedLight = off != "reflections"
            rimLight = true
            contactShadowOpacity = 0.26
            propDensity = 1
            particleScale = 1
            transparency = off != "haze"
            atmosphere = off != "haze"
            outlines = true
            detailTextureSize = 512
            maxFramesPerSecond = 120
        }
    }

    /// How many of a pool of `full` particles to use on this tier (at least 1 when `full` > 0).
    ///
    ///     let sprinkles = GraphicsSettings.profile.particles(36)   // 36 / 27 / 18
    public func particles(_ full: Int) -> Int { Self.scaled(full, by: particleScale) }

    /// How many of `full` optional props to place on this tier (at least 1 when `full` > 0).
    public func props(_ full: Int) -> Int { Self.scaled(full, by: propDensity) }

    /// Whether optional prop number `index` (0-based, in placement order) is shown. Spreads the kept props evenly
    /// along the list instead of keeping only the first ones: of the first `n` indices, floor(n x density + 1 -
    /// density) are kept, and index 0 always is.
    ///
    ///     for (i, slot) in slots.enumerated() where profile.includesProp(at: i) { place(slot) }
    public func includesProp(at index: Int) -> Bool { Self.keeps(index, density: propDensity) }

    static func scaled(_ full: Int, by fraction: Double) -> Int {
        guard full > 0 else { return 0 }
        return min(full, max(1, Int((Double(full) * min(max(fraction, 0), 1)).rounded())))
    }

    static func keeps(_ index: Int, density: Double) -> Bool {
        guard index >= 0 else { return false }
        let d = min(max(density, 0), 1)
        if d >= 1 { return true }
        // Keep index i when the running count floor(i * d + 1 - d) steps up at i; the offset keeps index 0.
        let c = 1 - d + 1e-9
        return Int((Double(index + 1) * d + c).rounded(.down)) > Int((Double(index) * d + c).rounded(.down))
    }
}

/// The one app-wide graphics setting. Decided once (on first read) from the device; override it for testing with
/// `GraphicsSettings.override = .low`, or without code by launching with the argument `-KTGGraphicsTier low`
/// (or writing that string to `UserDefaults` under `defaultsKey`).
///
///     let profile = GraphicsSettings.profile
///     if profile.castsKeyShadows { KitchenProps.castsShadows(kart, true) }
@MainActor
public enum GraphicsSettings {
    /// The `UserDefaults` key (and launch argument name) for a tier override: "low", "standard" or "high".
    public static let defaultsKey = "KTGGraphicsTier"

    /// A tier forced from code (tests, a debug menu). Takes precedence over everything. Set it before building a
    /// scene; materials and props are cached per tier, so a change takes effect for scenes built afterwards.
    public static var override: GraphicsTier? {
        didSet { decided = nil }
    }

    private static var decided: GraphicsTier?

    /// The tier in use: `override`, else the `UserDefaults` / launch-argument override, else the device decision
    /// (`GraphicsTier.decide`), worked out once.
    public static var tier: GraphicsTier {
        if let override { return override }
        if let decided { return decided }
        let resolved: GraphicsTier
        if let text = UserDefaults.standard.string(forKey: defaultsKey), let forced = GraphicsTier(name: text) {
            resolved = forced
        } else {
            resolved = GraphicsTier.decide(machine: deviceMachine(), physicalMemory: ProcessInfo.processInfo.physicalMemory)
        }
        decided = resolved
        return resolved
    }

    /// The knobs for the tier in use.
    public static var profile: GraphicsProfile { tier.profile }

    /// The device's model identifier ("iPhone15,2"). In the simulator, the simulated model's identifier. Empty
    /// where the platform has no `uname`.
    public nonisolated static func deviceMachine() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty {
            return simulated
        }
        #if canImport(Darwin)
        var info = utsname()
        guard uname(&info) == 0 else { return "" }
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        #else
        return ""
        #endif
    }
}
