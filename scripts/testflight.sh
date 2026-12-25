#!/bin/bash
# One-command TestFlight upload for the KTG iOS app. See docs/TESTFLIGHT.md for the one-time setup.
#
#   scripts/testflight.sh                 # bump the build number, archive (Release), sign, upload to App Store Connect
#   scripts/testflight.sh --dry-run       # archive + export a signed .ipa locally; no upload, project file untouched
#   scripts/testflight.sh --unsigned      # archive Release with signing off: checks it compiles; needs no Apple account
#   scripts/testflight.sh --check         # only run the pre-upload checks (Info.plist, icon, privacy manifest)
#   scripts/testflight.sh --init          # write a .testflight.env template (git-ignored) for the API key settings
#
# Labs: a build has Labs (Show experimental games, the Labs games, Fake FaceTime lag) only with --labs. Use --labs
#        for builds that only testers get; upload the build you submit to App Review without it.
# Options: --labs (include Labs, see above), --altool (export the .ipa, then upload with `xcrun altool` instead of letting xcodebuild upload it),
#          --build-number N (use N instead of the timestamp), --no-bump (keep the build number in the project).
#
# App Store Connect API key, from the environment or from the git-ignored file .testflight.env at the repo root:
#   ASC_KEY_ID      the key's Key ID (10 characters)
#   ASC_ISSUER_ID   the Issuer ID shown above the key list (a UUID)
#   ASC_KEY_PATH    path to the downloaded AuthKey_<KEY_ID>.p8 (default: ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8)
# The bundle id and team are read from the Xcode project, never from this script.
# Output goes to build/testflight/ (git-ignored), or to $TESTFLIGHT_OUT.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/App/LocalGames.xcodeproj"
PBXPROJ="$PROJECT/project.pbxproj"
SCHEME="LocalGames"
TARGET="LocalGames"
CONFIG="Release"
ENV_FILE="$ROOT/.testflight.env"
OUT="${TESTFLIGHT_OUT:-$ROOT/build/testflight}"

MODE="upload"        # upload | dry-run | unsigned | check
USE_ALTOOL=0
LABS=0
BUMP=1
BUILD_NUMBER=""

die() { printf '\nerror: %s\n' "$*" >&2; exit 1; }
note() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }

usage() { sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) MODE="dry-run" ;;
        --unsigned) MODE="unsigned" ;;
        --check) MODE="check" ;;
        --altool) USE_ALTOOL=1 ;;
        --labs) LABS=1 ;;
        --no-bump) BUMP=0 ;;
        --build-number)
            [ $# -ge 2 ] || die "--build-number needs a value"
            BUILD_NUMBER="$2"; shift ;;
        --init)
            if [ -e "$ENV_FILE" ]; then die "$ENV_FILE already exists; edit it instead"; fi
            umask 077
            cat > "$ENV_FILE" <<'EOF'
# App Store Connect API key for scripts/testflight.sh. This file is git-ignored: never commit it or the .p8 file.
# App Store Connect > Users and Access > Integrations > App Store Connect API > Team Keys.
ASC_KEY_ID=
ASC_ISSUER_ID=
# Leave empty to use ~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8
ASC_KEY_PATH=
EOF
            note "Wrote $ENV_FILE (mode 600). Fill in the three values, then run scripts/testflight.sh --dry-run."
            exit 0 ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
    shift
done

command -v xcodebuild >/dev/null 2>&1 || die "xcodebuild not found. Install Xcode and run: sudo xcode-select -s /Applications/Xcode.app"
command -v python3 >/dev/null 2>&1 || die "python3 not found (it ships with the Xcode command line tools)."
[ -f "$PBXPROJ" ] || die "Xcode project not found at $PROJECT"

# ---------------------------------------------------------------------------------------------------------------
# Project settings (bundle id, team, versions) straight from Xcode, so a rename needs no change here.
# ---------------------------------------------------------------------------------------------------------------
note "Reading build settings from $(basename "$PROJECT") ($CONFIG)"
SETTINGS_JSON="$(xcodebuild -showBuildSettings -project "$PROJECT" -target "$TARGET" -configuration "$CONFIG" -json 2>/dev/null)" \
    || die "xcodebuild -showBuildSettings failed. Open the project in Xcode once to check it loads."
