# Local Games: iOS app

This folder holds the thin iOS app target that wraps the `LocalGamesKit` Swift package. All game logic, networking
and SwiftUI screens live in `../Packages/LocalGamesKit`. The app only starts the root scene:

```swift
WindowGroup { RootView(games: GameCatalog.all) }
```

| Path | What it is |
| --- | --- |
| `LocalGames.xcodeproj` | Xcode project (hand-written, classic groups). Open this. |
| `LocalGames/LocalGamesApp.swift` | `@main` app entry point |
| `LocalGames/Info.plist` | Display name, Local Network and Bluetooth texts, Bonjour services, portrait only |
| `LocalGames/Assets.xcassets` | App icon (`AppIcon.png`) and the teal accent color |
| `LocalGames/LocalGames.entitlements` | `com.apple.developer.group-session` (the Group Activities capability, for SharePlay over FaceTime) |
| `LocalGames/PrivacyInfo.xcprivacy` | Privacy manifest: no tracking, no data collected, and the reasons for the "required reason" APIs App Store Connect checks for (UserDefaults, system boot time) |
| `project.yml` | XcodeGen spec for the same project, used to regenerate it if it is ever damaged |

**Platform:** minimum deployment target **iOS 26.0**, designed for **iOS 27**. The same build runs on iPhones with
iOS 26 or iOS 27. Any iOS 27-only polish in the package sits behind `if #available(iOS 27, *)` with an iOS 26
fallback. iPhone only, portrait only.

**Which Xcode:** use **Xcode 27** (iOS 27 SDK). Building with the iOS 27 SDK is what gives iOS 27 phones the iOS 27
look, and the app still installs and runs on iOS 26 because the deployment target stays 26.0. Xcode 26 (iOS 26 SDK)
also builds the app, but only while the package uses no iOS 27-only API: `if #available(iOS 27, *)` is checked
when the app runs, so the compiler still needs an SDK that contains the iOS 27 API.

**Liquid Glass:** the app is built with the iOS 26 (or later) SDK and does *not* set `UIDesignRequiresCompatibility`,
so navigation bars, sheets, alerts and system controls get Liquid Glass automatically.

## What you need

- A Mac with **Xcode 27** (recommended) or Xcode 26. See *Which Xcode* above.
- One or more iPhones with **iOS 26 or iOS 27**. To play together you need at least two.
- An Apple ID added in Xcode (Xcode > Settings > Accounts). A free account can run the app on your own phones. For
  TestFlight you need a paid Apple Developer Program membership.

## 1. Open the project

1. Open `App/LocalGames.xcodeproj` in Xcode. Open the `.xcodeproj` file, not `Package.swift`.
2. Xcode loads the local package `Packages/LocalGamesKit` by itself. It shows up in the navigator under
   **Packages**, and you can edit its sources there. The package has no external dependencies, so nothing is
   downloaded.
3. Don't have `Packages/LocalGamesKit` open in a second Xcode window at the same time. Xcode refuses to load a
   package that is already open elsewhere.

## 2. Set up signing

1. In the navigator, click the blue **LocalGames** project icon. Select the **LocalGames** target, then the
   **Signing & Capabilities** tab.
2. **Automatically manage signing** is already on. Choose your **Team** from the menu.
3. The bundle identifier is `com.jmb.localgames`. If Xcode says it is unavailable or can't register it, change it to
   something unique, such as `com.yourname.localgames`.
4. The project already has the one capability it needs, **Group Activities** (SharePlay over FaceTime), in
   `LocalGames.entitlements`. With automatic signing Xcode registers it on your App ID by itself the first time you
   build for a phone (it shows under Signing & Capabilities; if Xcode reports a provisioning error, click
   **Try Again**, or enable *Group Activities* for the App ID at developer.apple.com > Certificates, Identifiers &
   Profiles). A free personal team may not be allowed this capability: if signing fails only because of it, delete
   the `com.apple.developer.group-session` line from the entitlements file for your own builds. Nearby play and
   vs Computer don't need it; only Play over FaceTime does. MultipeerConnectivity needs only the Info.plist keys that
   are already there.

## 3. Run on a phone

1. Connect the iPhone by cable, or pair it over Wi-Fi in Window > Devices and Simulators. The first time, turn on
   **Developer Mode** on the phone (Settings > Privacy & Security > Developer Mode) and restart it when asked.
