import Foundation

/// The screen shown once before the first Host or Join, so a grown-up knows to tap Allow when iOS asks about the
/// Local Network. Starting the radio (MultipeerConnectivity advertising or browsing) is what makes iOS ask, so the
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
/// A denied Local Network permission is silent in MultipeerConnectivity: nobody shows up and nobody can join. The
/// app watches for it two ways. A Network framework browser reports "policy denied" at once (`isDenied`), and
/// MultipeerConnectivity sometimes reports a discovery failure (`discoveryError`). Either shows the big
/// `denied` card straight away. Otherwise, after a quiet spell, the softer `quiet` card says where the switch is.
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

    /// What to show. `isDenied` is the Network framework's verdict, `discoveryError` the transport's last
    /// discovery problem, `quietLongEnough` whether the quiet delay has passed with nobody found or joined.
    public static func card(isDenied: Bool, discoveryError: String?, quietLongEnough: Bool) -> LocalNetworkHelp {
        if isDenied || discoveryError != nil { return .denied }
        return quietLongEnough ? .quiet : .none
    }

    /// The big card's title.
    public static let deniedTitle = "Phones can't find each other"
    /// The big card's message: plain steps a grown-up can follow.
    public static let deniedMessage = "Ask a grown-up to open Settings and turn on Local Network for KTG."
}

#if os(iOS) && canImport(Network)
import Network
import Networking
import Observation

/// Watches whether iOS has denied Local Network access, using a Network framework Bonjour browser for KTG's own
/// service. When access is denied the browser waits with `kDNSServiceErr_PolicyDenied` (Apple TN3179); when it is
/// allowed again the browser recovers and `isDenied` goes back to false. Starting it can raise the permission
/// prompt, so start it only after `LocalNetworkPrimer` was shown. Stop it when the screen goes away.
@MainActor
@Observable
final class LocalNetworkProbe {
    /// True while iOS reports Local Network access as denied.
    private(set) var isDenied = false
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let type = "_\(MultipeerService.serviceType)._tcp"
        let b = NWBrowser(for: .bonjour(type: type, domain: nil), using: parameters)
        b.stateUpdateHandler = { [weak self] state in
            let denied: Bool
            switch state {
            case let .waiting(error), let .failed(error):
                if case let .dns(code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) {
                    denied = true
                } else {
                    denied = false
                }
            default:
                denied = false
            }
            Task { @MainActor [weak self] in self?.isDenied = denied }
        }
        b.start(queue: .main)
        browser = b
    }

    func stop() {
        browser?.stateUpdateHandler = nil
        browser?.cancel()
        browser = nil
    }
}
#endif
