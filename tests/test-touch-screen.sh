#!/usr/bin/env bash
# Touch screen capabilities: package catalogue, device detection, persistent
# Xorg/udev configuration, calibration validation and menu dispatch.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
FEATURE="$ROOT/src/features/139-touch-screen.sh"

pass=0
fail=0
check() {
    local desc="$1"; shift
    if "$@"; then printf 'ok: %s\n' "$desc"; pass=$((pass + 1)); else printf 'not ok: %s\n' "$desc" >&2; fail=$((fail + 1)); fi
}
contains() { grep -Fq -- "$2" "$1"; }
contains_text() { printf '%s\n' "$1" | grep -Fq -- "$2"; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export SYSTUI_TOUCH_ROOT="$tmp/root"
export SYSTUI_TOUCH_CONF="$tmp/etc/systui/touch.conf"
export SYSTUI_TMP="$tmp"
: > "$tmp/runs"

log() { :; }
warn() { :; }
tui_msg() { printf 'msg %s\n' "$*" >> "$tmp/runs"; }
tui_text() { :; }
tui_yesno() { return "${YESNO_RC:-0}"; }
tui_input() { printf '%s\n' "${INPUT_RC:-}"; }
tui_hint_line() { :; }
tui_capture_menu() { local -n _c=$1; _c=$(queue_next); }
queue_next() {
    local line
    line=$(head -1 "$tmp/menu-queue" 2>/dev/null || true)
    if [ -n "$line" ]; then
        tail -n +2 "$tmp/menu-queue" > "$tmp/menu-queue.next"
        mv -f "$tmp/menu-queue.next" "$tmp/menu-queue"
    fi
    printf '%s\n' "$line"
}
queue_set() { printf '%s\n' "$@" > "$tmp/menu-queue"; }
run_cmd() { printf 'run %s :: %s\n' "$1" "${*:2}" >> "$tmp/runs"; shift; "$@"; }
pm_install() { printf 'pm_install %s\n' "$*" >> "$tmp/runs"; }
pm_remove() { printf 'pm_remove %s\n' "$*" >> "$tmp/runs"; }
svc() { printf 'svc %s %s\n' "$1" "$2" >> "$tmp/runs"; }
systemctl() { return 0; }
export BASH_ENV="$FEATURE"
export -f log warn tui_msg tui_text tui_yesno tui_input tui_hint_line \
    tui_capture_menu queue_next queue_set run_cmd pm_install pm_remove svc systemctl

# shellcheck disable=SC1090
. "$FEATURE"

# --- wiring ------------------------------------------------------------------
check "feature passes bash syntax" bash -n "$FEATURE"
check "feature is in the load order" contains "$ROOT/src/features/.load-order" '139-touch-screen.sh'
check "ARG_MAX cleanup still loads last" bash -c '
    z=$(grep -vE "^[[:space:]]*(#|$)" "$1" | tail -n1)
    case "$z" in *rootfs-ish-argmax-cleanup.sh) exit 0 ;; *) exit 1 ;; esac' _ "$ROOT/src/features/.load-order"
check "touch is not in the System Configuration menu" bash -c '
    ! grep -Fq "menu_touch_screen" "$1"' _ "$ROOT/src/features/101-menu-consolidation.sh"
check "touch menu module is still defined" bash -c '
    declare -F menu_touch_screen >/dev/null 2>&1'
check "desktop utility catalog includes touch" contains "$ROOT/src/features/136-desktop-environments.sh" 'touch|Touch screen'
check "CI checks the touch feature" contains "$ROOT/.github/workflows/ci.yml" '139-touch-screen.sh'

# --- package catalogue -------------------------------------------------------
for fam in apt apk pacman dnf zypper xbps; do
    check "touch bundle catalogue resolves for $fam" bash -c '
        . "$1"
        PM="$2"
        for tag in core x11 wayland calibrator gestures; do
            systui_touch_pkgs_of "$tag" pkgs || true
            [ "$tag" != gestures ] || [ "$PM" != xbps ] || { [ -z "$pkgs" ] || [ "$pkgs" = "*" ]; continue; }
            [ -n "$pkgs" ] && [ "$pkgs" != "*" ] || { echo "missing $tag for $PM"; exit 1; }
        done
    ' _ "$FEATURE" "$fam"
done

check "X11 bundle uses libinput on APT" bash -c '
    . "$1"; PM=apt; systui_touch_pkgs_of x11 pkgs
    case "$pkgs" in *xserver-xorg-input-libinput*) exit 0 ;; *) exit 1 ;; esac' _ "$FEATURE"
check "X11 bundle uses xf86-input-libinput on APK" bash -c '
    . "$1"; PM=apk; systui_touch_pkgs_of x11 pkgs
    case "$pkgs" in *xf86-input-libinput*) exit 0 ;; *) exit 1 ;; esac' _ "$FEATURE"
check "gestures bundle uses touchegg" bash -c '
    . "$1"; PM=apt; systui_touch_pkgs_of gestures pkgs
    case "$pkgs" in *touchegg*) exit 0 ;; *) exit 1 ;; esac' _ "$FEATURE"

# --- installation ------------------------------------------------------------
: > "$tmp/runs"
PM=apt systui_touch_install_bundle core
check "install splits native packages into separate argv" \
    grep -Fxq 'pm_install libinput-tools evtest xinput' "$tmp/runs"
check "install writes Xorg and udev configuration" \
    test -f "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/30-systui-touch.conf"