2. Pick the **LocalGames** scheme and your iPhone in the toolbar, then press **Run** (Cmd-R).
3. With a free Apple ID, the first launch is blocked until you trust your developer certificate on the phone:
   Settings > General > VPN & Device Management.
4. Repeat for every phone that will play, or send them a TestFlight build (see step 5).

**Use real devices for multiplayer.** MultipeerConnectivity finds nearby phones over Wi-Fi, peer-to-peer Wi-Fi and
Bluetooth. The Simulator is fine for working on the UI. Two simulators on one Mac, or a simulator and a phone on the
same Wi-Fi network, can usually find each other through the Mac's network. The Simulator has no Bluetooth or
peer-to-peer Wi-Fi, though, so only real phones test real play. The phones don't need internet or a shared Wi-Fi
network, but Wi-Fi and Bluetooth must both be turned on.

## 4. The Local Network permission prompt

The first time you host or join a game, iOS asks:

> "Local Games" would like to find and connect to devices on your local network.
> *Local Games connects to nearby phones so you can play together without internet.*

Tap **Allow** on every phone. If someone tapped *Don't Allow*, other players won't see them. To fix it, go to
Settings > Privacy & Security > Local Network and turn on Local Games. The same switch is also under
Settings > Apps > Local Games. If iOS asks about Bluetooth, allow that too.

## 4b. Testing Play over FaceTime (SharePlay)

