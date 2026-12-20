#!/usr/bin/env bash
# Configuration > Packages > Package managers.
#
# The menu used to be stacked: three nested menus all titled "Package Managers"
# (install/uninstall wrapper -> consolidation wrapper -> zypper wrapper -> the
# flat list of managers). This guards the single menu, and that every package
# manager's "config" option opens its own space-to-select configuration
# checklist with several manager-specific options.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT
FEATURES="$ROOT/src/features"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp

fail=0
check() {
    local desc="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$desc"
    else printf 'not ok - %s\n' "$desc" >&2; fail=$((fail + 1)); fi
}

# --- static structure --------------------------------------------------------
defs=$(grep -l '^menu_package_managers() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')
check "exactly one menu_package_managers definition" test "$defs" = 1
check "menu_package_managers lives in the menu-consolidation module" \
    grep -q '^menu_package_managers() {' "$FEATURES/101-menu-consolidation.sh"
check "no nested package-manager wrapper aliases remain" \
    bash -c '! grep -REq "_systui_single_menu_package_managers|_systui_package_managers_before_" "$1"' _ "$FEATURES"
check "the catalogue helper defines the manager rows" \
    grep -q '^systui_pm_catalogue()' "$FEATURES/006-sysconfig.sh"
check "the per-manager opener exists" \
    grep -q '^systui_pm_open()' "$FEATURES/006-sysconfig.sh"

# --- walk the menu: one level, every manager listed --------------------------
mkdir -p "$tmp/home" "$tmp/systui" "$tmp/bin"
for c in flatpak snap; do
    printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/$c"
    chmod +x "$tmp/bin/$c"
done

cat > "$tmp/walk.sh" <<'EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/020-package-manager-multiselect.sh"
. "$ROOT/src/features/101-menu-consolidation.sh"
bedrock_systui_is_installed() { return 1; }
tui_hint_line() { printf '[hint]'; }
menu_args="$tmp/menu.args"
tui_menu_no_tags() {
    local title="$1"; shift 2
    printf '%s\n' "$title" > "$tmp/menu.title"
    printf '%s\n' "$@" > "$menu_args"
    printf 'back'
}
menu_package_managers
EOF

if PATH="$tmp/bin:$PATH" \
    SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/systui.log" \
    HOME="$tmp/home" DIALOG=true TERM=xterm bash "$tmp/walk.sh"; then
    check "the Package Managers menu opens once" \
        grep -Fxq 'Package Managers' "$tmp/menu.title"
    check "the menu offers install and uninstall checklists" bash -c '
        grep -Fxq install "$1" && grep -Fxq uninstall "$1"' _ "$tmp/menu.args"
    check "every catalogue manager is a top-level entry" bash -c '
        while IFS="|" read -r tag _; do
            [ -n "$tag" ] || continue
            grep -Fxq "$tag" "$1" || { echo "missing $tag" >&2; exit 1; }
        done <<EOF2
$(. "$ROOT/src/core/config.sh" >/dev/null 2>&1; . "$ROOT/src/core/common.sh" >/dev/null 2>&1; . "$ROOT/src/features/006-sysconfig.sh"; systui_pm_catalogue)
EOF2' _ "$tmp/menu.args"
    check "the old nested entries are gone" bash -c '
        ! grep -Fxq native "$1" && ! grep -Fxq existing "$1" && ! grep -Fxq single "$1"' _ "$tmp/menu.args"
else
    printf 'not ok - Package Managers menu did not open\n' >&2
    fail=$((fail + 1))
fi

