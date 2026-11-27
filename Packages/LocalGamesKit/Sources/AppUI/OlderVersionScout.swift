#if os(iOS)
import Foundation
import Network
import Networking
import Observation

/// Listens for games hosted by KTG 1.0 nearby, which can't be joined from 1.1: 1.0 hosts over MultipeerConnectivity
/// (Bonjour `_local-games._tcp`) and 1.1 only speaks `DirectLinkTransport`. Never connects; it only reads the
/// advertisement so the Join screen can say "ask them to update" instead of leaving someone wondering why their
/// friend's game never shows up. MultipeerConnectivity puts the host's discovery info in the TXT record, so 1.0's
/// session name (`NearbyService.sessionNameKey`) is usually there.
@MainActor
@Observable
final class OlderVersionScout {
    /// The Bonjour type 1.0 advertised. Info.plist lists it under `NSBonjourServices` for this browser only.
    static let legacyBonjourType = "_local-games._tcp"

    /// Session names of the 1.0 games seen nearby (sorted; "A game" when one didn't say).
    private(set) var games: [String] = []

    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let made = NWBrowser(for: .bonjourWithTXTRecord(type: Self.legacyBonjourType, domain: nil), using: parameters)
        made.browseResultsChangedHandler = { [weak self, weak made] results, _ in
            MainActor.assumeIsolated {
                guard let self, let made, self.browser === made else { return }
                let names = results.map { result -> String in
                    if case let .bonjour(record) = result.metadata,
                       let name = record.dictionary[NearbyService.sessionNameKey], !name.isEmpty {
                        return name
                    }
                    return "A game"
                }
                let sorted = names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                if sorted != self.games { self.games = sorted }
            }
        }
        browser = made
        made.start(queue: .main)
    }

    func stop() {
        browser?.cancel()
        browser = nil
        games = []
    }

    /// The card's wording for `games` (nil when there are none).
    static func message(for games: [String]) -> (title: String, message: String)? {
        guard let first = games.first else { return nil }
        if games.count == 1 {
            let who = first == "A game" ? "A game nearby is" : "\(first) is"
            return ("Needs an update", "\(who) on an older version of KTG. Ask them to update the app, then their game will show up here.")
        }
        return ("Needs an update", "\(games.count) games nearby are on an older version of KTG. Ask the hosts to update the app, then their games will show up here.")
    }
}
#endif
