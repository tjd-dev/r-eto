#!/usr/bin/env bash
# fork-identity.sh - give this fork of OpenMinis its own identity, idempotently.
#
#   scripts/fork-identity.sh --check   list what still carries upstream's (or a
#                                      previously applied) identity; exit 1 if any
#   scripts/fork-identity.sh --apply   rewrite it all to the identity in fork.conf
#
# Run --apply once after filling in fork.conf, and again after every upstream
# merge: upstream keeps shipping its own literals and this converts new ones.
# Changing fork.conf and re-running moves the fork to the new identity; the
# last applied values are kept in scripts/fork-identity.applied for that.
#
# What it rewrites:
#   * bundle IDs, signing team and the app's entitlements file in
#     project.pbxproj (to build-setting references defined in
#     src/ios/Configs/ForkIdentity.xcconfig and Fork.xcconfig);
#   * every target's minimum iOS in project.pbxproj: upstream's literal 16.x
#     (or older) IPHONEOS_DEPLOYMENT_TARGET becomes $(FORK_IOS_DEPLOYMENT_TARGET),
#     17.0 in Fork.xcconfig (decision 4). Literals already at 17 or above, such
#     as the test bundles' 26.2, are upstream's to keep;
#   * the app's accent colour and launch screen in project.pbxproj:
#     ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME becomes
#     $(FORK_ACCENT_COLOR_NAME) and INFOPLIST_KEY_UILaunchStoryboardName
#     becomes $(FORK_LAUNCH_STORYBOARD_NAME), both set in Fork.xcconfig
#     (EtoAccent in Fork/Resources/Eto.xcassets, Fork/Resources/EtoLaunch.storyboard);
#   * src/ios/Configs/Minis.lite.entitlements, the full set minus what a free
#     Personal Team cannot sign (used when FORK_SIGNING = lite);
#   * the App Group, iCloud container, background-task IDs, backup file type,
#     OAuth URL scheme and Live Activity notification name wherever they are
#     spelled out;
#   * the Share extension's hand-off to the app, which moves from minis:// to
#     the fork's own scheme (two installed apps claiming minis:// makes iOS pick
#     either one);
#   * the name the fork shows to others: the Files app location, and the
#     attribution headers sent to OpenRouter;
#   * the test-harness IDs in scripts/ios-unit-tests*;
#   * support links (feedback mail, issue tracker, privacy policy) when set;
#   * the generated ForkIdentity.xcconfig and Fork/Identity/ForkIdentity.swift.
#
# What it leaves alone on purpose: minis:// itself (resolved in-process, 260+
# sites, and the agent emits it; DeepLinkRouter accepts the fork scheme as an
# alias), Keychain service names, queue labels, cache directory names and the
# other internal com.openminis.* strings that live inside the app's own
# sandbox. Renaming those would only add merge conflicts. src/ios/Fork/ is
# never rewritten: fork code names upstream only where it means upstream.
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$REPO/fork.conf"
STATE="$REPO/scripts/fork-identity.applied"
PBX="src/ios/Minis.xcodeproj/project.pbxproj"
BASE_XC="src/ios/Configs/ProviderCustomization.xcconfig"
GEN_XC="src/ios/Configs/ForkIdentity.xcconfig"
GEN_SWIFT="src/ios/Fork/Identity/ForkIdentity.swift"
HARNESS_RE='^scripts/ios-unit-tests(\.sh|/data_guard\.py)$'

UP_APP_ID="com.openminis.app"
UP_PREFIX="com.openminis"
UP_NAME="Minis"
UP_ATTRIBUTION_NAME="Minis App"
UP_SOURCE="https://github.com/OpenMinis/OpenMinis"
UP_SCHEME="minis"
UP_EMAIL="dev@openminis.app"
UP_ISSUES="https://github.com/OpenMinis/OpenMinis/issues/new"
UP_PRIVACY="https://openminis.github.io/privacy-policy.html"

die() { echo "fork-identity: $*" >&2; exit 1; }
warn() { echo "fork-identity: warning: $*" >&2; }