# --- every manager resolves to a space-to-select checklist --------------------
cat > "$tmp/checklists.sh" <<'EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
tui_msg() { :; }
tui_text() { :; }
tui_yesno() { return 1; }
tui_input() { printf '%s\n' "${3:-}"; }
log="$tmp/check.log"
tui_check() {
    local title="$1" text="$2"; shift 2
    printf '%s\t%s\t%s\n' "$title" "$text" "$#" > "$log"
    return 1
}
bad=0
while IFS='|' read -r tag label cmd; do
    [ -n "$tag" ] || continue
    : > "$log"
    pm_advanced_menu "$tag" >/dev/null 2>&1 || true
    if [ ! -s "$log" ]; then
        printf 'no checklist for %s\n' "$tag" >&2; bad=$((bad + 1)); continue
    fi
    IFS=$'\t' read -r title text n < "$log"
    if [ $((n % 3)) -ne 0 ] || [ "$n" -lt 12 ]; then
        printf '%s checklist has %s option arguments\n' "$tag" "$n" >&2; bad=$((bad + 1)); continue
    fi
    case "$text" in *SPACE*) ;; *) printf '%s checklist text does not mention SPACE: %s\n' "$tag" "$text" >&2; bad=$((bad + 1));; esac
done <<EOF2
$(systui_pm_catalogue)
EOF2
exit "$bad"
EOF

if PATH="$tmp/bin:$PATH" \
    SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/systui.log" \
    HOME="$tmp/home" DIALOG=true TERM=xterm bash "$tmp/checklists.sh"; then
    check "every manager's config option opens a space-to-select checklist" true
else
    check "every manager's config option opens a space-to-select checklist" false
fi

# --- per-manager menus route config to the checklist -------------------------
check "manager menus have no duplicate advanced/tune config entries" bash -c '
    ! grep -q "advanced \"Advanced settings (SPACE to select)\"" "$1" &&
    ! grep -q "tune \"Performance/download tuning\"" "$1" &&
    ! grep -q "tune \"Configuration and performance tuning\"" "$1"' _ "$FEATURES/006-sysconfig.sh"
cat > "$tmp/wiring.sh" <<'EOF'
set -e
f="$ROOT/src/features/006-sysconfig.sh"
z="$ROOT/src/features/115-zypper-full-package-functionality.sh"
grep -Fq 'config) pm_advanced_menu "$id"' "$f"
grep -Fq 'config) pm_advanced_menu "$PM"' "$f"
grep -Fq 'config) pm_advanced_menu flatpak' "$f"
grep -Fq 'config) pm_advanced_menu snap' "$f"
grep -Fq 'config) pm_advanced_menu apt' "$f"
grep -Fq 'config) pm_advanced_menu aptfast' "$f"
grep -Fq 'config) pm_advanced_menu nala' "$f"
grep -Fq 'config) pm_advanced_menu zypper' "$z"
EOF
check "native, cli, apt, apt-fast, nala, flatpak, snap and zypper menus call the checklist" \
    env ROOT="$ROOT" bash "$tmp/wiring.sh"

cat > "$tmp/checklists-defined.sh" <<'EOF'
set -e
f="$ROOT/src/features/006-sysconfig.sh"
for fn in pm_adv_apt pm_adv_aptitude pm_adv_aptfast pm_adv_nala pm_adv_pacman pm_adv_yay pm_adv_paru \
          pm_adv_dnf pm_adv_zypper pm_adv_apk pm_adv_xbps pm_adv_emerge pm_adv_flatpak pm_adv_snap \
          pm_adv_nix pm_adv_brew pm_adv_lang; do
    grep -q "^${fn}()" "$f" || { echo "missing $fn" >&2; exit 1; }
done
EOF
check "every package manager has its own configuration checklist function" \
    env ROOT="$ROOT" bash "$tmp/checklists-defined.sh"

# --- the install checklist covers every manager the menu lists ---------------
cat > "$tmp/catalogue.sh" <<'EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/020-package-manager-multiselect.sh"
systui_pm_catalogue | cut -d'|' -f1 | sort -u > "$tmp/menu.tags"
sysconfig_pm_multi_catalogue | cut -d'|' -f1 | sort -u > "$tmp/install.tags"
diff -u "$tmp/menu.tags" "$tmp/install.tags"
EOF
check "the install checklist lists every manager the menu offers" \
    env ROOT="$ROOT" tmp="$tmp" bash "$tmp/catalogue.sh"

printf '\nPackage manager menus: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