setting() {
    printf '%s' "$SETTINGS_JSON" | python3 -I -c 'import json,sys; s=json.load(sys.stdin)[0]["buildSettings"]; print(s.get(sys.argv[1], ""))' "$1"
}
BUNDLE_ID="$(setting PRODUCT_BUNDLE_IDENTIFIER)"
TEAM_ID="$(setting DEVELOPMENT_TEAM)"
MARKETING_VERSION="$(setting MARKETING_VERSION)"
CURRENT_BUILD="$(setting CURRENT_PROJECT_VERSION)"
DEVICE_FAMILY="$(setting TARGETED_DEVICE_FAMILY)"
DEPLOYMENT_TARGET="$(setting IPHONEOS_DEPLOYMENT_TARGET)"
[ -n "$BUNDLE_ID" ] || die "PRODUCT_BUNDLE_IDENTIFIER is empty in the $TARGET target."
echo "    bundle id        $BUNDLE_ID"
echo "    team             ${TEAM_ID:-(none)}"
echo "    version          $MARKETING_VERSION (build $CURRENT_BUILD)"
echo "    device family    $DEVICE_FAMILY (1 = iPhone only; runs on iPad in compatibility mode)"
echo "    minimum iOS      $DEPLOYMENT_TARGET"

# ---------------------------------------------------------------------------------------------------------------
# Pre-upload checks: things App Store Connect rejects, or asks about, after a long upload.
# ---------------------------------------------------------------------------------------------------------------
note "Checking Info.plist, privacy manifest and app icon"
python3 -I - "$ROOT" <<'PY' || die "pre-upload checks failed (see above)."
import json, os, plistlib, re, struct, sys

root = sys.argv[1]
app = os.path.join(root, "App", "LocalGames")
src = os.path.join(root, "Packages", "LocalGamesKit", "Sources")
errors, warnings = [], []

def load(path):
    with open(path, "rb") as f:
        return plistlib.load(f)

swift = ""
for dirpath, _, files in os.walk(src):
    for name in files:
        if name.endswith(".swift"):
            with open(os.path.join(dirpath, name), encoding="utf-8", errors="replace") as f:
                swift += f.read() + "\n"
for name in os.listdir(app):
    if name.endswith(".swift"):
        with open(os.path.join(app, name), encoding="utf-8") as f:
            swift += f.read()

info = load(os.path.join(app, "Info.plist"))

def need_text(key, why):
    value = info.get(key)
    if not (isinstance(value, str) and len(value.strip()) > 10):
        errors.append(f"Info.plist needs {key} ({why}).")

if "NWBrowser" in swift:
    need_text("NSLocalNetworkUsageDescription", "nearby play uses the local network")
    # What the code browses for or advertises: the direct link's service type (DirectLinkWire.swift) and any Bonjour
    # type written out in full (OlderVersionScout listens for 1.0's).
    want = {f"_{t}._tcp" for t in re.findall(r'static let serviceType\s*=\s*"([^"]+)"', swift)}
    want |= set(re.findall(r'"(_[a-z0-9-]+\._tcp)"', swift))
    missing = sorted(want - set(info.get("NSBonjourServices") or []))
    if missing:
        errors.append(f"Info.plist NSBonjourServices is missing {missing}, so iOS would refuse to look for them.")
# Only CoreBluetooth needs a Bluetooth usage string.
if "NSBluetoothAlwaysUsageDescription" in info and "CoreBluetooth" not in swift:
    warnings.append("NSBluetoothAlwaysUsageDescription is set but nothing uses CoreBluetooth.")
elif "CoreBluetooth" in swift:
    need_text("NSBluetoothAlwaysUsageDescription", "the app uses CoreBluetooth")
# Accelerometer / gravity (CMMotionManager) needs no usage string; motion-activity and pedometer data do.
if re.search(r"\bCM(MotionActivityManager|Pedometer|HeadphoneMotionManager)\b", swift):
    need_text("NSMotionUsageDescription", "the app reads motion-activity / pedometer data")
