#!/bin/bash
# Run against the signed .xcarchive before sending it to App Store Connect.
set -euo pipefail
archive="${1:?Usage: scripts/verify-eto-release.sh path/to/app.xcarchive}"
root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../fork.conf
source "$root/fork.conf"

fail() { echo "Release check failed: $*" >&2; exit 1; }
check_value() {
    local actual
    actual="$(plutil -extract "$2" raw "$1")" || fail "Missing $2 in $1"
    [[ "$actual" == "$3" ]] || fail "Unexpected $2 in $1"
}

app="$archive/Products/Applications/Minis.app"
[[ -f "$app/Info.plist" ]] || fail "No app in archive"
# Check every nested bundle, including extensions. Never print file contents.
personal="$(find "$app" \( -name EtoBundledAnthropicKey.txt -o -name Secrets \) -print -quit)"
[[ -z "$personal" ]] || fail "Personal development resources in the app bundle"

check_value "$archive/Info.plist" ApplicationProperties.Team "$FORK_DEVELOPMENT_TEAM"
check_value "$app/Info.plist" CFBundleIdentifier "$FORK_APP_ID"
check_value "$app/Info.plist" CFBundleDisplayName "$FORK_DISPLAY_NAME"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")"
build="$(plutil -extract CFBundleVersion raw "$app/Info.plist")"
for extension in "$app"/PlugIns/*.appex; do
    check_value "$extension/Info.plist" CFBundleShortVersionString "$version"
    check_value "$extension/Info.plist" CFBundleVersion "$build"
done
for locale in "$root"/src/ios/*.lproj; do
    check_value "$app/$(basename "$locale")/InfoPlist.strings" CFBundleName "$FORK_DISPLAY_NAME"
done
codesign --verify --deep --strict "$app"
python3 - "$app" "$FORK_DEVELOPMENT_TEAM.$FORK_APP_ID" <<'PY'
import pathlib, plistlib, re, subprocess, sys

app = pathlib.Path(sys.argv[1])
signed = plistlib.loads(subprocess.check_output(
    ["codesign", "-d", "--entitlements", ":-", app], stderr=subprocess.DEVNULL))
profile = plistlib.loads(subprocess.check_output(
    ["security", "cms", "-D", "-i", app / "embedded.mobileprovision"]))["Entitlements"]
key = "com.apple.developer.devicecheck.appattest-environment"
if signed.get("application-identifier") != sys.argv[2] or signed.get(key) != "production":
    sys.exit("Release check failed: missing production App Attest on the signed app")
allowed = profile.get(key, [])
if isinstance(allowed, str):
    allowed = [allowed]
if "production" not in allowed:
    sys.exit("Release check failed: provisioning does not allow production App Attest")
executable = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleExecutable"]
binary = (app / executable).read_bytes()
if not all(s in binary for s in (b"clid_01SUoLFdvra3YxUxC2BViH5d", b"eto-claude-direct")):
    sys.exit("Release check failed: expected direct Claude configuration is absent")
for path in app.rglob("*"):
    if path.is_file() and re.search(rb"sk-ant-api[0-9]{2}-[A-Za-z0-9_-]{60,}", path.read_bytes()):
        sys.exit("Release check failed: possible embedded Anthropic credential")
PY
echo "Verified $FORK_DISPLAY_NAME $version ($build)"
