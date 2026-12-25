import Foundation
import Networking

/// The screen shown once before the first Host or Join, so a grown-up knows to tap Allow when iOS asks about the
/// Local Network. Starting the radio (Bonjour advertising or browsing) is what makes iOS ask, so the
/// app shows this first and starts the radio only after Continue.
public enum LocalNetworkPrimer {
    /// The `UserDefaults` key recording that the screen was shown.
    public static let key = "LocalGames.localNetworkPrimerShown"

    /// True once the screen has been shown on this phone.
    public static func hasBeenShown(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    /// Records that the screen was shown, so it never shows again.
    public static func markShown(in defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key)
    }

    /// True when Host or Join should show the screen before starting the radio.
    public static func isNeeded(in defaults: UserDefaults = .standard) -> Bool { !hasBeenShown(in: defaults) }
}

/// Which Local Network help a nearby screen shows. Pure, so the timing rules are tested on Linux.
///
/// A denied Local Network permission is silent: nobody shows up and nobody can join. The
/// app watches for it with `LocalNetworkAccess` (a Network framework browser's "policy denied", and the game's own
/// radio reporting the same), which only gives its verdict once it has held for a moment with the app
/// active, so the permission prompt being up never counts. Its verdict alone shows the big `denied` card.
/// Otherwise, after a quiet spell, the softer `quiet` card says where the switch is.
public enum LocalNetworkHelp: Equatable, Sendable {
    /// Nothing to show.
    case none
    /// Quiet for a while: nobody found (join) or nobody joined (host). Maybe permission, maybe nobody nearby.
    case quiet
    /// Local Network access looks denied: a big card with a button to Settings.
    case denied

    /// Join screen: how long to look before the quiet card (was 10 s before the denial check existed).
    public static let joinQuietDelay: TimeInterval = 6
    /// Host's lobby: how long the host waits alone before the quiet card (was 20 s).
    public static let hostQuietDelay: TimeInterval = 12

    /// What to show. `isDenied` is `LocalNetworkAccess`'s verdict (a transport's raw discovery error goes through
    /// it, never straight here), `quietLongEnough` whether the quiet delay has passed with nobody found or joined.
    public static func card(isDenied: Bool, quietLongEnough: Bool) -> LocalNetworkHelp {
        if isDenied { return .denied }
        return quietLongEnough ? .quiet : .none
    }

    /// The big card's title.
    public static let deniedTitle = "This device isn't allowed to find nearby devices"
    /// The big card's message: plain steps a grown-up can follow.
    public static let deniedMessage = "Ask a grown-up to open Settings and turn on Local Network for KTG."

    /// The app's name as the Settings list shows it (`CFBundleDisplayName`), "KTG" when there is none.
    public static func appName(in bundle: Bundle = .main) -> String {
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.flatMap { $0.isEmpty ? nil : $0 } ?? "KTG"
    }

    /// The denied screen's steps, in the words a grown-up sees in Settings. Since iOS 18, apps are listed under
    /// Settings > Apps rather than at the bottom of Settings.
    public static func deniedSteps(appName: String) -> [String] {
        ["Open Settings.", "Tap Apps, then \(appName).", "Turn on Local Network."]
    }

    /// The other way there, for a grown-up who knows Settings.
    public static func deniedOtherWay(appName: String) -> String {
        "Or go to Settings > Privacy & Security > Local Network and turn on \(appName)."
    }
}

/// Whether iOS lets this phone find nearby phones, worked out from what a Bonjour browser for KTG's own service
/// reports. There is no API that answers directly; the usual way (Apple TN3179) is a Network framework browser,
/// which waits or fails with `kDNSServiceErr_PolicyDenied` (-65570) while access is denied, and runs (`ready`) once
/// it is allowed. The game's own radio reporting the same denial counts too (it can happen while the prompt is up, so
/// it follows the same rule); any other radio trouble, such as Wi-Fi being off, never does. Pure, so the rules are tested on Linux;
/// `LocalNetworkProbe` feeds it on iOS.
///
/// iOS asks only once. While its prompt is up the app is inactive and the browser may already report "policy
/// denied" although nobody has answered, so a denial counts only once it has lasted `confirmDelay` with the app
/// active. The browser can also report `ready` just before "policy denied", so access counts as allowed when a
/// phone is found (`found`), or after `ready` has held for `confirmDelay` with no denial. Coming back to the app
/// (from the prompt or from Settings) starts a fresh check (`restart`): old signals are forgotten, and a screen
/// already showing stays until the new check says access works, and then it goes away.
public struct LocalNetworkAccess: Equatable, Sendable {
    /// What the browsers report.
    public enum Signal: Equatable, Sendable {
        /// The Network framework browser is running. It can get here before it reports "policy denied", so this
        /// means allowed only once `confirmDelay` passes with no denial and the app active.
        case ready
        /// A nearby phone showed up: access is allowed.
        case found
        /// The browser is waiting, with its DNS service error if it has one.
        case waiting(dnsError: Int32?)
        /// The browser failed, with its DNS service error if it has one.
        case failed(dnsError: Int32?)
        /// The game's own radio says Local Network access is denied (`DiscoveryProblem.localNetworkDenied`).
        case discoveryDidNotStart
    }

