#!/usr/bin/env bash
# Rootfs workbench smart desktop wiring: target-scoped detection, config-only
# session/display switching and autologin without touching host DM services.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp
export SYSTUI_LIBDIR="$ROOT"
export SYSTUI_TMP_ROOT="$tmp"
export SYSTUI_CONFIG_DIR="$tmp/etc"
export SYSTUI_LOGFILE="$tmp/systui.log"
mkdir -p "$SYSTUI_CONFIG_DIR" "$tmp/target/usr/bin" "$tmp/target/usr/sbin" \
    "$tmp/target/etc/systui" "$tmp/target/etc/lightdm/lightdm.conf.d" "$tmp/target/etc/gdm3"
: > "$SYSTUI_LOGFILE"

. "$ROOT/src/core/config.sh"
. "$ROOT/src/core/tui-widgets.sh"
. "$ROOT/src/core/common.sh"
. "$ROOT/src/core/loader.sh"
systui_load_features
detect_pm || true
detect_init || true
detect_distro || true

# Mock dialogs and host services after the feature stack loads.
log() { :; }
warn() { :; }
tui_msg() { :; }
tui_text() { cat -- "$2" > "$tmp/last-text"; }
tui_yesno() { return "${YESNO_RC:-1}"; }
tui_input() { printf '%s\n' "${INPUT_RC:-}"; }
tui_check() { printf 'xfce\n'; }
queue_next() { # <queue-file>
    local file="$1" line=''
    [ -f "$file" ] || { printf 'back\n'; return 0; }
    IFS= read -r line < "$file" || line='back'
    tail -n +2 "$file" > "$file.next" 2>/dev/null || : > "$file.next"
    mv -f "$file.next" "$file"
    printf '%s\n' "$line"
}
queue_set() { local name="$1"; shift; printf '%s\n' "$@" > "$tmp/$name-queue"; }
tui_radio() { queue_next "$tmp/radio-queue"; }
tui_menu() { queue_next "$tmp/menu-queue"; }
tui_menu_no_tags() { queue_next "$tmp/submenu-queue"; }
tui_capture_menu() { local -n _c=$1; _c=$(queue_next "$tmp/menu-queue"); }
svc() { printf '%s %s\n' "$1" "$2" >> "$tmp/svc"; }
: > "$tmp/svc"

check() { # <name> <condition...>
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"
    else printf 'FAIL - %s\n' "$name" >&2; exit 1; fi
}

check_wrapper() {
    declare -F _systui_base_rootfs_cfg_menu_smart_desktop >/dev/null
    declare -F rootfs_smart_desktop_menu >/dev/null
    declare -f rootfs_cfg_menu | grep -Fq 'rootfs_smart_desktop_menu'
    declare -f rootfs_cfg_menu | grep -Fq '_systui_base_rootfs_cfg_menu_smart_desktop'
}
check 'rootfs configuration menu wraps to smart desktop' check_wrapper

# Installed marker binaries and DM inside the target root only.
: > "$tmp/target/usr/bin/xfce4-session"; chmod +x "$tmp/target/usr/bin/xfce4-session"
: > "$tmp/target/usr/sbin/lightdm"; chmod +x "$tmp/target/usr/sbin/lightdm"

check_detection() {
    SYSTUI_DESKTOP_ROOT="$tmp/target"
    systui_desktop_installed xfce || return 1
    [ "$(systui_desktop_dm)" = lightdm ] || return 1
    [ "$(systui_desktop_smart_recommend)" = xfce ]
}
check 'desktop and DM detection are scoped to the target root' check_detection

check_switch() {
    queue_set submenu switch display back
    queue_set radio xfce x11
    queue_set menu desktop back
    rootfs_cfg_menu "$tmp/target"
    local conf="$tmp/target/etc/systui/desktop.conf"
    grep -Fxq 'SESSION="xfce4-session"' "$conf" || return 1
    grep -Fxq 'DISPLAY_SERVER=x11' "$conf" || return 1
    [ ! -s "$tmp/svc" ]
}
check 'rootfs smart desktop menu switches session and display config in target only' check_switch

check_report() {
    queue_set submenu status back
    rootfs_smart_desktop_menu "$tmp/target"
    grep -Fq 'SMART DESKTOP & DISPLAY PROFILE' "$tmp/last-text" || return 1
    grep -Fq 'Recommended env   : xfce' "$tmp/last-text" || return 1
    grep -Fq 'Live switching    : config-only' "$tmp/last-text"
}
check 'rootfs smart desktop status report targets the guest profile' check_report

check_autologin() {
    queue_set submenu autologin enable back
    INPUT_RC="guest"
    rootfs_smart_desktop_menu "$tmp/target"
    [ "$(systui_desktop_opt AUTOLOGIN_USER)" = guest ] || return 1
    grep -Fxq 'autologin-user=guest' \
        "$tmp/target/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf" || return 1
    [ ! -s "$tmp/svc" ]
}
check 'autologin menus apply to target root without host DM calls' check_autologin

check 'manifest loads smart desktop after the desktop utility and before ARG_MAX cleanup' bash -c '
    manifest="$1/src/features/.load-order"
    a=$(grep -nFx "136-desktop-environments.sh" "$manifest" | cut -d: -f1)
    b=$(grep -nFx "137-rootfs-smart-desktop.sh" "$manifest" | cut -d: -f1)
    c=$(grep -nFx "138-rootfs-ish-argmax-cleanup.sh" "$manifest" | cut -d: -f1)
    [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]
' _ "$ROOT"

printf 'rootfs smart desktop: all checks passed\n'
