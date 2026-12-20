#!/usr/bin/env bash
# Bedrock strata get the same native-manager configuration checklists as the
# host, evaluated against the stratum's own configuration files
# (/bedrock/strata/<stratum>/etc/...).
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FEATURES="$ROOT/src/features"
SYS="$FEATURES/006-sysconfig.sh"
FULL="$FEATURES/091-bedrock-full-strata-integration.sh"
STRATA="$FEATURES/016-bedrock-strata-pm-menu.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export ROOT tmp

fail=0
check() {
    local desc="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$desc"
    else printf 'not ok - %s\n' "$desc" >&2; fail=$((fail + 1)); fi
}

# --- static wiring -----------------------------------------------------------
check "stratum checklist runner exists" grep -q '^pm_stratum_advanced_menu()' "$SYS"
check "native manager tags are listed for strata" \
    grep -q "PM_STRATUM_NATIVE_TAGS='apt pacman dnf yum zypper apk xbps emerge opkg'" "$SYS"
check "opkg has its own configuration checklist" grep -q '^pm_adv_opkg()' "$SYS"
check "the dispatcher knows opkg" grep -q 'opkg)                      pm_adv_opkg ;;' "$SYS"
check "the native checklists honour PM_ADV_ROOT" bash -c '
    for fn in pm_adv_apt pm_adv_pacman pm_adv_dnf pm_adv_zypper pm_adv_apk pm_adv_xbps pm_adv_emerge pm_adv_opkg; do
        body=$(awk "/^${fn}\\(\\)/,/^}/" "$1")
        printf "%s" "$body" | grep -q "PM_ADV_ROOT" || { echo "no PM_ADV_ROOT in $fn" >&2; exit 1; }
    done' _ "$SYS"
check "the Bedrock manager menu offers the checklist and the raw file" bash -c '
    grep -Fq "config \"Configuration options (SPACE to select)\"" "$1" &&
    grep -Fq "file \"View/edit \$pm configuration file\"" "$1" &&
    grep -Fq "pm_stratum_advanced_menu \"\$st\" \"\$pm\"" "$1"' _ "$FULL"
check "the stratum utility menu offers the checklist too" bash -c '
    grep -Fq "pm_stratum_advanced_menu \"\$st\" \"\$pm\"" "$1"' _ "$STRATA"
check "stratum runner refuses unknown strata without touching /bedrock" bash -c '
    out=$(bash -c ". \"$1/src/core/config.sh\" >/dev/null 2>&1; . \"$1/src/core/tui-widgets.sh\" >/dev/null 2>&1; . \"$1/src/core/common.sh\" >/dev/null 2>&1; . \"$1/src/features/006-sysconfig.sh\"; tui_msg(){ printf \"msg:%s\\n\" \"\$2\"; }; tui_text(){ :; }; pm_stratum_advanced_menu no-such-stratum apt" 2>&1)
    case "$out" in *"No Bedrock stratum directory"*) exit 0 ;; *) echo "$out" >&2; exit 1 ;; esac' _ "$ROOT"

# --- rooted checklists write under PM_ADV_ROOT, never the host ---------------
mkdir -p "$tmp/home" "$tmp/systui"
cat > "$tmp/rooted.sh" <<'ROOTED_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
tui_msg() { :; }
tui_text() { :; }
tui_yesno() { return 1; }
tui_input() { printf '%s\n' "${3:-}"; }
log() { :; }
select_all() { shift 2; while [ $# -ge 3 ]; do printf '%s ' "$1"; shift 3; done; }
tui_check() { printf '%s\n' "$1" >> "$tmp/titles"; select_all "$@"; }

mkdir -p "$tmp/debian/etc/apt/apt.conf.d" "$tmp/arch/etc" "$tmp/openwrt/etc/opkg"
printf '[options]\n#Color\n#VerbosePkgLists\n' > "$tmp/arch/etc/pacman.conf"
printf 'option check_signature\n' > "$tmp/openwrt/etc/opkg/opkg.conf"

PM_ADV_ROOT="$tmp/debian" PM_ADV_PREFIX="[debian] " pm_advanced_menu apt >/dev/null 2>&1
PM_ADV_ROOT="$tmp/arch"   PM_ADV_PREFIX="[arch] "   pm_advanced_menu pacman >/dev/null 2>&1
PM_ADV_ROOT="$tmp/openwrt" PM_ADV_PREFIX="[openwrt] " pm_advanced_menu opkg >/dev/null 2>&1

grep -q '^\[debian\] APT — configuration' "$tmp/titles"
grep -q '^\[arch\] pacman — configuration' "$tmp/titles"
grep -q '^\[openwrt\] opkg — configuration' "$tmp/titles"
[ -s "$tmp/debian/etc/apt/apt.conf.d/90systui-advanced" ]
[ "$(grep -c '^Color$' "$tmp/arch/etc/pacman.conf")" = 1 ]
grep -q '^option check_signature' "$tmp/openwrt/etc/opkg/opkg.conf"
grep -q '^option nodeps' "$tmp/openwrt/etc/opkg/opkg.conf"
# the rooted run must not leave PM_ADV_ROOT pointing at the stratum
[ -z "${PM_ADV_ROOT:-}" ] || [ "$PM_ADV_ROOT" != "$tmp/debian" ]
ROOTED_EOF
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" \
    HOME="$tmp/home" DIALOG=true TERM=xterm bash "$tmp/rooted.sh"; then
    check "rooted checklists write into the stratum root and keep the title prefix" true
else
    check "rooted checklists write into the stratum root and keep the title prefix" false
fi

printf '\nBedrock stratum configuration checklists: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
