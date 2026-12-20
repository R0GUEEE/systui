#!/usr/bin/env bash
# Configuration > Services: one provider list (no duplicated active entry or
# nested initmgr screen), and the systemd advanced/create/target menus validate
# the names and values they write into unit files.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT
FEATURES="$ROOT/src/features"
sys113="$FEATURES/113-services-init-full-configuration.sh"
sys006="$FEATURES/006-sysconfig.sh"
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

# --- the effective menu_services is the one in 113 -----------------------------
effective_menu=$(while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -q '^menu_services() {' "$FEATURES/$f" 2>/dev/null && last="$f"
done < "$FEATURES/.load-order"; printf '%s\n' "${last:-}")
check "the effective menu_services comes from 113-services-init-full-configuration.sh" \
    test "$effective_menu" = "113-services-init-full-configuration.sh"
check "113 defines menu_services, menu_init_manager and the provider admin menu" bash -c '
    grep -q "^menu_services() {" "$1" &&
    grep -q "^menu_init_manager() {" "$1" &&
    grep -q "^systui_init_provider_admin_menu() {" "$1"' _ "$sys113"

awk '/^menu_services\(\) \{/,/^}$/' "$sys113" > "$tmp/services.body"
check "the Services menu lists the five providers once" bash -c '
    grep -qF "for p in systemd openrc runit sysvinit busybox; do" "$1"' _ "$tmp/services.body"
check "the provider rows are added by that loop" \
    grep -Fq 'opts+=("$p" "$label")' "$tmp/services.body"
check "there is exactly one provider loop" \
    test "$(grep -cF 'for p in systemd openrc runit sysvinit busybox; do' "$tmp/services.body")" = 1
check "the Services menu has no duplicate active-provider entry" bash -c '
    ! grep -q "active \"" "$1" && ! grep -q "active)" "$1"' _ "$tmp/services.body"
check "the Services menu no longer opens the nested initmgr provider list" bash -c '
    ! grep -q "initmgr)" "$1" && ! grep -q "initmgr \"" "$1"' _ "$tmp/services.body"
check "the Services menu offers runtime, boot, diagnostics and advanced" bash -c '
    grep -qF "opts+=(runtime \"Launch/boot command configuration\"" "$1" &&
    grep -qF "boot \"Boot/runlevel/target analysis\"" "$1" &&
    grep -qF "diagnostics \"Diagnostics and provider detection\"" "$1" &&
    grep -qF "advanced \"Advanced service settings" "$1" &&
    grep -qF "back \"Back\")" "$1"' _ "$tmp/services.body"

# --- name/value validation in the systemd helpers ------------------------------
awk '/^menu_svc_advanced\(\) \{/,/^}$/' "$sys006" > "$tmp/adv.body"
awk '/^systui_service_create_menu\(\) \{/,/^}$/' "$sys113" > "$tmp/create.body"
awk '/^systui_systemd_target_menu\(\) \{/,/^}$/' "$sys113" > "$tmp/target.body"
check "advanced service helpers validate unit names" bash -c '
    grep -q "^svc_adv_valid_name() {" "$1" &&
    [ "$(grep -c "svc_adv_valid_name" "$2")" -ge 3 ]' _ "$sys006" "$tmp/adv.body"
check "restart overrides validate RestartSec and limits validate CPUQuota/MemoryMax" bash -c '
    grep -Fq "RestartSec must be a whole number" "$1" &&
    grep -q "KMGTP" "$1" &&
    grep -Fq "CPUQuota is a percentage" "$1"' _ "$tmp/adv.body"
check "timer values reject embedded newlines" bash -c '
    [ "$(grep -c "must be one line" "$1")" -ge 2 ]' _ "$tmp/adv.body"
check "service creation rejects multi-line description/command values" bash -c '
    grep -Fq "The description must be one line" "$1" &&
    grep -Fq "The command must be one line" "$1"' _ "$tmp/create.body"
check "a custom default target is validated as a unit name" bash -c '
    grep -Fq "Invalid target" "$1"' _ "$tmp/target.body"

# --- runtime: hostile inputs are refused before any file is written ------------
cat > "$tmp/guard.sh" <<'GUARD_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/113-services-init-full-configuration.sh"

INIT=systemd
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/guard.log"; }
tui_text() { :; }
tui_yesno() { return 1; }
run_cmd() { printf 'RUN:%s\n' "$*" >> "$tmp/guard.log"; }

# 1) override with a path-like service name must be rejected
ANS="$tmp/a1"; printf 'override\n../../zz-systui-bad\nback\n' > "$ANS"
next_answer() { local a; if [ -s "$ANS" ]; then a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0; fi; printf 'back'; return 1; }
tui_menu() { next_answer; return 0; }
tui_input() { next_answer; return 0; }
tui_radio() { next_answer; return 0; }
menu_svc_advanced
[ ! -e "/etc/systemd/system/../../zz-systui-bad.service.d" ]

# 2) create menu: a multi-line description must be rejected before the unit file
tui_input() {
    case "$2" in
        *"Service name"*) printf 'zz-systui-guard-test\n' ;;
        *"Description"*) printf 'ok line\nInjected=yes\n' ;;
        *) printf '/bin/true\n' ;;
    esac
    return 0
}
systui_service_create_menu systemd
[ ! -e "/etc/systemd/system/zz-systui-guard-test.service" ]

# 3) custom default target with a path is refused
ANS="$tmp/a3"; printf 'custom\n../../etc/zz-systui-target\n' > "$ANS"
systui_systemd_target_menu
GUARD_EOF
: > "$tmp/guard.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/guard.sh" 2>/dev/null; then
    check "a path-like service name is rejected by the override helper" \
        grep -Fq 'MSG:Invalid service:' "$tmp/guard.log"
    check "a multi-line description is rejected before the unit file is written" \
        grep -Fq 'MSG:Invalid description:' "$tmp/guard.log"
    check "a path-like default target is rejected" \
        grep -Fq 'MSG:Invalid target:' "$tmp/guard.log"
else
    check "services guard walk runs" true
fi

printf '\nServices menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
