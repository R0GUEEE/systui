#!/usr/bin/env bash
# Configuration > Network: one Network menu (settings + fail2ban + VNC) without
# the wrapper menu, and validated MTU / Wake-on-LAN / hosts inputs.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT
FEATURES="$ROOT/src/features"
sys006="$FEATURES/006-sysconfig.sh"
sys055="$FEATURES/055-sysconfig-audit-polish.sh"
sys056="$FEATURES/056-sysconfig-audit-feature-restore.sh"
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

# --- one Network menu ------------------------------------------------------------
check "exactly one menu_network definition" \
    test "$(grep -l '^menu_network() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')" = 1
check "menu_network lives in 055-sysconfig-audit-polish.sh" \
    grep -q '^menu_network() {' "$sys055"
check "the wrapper captures for the old Network menus are gone" bash -c '
    ! grep -Rq "_systui_audited_menu_network_core\|_systui_base_menu_network_audit" "$1"' _ "$FEATURES"
check "006 no longer defines a shadowed menu_network" bash -c '
    ! grep -q "^menu_network() {" "$1"' _ "$sys006"
check "056 keeps the fail2ban and VNC submenus" bash -c '
    grep -q "^sysconfig_fail2ban_menu() {" "$1" && grep -q "^sysconfig_vnc_menu() {" "$1"' _ "$sys056"

awk '/^menu_network\(\) \{/,/^}$/' "$sys055" > "$tmp/net.body"
check "the Network menu offers the settings, fail2ban, VNC and back" bash -c '
    for tag in ssh fail2ban vnc firewall dns staticip proxy time hostname hosts ports info advanced back; do
        grep -q " $tag " "$1" || { echo "missing $tag"; exit 1; }
    done' _ "$tmp/net.body"
check "the fail2ban and VNC entries open their submenus" bash -c '
    grep -Fq "sysconfig_call_menu sysconfig_fail2ban_menu" "$1" &&
    grep -Fq "sysconfig_call_menu sysconfig_vnc_menu" "$1"' _ "$tmp/net.body"
check "the Network menu reuses the cached init state" \
    grep -Fq 'systui_init_refresh' "$tmp/net.body"

# --- advanced network inputs are validated ---------------------------------------
awk '/^menu_net_advanced\(\) \{/,/^}$/' "$sys006" > "$tmp/netadv.body"
check "MTU and WoL validate the interface and the MTU range" bash -c '
    [ "$(grep -c "Unsafe interface name" "$1")" -ge 2 ] &&
    grep -Fq "MTU must be a number between 68 and 65535" "$1"' _ "$tmp/netadv.body"
check "hosts entries validate the address and each hostname" bash -c '
    grep -Fq "IPv4 octets must be 0-255" "$1" &&
    grep -Fq "Enter a single IPv4 or IPv6 address." "$1" &&
    grep -Fq "Invalid hostname" "$1"' _ "$tmp/netadv.body"

# --- runtime: hostile/bad inputs are rejected before any command -------------------
cat > "$tmp/walk.sh" <<'WALK_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/054-sysconfig-audit-fixes.sh"

ANS="$tmp/answers"
next_answer() { local a; if [ -s "$ANS" ]; then a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0; fi; printf 'back'; return 1; }
tui_menu() { next_answer; return 0; }
tui_input() { next_answer; return 0; }
tui_radio() { return 1; }
tui_yesno() { return 1; }
tui_text() { :; }
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/walk.log"; }
run_cmd() { printf 'RUN:%s\n' "$*" >> "$tmp/walk.log"; }
ip() { printf 'IP:%s\n' "$*" >> "$tmp/walk.log"; }
ethtool() { printf 'ETHTOOL:%s\n' "$*" >> "$tmp/walk.log"; }
svc() { :; }

printf 'mtu\neth0\nnotanumber\nback\n' > "$ANS"
menu_net_advanced
printf 'wol\neth0/../../bad\nback\n' > "$ANS"
menu_net_advanced
printf 'hostadd\nnot-an-ip\nback\n' > "$ANS"
menu_net_advanced
printf 'hostadd\n192.168.1.5\nbad host$\nback\n' > "$ANS"
menu_net_advanced
WALK_EOF
: > "$tmp/walk.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/walk.sh" 2>/dev/null; then
    check "a non-numeric MTU is rejected" grep -Fq 'MSG:Invalid MTU:' "$tmp/walk.log"
    check "an interface name with a slash is rejected for WoL" \
        grep -Fq 'MSG:Invalid interface:' "$tmp/walk.log"
    check "a malformed hosts address is rejected" \
        grep -Fq 'MSG:Invalid address:' "$tmp/walk.log"
    check "a malformed hostname is rejected" \
        grep -Fq 'MSG:Invalid hostname:' "$tmp/walk.log"
    check "no ip/ethtool command ran for the rejected inputs" \
        bash -c '! grep -q "^IP:\|^ETHTOOL:\|^RUN:.*mtu\|^RUN:.*ethtool" "$1"' _ "$tmp/walk.log"
else
    check "network walk runs" false
fi

printf '\nNetwork menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
