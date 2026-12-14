#!/usr/bin/env bash
# Build a Release iOS app with signing disabled, then ad-hoc sign it so the
# App Group entitlement is visible to Sideloadly, Feather, ESign, and Flarestore.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "XcodeGen is not installed. On the Mac runner this script expects 'brew install xcodegen' first."
  exit 1
fi

echo "==> Sign the Log Expense shortcut for one-tap import"
SIGNED_SHORTCUT="$ROOT/Tapbook/Resources/LogExpense.shortcut"
mkdir -p "$ROOT/Tapbook/Resources" "$ROOT/build"
if ! command -v shortcuts >/dev/null 2>&1; then
  echo "The shortcuts command is not available. macOS runners include it; this build needs it to sign LogExpense.shortcut."
  exit 1
fi
plutil -lint "$ROOT/Shortcuts/LogExpense.shortcut"
rm -f "$ROOT/build/LogExpense-unsigned.shortcut" "$SIGNED_SHORTCUT" "$ROOT/build/LogExpense.shortcut"
plutil -convert binary1 -o "$ROOT/build/LogExpense-unsigned.shortcut" "$ROOT/Shortcuts/LogExpense.shortcut"
# anyone-mode notarizes through iCloud. GitHub-hosted Macs are not signed in,
# so this fails there. A locally signed file is copied through when it works.
set +e
shortcuts sign --mode anyone --input "$ROOT/build/LogExpense-unsigned.shortcut" --output "$SIGNED_SHORTCUT"
sign_status=$?
set -e
if [[ "$sign_status" -ne 0 || ! -s "$SIGNED_SHORTCUT" ]]; then
  echo "shortcuts sign did not produce a file (status ${sign_status})."
  echo "Hosted runners have no iCloud account, and anyone-mode signing notarizes through iCloud."
  echo "Bundling the unsigned shortcut so Add Shortcut can still open the import link."
  cp "$ROOT/build/LogExpense-unsigned.shortcut" "$SIGNED_SHORTCUT"
fi
cp "$SIGNED_SHORTCUT" "$ROOT/build/LogExpense.shortcut"
python3 - "$SIGNED_SHORTCUT" << 'PY'
import pathlib, sys
data = pathlib.Path(sys.argv[1]).read_bytes()
if len(data) < 200:
    raise SystemExit(f"Shortcut file is unexpectedly small ({len(data)} bytes)")
print(f"Signed Log Expense shortcut ({len(data)} bytes), starts with {data[:4]!r}")
PY

echo "==> Generate the Xcode project"
xcodegen generate --spec project.yml

echo "==> Toolchain"
xcodebuild -version
xcode-select -p

echo "==> Unit tests"
# The test bundle runs on the Mac, so it needs an ad-hoc signature. The iPhone
# build below still uses CODE_SIGNING_ALLOWED=NO.
xcodebuild test \
  -project Tapbook.xcodeproj \
  -scheme TapbookTests \
  -destination "platform=macOS" \
  -derivedDataPath "$ROOT/build/tests" \
  CODE_SIGN_IDENTITY="-" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=NO

echo "==> Release build (no Apple signing)"
xcodebuild \
  -project Tapbook.xcodeproj \
  -scheme Tapbook \
  -configuration Release \
  -destination "generic/platform=iOS" \
  -derivedDataPath "$ROOT/build/release" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build

APP="$(find "$ROOT/build/release/Build/Products" -maxdepth 2 -type d -name "Tapbook.app" | head -n 1)"
if [[ -z "${APP}" || ! -d "${APP}" ]]; then
  echo "Couldn't find Tapbook.app"
  find "$ROOT/build/release/Build/Products" -maxdepth 3 -type d | head -n 50
  exit 1
fi
echo "App bundle: ${APP}"

WIDGET="${APP}/PlugIns/TapbookWidgets.appex"
test -d "${WIDGET}"
test -f "${APP}/Tapbook"
test -f "${WIDGET}/TapbookWidgets"

STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
mkdir -p "${STAGE}/Payload"
cp -R "${APP}" "${STAGE}/Payload/Tapbook.app"
PACKAGED="${STAGE}/Payload/Tapbook.app"

echo "==> Drop Shortcuts training data that is pinned to the build-time bundle ID"
# root.ssu.yaml records bundleIdentifier app.tapbook.ios. A sideloader replaces
# the bundle ID, and linkd then does not attach those shortcuts to the install.
# extract.actionsdata has no bundle ID. The app donates the shortcut at launch.
rm -rf "${PACKAGED}/Metadata.appintents/nlu"
rm -f "${PACKAGED}/Metadata.appintents/root.ssu.yaml"

echo "==> Ad-hoc sign so re-signers can see the App Group"
# Inside out: the widget first, then the app. This is not an Apple Developer signature.
xattr -cr "${PACKAGED}" || true
codesign -f -s - --entitlements "$ROOT/Shared/Tapbook.entitlements" "${PACKAGED}/PlugIns/TapbookWidgets.appex"
codesign -f -s - --entitlements "$ROOT/Shared/Tapbook.entitlements" "${PACKAGED}"

