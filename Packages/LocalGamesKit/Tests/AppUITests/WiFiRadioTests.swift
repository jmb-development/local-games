import XCTest
@testable import AppUI

/// Same-room play works best with the Wi-Fi radio on (not joined to a network). Reading the radio from the interface
/// list (debug logs only; nothing is decided from it), and the tip Host and Join show.
final class WiFiRadioTests: XCTestCase {
    private typealias Entry = WiFiRadio.InterfaceAddress

    func testJoinedToANetworkIsOn() {
        let list = [Entry(name: "lo0", isUp: true, family: .ipv4), Entry(name: "en0", isUp: true, family: .link),
                    Entry(name: "en0", isUp: true, family: .ipv4), Entry(name: "en0", isUp: true, family: .ipv6),
                    Entry(name: "awdl0", isUp: true, family: .link), Entry(name: "awdl0", isUp: true, family: .ipv6)]
        XCTAssertEqual(WiFiRadio.from(list), .on)
    }

    func testOnButNotJoinedIsOn() {
        // Peer-to-peer Wi-Fi only: a link-local address on awdl0 and nothing on en0.
        let list = [Entry(name: "en0", isUp: true, family: .link), Entry(name: "awdl0", isUp: true, family: .link),
                    Entry(name: "awdl0", isUp: true, family: .ipv6), Entry(name: "pdp_ip0", isUp: true, family: .ipv4)]
        XCTAssertEqual(WiFiRadio.from(list), .on)
    }

    func testSwitchedOffIsOffEvenWithCellularAndBluetooth() {
        let list = [Entry(name: "en0", isUp: true, family: .link), Entry(name: "awdl0", isUp: true, family: .link),
                    Entry(name: "pdp_ip0", isUp: true, family: .ipv4), Entry(name: "pdp_ip0", isUp: true, family: .ipv6)]
        XCTAssertEqual(WiFiRadio.from(list), .off)
    }

    func testAnAddressOnAnInterfaceThatIsDownDoesNotCount() {
        let list = [Entry(name: "en0", isUp: false, family: .ipv6), Entry(name: "awdl0", isUp: false, family: .ipv6)]
        XCTAssertEqual(WiFiRadio.from(list), .off)
    }

    func testNoWiFiInterfacesIsUnknown() {
        XCTAssertEqual(WiFiRadio.from([]), .unknown)
        XCTAssertEqual(WiFiRadio.from([Entry(name: "lo0", isUp: true, family: .ipv4),
                                       Entry(name: "pdp_ip0", isUp: true, family: .ipv4)]), .unknown)
    }

    func testTipIsPlainAndSaysJoiningANetworkIsNotNeeded() {
        XCTAssertFalse(NearbyTip.text.unicodeScalars.contains { $0.properties.isEmojiPresentation })
        XCTAssertFalse(NearbyTip.text.contains("!"))
        XCTAssertTrue(NearbyTip.text.contains("Wi-Fi"))
        XCTAssertTrue(NearbyTip.text.contains("don't need to join a network"))
    }

    /// The Wi-Fi-off card is a hint, worded as one: plain, says how to fix it, and that no network is needed.
    func testWiFiOffCardIsAPlainHint() {
        for text in [NearbyTip.wifiOffTitle, NearbyTip.wifiOffMessage] {
            XCTAssertFalse(text.unicodeScalars.contains { $0.properties.isEmojiPresentation })
            XCTAssertFalse(text.contains("!"))
        }
        XCTAssertTrue(NearbyTip.wifiOffTitle.contains("looks"), "the reading isn't guaranteed")
        XCTAssertTrue(NearbyTip.wifiOffMessage.contains("Turn Wi-Fi on"))
        XCTAssertTrue(NearbyTip.wifiOffMessage.contains("don't need to join a network"))
    }
}
