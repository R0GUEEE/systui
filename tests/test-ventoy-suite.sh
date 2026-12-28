#!/usr/bin/env bash
# Ventoy Suite integration: config, install/update, device operations, menus, CI wiring.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp
export SYSTUI_VS_CONF="$tmp/ventoy-suite.conf"
export SYSTUI_VS_RUN_LOG="$tmp/runs"

log() { :; }
warn() { :; }
tui_msg() { :; }
tui_text() { cat -- "$2" > "$tmp/last-text"; }
tui_yesno() { return "${YESNO_RC:-0}"; }
tui_input() { printf '%s\n' "${INPUT_RC:-$3}"; }
tui_hint_line() { :; }
tui_capture_menu() { local -n _c=$1; _c=${MENU_RC:-back}; }
tui_menu_no_tags() { printf '%s\n' "${MENU_RC:-back}"; }
tui_call_menu() { printf 'CALLED %s\n' "$1" >> "$tmp/runs"; }
pm_install() { printf 'PM %s\n' "$*" >> "$tmp/runs"; }
run_cmd() { printf 'RUN %s\n' "$*" >> "$tmp/runs"; }
: > "$SYSTUI_VS_RUN_LOG"

export -f log warn tui_msg tui_text tui_yesno tui_input tui_hint_line \
    tui_capture_menu tui_menu_no_tags tui_call_menu pm_install run_cmd

# shellcheck disable=SC1090
. "$ROOT/src/features/139-ventoy-suite.sh"

check() { # <name> <condition...>
    local name=$1; shift
    if "$@"; then printf 'ok - %s\n' "$name"
    else printf 'FAIL - %s\n' "$name" >&2; exit 1; fi
}

check 'config keys match expected defaults' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    [ "$(systui_vs_opt VENTOY_SUITE_HOME)" = /usr/local/share/ventoy-suite ]
    [ "$(systui_vs_opt VENTOY_RELEASE)" = auto ]
    [ "$(systui_vs_opt VENTOY_QEMU_RUNNER)" = mock ]
' _ "$ROOT"

check 'config set persists and rejects bad values' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    systui_vs_config_set VENTOY_RELEASE 1.1.19
    [ "$(systui_vs_opt VENTOY_RELEASE)" = 1.1.19 ]
    ! systui_vs_config_set VENTOY_PACK_EXAMPLES maybe
    ! systui_vs_config_set NO_SUCH_KEY x
    systui_vs_config_set VENTOY_PACK_EXAMPLES 1
    [ "$(systui_vs_opt VENTOY_PACK_EXAMPLES)" = 1 ]
' _ "$ROOT"

check 'install suite clones repo, installs prereqs and links binary' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    mkdir -p "$(systui_vs_opt VENTOY_SUITE_HOME)/bin"
    printf "#!/bin/sh\n" > "$(systui_vs_bin)"; chmod +x "$(systui_vs_bin)"
    systui_vs_install_suite
    grep -q "PM .*git curl tar python3 bash" "$SYSTUI_VS_RUN_LOG"
    grep -q "git clone .*R0GUEEE/ventoy-suite.git" "$SYSTUI_VS_RUN_LOG"
    grep -q "ventoy-suite --version" "$SYSTUI_VS_RUN_LOG"
' _ "$ROOT"

check 'device install builds gpt + secure flags' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    systui_vs_install_device /dev/sdb gpt yes
    grep -q -- "--release 1.1.19 --yes install /dev/sdb --gpt --secure" "$SYSTUI_VS_RUN_LOG"
' _ "$ROOT"

check 'device install builds mbr + no-secure flags' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    systui_vs_install_device /dev/sdc mbr no
    grep -q -- "--release 1.1.19 --yes install /dev/sdc --no-secure" "$SYSTUI_VS_RUN_LOG"
' _ "$ROOT"

check 'device install rejects non-/dev path' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    ! systui_vs_install_device sdb gpt yes
' _ "$ROOT"

check 'device update invokes Ventoy update' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    systui_vs_update_device /dev/sdb
    grep -q -- "--yes update /dev/sdb" "$SYSTUI_VS_RUN_LOG"
' _ "$ROOT"

check 'iso catalog and boot pack respect VENTOY_ROOT' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    systui_vs_config_set VENTOY_ROOT /mnt/ventoy
    systui_vs_iso_catalog
    systui_vs_pack_install
    grep -q -- "--root /mnt/ventoy iso catalog --apply" "$SYSTUI_VS_RUN_LOG"
    grep -q -- "--root /mnt/ventoy pack install --force --with-examples" "$SYSTUI_VS_RUN_LOG"
' _ "$ROOT"

check 'qemu smoke uses mock mode by default' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    systui_vs_qemu_smoke
    grep -q -- "--mock qemu all" "$SYSTUI_VS_RUN_LOG"
' _ "$ROOT"

check 'status text includes key fields' bash -c '
    . "$1/src/features/139-ventoy-suite.sh"
    out=$(systui_vs_status_text)
    printf "%s\n" "$out" | grep -q "suite installed"
    printf "%s\n" "$out" | grep -q "ventoy release  : 1.1.19"
' _ "$ROOT"

check 'System Configuration menu wires ventoy entry' bash -c '
    grep -q "ventoy .*Ventoy Suite" "$1/src/features/101-menu-consolidation.sh"
    grep -q "menu_ventoy_suite" "$1/src/features/101-menu-consolidation.sh"
' _ "$ROOT"

check 'CI modern_features includes 139-ventoy-suite.sh' bash -c '
    [ "$(grep -c "src/features/139-ventoy-suite.sh" "$1/.github/workflows/ci.yml")" -eq 2 ]
' _ "$ROOT"

check 'shellcheck warning clean' shellcheck -S warning -x "$ROOT/src/features/139-ventoy-suite.sh"