    /// What is known.
    public enum Verdict: Equatable, Sendable {
        /// Nothing yet (just started, or the prompt is up).
        case unknown
        /// Access works.
        case allowed
        /// Access is denied: show the grown-up screen.
        case denied
    }

    /// `kDNSServiceErr_PolicyDenied`.
    public static let policyDeniedCode: Int32 = -65570
    /// How long a "policy denied" has to last with the app active before it counts (the prompt makes the app
    /// inactive well within this).
    public static let confirmDelay: TimeInterval = 2

    /// The current verdict.
    public private(set) var verdict: Verdict = .unknown
    /// Whether the app is active (not behind the permission prompt, not in the background).
    public private(set) var isAppActive: Bool
    /// When the current "policy denied" started counting (only while active).
    public private(set) var deniedSince: Date?
    /// When the browser's `ready` started counting (only while active, and with no denial since).
    public private(set) var readySince: Date?
    private var sawPolicyDenied = false
    private var sawReady = false

    /// Starts with nothing known.
    public init(isAppActive: Bool = true) { self.isAppActive = isAppActive }

    /// True while the grown-up screen should show.
    public var isDenied: Bool { verdict == .denied }

    /// Takes in what a browser reported at `now`.
    public mutating func receive(_ signal: Signal, at now: Date) {
        switch signal {
        case .found:   // a phone showed up: nothing could be clearer
            sawPolicyDenied = false
            deniedSince = nil
            sawReady = false
            readySince = nil
            verdict = .allowed
            return
        case .ready:
            // A browser that recovered from a denial counts as a fresh start; it still has to hold.
            sawPolicyDenied = false
            deniedSince = nil
            if !sawReady {
                sawReady = true
                readySince = isAppActive ? now : nil
            }
        case let .waiting(code), let .failed(code):
            guard code == Self.policyDeniedCode else { return }   // other errors say nothing about permission
            noteDenial(at: now)
        case .discoveryDidNotStart:
            noteDenial(at: now)
        }
        update(at: now)
    }

    private mutating func noteDenial(at now: Date) {
        sawReady = false        // the `ready` before it didn't mean allowed after all
        readySince = nil
        guard !sawPolicyDenied else { return }
        sawPolicyDenied = true
        deniedSince = isAppActive ? now : nil
    }

    /// The app went inactive (the permission prompt is up) or to the background: a denial seen now waits.
    public mutating func appResignedActive() {
        isAppActive = false
        deniedSince = nil
        readySince = nil
    }

    /// The app is active again; a denial still being reported starts counting from `now`.
    public mutating func appBecameActive(at now: Date) {
        isAppActive = true
        if sawPolicyDenied, deniedSince == nil { deniedSince = now }
        if sawReady, readySince == nil { readySince = now }
        update(at: now)
    }

    /// A fresh check is starting (new browsers, e.g. back from Settings): earlier signals no longer count. A verdict
    /// already reached stays until the new browsers say otherwise, so the screen doesn't flicker.
    public mutating func restart() {
        sawPolicyDenied = false
        deniedSince = nil
        sawReady = false
        readySince = nil
    }

    /// Whether the radio's discovery should start over when the verdict goes from `old` to `new`: once access works
    /// after a denial, or while the transport still holds a discovery error from before (restarting clears it).
    public static func shouldRestartDiscovery(from old: Verdict, to new: Verdict, hasDiscoveryError: Bool) -> Bool {
        new == .allowed && old != .allowed && (old == .denied || hasDiscoveryError)
    }

    /// What to do when the game's radio reports a `DiscoveryProblem`.
    public enum DiscoveryErrorResponse: Equatable, Sendable {
        /// Access already works, so the radio hit a passing snag: start discovery over (which clears the error).
        case restartDiscovery
        /// Count it as a sign of denial (`Signal.discoveryDidNotStart`).
        case countAsDenial
        /// Not about permission, so nothing to show here: the radio keeps trying by itself (`DirectLinkTransport`), and
        /// the "Wi-Fi looks off" card covers the usual cause.
        case leaveToTheRadio
    }

