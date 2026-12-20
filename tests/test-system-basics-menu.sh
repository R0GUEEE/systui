#!/usr/bin/env bash
# Configuration > System basics: a three-item basics menu that leads into the
# system scan, which again offers the package/file queries; timezone and
# hostname settings validate their input and fall back when the systemd helper
# is present but not usable.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT
FEATURES="$ROOT/src/features"
sys006="$FEATURES/006-sysconfig.sh"
sys055="$FEATURES/055-sysconfig-audit-polish.sh"
sys101="$FEATURES/101-menu-consolidation.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp
mkdir -p "$tmp/home" "$tmp/systui"

fail=0
check() {
    local desc="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$desc"
    else printf 'not ok - %s\n' "$desc" >&2; fail=$((fail + 1)); fi
}

# --- System basics menu ----------------------------------------------------------
check "menu_sysconfig_basics lives in 101-menu-consolidation.sh" \
    grep -q '^menu_sysconfig_basics() {' "$sys101"
awk '/^menu_sysconfig_basics\(\) \{/,/^}$/' "$sys101" > "$tmp/basics.body"
check "System basics offers hostname, timezone, scan and back" bash -c '
    for tag in hostname timezone scan back; do
        grep -q " $tag " "$1" || { echo "missing $tag"; exit 1; }
    done' _ "$tmp/basics.body"
check "System basics reuses the shared hostname/timezone helpers and the scan menu" bash -c '
    grep -Fq "tui_call_menu sysconfig_set_hostname" "$1" &&
    grep -Fq "tui_call_menu sysconfig_set_timezone" "$1" &&
    grep -Fq "tui_call_menu menu_scan_system" "$1"' _ "$tmp/basics.body"

# --- the scan menu and the queries ----------------------------------------------
awk '/^menu_scan_system\(\) \{/,/^}$/' "$sys006" > "$tmp/scan.body"
check "the System scan menu offers full, save, hardware, software, netsvc and queries" bash -c '
    for tag in full save hardware software netsvc queries back; do
        grep -q " $tag " "$1" || { echo "missing $tag"; exit 1; }
    done' _ "$tmp/scan.body"
check "the queries entry opens menu_scan_queries" \
    grep -Fq 'queries) menu_scan_queries' "$tmp/scan.body"
check "the scan report save path is validated" \
    grep -Fq 'sysconfig_valid_abs_path "$out"' "$tmp/scan.body"

check "menu_scan_queries is defined once, in 055" bash -c '
    [ "$(grep -l "^menu_scan_queries() {" "$1"/*.sh | wc -l | tr -d " ")" = 1 ] &&
    grep -q "^menu_scan_queries() {" "$2"' _ "$FEATURES" "$sys055"
awk '/^menu_scan_queries\(\) \{/,/^}$/' "$sys055" > "$tmp/queries.body"
check "the queries menu lists largest, recent, owns, files, findfile and orphans" bash -c '
    for tag in largest recent owns files findfile orphans back; do
        grep -q " $tag " "$1" || { echo "missing $tag"; exit 1; }
    done' _ "$tmp/queries.body"
check "the unreachable Scanner wrapper is gone" bash -c '
    ! grep -q "^menu_scanner() {" "$1"' _ "$sys006"

# --- timezone/hostname validation -------------------------------------------------
check "timezone names are validated before they become a path" bash -c '
    grep -Fq "Invalid timezone" "$1" &&
    grep -Fq "A-Za-z0-9_+-" "$1"' _ "$sys006"
check "hostname falls back when hostnamectl fails" bash -c '
    grep -Fq "hostnamectl set-hostname \"\$h\" 2>/dev/null" "$1" &&
    grep -Fq "echo \"\$h\" > /etc/hostname" "$1"' _ "$sys006"

# --- runtime walks ---------------------------------------------------------------
cat > "$tmp/walk.sh" <<'WALK_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/055-sysconfig-audit-polish.sh"
. "$ROOT/src/features/101-menu-consolidation.sh"

ANS="$tmp/answers"
next_answer() { local a; if [ -s "$ANS" ]; then a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0; fi; printf 'back'; return 1; }
tui_capture_menu() { local d="$1" w="$2" t="$3"; shift 3; printf '%s\n' "$t" >> "$tmp/titles"; local v; v=$(next_answer); printf -v "$d" '%s' "$v"; return 0; }
tui_menu() { printf '%s\n' "$1" >> "$tmp/titles"; next_answer; return 0; }
tui_menu_no_tags() { printf '%s\n' "$1" >> "$tmp/titles"; next_answer; return 0; }
tui_input() { next_answer; return 0; }
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/walk.log"; }
tui_text() { :; }
tui_yesno() { return 1; }
tui_radio() { return 1; }
tui_hint_line() { :; }

# System basics -> scan -> queries -> back -> back
printf 'scan\nqueries\nback\nback\n' > "$ANS"
menu_sysconfig_basics

# timezone validation rejects traversal attempts before touching any path
printf 'timezone\n../../etc/hostname\n' > "$ANS"
menu_sysconfig_basics
WALK_EOF
: > "$tmp/titles"; : > "$tmp/walk.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/walk.sh" 2>/dev/null; then
    check "System basics opens the System scan menu" \
        grep -Fxq 'Scan System' "$tmp/titles"
    check "the scan menu opens the Package & file queries menu" \
        grep -Fxq 'Package & file queries' "$tmp/titles"
    check "a path-traversal timezone is rejected" \
        grep -Fq 'MSG:Invalid timezone:' "$tmp/walk.log"
else
    check "system basics walk runs" false
fi

printf '\nSystem basics menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