MODE="${1:-}"
case "$MODE" in
  --check|--apply) ;;
  *) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac

# Read KEY="value" from a file without executing it.
conf_get() {
  [ -f "$1" ] || { echo ""; return; }
  tr -d '\r' < "$1" | awk -v k="$2" '
    $0 ~ "^[[:space:]]*" k "=" {
      v = substr($0, index($0, "=") + 1)
      sub(/^[[:space:]]+/, "", v); sub(/[[:space:]]+$/, "", v)
      if (v ~ /^".*"$/) v = substr(v, 2, length(v) - 2)
      val = v
    }
    END { print val }'
}

NAME="$(conf_get "$CONF" FORK_DISPLAY_NAME)"
PREFIX="$(conf_get "$CONF" FORK_BUNDLE_PREFIX)"
APP_ID="$(conf_get "$CONF" FORK_APP_ID)"
GROUP="$(conf_get "$CONF" FORK_APP_GROUP)"
SCHEME="$(conf_get "$CONF" FORK_URL_SCHEME)"
SOURCE="$(conf_get "$CONF" FORK_SOURCE_URL)"
TEAM="$(conf_get "$CONF" FORK_DEVELOPMENT_TEAM)"
EMAIL="$(conf_get "$CONF" FORK_SUPPORT_EMAIL)"
PRIVACY="$(conf_get "$CONF" FORK_PRIVACY_URL)"
SOURCE="${SOURCE%/}"; SOURCE="${SOURCE%.git}"

CONFIGURED=1
[ -n "$NAME" ] && [ -n "$PREFIX" ] && [ -n "$SOURCE" ] || CONFIGURED=0

# Patterns live in variables: bash 3.2 (macOS's /bin/bash) and later versions
# disagree about quoting inside an inline =~ regex.
NAME_RE="^[A-Za-z0-9][A-Za-z0-9 '&.-]{0,29}\$"
ID_RE='^[A-Za-z][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)+$'
SCHEME_RE='^[a-z][a-z0-9+.-]{1,30}$'
URL_RE='^https://[A-Za-z0-9._~:/?#@!&()*+,;=%-]+$'
TEAM_RE='^([A-Z0-9]{10})?$'
EMAIL_RE='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]+$'

if [ "$CONFIGURED" = 1 ]; then
  [[ "$NAME" =~ $NAME_RE ]] \
    || die "FORK_DISPLAY_NAME: 1-30 letters, digits, spaces, ' & . - (got: $NAME)"
  [[ "$PREFIX" =~ $ID_RE ]] || die "FORK_BUNDLE_PREFIX is not reverse-DNS: $PREFIX"
  if [ -z "$APP_ID" ]; then
    SLUG="$(printf '%s' "$NAME" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9')"
    [ -n "$SLUG" ] || die "cannot derive FORK_APP_ID from FORK_DISPLAY_NAME; set it"
    APP_ID="$PREFIX.$SLUG"
  fi
  [[ "$APP_ID" =~ $ID_RE ]] || die "FORK_APP_ID is not a bundle ID: $APP_ID"
  [ -n "$GROUP" ] || GROUP="group.$APP_ID"
  [[ "$GROUP" =~ ^group\. && "${GROUP#group.}" =~ $ID_RE ]] || die "FORK_APP_GROUP must look like group.<reverse-DNS>: $GROUP"
  case "$GROUP" in "group.$UP_PREFIX".*) die "FORK_APP_GROUP must not be under group.$UP_PREFIX" ;; esac
  # Upstream's rules run on every --apply; an ID that contains upstream's
  # would be rewritten again each time.
  case "$PREFIX." in "$UP_PREFIX".*) die "FORK_BUNDLE_PREFIX must not be under $UP_PREFIX" ;; esac
  case "$APP_ID" in "$PREFIX".*) ;; *) die "FORK_APP_ID must start with FORK_BUNDLE_PREFIX ($PREFIX.)" ;; esac
  if [ -z "$SCHEME" ]; then
    SCHEME="$(printf '%s' "${APP_ID##*.}" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9')"
  fi
  [[ "$SCHEME" =~ $SCHEME_RE ]] || die "FORK_URL_SCHEME must be lowercase letters/digits, starting with a letter: $SCHEME"
  case "$SCHEME" in minis|minis-mcp) die "FORK_URL_SCHEME must differ from upstream's schemes" ;; esac
  [[ "$SOURCE" =~ $URL_RE ]] || die "FORK_SOURCE_URL must be an https URL"
  [[ "$TEAM" =~ $TEAM_RE ]] || die "FORK_DEVELOPMENT_TEAM must be a 10-character Team ID"
  [ -z "$EMAIL" ] || [[ "$EMAIL" =~ $EMAIL_RE ]] || die "FORK_SUPPORT_EMAIL is not an address"
  [ -z "$PRIVACY" ] || [[ "$PRIVACY" =~ $URL_RE ]] || die "FORK_PRIVACY_URL must be an https URL"