echo "==> Check the package"
python3 - "$PACKAGED" << 'PY'
import json, pathlib, plistlib, subprocess, sys
app = pathlib.Path(sys.argv[1])
bundles = [app, app / "PlugIns" / "TapbookWidgets.appex"]
for bundle in bundles:
    subprocess.run(["codesign", "--verify", "--strict", str(bundle)], check=True)
    result = subprocess.run(
        ["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)],
        check=True, capture_output=True,
    )
    entitlements = plistlib.loads(result.stdout)
    groups = entitlements.get("com.apple.security.application-groups", [])
    if groups != ["group.app.tapbook.shared"]:
        raise SystemExit(f"{bundle.name} is missing the App Group entitlement: {groups!r}")
    keychain = entitlements.get("keychain-access-groups", [])
    if not any("tapbook.shared" in str(item) for item in keychain):
        raise SystemExit(f"{bundle.name} is missing the shared keychain group: {keychain!r}")
    if entitlements.get("com.apple.developer.siri") is not True:
        raise SystemExit(f"{bundle.name} is missing the Siri entitlement")
    info = plistlib.loads((bundle / "Info.plist").read_bytes())
    minimum = info.get("MinimumOSVersion", "")
    if not str(minimum).startswith("17"):
        raise SystemExit(f"{bundle.name} MinimumOSVersion is {minimum!r}")
widget = plistlib.loads((app / "PlugIns" / "TapbookWidgets.appex" / "Info.plist").read_bytes())
extension = widget.get("NSExtension", {})
if extension.get("NSExtensionPointIdentifier") != "com.apple.widgetkit-extension":
    raise SystemExit(f"Widget extension point is wrong: {extension!r}")
actions_path = app / "Metadata.appintents" / "extract.actionsdata"
if not actions_path.is_file() or actions_path.stat().st_size < 100:
    raise SystemExit("Metadata.appintents/extract.actionsdata is missing or empty")
metadata = json.loads(actions_path.read_text())
actions = metadata.get("actions") or {}
action = actions.get("LogExpenseIntent")
if not isinstance(action, dict):
    for key, value in actions.items():
        if "LogExpenseIntent" in str(key) and isinstance(value, dict):
            action = value
            break
if not isinstance(action, dict):
    raise SystemExit("LogExpenseIntent is not in extract.actionsdata. Actions: " + ", ".join(map(str, actions.keys())))
if action.get("isDiscoverable") is not True:
    raise SystemExit(f"LogExpenseIntent is not discoverable: {action.get('isDiscoverable')!r}")
if not any("CalculatedExpenseIntent" in str(key) for key in actions):
    raise SystemExit("Missing compatibility action for saved shortcuts")
if "ExpenseOperation" in str(actions):
    raise SystemExit("Unexpected calculator operation prompt in shortcut metadata")
shortcuts = metadata.get("autoShortcuts") or []
if not shortcuts:
    raise SystemExit("autoShortcuts is missing from extract.actionsdata")
phrases = [
    phrase.get("key", "")
    for shortcut in shortcuts
    for phrase in (shortcut.get("phraseTemplates") or [])
]
blob = actions_path.read_text()
if not any("applicationName" in phrase for phrase in phrases) and "applicationName" not in blob:
    raise SystemExit(f"App Shortcut phrases do not include the app name: {phrases}")
mangled = action.get("mangledTypeName") or action.get("mangledName") or ""
provider = metadata.get("autoShortcutProviderMangledName") or ""
if not mangled or not provider:
    raise SystemExit(
        "App Intents metadata is missing mangled type names. Action keys: "
        + ", ".join(action.keys())
    )
binary = (app / "Tapbook").read_bytes()
if mangled.encode() not in binary:
    raise SystemExit(f"{mangled} is not in the app binary, so Shortcuts cannot resolve the intent")
if provider.encode() not in binary:
    raise SystemExit(f"{provider} is not in the app binary, so the App Shortcut is not registered")
if (app / "Metadata.appintents" / "extract.packagedata").exists():
    raise SystemExit("extract.packagedata suppresses App Shortcuts")
ssu = app / "Metadata.appintents" / "root.ssu.yaml"
if ssu.exists() and "app.tapbook.ios" in ssu.read_text():
    raise SystemExit("root.ssu.yaml still pins bundle ID app.tapbook.ios, which a sideloader changes")
print("Log Expense is in the App Intents metadata and in the app binary.")
print("Widget, App Group entitlement, keychain, Siri, and iOS 17 are present.")
PY

IPA="${ROOT}/Tapbook.ipa"
rm -f "${IPA}"
(cd "${STAGE}" && zip -qry "${IPA}" Payload)
unzip -t "${IPA}" >/dev/null
echo "Wrote ${IPA}"
