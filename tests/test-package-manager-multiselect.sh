#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
NAME="020-package-manager-multiselect.sh"
FILE="$ROOT/src/features/$NAME"
LOAD="$ROOT/src/features/.load-order"

fail=0
check() {
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"; else printf 'not ok - %s\n' "$name" >&2; fail=$((fail + 1)); fi
}

check "feature is present exactly once" bash -c '[ "$(grep -Fxc "$2" "$1")" = 1 ]' _ "$LOAD" "$NAME"
check "package manager menu exposes multi install" grep -Fq 'Install package managers (SPACE to select)' \
    "$ROOT/src/features/101-menu-consolidation.sh"
check "install checklist catalogue includes the native managers" bash -c '
    for row in "apt|apt-get|APT" "pacman|pacman|pacman" "dnf|dnf|DNF" "yum|yum|YUM" \
               "zypper|zypper|zypper" "apk|apk|apk" "xbps|xbps-install|XBPS" "emerge|emerge|Portage/emerge"; do
        grep -Fq "$row" "$1" || exit 1
    done' _ "$FILE"
check "native managers are skipped by the uninstall checklist" grep -Fq 'sysconfig_pm_multi_native "$tag" && continue' "$FILE"
check "package manager menu exposes multi uninstall" grep -Fq 'Uninstall package managers (SPACE to select)' \
    "$ROOT/src/features/101-menu-consolidation.sh"
check "multi install uses checklist" grep -Fq 'tui_check "Install package managers"' "$FILE"
check "selected native packages install in one batch" grep -Fq 'pm_install "${dedup[@]}"' "$FILE"
check "pnpm and yarn share one npm command" grep -Fq 'npm install -g "${npm_globals[@]}"' "$FILE"
check "already installed managers are skipped" grep -Fq 'command -v "$cmd" >/dev/null 2>&1 && continue 2' "$FILE"
check "single package-manager menu wires the multi install"     grep -Fq 'install) sysconfig_pm_multi_install' "$ROOT/src/features/101-menu-consolidation.sh"
check "single package-manager menu wires the multi uninstall"     grep -Fq 'uninstall) sysconfig_pm_multi_uninstall' "$ROOT/src/features/101-menu-consolidation.sh"
! grep -Fq '_systui_single_menu_package_managers' "$FILE"
check "package recovery layer remains before manager multiselect" bash -c '
    a=$(grep -n -- "-package-install-recovery.sh$" "$1" | head -n1 | cut -d: -f1)
    b=$(grep -nFx "$2" "$1" | cut -d: -f1)
    [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
' _ "$LOAD" "$NAME"
check "final safety cleanup remains after manager multiselect" bash -c '
    b=$(grep -nFx "$2" "$1" | cut -d: -f1)
    z=$(grep -n -- "-rootfs-ish-argmax-cleanup.sh$" "$1" | tail -n1 | cut -d: -f1)
    [ -n "$b" ] && [ -n "$z" ] && [ "$b" -lt "$z" ]
' _ "$LOAD" "$NAME"
check "feature passes bash syntax" bash -n "$FILE"

[ "$fail" -eq 0 ]