elif [ "$MODE" = --apply ]; then
  die "fill in FORK_DISPLAY_NAME, FORK_BUNDLE_PREFIX and FORK_SOURCE_URL in fork.conf first"
fi

# Links derived from the source repository. GitHub and GitLab have stable
# routes; anywhere else both point at the repository itself.
NOTICE_URL="$SOURCE"; ISSUES_URL="$SOURCE"; ISSUES_NEW=""
case "$SOURCE" in
  https://github.com/*/*) NOTICE_URL="$SOURCE/blob/HEAD/FORK-NOTICE.md"; ISSUES_URL="$SOURCE/issues"; ISSUES_NEW="$SOURCE/issues/new" ;;
  https://gitlab.com/*/*) NOTICE_URL="$SOURCE/-/blob/HEAD/FORK-NOTICE.md"; ISSUES_URL="$SOURCE/-/issues" ;;
esac

PREV_NAME="$(conf_get "$STATE" FORK_DISPLAY_NAME)"
PREV_APP_ID="$(conf_get "$STATE" FORK_APP_ID)"
PREV_GROUP="$(conf_get "$STATE" FORK_APP_GROUP)"
[ -n "$PREV_GROUP" ] || { [ -z "$PREV_APP_ID" ] || PREV_GROUP="group.$PREV_APP_ID"; }
PREV_PREFIX="$(conf_get "$STATE" FORK_BUNDLE_PREFIX)"
PREV_SCHEME="$(conf_get "$STATE" FORK_URL_SCHEME)"
PREV_SOURCE="$(conf_get "$STATE" FORK_SOURCE_URL)"
PREV_ISSUES_NEW="$(conf_get "$STATE" FORK_ISSUES_NEW_URL)"
PREV_EMAIL="$(conf_get "$STATE" FORK_SUPPORT_EMAIL)"
PREV_PRIVACY="$(conf_get "$STATE" FORK_PRIVACY_URL)"

# --- literal rewrites ------------------------------------------------------
# Three tab-separated tables (old<TAB>new per line): every file, Info.plists
# only, and the unit-test harness only. All of a file's rewrites happen in one
# pass, longest match first, so a new value that contains an old one is never
# rewritten twice.
MAP_ALL=""; MAP_PLIST=""; MAP_HARNESS=""
TAB="$(printf '\t')"
add() {  # table old new
  [ -n "$2" ] && [ "$2" != "$3" ] || return 0
  local line="$2$TAB$3"
  case "$1" in
    all) MAP_ALL="$MAP_ALL$line"$'\n' ;;
    plist) MAP_PLIST="$MAP_PLIST$line"$'\n' ;;
    harness) MAP_HARNESS="$MAP_HARNESS$line"$'\n' ;;
  esac
}
re_escape() { printf '%s' "$1" | sed 's/\./\\./g'; }