for api, key in (("AVCaptureDevice", "NSCameraUsageDescription"), ("CLLocationManager", "NSLocationWhenInUseUsageDescription"),
                 ("PHPhotoLibrary", "NSPhotoLibraryUsageDescription"), ("AVAudioRecorder", "NSMicrophoneUsageDescription")):
    if api in swift:
        need_text(key, f"the code uses {api}")
if "UILaunchScreen" not in info and "UILaunchStoryboardName" not in info:
    errors.append("Info.plist needs UILaunchScreen (an empty dict is enough) or a launch storyboard.")
if not info.get("UISupportedInterfaceOrientations"):
    errors.append("Info.plist needs UISupportedInterfaceOrientations.")
if info.get("CFBundleVersion") != "$(CURRENT_PROJECT_VERSION)":
    warnings.append("CFBundleVersion is not $(CURRENT_PROJECT_VERSION); the build number bump will not reach the app.")
if "ITSAppUsesNonExemptEncryption" not in info:
    warnings.append("ITSAppUsesNonExemptEncryption is not set, so every build waits on the export-compliance question "
                    "in App Store Connect before testers can install it. See docs/TESTFLIGHT.md, 'Encryption'.")

# Privacy manifest: every "required reason" API the code calls needs a declared reason.
manifest_path = os.path.join(app, "PrivacyInfo.xcprivacy")
if not os.path.isfile(manifest_path):
    errors.append("App/LocalGames/PrivacyInfo.xcprivacy is missing.")
else:
    manifest = load(manifest_path)
    declared = {d.get("NSPrivacyAccessedAPIType"): d.get("NSPrivacyAccessedAPITypeReasons", [])
                for d in manifest.get("NSPrivacyAccessedAPITypes", [])}
    required = {
        "NSPrivacyAccessedAPICategoryUserDefaults": r"\bUserDefaults\b",
        "NSPrivacyAccessedAPICategorySystemBootTime": r"\bsystemUptime\b|\bmach_absolute_time\b",
        "NSPrivacyAccessedAPICategoryFileTimestamp": r"\b(creationDate|modificationDate|contentModificationDate)\b|\battributesOfItem\b",
        "NSPrivacyAccessedAPICategoryDiskSpace": r"\bvolumeAvailableCapacity\w*|\bsystemFreeSize\b",
        "NSPrivacyAccessedAPICategoryActiveKeyboards": r"\bactiveInputModes\b",
    }
    for category, pattern in required.items():
        if re.search(pattern, swift):
            if not declared.get(category):
                errors.append(f"PrivacyInfo.xcprivacy must declare {category} with a reason (the code uses it).")
    if "CA92.1" not in declared.get("NSPrivacyAccessedAPICategoryUserDefaults", []) and re.search(r"\bUserDefaults\b", swift):
        warnings.append("UserDefaults is declared without reason CA92.1 (app-only storage); check the reason is right.")
    if "NSPrivacyTracking" not in manifest:
        warnings.append("PrivacyInfo.xcprivacy has no NSPrivacyTracking key.")

# App icon: one 1024x1024 PNG, no alpha channel (App Store Connect rejects an icon with alpha).
iconset = os.path.join(app, "Assets.xcassets", "AppIcon.appiconset")
icon_composer = os.path.join(app, "AppIcon.icon")
if os.path.isdir(icon_composer):
    pass  # Icon Composer file: Xcode generates the flattened marketing icon itself.
elif not os.path.isdir(iconset):
    errors.append("No AppIcon.appiconset (or AppIcon.icon) in the app.")