xorg=$(cat "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/30-systui-touch.conf")
check "Xorg drop-in matches touchscreens" contains_text "$xorg" 'MatchIsTouchscreen "on"'
check "Xorg drop-in uses libinput" contains_text "$xorg" 'Driver "libinput"'
check "Xorg drop-in configures touchpads" contains_text "$xorg" 'MatchIsTouchpad "on"'
check "Xorg drop-in is managed" contains_text "$xorg" 'Managed by systui'

# --- configuration -----------------------------------------------------------
check "defaults load when no config exists" bash -c '
    [ "$(systui_touch_opt TAPPING 1)" = 1 ] && [ -z "$(systui_touch_opt CALIBRATION_MATRIX)" ]'
check "valid 6-number calibration matrix accepted" systui_touch_valid_matrix '1 0 0 0 1 0'
check "valid comma-separated 9-number matrix accepted" systui_touch_valid_matrix '1,0,0,0,1,0,0,0,1'
check "short matrix rejected" bash -c '! systui_touch_valid_matrix "1 0 0"'
check "non-numeric matrix rejected" bash -c '! systui_touch_valid_matrix "1 0 0 0 1 ; rm -rf /"'

systui_touch_set_opt TAPPING off
check "setting TAPPING persists" bash -c '[ "$(systui_touch_opt TAPPING 1)" = off ]'
xorg=$(cat "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/30-systui-touch.conf")
check "TAPPING off reaches Xorg" contains_text "$xorg" 'Option "Tapping" "off"'
xorg_file="$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/30-systui-touch.conf"
check "TAPPING off reaches touchpad class" bash -c '
    n=$(grep -Fc "Option \"Tapping\" \"off\"" "$1"); [ "$n" = 2 ]' _ "$xorg_file"

systui_touch_set_opt CALIBRATION_MATRIX '1 0 0 0 1 0'
udev="$SYSTUI_TOUCH_ROOT/etc/udev/rules.d/99-systui-touch.rules"
check "calibration matrix writes udev rule" test -f "$udev"
check "udev rule targets touchscreens" contains "$udev" 'ENV{ID_INPUT_TOUCHSCREEN}=="1"'
check "udev rule sets LIBINPUT_CALIBRATION_MATRIX" contains "$udev" 'ENV{LIBINPUT_CALIBRATION_MATRIX}="1 0 0 0 1 0"'
xorg=$(cat "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/30-systui-touch.conf")
check "calibration matrix reaches Xorg" contains_text "$xorg" 'Option "CalibrationMatrix" "1 0 0 0 1 0"'

systui_touch_set_opt CALIBRATION_MATRIX ''
check "clearing matrix removes the udev rule" test ! -e "$udev"

systui_touch_remove_config
check "uninstall removes managed Xorg drop-in" test ! -e "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/30-systui-touch.conf"

# Foreign drop-ins must survive uninstall.
mkdir -p "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d"
printf 'Section "InputClass"\nEndSection\n' > "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/99-custom.conf"
systui_touch_apply_config
systui_touch_remove_config
check "uninstall preserves foreign Xorg drop-ins" test -f "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/99-custom.conf"

# --- device detection --------------------------------------------------------
cat > "$tmp/input-devices" <<'EOF'
I: Bus=0003 Vendor=1234 Product=5678 Version=0110
N: Name="ACME Multi-Touch Panel"
P: Phys=usb-0000:00:14.0-2/input0
B: ABS=273800000000003
H: Handlers=mouse0 event4
EOF
# /proc/bus/input/devices on this host is read directly by the feature; verify
# the parser using a redirected copy of the procfs file through a subshell.
check "procfs parser recognizes touch names" bash -c '
    . "$1"
    SYSTUI_TOUCH_INPUT_DEVICES="$2" systui_touch_devices | grep -Fq "ACME Multi-Touch Panel"
' _ "$FEATURE" "$tmp/input-devices"

# --- gestures ----------------------------------------------------------------
: > "$tmp/runs"
PM=apt systui_touch_gestures_enable
check "gestures installs touchegg" grep -q 'pm_install touchegg' "$tmp/runs"
check "gestures enables the daemon" grep -q 'svc enable touchegg' "$tmp/runs"
: > "$tmp/runs"
systui_touch_gestures_disable
check "gestures disable stops the daemon" grep -q 'svc disable touchegg' "$tmp/runs"

# --- report ------------------------------------------------------------------
report=$(PM=apt systui_touch_report)
check "report names the feature" contains_text "$report" 'systui — Touch screen capabilities'
check "report lists bundles" contains_text "$report" 'calibrator'
check "report lists configuration path" contains_text "$report" 'systui-touch.conf'

# --- menus -------------------------------------------------------------------
check "main menu has status, install, configure, calibrate, gestures, uninstall" bash -c '
    body=$(sed -n "/^menu_touch_screen()/,/^}/p" "$1")
    for tag in status install configure calibrate gestures uninstall back; do
        grep -Eq "(${tag}\|''|${tag}\))" <<<"$body" || { echo "missing $tag"; exit 1; }
    done' _ "$FEATURE"

queue_set back
menu_touch_screen
check "main menu returns cleanly on back" test "$?" -eq 0

queue_set back
menu_touch_install
check "install menu returns cleanly on back" test "$?" -eq 0

queue_set apply back
menu_touch_configure
check "configure menu writes configuration" \
    test -f "$SYSTUI_TOUCH_ROOT/etc/X11/xorg.conf.d/30-systui-touch.conf"

queue_set back
menu_touch_gestures
check "gestures menu returns cleanly on back" test "$?" -eq 0

printf '\nTouch screen capabilities: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