# In --check before fork.conf is filled in, list upstream sites against
# placeholder targets.
T_APP="${APP_ID:-<FORK_APP_ID>}"; T_PREFIX="${PREFIX:-<FORK_BUNDLE_PREFIX>}"
T_GROUP="${GROUP:-<FORK_APP_GROUP>}"
T_NAME="${NAME:-<FORK_DISPLAY_NAME>}"; T_SCHEME="${SCHEME:-<FORK_URL_SCHEME>}"
T_SOURCE="${SOURCE:-<FORK_SOURCE_URL>}"

for pair in "$UP_APP_ID $UP_PREFIX" "$PREV_APP_ID $PREV_PREFIX"; do
  set -- $pair
  oa="${1:-}"; op="${2:-}"
  [ -n "$oa" ] || continue
  add all "iCloud.$oa" "iCloud.$T_APP"
  add all "$oa.minisbak" "$T_APP.minisbak"
  add all "$oa.keyhandoff" "$T_APP.keyhandoff"
  add all "$oa.continued." "$T_APP.continued."
  add all "$oa.liveactivity-refresh" "$T_APP.liveactivity-refresh"
  # Darwin notifications are system-wide: with both apps installed, upstream's
  # read-aloud would answer the fork's Live Activity button.
  add all "$oa.liveActivity.audioToggle" "$T_APP.liveActivity.audioToggle"
  add plist "<string>$oa</string>" "<string>$T_APP</string>"
  [ -n "$op" ] && add all "$op.MinisTestHost" "$T_PREFIX.MinisTestHost"
  add harness "$(re_escape "$oa")" "$(re_escape "$T_APP")"
  add harness "$oa" "$T_APP"
done
# The App Group can differ from group.<app id> (FORK_APP_GROUP), so its old
# spellings are mapped on their own: upstream's, and the last one applied.
add all "group.$UP_APP_ID" "$T_GROUP"
add all "$PREV_GROUP" "$T_GROUP"
# data_guard.py fetches containermanagerd log lines by this needle before it
# classifies them; it has to find the fork's app, or the audit sees nothing.
add harness "\"openminis\"" "\"$T_APP\""

for old in "$UP_SCHEME" "$PREV_SCHEME"; do
  [ -n "$old" ] && add all "\"$old://share\"" "\"$T_SCHEME://share\""
done
for old in "$UP_NAME" "$PREV_NAME"; do
  [ -n "$old" ] && add all "displayName: \"$old\"" "displayName: \"$T_NAME\""
done
for old in "$UP_ATTRIBUTION_NAME" "$PREV_NAME"; do
  [ -n "$old" ] || continue
  add all "setValue(\"$old\", forHTTPHeaderField: \"X-Title\")" "setValue(\"$T_NAME\", forHTTPHeaderField: \"X-Title\")"
  add all "\"X-Title\": \"$old\"" "\"X-Title\": \"$T_NAME\""
done
for old in "$UP_SOURCE" "$PREV_SOURCE"; do
  [ -n "$old" ] || continue
  add all "setValue(\"$old\", forHTTPHeaderField: \"HTTP-Referer\")" "setValue(\"$T_SOURCE\", forHTTPHeaderField: \"HTTP-Referer\")"
  add all "\"HTTP-Referer\": \"$old\"" "\"HTTP-Referer\": \"$T_SOURCE\""
done

# Optional values: set means rewrite to it; cleared means put upstream's back.
optional() {  # upstream previous current
  if [ -n "$3" ]; then add all "$1" "$3"; add all "$2" "$3"
  else add all "$2" "$1"; fi
}
optional "$UP_EMAIL" "$PREV_EMAIL" "$EMAIL"
optional "$UP_ISSUES" "$PREV_ISSUES_NEW" "$ISSUES_NEW"
optional "$UP_PRIVACY" "$PREV_PRIVACY" "$PRIVACY"