else:
    with open(os.path.join(iconset, "Contents.json")) as f:
        contents = json.load(f)
    pngs = [i.get("filename") for i in contents.get("images", []) if i.get("size") == "1024x1024" and i.get("filename")]
    if not pngs:
        errors.append("AppIcon.appiconset has no 1024x1024 image.")
    for name in pngs:
        path = os.path.join(iconset, name)
        with open(path, "rb") as f:
            head = f.read(33)
        if head[:8] != b"\x89PNG\r\n\x1a\n":
            errors.append(f"{name} is not a PNG.")
            continue
        width, height, depth, color = struct.unpack(">IIBB", head[16:26])
        if (width, height) != (1024, 1024):
            errors.append(f"{name} is {width}x{height}; the App Store icon must be 1024x1024.")
        with open(path, "rb") as f:
            data = f.read()
        has_trns = b"tRNS" in data[:data.find(b"IDAT")] if b"IDAT" in data else False
        if color in (4, 6) or has_trns:
            errors.append(f"{name} has an alpha channel, which App Store Connect rejects. Flatten it with:\n"
                          f"    sips -s format jpeg {path} --out /tmp/icon.jpg && sips -s format png /tmp/icon.jpg --out {path}")

for w in warnings:
    print(f"warning: {w}", file=sys.stderr)
for e in errors:
    print(f"error: {e}", file=sys.stderr)
if not errors:
    print("    checks passed" + (f" ({len(warnings)} warning(s))" if warnings else ""))
sys.exit(1 if errors else 0)
PY

[ "$MODE" = "check" ] && exit 0

# ---------------------------------------------------------------------------------------------------------------
# Credentials (not needed for --unsigned).
# ---------------------------------------------------------------------------------------------------------------
if [ -f "$ENV_FILE" ]; then
    # shellcheck disable=SC1090
    set -a; . "$ENV_FILE"; set +a
fi
ASC_KEY_ID="${ASC_KEY_ID:-}"
ASC_ISSUER_ID="${ASC_ISSUER_ID:-}"
if [ -n "$ASC_KEY_ID" ] && [ -z "${ASC_KEY_PATH:-}" ]; then
    ASC_KEY_PATH="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8"
fi
ASC_KEY_PATH="${ASC_KEY_PATH:-}"
ASC_KEY_PATH="${ASC_KEY_PATH/#\~/$HOME}"

missing_setup() {
    local problems="$1"
    cat >&2 <<EOF

error: App Store Connect API key is not set up:
$problems
  Fix: run 'scripts/testflight.sh --init' and fill in .testflight.env, or export ASC_KEY_ID, ASC_ISSUER_ID and
  ASC_KEY_PATH. Create the key in App Store Connect > Users and Access > Integrations > App Store Connect API
  (role: App Manager). Step by step: docs/TESTFLIGHT.md.
  To only check that the Release build compiles, run: scripts/testflight.sh --unsigned
EOF
    exit 1
}

if [ "$MODE" != "unsigned" ]; then
    problems=""
    [ -n "$ASC_KEY_ID" ] || problems="$problems  - ASC_KEY_ID is empty
"
    [ -n "$ASC_ISSUER_ID" ] || problems="$problems  - ASC_ISSUER_ID is empty
"
    if [ -n "$ASC_KEY_ID" ] && [ ! -f "$ASC_KEY_PATH" ]; then
        problems="$problems  - key file not found: $ASC_KEY_PATH
"
    fi
    if [ -n "$problems" ]; then
        if [ "$MODE" = "dry-run" ]; then
            warn "no API key, so --dry-run continues as --unsigned (Release archive with signing off, no export)."
            MODE="unsigned"
        else
            missing_setup "$problems"
        fi
    fi
    if [ "$MODE" != "unsigned" ]; then
        [ -n "$TEAM_ID" ] || die "DEVELOPMENT_TEAM is empty. In Xcode pick your team under the LocalGames target's
  Signing & Capabilities (or set DEVELOPMENT_TEAM in project.pbxproj), then run again."
        if [ -n "$ASC_KEY_PATH" ] && [ -f "$ASC_KEY_PATH" ]; then
            perms="$(stat -f '%Lp' "$ASC_KEY_PATH" 2>/dev/null || echo 600)"
            case "$perms" in *00) ;; *) warn "$ASC_KEY_PATH is readable by other users; consider: chmod 600 \"$ASC_KEY_PATH\"" ;; esac
            if git -C "$ROOT" ls-files --error-unmatch "$ASC_KEY_PATH" >/dev/null 2>&1; then
                die "$ASC_KEY_PATH is tracked by git. Remove it from the repo (git rm --cached) and revoke the key."
            fi
        fi
    fi
