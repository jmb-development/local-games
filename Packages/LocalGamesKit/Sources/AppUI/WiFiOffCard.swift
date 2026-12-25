#if os(iOS)
import SwiftUI

/// "Wi-Fi looks off" on the nearby Host and Join screens and a nearby host's lobby, shown only while `WiFiRadio.current()` reads `.off`. A
/// hint, never a block: the reading is an observation, not an iOS contract (`WiFiRadio`).
struct WiFiOffCard: View {
    var body: some View {
        InfoCard(systemImage: "wifi.slash", tint: AppTheme.Accent.butter, title: NearbyTip.wifiOffTitle,
                 message: NearbyTip.wifiOffMessage)
    }
}

extension View {
    /// Keeps `radio` up to date with `WiFiRadio.current()` while this view is on screen, every couple of seconds
    /// (switching Wi-Fi on in Control Center doesn't leave the app). `getifaddrs` is cheap.
    func watchingWiFi(_ radio: Binding<WiFiRadio>) -> some View {
        task {
            while !Task.isCancelled {
                let now = WiFiRadio.current()
                if now != radio.wrappedValue { radio.wrappedValue = now }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
#endif