# Text files that can spell an identity out. Excluded: this script and
# src/ios/Fork/ (fork code, which holds upstream's values only on purpose).
list_files() {
  ( cd "$REPO" && find src/ios scripts \
      \( -path src/ios/Vendor -o -path src/ios/Generated -o -path src/ios/Fork -o -name '*.xcassets' \
         -o -name '*.lproj' -o -name xcuserdata -o -name '*.xcstrings' -o -name .git \) -prune -o \
      -type f \( -name '*.swift' -o -name '*.m' -o -name '*.h' -o -name '*.plist' -o -name '*.entitlements' \
         -o -name '*.py' -o -name '*.sh' -o -name '*.xcscheme' \) -print ) \
    | grep -v -e '^scripts/fork-identity\.sh$' | sort
}

# perl does the matching: one alternation per file, longest first, no rescans.
PERL_MAPS='
  BEGIN {
    for (grep { length } split /\n/, $ENV{FORK_MAPS}) { my ($o, $n) = split /\t/, $_, 2; $M{$o} = $n }
    my $alt = join "|", map { quotemeta } sort { length($b) <=> length($a) } keys %M;
    $RE = $alt eq "" ? qr/(?!)/ : qr/($alt)/;
  }'

FOUND=0
CHANGED=""
while IFS= read -r f; do
  maps="$MAP_ALL"
  [[ "$f" == *.plist ]] && maps="$maps$MAP_PLIST"
  [[ "$f" =~ $HARNESS_RE ]] && maps="$maps$MAP_HARNESS"
  [ -n "$maps" ] || continue
  hits="$(FORK_MAPS="$maps" perl -ne "$PERL_MAPS"' while (/$RE/g) { print "$ARGV:$.: $1\n" } close ARGV if eof;' "$REPO/$f")"
  [ -n "$hits" ] || continue
  FOUND=$((FOUND + $(printf '%s\n' "$hits" | wc -l)))
  if [ "$MODE" = --check ]; then
    printf '%s\n' "$hits" | sed "s|^$REPO/||"
  else
    FORK_MAPS="$maps" perl -pi -e "$PERL_MAPS"' s/$RE/$M{$1}/g;' "$REPO/$f"
    CHANGED="$CHANGED $f"
  fi
done < <(list_files)

# --- project.pbxproj: target-level values become build-setting references ----
PBX_RULES='
  s/(PRODUCT_BUNDLE_IDENTIFIER = )com\.openminis\.app;/$1"\$(FORK_APP_ID)";/;
  s/(PRODUCT_BUNDLE_IDENTIFIER = )com\.openminis\.app\.(\w+);/$1"\$(FORK_APP_ID).$2";/;
  s/(PRODUCT_BUNDLE_IDENTIFIER = )com\.openminis\.(MinisTests|MinisUITests|MinisTestHost);/$1"\$(FORK_BUNDLE_PREFIX).$2";/;
  s/(DEVELOPMENT_TEAM = )"";/$1"\$(FORK_DEVELOPMENT_TEAM)";/;
  s/(CODE_SIGN_ENTITLEMENTS = )Minis\.entitlements;/$1"\$(FORK_APP_ENTITLEMENTS)";/;
  s/(INFOPLIST_KEY_CFBundleDisplayName = )"Share to Minis";/$1"Share to \$(FORK_DISPLAY_NAME)";/;
  s/(INFOPLIST_KEY_CFBundleDisplayName = )"Minis Files";/$1"\$(FORK_DISPLAY_NAME) Files";/;
  s/(IPHONEOS_DEPLOYMENT_TARGET = )(?:1[0-6]|[0-9])\.[0-9.]+;/$1"\$(FORK_IOS_DEPLOYMENT_TARGET)";/;
  s/(ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = )AccentColor;/$1"\$(FORK_ACCENT_COLOR_NAME)";/;
  s/(INFOPLIST_KEY_UILaunchStoryboardName = )"Launch Screen";/$1"\$(FORK_LAUNCH_STORYBOARD_NAME)";/;'