You need two iPhones signed in to **different Apple IDs** (FaceTime can't call yourself), both with this build
installed. Your own second phone works if it uses another Apple ID; a friend's or a parent's phone needs the app
from **TestFlight** (step 5), because Xcode can only install on devices registered to your team.

1. Make sure SharePlay is on (Settings > Apps > FaceTime > SharePlay) on both phones.
2. Start a FaceTime call between them (audio or video). Open Local Games on the first phone.
3. Home shows **You're on a call** with a **Play together** button (Host a game also offers **Play over FaceTime**).
   Tap it and confirm the system SharePlay sheet. The lobby opens with an **On FaceTime** badge.
4. The second phone gets a SharePlay prompt (a banner, or the SharePlay button at the top of the FaceTime controls).
   Accepting opens Local Games straight into the lobby: no Join screen, no Local Network prompt.
5. Pick a game and play. People who accept later land in the lobby, or wait for the next match if one is running.
   Ending the game on the host (Leave) ends SharePlay for everyone; hanging up ends the game too.

Not on a call? **Invite with SharePlay** on Home opens the share sheet: pick people and start SharePlay over
Messages (or a new FaceTime call) and the same lobby opens. Messages relay through Apple's servers, so expect
about 50-150 ms of lag: unnoticeable in card and board games; Racing feels a little less tight than over local
Wi-Fi but stays playable thanks to client-side prediction.

## 5. TestFlight (to share with friends and family)

The quickest way is the one-command script: `scripts/testflight.sh` (setup and steps in
[docs/TESTFLIGHT.md](../docs/TESTFLIGHT.md)). The manual Xcode route below still works.

1. **Check the app icon.** One is already in the asset catalog; App Store Connect rejects uploads without one (see
   *App icon* below).
2. In [App Store Connect](https://appstoreconnect.apple.com), go to Apps > **+** > New App. Choose platform iOS,
   enter a name (it must be unique on the App Store), pick the bundle ID `com.jmb.localgames` (or yours), and enter
   any SKU. Automatic signing has already registered the bundle ID by then. You can also let Xcode create the app
   record during the first upload.
3. In Xcode, set the run destination to **Any iOS Device (arm64)**, then choose **Product > Archive**.
4. When the Organizer opens, select the archive, click **Distribute App** and choose **TestFlight Internal Only**.
   (Choose *App Store Connect* instead if you also want external testers or an App Store release later.) Xcode signs
   and uploads the build.
   The app's privacy manifest (`PrivacyInfo.xcprivacy`) is already in the bundle. If App Store Connect ever emails
   about a missing API declaration (ITMS-91053), add the category and reason it names to that file and upload again.
5. Wait for the processing email. In App Store Connect > your app > TestFlight, answer the **export compliance**
   question if it shows "Missing Compliance". MultipeerConnectivity uses Apple's built-in encryption, and the poker
   game implements its own card-shuffling cryptography (SRA mental poker). Read Apple's export compliance guidance
   and answer for your situation. Once you know the answer, you can add `ITSAppUsesNonExemptEncryption` to
   Info.plist so you aren't asked on every upload.
6. Under TestFlight > **Internal Testing**, create a group and add testers. Internal testers must be users on your
   App Store Connect team (up to 100). They install the app with the TestFlight app on their iPhones.
7. Before each new upload, increase **Build** (`CURRENT_PROJECT_VERSION`) in the target's General tab. Change
   **Version** (`MARKETING_VERSION`, now 1.0) when you want a new version number.

## App icon

`Assets.xcassets/AppIcon.appiconset` holds the icon: one 1024x1024 "universal" PNG (`AppIcon.png`). To change it:

- **Quick:** drag a new 1024x1024 PNG (no transparency) onto the AppIcon slot in `Assets.xcassets`.
- **Full iOS 26 layered (Liquid Glass) icon:** design it in **Icon Composer** (Xcode > Open Developer Tool >
  Icon Composer) and save it as `AppIcon.icon`. Drag that file into the **LocalGames** group in Xcode with the
  LocalGames target checked. Keep the target's App Icon setting at `AppIcon`
  (`ASSETCATALOG_COMPILER_APPICON_NAME`). Then delete the `AppIcon` set from `Assets.xcassets`, so only one
  icon is named `AppIcon`. The `.icon` file gives you the layered icon with light, dark, tinted and clear
  appearances.

## Tests, and where code gets compiled

- `scripts/test.sh` runs the whole LocalGamesKit test suite with `swift test`, on Linux or macOS. It compiles and
  tests all game logic, networking and session code.
- **SwiftUI code is compiled only by Xcode.** Every view is wrapped in `#if os(iOS)`, so `swift build` and
  `swift test` skip views, even on a Mac. View code is only compiled when you build the app for iOS. After pulling
  changes, build in Xcode (Cmd-B), or run this in Terminal (no signing needed):

  ```sh
  xcodebuild -project App/LocalGames.xcodeproj -scheme LocalGames \
    -destination 'generic/platform=iOS Simulator' build
  ```

- The app target uses the **Swift 6** language mode with **Approachable Concurrency** and **MainActor default
  isolation** (the last two are the Xcode 26 defaults for new apps). These settings apply to the app target only;
  the package stays in Swift 5 mode through its own manifest.

## Keeping the project healthy

- Add new files to the app target in Xcode as usual. Most new code belongs in the package, though, not here.
- `python3 -I scripts/check_pbxproj.py` checks `project.pbxproj` without Xcode: object references, build phases,
  the package link, file paths and build settings. Run it after hand-editing the project file. Its `--self-test`
  option proves the checks catch broken projects, and that the edits this README asks for (Team, bundle ID,
  version, build number, an Icon Composer icon) keep it green.
- If the project is ever damaged, regenerate it from `project.yml` with XcodeGen: `brew install xcodegen`, then
  run `scripts/regen-xcodeproj.sh`. This overwrites `LocalGames.xcodeproj`, so set your Team, bundle ID and build
  number again afterwards (or put them in `project.yml`). If you change any other build setting in Xcode, make the
  same change in `project.yml`.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| "Signing for 'LocalGames' requires a development team" | Pick a Team (step 2). |
| "Failed to register bundle identifier" | Change the bundle ID to something unique (step 2). |
| "No such module 'AppUI'" / package errors | File > Packages > Reset Package Caches, then build again. Make sure you opened the `.xcodeproj`. |
| "…already opened from another project or workspace" | Close the other Xcode window that has `Packages/LocalGamesKit` open. |
| Phones can't see each other | Allow Local Network on **every** phone (step 4), keep Wi-Fi and Bluetooth on, and make sure every phone runs the same build. |
| Upload rejected for a missing icon | Add an app icon (see *App icon*). |
| "'…' is only available in iOS 27" or "has no member" errors inside `if #available(iOS 27, *)` | You are building with Xcode 26. Use Xcode 27 (see *Which Xcode*). |
| Email about ITMS-91053 "Missing API declaration" | Add the category and reason it names to `LocalGames/PrivacyInfo.xcprivacy`, then upload again. |
