# TestFlight: getting the app onto friends' and family's phones

TestFlight is how people outside your Xcode team install the app. You upload builds with one command,
`scripts/testflight.sh`. Everyone who plays needs the app, including over FaceTime SharePlay. The steps below
assume a paid Apple Developer Program membership (team `Z8JWKBNWSF`).

> **Before you start**
> - Xcode 26 or later installed (the app targets iOS 26).
> - In Xcode > Settings > Accounts, you are signed in with the Apple ID that belongs to the team.
> - Run every command from the repository root (the folder with `README.md`), for example
>   `cd ~/local-games && scripts/testflight.sh --check`.

## One-time setup

### 1. Settle the name and bundle id first

The script reads the bundle id and team from the Xcode project (`PRODUCT_BUNDLE_IDENTIFIER`, `DEVELOPMENT_TEAM`).
It never hardcodes them. The bundle id is currently `com.jmb.ktg`.

- An App Store Connect app record is tied to one bundle id for good. If the pending rename changes the bundle id,
  do the rename **before** step 2. Otherwise you need a second app record later, and testers must be invited again.
- The app **name** must be unique across the whole App Store. If App Store Connect says the name is taken, try a
  variant. You can change the name later, before a public release.

### 2. Create the app record

1. Go to [App Store Connect](https://appstoreconnect.apple.com) > **Apps** > **+** > **New App**.
2. Platform **iOS**. Enter a name and a language. For **Bundle ID**, pick the one from step 1. If it is not in
   the list, open the project in Xcode once with your team selected (automatic signing registers it), or add it at
   developer.apple.com > Identifiers. **SKU** can be anything, for example `localgames`.
3. User Access: **Full Access**.

### 3. Create an API key

1. App Store Connect > **Users and Access** > **Integrations** > **App Store Connect API** > **Team Keys**. The
   first time, the Account Holder has to click **Request Access**.
2. Click **+**, name it `testflight-upload`, role **App Manager**, then **Generate**.
3. Note the **Key ID** and, above the table, the **Issuer ID**. **Download** the `.p8` file. You can download it
   only once.
4. Move it out of the repo:
   ```
   mkdir -p ~/.appstoreconnect/private_keys
   mv ~/Downloads/AuthKey_XXXXXXXXXX.p8 ~/.appstoreconnect/private_keys/
   chmod 600 ~/.appstoreconnect/private_keys/AuthKey_*.p8
   ```

If the archive or export step fails with a certificate or provisioning-profile permission error, the key's role
is not allowed to create the distribution certificate. Generate a key with the **Admin** role instead.

### 4. Give the script the key

Either export environment variables (for example in `~/.zshrc`):

```
export ASC_KEY_ID=XXXXXXXXXX
export ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
# optional; this is the default:
export ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_XXXXXXXXXX.p8
```

Or run `scripts/testflight.sh --init` and fill in the `.testflight.env` it creates at the repo root. Filled in,
it looks like this:

```
ASC_KEY_ID=ABC123DEF4
ASC_ISSUER_ID=69a6de70-1234-47e3-e053-5b8c7c11a4d1
ASC_KEY_PATH=~/.appstoreconnect/private_keys/AuthKey_ABC123DEF4.p8
```

 That file,
`*.p8` files and `build/` are in `.gitignore`. Never commit a key. If one is ever pushed, revoke it on the same
page where you created it.

## Uploading a build

```
scripts/testflight.sh --check      # Info.plist, privacy manifest and icon checks only (seconds)
scripts/testflight.sh --unsigned   # Release archive with signing off: proves it compiles; no account needed
scripts/testflight.sh --dry-run    # signed archive + .ipa in build/testflight/, nothing uploaded
scripts/testflight.sh              # the real thing
```

A real run:

1. Sets the build number (`CURRENT_PROJECT_VERSION`) to a UTC timestamp such as `20261030.2351` in
   `project.pbxproj`, then runs `scripts/check_pbxproj.py`. Each upload must have a higher build number than the
   last, and a timestamp stays higher even from a fresh checkout. Commit the change. `App/project.yml` keeps `1`
   on purpose.
2. Archives Release for `generic/platform=iOS` with `-allowProvisioningUpdates` and the API key. Xcode creates or
   renews the certificate and profile, including the Group Activities (SharePlay) capability.
3. Exports with method `app-store-connect` and destination `upload`, which uploads the build.
   If xcodebuild's upload misbehaves, `scripts/testflight.sh --altool` exports an `.ipa` and uploads it with
   `xcrun altool` instead.

Logs and archives go to `build/testflight/`. Processing takes 5 to 30 minutes. The build then shows up under your
app's **TestFlight** tab, and Apple emails you.

To ship a new user-facing version, change **Version** (`MARKETING_VERSION`, now `1.0`) in Xcode. Builds within
one version only need the new build number, and the script takes care of that.

## Encryption (export compliance): your decision

Each build shows **Missing Compliance** until you answer Apple's encryption questions. Testers cannot install it
until you do. The script does not answer for you, and neither does this repo.

What the app contains:

- **Apple-provided encryption only, for transport.** Nearby play is encrypted with CryptoKit, which is part of iOS
  (`Networking/DirectLinkSecurity.swift`: X25519 key agreement and ChaCha20-Poly1305, fresh keys for each connection;
  1.0 used MultipeerConnectivity's own required encryption), and SharePlay/GroupActivities messages are encrypted by
  the system. Apple's guidance treats encryption provided by the OS as exempt.
- **Its own crypto code:** `Packages/LocalGamesKit/Sources/MentalPoker`, an SRA commutative-encryption
  ("mental poker") protocol with a hand-written big-integer library and SHA-256. Players use it to shuffle and deal
  cards so that no phone, the host included, can see or choose other players' cards. It protects game state in an
  entertainment app. It does not protect user data, communications or files.

The likely reasoning is that the app is exempt. US export rules (EAR Category 5 Part 2, Note 4) exclude items
whose primary function is not information security, for example games, when their cryptography only supports
that function. Confirm this yourself before you rely on it. Read:

1. Apple: [Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations)
   and the [`ITSAppUsesNonExemptEncryption`](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption) key.
2. The questions App Store Connect asks under TestFlight > the build > **Manage**. They list the exemption
   categories.
3. If you are unsure, the US BIS encryption FAQ (bis.gov, "Encryption") or an export lawyer.

**Decided (2026-10-30): exempt.** Build 1 was answered "None of the algorithms mentioned above" in App Store
Connect, and `App/LocalGames/Info.plist` now sets `ITSAppUsesNonExemptEncryption` to `<false/>`, so later builds
skip the question. That answer was given while nearby play used MultipeerConnectivity's encryption. Since 1.1 it uses
CryptoKit's, which is also part of iOS, so the reasoning above is the same, but check that you still agree before the
first 1.1 upload. Revisit it if the app ever adds encryption that isn't Apple's to protect what players send.
Distributing in France can need an extra declaration. Apple's page explains when.

## Inviting testers

| | Internal testers | External testers |
| --- | --- | --- |
| Who | People on your App Store Connect team (Users and Access) | Anyone with an email or the public link |
| Limit | 100 | 10,000 |
| Review | None: a build is available right after processing | First build of each version goes through **Beta App Review** (usually under a day) |
| Best for | You and your own devices | Friends and family |

**External group (recommended for family and friends):**

1. TestFlight tab > **External Testing** > **+** > name it, for example `Family`.
2. Fill in **Test Information** once: a short beta description, a feedback email, and contact details. No sign-in
   is needed. Tell the reviewer it is a multiplayer party game: "Play with nearby phones, or start a FaceTime call,
   open the app and tap Play on FaceTime. A single device can try any game with a vs Computer option."
3. Add the build to the group and submit it for review.
4. After approval, enable **Public Link** in the group and send the link. You can also invite people by email.
   Later builds of the same version usually go out without another full review.

## What each tester does

1. On the iPhone, install **TestFlight** from the App Store. The app needs iOS 26 or later: check Settings > General
   > Software Update (or About) that the iPhone is on, or can update to, iOS 26 before sending the link.
2. Open the link you sent on that iPhone (or the email invite), tap **Accept**, then **Install**.
3. Updates show up in TestFlight. Turning on Automatic Updates there keeps them current. Each build expires after
   90 days, so upload a new one before that.
4. To play: start a FaceTime call, open the app, tap a game and choose **Play on FaceTime**. Allow the **Local Network**
   prompt the first time. On the same Wi-Fi, nearby play works too.

## Troubleshooting

What a good run ends with: `==> Uploaded <bundle id> <version> (<build>)`, followed by a note that processing
takes 5-30 minutes. If the script stops instead, find its message here:

| The script says | What to do |
| --- | --- |
| `App Store Connect API key is not set up` | Do step 3 and step 4 (or `scripts/testflight.sh --init`). |
| `DEVELOPMENT_TEAM is empty` | Open the project in Xcode, pick your team under the LocalGames target's Signing & Capabilities. |
| `archive failed` (signing, profiles, certificates) | Check the team in step 1 and the key's role in step 3; if it is App Manager, try an Admin key. |
| `export failed` with `No suitable application records` | The app record from step 2 is missing, or uses a different bundle id. |
| `altool upload failed` | Read the log path it prints; retry without `--altool`, or the other way round. |

## Labs builds vs the build for App Review

Labs (the experimental games, the Show experimental games switch and Fake FaceTime lag) is compiled in only with
`--labs`: `scripts/testflight.sh --labs` for builds just for testers. The build you submit to App Review must be
uploaded **without** `--labs`, so the reviewer and App Store users never see Labs. The script says which kind it
is making before it archives. See [RELEASE_TESTING.md](RELEASE_TESTING.md) for what to test before submitting.