PBX_HITS="$(perl -ne '
  print "'"$PBX"':$.: $&\n" if /PRODUCT_BUNDLE_IDENTIFIER = com\.openminis[^;]*;|DEVELOPMENT_TEAM = "";|CODE_SIGN_ENTITLEMENTS = Minis\.entitlements;|INFOPLIST_KEY_CFBundleDisplayName = "(Share to Minis|Minis Files)";|IPHONEOS_DEPLOYMENT_TARGET = (?:1[0-6]|[0-9])\.[0-9.]+;|ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;|INFOPLIST_KEY_UILaunchStoryboardName = "Launch Screen";/' "$REPO/$PBX")"
if [ -n "$PBX_HITS" ]; then
  FOUND=$((FOUND + $(printf '%s\n' "$PBX_HITS" | wc -l)))
  if [ "$MODE" = --check ]; then printf '%s\n' "$PBX_HITS"
  else perl -pi -e "$PBX_RULES" "$REPO/$PBX"; CHANGED="$CHANGED $PBX"; fi
fi

# --- things that would silently undo the identity ----------------------------
PROBLEMS=""
grep -q '^#include "Fork.xcconfig"' "$REPO/$BASE_XC" 2>/dev/null \
  || PROBLEMS="$PROBLEMS"$'\n'"$BASE_XC: does not #include \"Fork.xcconfig\" (was it replaced with the .example?)"
# The targets' minimum iOS references FORK_IOS_DEPLOYMENT_TARGET; undefined, it
# would quietly fall back to the SDK's default.
grep -qE '^FORK_IOS_DEPLOYMENT_TARGET = [0-9]+\.[0-9]+$' "$REPO/src/ios/Configs/Fork.xcconfig" 2>/dev/null \
  || PROBLEMS="$PROBLEMS"$'\n'"src/ios/Configs/Fork.xcconfig: does not set FORK_IOS_DEPLOYMENT_TARGET (decision 4: 17.0)"
# The app target's accent colour and launch screen reference these; undefined,
# the app would build with no accent colour and no launch screen.
grep -qE '^FORK_ACCENT_COLOR_NAME = [A-Za-z0-9][A-Za-z0-9 ]*([[:space:]]+//.*)?$' "$REPO/src/ios/Configs/Fork.xcconfig" 2>/dev/null \
  || PROBLEMS="$PROBLEMS"$'\n'"src/ios/Configs/Fork.xcconfig: does not set FORK_ACCENT_COLOR_NAME (W1-D: EtoAccent)"
grep -qE '^FORK_LAUNCH_STORYBOARD_NAME = [A-Za-z0-9][A-Za-z0-9 ]*([[:space:]]+//.*)?$' "$REPO/src/ios/Configs/Fork.xcconfig" 2>/dev/null \
  || PROBLEMS="$PROBLEMS"$'\n'"src/ios/Configs/Fork.xcconfig: does not set FORK_LAUNCH_STORYBOARD_NAME (W1-D: EtoLaunch)"
# The app's home-screen name comes from Fork.xcconfig only while nothing more
# specific sets one. Upstream adding a name would win over it.
OVERRIDES="$(perl -ne 'print "'"$PBX"':$.: $&\n" if /INFOPLIST_KEY_CFBundleDisplayName = (?!"Share to \$\(FORK_DISPLAY_NAME\)"|"\$\(FORK_DISPLAY_NAME\) Files"|"Share to Minis"|"Minis Files"|"Agent Activity")[^;]*;/' "$REPO/$PBX")"
[ -z "$OVERRIDES" ] || PROBLEMS="$PROBLEMS"$'\n'"$OVERRIDES (a display name the fork does not set)"
if grep -q '<key>CFBundleDisplayName</key>' "$REPO/src/ios/Info.plist"; then
  PROBLEMS="$PROBLEMS"$'\n'"src/ios/Info.plist: sets CFBundleDisplayName, which overrides the fork's name"
fi
# Picking a team in Xcode's Signing tab writes it into every target here,
# over $(FORK_DEVELOPMENT_TEAM), and conflicts with every upstream merge.
TEAMS="$(perl -ne 'print "'"$PBX"':$.: $&\n" if /DEVELOPMENT_TEAM = (?!""|"\$\(FORK_DEVELOPMENT_TEAM\)")[^;]*;/' "$REPO/$PBX")"
[ -z "$TEAMS" ] || PROBLEMS="$PROBLEMS"$'\n'"$TEAMS (a team chosen in Xcode; set FORK_DEVELOPMENT_TEAM in src/ios/Configs/ProviderCustomization.local.xcconfig instead)"