fi
AUTH_FLAGS=()
if [ "$MODE" != "unsigned" ]; then
    AUTH_FLAGS=(-allowProvisioningUpdates
                -authenticationKeyPath "$ASC_KEY_PATH"
                -authenticationKeyID "$ASC_KEY_ID"
                -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi

# ---------------------------------------------------------------------------------------------------------------
# Build number: a timestamp (YYYYMMDD.HHMM, UTC) so every upload is higher than the last, even from a clean checkout.
# ---------------------------------------------------------------------------------------------------------------
if [ -z "$BUILD_NUMBER" ]; then
    if [ "$BUMP" = 0 ]; then
        BUILD_NUMBER="$CURRENT_BUILD"
    else
        BUILD_NUMBER="$(python3 -I - "$CURRENT_BUILD" <<'PY'
import sys, time
t = time.gmtime()
stamp = [int(time.strftime("%Y%m%d", t)), t.tm_hour * 100 + t.tm_min]
try:
    current = [int(p) for p in sys.argv[1].split(".")]
except ValueError:
    current = [0]
if stamp <= current:                      # same minute, or a hand-set higher number: go one past it
    stamp = current[:]
    stamp[-1] += 1
print(".".join(str(p) for p in stamp))
PY
)"
    fi
fi
[[ "$BUILD_NUMBER" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || die "build number '$BUILD_NUMBER' must be 1 to 3 dot-separated integers."

if [ "$MODE" = "upload" ] && [ "$BUILD_NUMBER" != "$CURRENT_BUILD" ]; then
    note "Setting CURRENT_PROJECT_VERSION = $BUILD_NUMBER in project.pbxproj"
    cp "$PBXPROJ" "$PBXPROJ.testflight-backup"
    sed -i '' -E "s/(CURRENT_PROJECT_VERSION = )[^;]*;/\1$BUILD_NUMBER;/" "$PBXPROJ"
    if ! python3 -I "$ROOT/scripts/check_pbxproj.py" "$PROJECT" >/dev/null; then
        mv "$PBXPROJ.testflight-backup" "$PBXPROJ"
        die "scripts/check_pbxproj.py failed after the bump; project.pbxproj restored. Run it by hand to see why."
    fi
    rm -f "$PBXPROJ.testflight-backup"
    echo "    (commit this change so the next build number is visible in git; App/project.yml keeps \"1\" on purpose)"
else
    note "Build number $BUILD_NUMBER (passed to xcodebuild; project.pbxproj not changed)"
fi

# ---------------------------------------------------------------------------------------------------------------
# Archive.
# ---------------------------------------------------------------------------------------------------------------
STAMP="$(date +%Y%m%d-%H%M%S)"
ARCHIVE="$OUT/LocalGames-$BUILD_NUMBER-$STAMP.xcarchive"
EXPORT_DIR="$OUT/export-$BUILD_NUMBER-$STAMP"
LOG="$OUT/xcodebuild-$STAMP.log"
mkdir -p "$OUT"

LABS_FLAGS=()
# Compile-time switch read by AppModel.isTestBuild (applies to the Swift package's targets too).
[ "$LABS" = 1 ] && LABS_FLAGS=('SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) KTG_LABS')
SIGN_FLAGS=()
[ "$MODE" = "unsigned" ] && SIGN_FLAGS=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)

note "Archiving $SCHEME ($CONFIG, generic iOS) -> $ARCHIVE"
if [ "$LABS" = 1 ]; then
    note "With Labs (--labs): for testers only. Don't submit this build to App Review."
else
    note "Without Labs: this build can go to App Review."
fi
echo "    full log: $LOG"
if ! xcodebuild archive \
        -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" \
        -destination 'generic/platform=iOS' \
        -archivePath "$ARCHIVE" \
        -derivedDataPath "$OUT/DerivedData" \
        ${AUTH_FLAGS[@]+"${AUTH_FLAGS[@]}"} \
        CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
        ${LABS_FLAGS[@]+"${LABS_FLAGS[@]}"} \
        ${SIGN_FLAGS[@]+"${SIGN_FLAGS[@]}"} > "$LOG" 2>&1; then
    grep -E "error:|requires a provisioning profile|No Accounts|No profiles|ARCHIVE FAILED" "$LOG" | sort -u | head -30 >&2 || true
    die "archive failed. Signing errors usually mean the API key lacks the App Manager role, the team ($TEAM_ID)
  is wrong, or the bundle id is taken by another team. Full log: $LOG"
fi

APP_PLIST=""
for app in "$ARCHIVE"/Products/Applications/*.app; do
    [ -d "$app" ] && { APP_PLIST="$app/Info.plist"; break; }
done
[ -n "$APP_PLIST" ] || warn "no .app found in $ARCHIVE; skipping the build-number check."
if [ -n "$APP_PLIST" ] && [ -f "$APP_PLIST" ]; then
    built="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_PLIST" 2>/dev/null || true)"
    [ "$built" = "$BUILD_NUMBER" ] || die "archived app has CFBundleVersion '$built', expected '$BUILD_NUMBER'."
    echo "    archived $BUNDLE_ID $MARKETING_VERSION ($built)"
fi

if [ "$MODE" = "unsigned" ]; then
    note "Unsigned Release archive OK. Nothing exported or uploaded."
    exit 0
fi

# ---------------------------------------------------------------------------------------------------------------
# Export (and upload).
# ---------------------------------------------------------------------------------------------------------------
DESTINATION="upload"
{ [ "$MODE" = "dry-run" ] || [ "$USE_ALTOOL" = 1 ]; } && DESTINATION="export"
OPTIONS="$OUT/ExportOptions-$STAMP.plist"
cat > "$OPTIONS" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>$DESTINATION</string>
	<key>teamID</key>
	<string>$TEAM_ID</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>testFlightInternalTestingOnly</key>
	<false/>
</dict>
</plist>
EOF

if [ "$DESTINATION" = "upload" ]; then
    note "Exporting and uploading to App Store Connect (team $TEAM_ID)"
else
    note "Exporting a signed .ipa -> $EXPORT_DIR"
fi
if ! xcodebuild -exportArchive \
        -archivePath "$ARCHIVE" \
        -exportPath "$EXPORT_DIR" \
        -exportOptionsPlist "$OPTIONS" \
        "${AUTH_FLAGS[@]}" >> "$LOG" 2>&1; then
    grep -E "error:|Error Domain|No suitable application records|already been used|bundle version" "$LOG" | sort -u | tail -20 >&2 || true
    die "export failed. 'No suitable application records' means the app record for $BUNDLE_ID does not exist yet in
  App Store Connect (docs/TESTFLIGHT.md step 2). A duplicate-build error means rerun (a new build number is used).
  If uploads from xcodebuild keep failing, try: scripts/testflight.sh --altool. Full log: $LOG"
fi

if [ "$MODE" = "dry-run" ]; then
    note "Dry run OK: signed .ipa in $EXPORT_DIR. Nothing uploaded."
    exit 0
fi

if [ "$USE_ALTOOL" = 1 ]; then
    IPA=""
    for f in "$EXPORT_DIR"/*.ipa; do
        [ -f "$f" ] && { IPA="$f"; break; }
    done
    [ -n "$IPA" ] || die "no .ipa in $EXPORT_DIR"
    note "Uploading $(basename "$IPA") with altool"
    if ! xcrun altool --upload-package "$IPA" \
        --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --p8-file-path "$ASC_KEY_PATH" \
        --show-progress 2>&1 | tee -a "$LOG"; then
        die "altool upload failed. Full log: $LOG"
    fi
fi

note "Uploaded $BUNDLE_ID $MARKETING_VERSION ($BUILD_NUMBER)."
echo "    App Store Connect processes it for 5-30 minutes, then it appears under your app's TestFlight tab."
echo "    If it shows 'Missing Compliance', answer the encryption question there (docs/TESTFLIGHT.md, 'Encryption')."
