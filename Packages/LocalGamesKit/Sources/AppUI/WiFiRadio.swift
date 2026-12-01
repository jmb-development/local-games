import Foundation

/// Whether this device's Wi-Fi radio is switched on, for same-room play. Playing in the same room needs Wi-Fi on,
/// but not joined to a network: phones talk over peer-to-peer Wi-Fi (AWDL) then. With the radio off, nearby play
/// can't connect at all (`DirectLinkTransport` uses Wi-Fi only; 1.0's MultipeerConnectivity fell back to Bluetooth).
///
/// iOS has no API that says "the Wi-Fi radio is on". `NWPathMonitor(requiredInterfaceType: .wifi)` is satisfied only
/// while joined to a network, so it can't tell "on, not joined" (fine) from "off" (Bluetooth only), and
/// a nearby link only says which interface it uses once it is up. What can be seen is the interface list
/// (`getifaddrs`): with the radio on, the Wi-Fi interface (`en0`) and the peer-to-peer one (`awdl0`) carry at least
/// an IPv6 link-local address; switched off in Settings (or by Airplane Mode), neither has an address.
/// This is a long-standing observation, not a documented contract, so the app never blocks anything on it: it only
/// shows a gentle "Wi-Fi looks off" card (`WiFiOffCard`) on the nearby Host and Join screens when the reading is
/// `.off`, and debug builds log the raw entries (`debugLog`). Pure, so the rules are tested on Linux.
public enum WiFiRadio: Equatable, Sendable {
    /// The radio is on (joined to a network or not).
    case on
    /// The radio looks switched off: same-room play can't connect.
    case off
    /// Can't tell (no Wi-Fi interfaces seen: the simulator, a Mac, an unexpected interface list).
    case unknown

    /// One address of one interface, as `getifaddrs` lists it (an interface appears once per address).
    public struct InterfaceAddress: Equatable, Sendable {
        /// What kind of address this entry carries.
        public enum Family: Equatable, Sendable {
            /// The link-layer entry every interface has.
            case link
            /// An IPv4 address.
            case ipv4
            /// An IPv6 address (a link-local `fe80::` counts).
            case ipv6
            /// Anything else.
            case other
        }

        /// Interface name, e.g. `en0`.
        public let name: String
        /// `IFF_UP` is set.
        public let isUp: Bool
        /// The entry's address family.
        public let family: Family

        /// Creates an entry.
        public init(name: String, isUp: Bool, family: Family) {
            self.name = name
            self.isUp = isUp
            self.family = family
        }
    }

    /// The Wi-Fi interface and the peer-to-peer Wi-Fi interface on iPhone and iPad.
    public static let wifiInterfaces: Set<String> = ["en0", "awdl0"]

    /// The radio as the interface list shows it: on when `en0` or `awdl0` is up with an IP address, off when they are
    /// listed with none, unknown when neither is listed.
    public static func from(_ interfaces: [InterfaceAddress]) -> WiFiRadio {
        let wifi = interfaces.filter { wifiInterfaces.contains($0.name) }
        guard !wifi.isEmpty else { return .unknown }
        let hasAddress = wifi.contains { $0.isUp && ($0.family == .ipv4 || $0.family == .ipv6) }
        return hasAddress ? .on : .off
    }
}

/// The plain tip the nearby Host and Join screens always show, and the card shown when Wi-Fi looks off.
public enum NearbyTip {
    /// The tip.
    public static let text = "Nearby play needs Wi-Fi turned on. You don't need to join a network."
    /// The card when `WiFiRadio.current()` reads `.off`. Worded as a hint: the reading is not guaranteed.
    public static let wifiOffTitle = "Wi-Fi looks off"
    public static let wifiOffMessage = "Turn Wi-Fi on in Control Center or Settings to play with phones nearby. You don't need to join a network."
}

#if os(iOS) && !targetEnvironment(simulator)
import Darwin
import os

extension WiFiRadio {
    /// The radio as this device's interface list shows it now (`from`).
    public static func current() -> WiFiRadio { from(interfaces()) }

    #if DEBUG
    /// Debug builds only: logs what the interface list says about the radio (`from`), with the raw entries, so
    /// device logs show whether the reading matches the real switch (off, on but not joined, joined). Read it with
    /// Console.app filtered on category "wifi".
    static func debugLog(_ screen: String) {
        let entries = interfaces()
        let raw = entries.map { "\($0.name):\($0.family)\($0.isUp ? "" : "(down)")" }.joined(separator: " ")
        Logger(subsystem: "KTG", category: "wifi")
            .notice("wifi radio on \(screen, privacy: .public): \(String(describing: from(entries)), privacy: .public) [\(raw, privacy: .public)]")
    }
    #else
    static func debugLog(_ screen: String) {}
    #endif

    private static func interfaces() -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var out: [InterfaceAddress] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let name = String(cString: entry.pointee.ifa_name)
            guard wifiInterfaces.contains(name) else { continue }
            let family: InterfaceAddress.Family
            switch entry.pointee.ifa_addr.map({ Int32($0.pointee.sa_family) }) {
            case AF_INET: family = .ipv4
            case AF_INET6: family = .ipv6
            case AF_LINK: family = .link
            default: family = .other
            }
            out.append(.init(name: name, isUp: entry.pointee.ifa_flags & UInt32(IFF_UP) != 0, family: family))
        }
        return out
    }
}
#else
extension WiFiRadio {
    /// The simulator and other platforms: no Wi-Fi interfaces to read.
    public static func current() -> WiFiRadio { .unknown }
    static func debugLog(_ screen: String) {}
}
#endif