# --- lite entitlements (FORK_SIGNING = lite) ----------------------------------
# Minis.entitlements minus what a free Personal Team cannot sign, regenerated
# whenever the full set changes (an upstream merge, or the rewrites above).
LITE="src/ios/Configs/Minis.lite.entitlements"
LITE_DROP="aps-environment com.apple.developer.icloud-container-identifiers com.apple.developer.icloud-container-environment com.apple.developer.icloud-services com.apple.developer.ubiquity-container-identifiers com.apple.developer.ubiquity-kvstore-identifier com.apple.developer.nfc.readersession.formats com.apple.developer.weatherkit com.apple.developer.healthkit.access"
gen_lite() {
  python3 -I -c '
import plistlib, sys
src, drop = sys.argv[1], sys.argv[2].split()
with open(src, "rb") as f:
    d = plistlib.load(f)
for k in drop:
    d.pop(k, None)
out = plistlib.dumps(d, fmt=plistlib.FMT_XML, sort_keys=True).decode()
note = ("<!-- Generated by scripts/fork-identity.sh from src/ios/Minis.entitlements, without what a free\n"
        "     Personal Team cannot sign (iCloud, Push, NFC, WeatherKit, clinical health records).\n"
        "     Used when FORK_SIGNING = lite; see src/ios/Configs/Fork.xcconfig. Do not edit by hand. -->\n")
head, sep, rest = out.partition("<plist")
sys.stdout.write(head + note + sep + rest)' "$REPO/src/ios/Minis.entitlements" "$LITE_DROP"
}

# --- generated files --------------------------------------------------------
gen_xcconfig() {
  cat <<EOF
// Generated by scripts/fork-identity.sh from fork.conf. Do not edit by hand:
// change fork.conf and run \`scripts/fork-identity.sh --apply\`.
// Included from Fork.xcconfig. URLs live in ForkIdentity.swift instead, since
// "//" starts a comment in an xcconfig.

FORK_DISPLAY_NAME = $NAME
FORK_BUNDLE_PREFIX = $PREFIX
FORK_APP_ID = $APP_ID
FORK_URL_SCHEME = $SCHEME
FORK_DEVELOPMENT_TEAM = $TEAM
EOF
}
gen_swift() {
  cat <<EOF
// Generated by scripts/fork-identity.sh from fork.conf. Do not edit by hand:
// change fork.conf and run \`scripts/fork-identity.sh --apply\`.

import Foundation

enum ForkIdentity {
    /// Name shown on the home screen and in About.
    static let displayName = "$NAME"
    /// Bundle identifier of the app target; extensions append a suffix.
    static let appID = "$APP_ID"
    /// The fork's own URL scheme. Cross-app hand-offs (the Share extension)
    /// use it, because \`minis://\` is also claimed by upstream when both apps
    /// are installed. \`minis://\` keeps working in-process.
    static let urlScheme = "$SCHEME"
    /// Where this build's Corresponding Source is published (GPLv3 §6).
    static let sourceURL = URL(string: "$SOURCE")!
    /// The fork's modification notice (GPLv3 §5(a)).
    static let noticeURL = URL(string: "$NOTICE_URL")!
    /// Where bug reports for this build go.
    static let issuesURL = URL(string: "$ISSUES_URL")!
    /// Contact for feedback, reports, and privacy requests.
    static let supportEmail = "${EMAIL:-$UP_EMAIL}"
    /// Public policy URL for builds with a hosted policy.
    static let privacyURL = URL(string: "${PRIVACY:-$UP_PRIVACY}")!
    /// True once fork.conf has been applied.
    static let isConfigured = true
}
EOF
}

