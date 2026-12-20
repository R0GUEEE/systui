#!/usr/bin/env bash
# Bedrock strata integration: capability scan, the strata manager list + per-stratum
# manager menu, the install-target picker and the stratum multi-install helper
# all live in 091-bedrock-full-strata-integration.sh.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
F="$ROOT/src/features/091-bedrock-full-strata-integration.sh"
L="$ROOT/src/features/.load-order"

bash -n "$F"
grep -Fxq '091-bedrock-full-strata-integration.sh' "$L"
grep -Fq 'bedrock_systui_scan_capabilities()' "$F"
grep -Fq 'bedrock_systui_manager_rows_for()' "$F"
grep -Fq 'for pm in apt nala apk pacman dnf yum zypper xbps emerge opkg aptfast aptitude yay paru snap nix flatpak pip3 pip pipx npm yarn pnpm cargo go gem composer brew' "$F"
grep -Fq "nix) printf '/etc/nix/nix.conf" "$F"
grep -Fq 'bedrock_aok_compat_finalize()' "$F"
# 102 owns the Package Configuration front door: the old host+Bedrock front
# door and its menu_packages override are gone.
! grep -Fq 'bedrock_systui_integrated_packages_menu' "$F"
! grep -q '^menu_packages()' "$F"
! grep -Fq '_systui_packages_before_bedrock_full_integration' "$F"

# the strata menus and the install-target surface moved here from 097
grep -Fq 'bedrock_systui_package_managers_menu()' "$F"
grep -Fq 'bedrock_systui_manager_menu()' "$F"
grep -Fq 'systui_bedrock_install_target_menu()' "$F"
grep -Fq 'systui_bedrock_stratum_multi_pm_install()' "$F"
grep -Fq 'continue' "$F"
! grep -Fxq '097-runtime-menu-cleanup.sh' "$L"

# Unusable/unknown strata must not be offered as install targets.
bash -c '
set -e
systui_bedrock_install_active() { return 0; }
systui_bedrock_install_strata() { printf "%s\n" good bad; }
systui_bedrock_stratum_pm() { [ "$1" = good ] && echo apt; }
tui_radio() {
    printf "%s\n" "$@" | grep -q "stratum:good"
    if printf "%s\n" "$@" | grep -q "stratum:bad"; then return 7; fi
    echo host
}
source "$1"
[ "$(systui_bedrock_install_target_menu demo)" = host ]
' _ "$F"

# Helpers swept as dead in 1.11.2 must not come back.
for dead in bedrock_stratum_pm_edit_config bedrock_aok_compat_summary \
            bedrock_aok_catalog_arch_note bedrock_aok_oci_sources_edit bedrock_systui_quote; do
    ! grep -rq "^${dead}()" "$ROOT/src/features" || { echo "dead helper is back: $dead" >&2; exit 1; }
done

# 093 keeps the wrappers and package naming, but no second target picker.
G="$ROOT/src/features/093-bedrock-global-install-targets.sh"
bash -n "$G"
! grep -q '^systui_bedrock_install_target_menu()' "$G"
grep -q 'systui_bedrock_install_target_menu' "$G"

printf 'ok - Bedrock strata capabilities integrate into package/config menus\n'
