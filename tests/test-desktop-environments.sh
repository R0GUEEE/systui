#!/usr/bin/env bash
# Desktop environment manager: catalogue, mapping, installation, display
# manager selection, session configuration and System Configuration wiring.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$*"; }

export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/build.log"
export SYSTUI_DESKTOP_ROOT="$tmp"
mkdir -p "$tmp/bin" "$tmp/etc/lightdm/lightdm.conf.d" "$tmp/etc/sddm.conf.d"
export PATH="$tmp/bin:$PATH"
: > "$SYSTUI_LOGFILE"
warn() { :; }
log() { :; }
tui_msg() { :; }
tui_yesno() { return 0; }
tui_text() { :; }
tui_radio() { printf 'xfce\n'; }
tui_check() { printf 'xfce\n'; }
tui_menu_no_tags() { printf 'back\n'; }
tui_call_menu() { :; }
tui_hint_line() { :; }
systui_refresh_cmd_status() { :; }

INSTALLED=()
svc() { printf 'SVC %s %s\n' "$1" "$2" >> "$tmp/svc"; }
pm_install() { printf 'PM %s\n' "$*" >> "$tmp/pm"; INSTALLED+=("$@"); }
local_pkg_map() { printf '%s\n' "$*"; }
parse_package_input() { local -n _arr=$2; read -ra _arr <<< "$1"; }

# shellcheck source=../src/features/136-desktop-environments.sh
. "$ROOT/src/features/136-desktop-environments.sh"

# Every environment has a valid 11-column row and a session for every family.
count=0
for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
    row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$tag" apt) || fail "missing row $tag"
    [ "$(printf '%s\n' "$row" | awk -F'|' '{print NF}')" -eq 11 ] || fail "bad columns $tag"
    count=$((count + 1))
done
[ "$count" -eq 11 ] || fail "expected 11 environments"
ok 'catalogue has 11 well-formed desktop environments'

for family in apt apk pacman dnf zypper xbps; do
    PM=$family
    for tag in gnome plasma xfce lxqt i3 sway; do
        pkgs=$(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$tag") || fail "$family/$tag unavailable"
        [ -n "${pkgs// }" ] || fail "$family/$tag empty packages"
    done
done
ok 'core environments map to packages on all 6 package-manager families'

PM=apt
[[ $(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" gnome) == *gnome-shell* ]] || fail 'gnome mapping'
[[ $(systui_desktop_packages_for "$SYSTUI_DESKTOP_UTILITY_CATALOG" audio) == *pipewire* ]] || fail 'audio mapping'
systui_desktop_available cinnamon || fail 'cinnamon should be offered for apt'
ok 'environment and utility package mappings'

# Install a desktop through the menu.
INIT=systemd
tui_check() { printf 'xfce\n'; }
tui_yesno() { return 1; }  # don't enable the display manager in this fixture
tui_capture_menu() { local -n _c=$1; _c=${MENU_CHOICE:-back}; MENU_CHOICE=back; }
MENU_CHOICE=install
menu_desktop_environments
grep -q 'xfce4-session' "$tmp/pm" || fail 'xfce packages not installed'
grep -q 'SESSION="xfce4-session"' "$tmp/etc/systui/desktop.conf" || fail 'session not configured'
ok 'installing a desktop maps packages and writes the session config'

# Display manager selection disables the others and enables the chosen one.
: > "$tmp/svc"
cat > "$tmp/bin/lightdm" <<'EOF'
#!/bin/sh
EOF
chmod 0755 "$tmp/bin/lightdm"
systui_desktop_set_dm lightdm
grep -q 'SVC enable lightdm' "$tmp/svc" || fail 'display manager not enabled'
grep -q 'SVC disable gdm3' "$tmp/svc" || fail 'other display manager not disabled'
rm -f "$tmp/bin/lightdm" "$tmp/etc/systui/desktop.conf"
ok 'display manager selection enables one and disables the rest'

# System Configuration menu wiring.
grep -Fq 'desktop      "Desktop environments' "$ROOT/src/features/101-menu-consolidation.sh" || fail 'menu entry missing'
grep -Fq 'menu_desktop_environments' "$ROOT/src/features/101-menu-consolidation.sh" || fail 'dispatch missing'
grep -Fqx '136-desktop-environments.sh' "$ROOT/src/features/.load-order" || fail 'manifest missing'
ok 'wired into System Configuration and the feature manifest'

printf 'desktop environments: all checks passed\n'