    /// The response to `problem` arriving while the verdict is `verdict`. Once access is allowed nothing else would
    /// restart discovery (the verdict doesn't change), so the first problem restarts it. When one comes back before
    /// the verdict changes (`alreadyRestarted`), or access isn't known to work, only a denial counts as a denial.
    public static func response(to problem: DiscoveryProblem, verdict: Verdict,
                                alreadyRestarted: Bool) -> DiscoveryErrorResponse {
        if verdict == .allowed, !alreadyRestarted { return .restartDiscovery }
        return problem == .localNetworkDenied ? .countAsDenial : .leaveToTheRadio
    }

    /// When to call `update(at:)` next so a pending denial or a pending `ready` is confirmed on time; `nil` when
    /// nothing is pending.
    public var nextCheck: Date? {
        if verdict != .denied, let deniedSince { return deniedSince.addingTimeInterval(Self.confirmDelay) }
        if verdict != .allowed, let readySince { return readySince.addingTimeInterval(Self.confirmDelay) }
        return nil
    }

    /// Re-evaluates at `now`.
    public mutating func update(at now: Date) {
        guard isAppActive else { return }
        if verdict != .denied, let deniedSince, now.timeIntervalSince(deniedSince) >= Self.confirmDelay {
            verdict = .denied
        } else if verdict != .allowed, let readySince, now.timeIntervalSince(readySince) >= Self.confirmDelay {
            verdict = .allowed
        }
    }
}

#if os(iOS) && canImport(Network)
import Network
import Observation

/// Watches whether iOS has denied Local Network access (`LocalNetworkAccess`), with a Network framework Bonjour
/// browser for KTG's own service (`DirectLinkService.bonjourType`, as `DirectLinkTransport` advertises it). Starting it can raise
/// the permission prompt, so start it only after `LocalNetworkPrimer` was shown. Tell it when the app becomes active
/// or inactive (`appBecameActive`, `appResignedActive`): coming back starts a fresh check, so the screen goes away
/// once access works. Stop it when the screen goes away.
@MainActor
@Observable
final class LocalNetworkProbe {
    /// What is known so far.
    private(set) var access = LocalNetworkAccess()
    /// True while the grown-up screen should show.
    var isDenied: Bool { access.isDenied }
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var recheck: Task<Void, Never>?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let type = DirectLinkService.bonjourType
        let b = NWBrowser(for: .bonjour(type: type, domain: nil), using: parameters)
        b.stateUpdateHandler = { [weak self] state in
            let signal: LocalNetworkAccess.Signal?
            switch state {
            case .ready: signal = .ready
            case let .waiting(error): signal = .waiting(dnsError: LocalNetworkProbe.dnsCode(error))
            case let .failed(error): signal = .failed(dnsError: LocalNetworkProbe.dnsCode(error))
            default: signal = nil
            }
            guard let signal else { return }
            Task { @MainActor [weak self] in self?.receive(signal) }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard !results.isEmpty else { return }
            Task { @MainActor [weak self] in self?.receive(.found) }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        recheck?.cancel()
        recheck = nil
        browser?.stateUpdateHandler = nil
        browser?.browseResultsChangedHandler = nil
        browser?.cancel()
        browser = nil
    }

    /// The game's own radio reported the denial (`DiscoveryProblem.localNetworkDenied`).
    func discoveryDidNotStart() { receive(.discoveryDidNotStart) }

    /// The permission prompt is up, or the app left the foreground.
    func appResignedActive() {
        access.appResignedActive()
        recheck?.cancel()
    }

    /// Back in the app (from the prompt, from Settings, from anywhere): check again with a new browser.
    func appBecameActive() {
        let running = browser != nil
        if running {
            stop()
            access.restart()
        }
        access.appBecameActive(at: Date())
        if running { start() }
        scheduleRecheck()
    }

    private func receive(_ signal: LocalNetworkAccess.Signal) {
        access.receive(signal, at: Date())
        scheduleRecheck()
    }

    /// Confirms a pending denial once `LocalNetworkAccess.confirmDelay` has passed.
    private func scheduleRecheck() {
        recheck?.cancel()
        guard let due = access.nextCheck else { return }
        let wait = max(0, due.timeIntervalSinceNow) + 0.05
        recheck = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.access.update(at: Date())
        }
    }

    nonisolated private static func dnsCode(_ error: NWError) -> Int32? {
        if case let .dns(code) = error { return Int32(code) }
        return nil
    }
}
#endif