STALE=""
[ "$(cat "$REPO/$LITE" 2>/dev/null)" = "$(gen_lite)" ] || STALE="$STALE $LITE"
if [ "$CONFIGURED" = 1 ]; then
  [ "$(cat "$REPO/$GEN_XC" 2>/dev/null)" = "$(gen_xcconfig)" ] || STALE="$STALE $GEN_XC"
  [ ! -d "$REPO/src/ios/Fork" ] || [ "$(cat "$REPO/$GEN_SWIFT" 2>/dev/null)" = "$(gen_swift)" ] || STALE="$STALE $GEN_SWIFT"
fi

# Upstream's guard against tests touching real app data keys its allowlist by
# line text, so a rewrite in MinisTests/ would surface there.
static_check() {
  local sc="$REPO/scripts/ios-unit-tests/static_check.py"
  [ -f "$sc" ] || return 0
  python3 -I "$sc" >/dev/null 2>&1 || { python3 -I "$sc" 2>&1 | grep -v '^static check:' | sed 's/^/  /'; return 1; }
}

if [ "$MODE" = --check ]; then
  [ "$CONFIGURED" = 1 ] || echo "fork.conf is not filled in (FORK_DISPLAY_NAME, FORK_BUNDLE_PREFIX, FORK_SOURCE_URL)."
  for s in $STALE; do echo "$s: out of date with fork.conf"; done
  [ -z "$PROBLEMS" ] || printf '%s\n' "${PROBLEMS#$'\n'}"
  SC_OK=1; static_check || { echo "scripts/ios-unit-tests/static_check.py fails (see above)"; SC_OK=0; }
  echo "$FOUND site(s) carry another identity."
  [ "$CONFIGURED" = 1 ] && [ "$FOUND" = 0 ] && [ -z "$STALE" ] && [ -z "$PROBLEMS" ] && [ "$SC_OK" = 1 ] && exit 0
  exit 1
fi

[ -z "$PROBLEMS" ] || die "${PROBLEMS#$'\n'}"
printf '%s\n' "$(gen_lite)" > "$REPO/$LITE"
plutil -lint -s "$REPO/$LITE" || die "$LITE does not parse"
printf '%s\n' "$(gen_xcconfig)" > "$REPO/$GEN_XC"
# Only where the app compiles src/ios/Fork (the old fork's layout).
[ ! -d "$REPO/src/ios/Fork" ] || printf '%s\n' "$(gen_swift)" > "$REPO/$GEN_SWIFT"
cat > "$STATE" <<EOF
# Written by scripts/fork-identity.sh --apply: the identity last applied, so a
# later change to fork.conf can find and rewrite the old values. Do not edit.
FORK_DISPLAY_NAME="$NAME"
FORK_APP_ID="$APP_ID"
FORK_APP_GROUP="$GROUP"
FORK_BUNDLE_PREFIX="$PREFIX"
FORK_URL_SCHEME="$SCHEME"
FORK_SOURCE_URL="$SOURCE"
FORK_ISSUES_NEW_URL="$ISSUES_NEW"
FORK_SUPPORT_EMAIL="$EMAIL"
FORK_PRIVACY_URL="$PRIVACY"
EOF

for f in $CHANGED; do
  case "$f" in
    *.plist|*.entitlements|*.pbxproj) plutil -lint -s "$REPO/$f" || die "$f no longer parses" ;;
  esac
done
static_check || warn "scripts/ios-unit-tests/static_check.py now fails; see above"
[ -n "$EMAIL" ] || warn "FORK_SUPPORT_EMAIL is empty: in-app feedback mail goes to upstream ($UP_EMAIL)"
[ -n "$PRIVACY" ] || warn "FORK_PRIVACY_URL is empty: Settings links upstream's privacy policy"
[ -n "$ISSUES_NEW" ] || warn "FORK_SOURCE_URL is not on GitHub: Settings' \"report an issue\" still opens upstream's tracker"
echo "Applied $APP_ID ($NAME, $SCHEME://): rewrote $FOUND site(s) in $(echo $CHANGED | wc -w | tr -d ' ') file(s)."
