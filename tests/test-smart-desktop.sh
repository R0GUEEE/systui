#!/usr/bin/env bash
# Smart desktop and display switching: detection, option persistence,
# X11/Wayland mode application, session-to-DM matching and configuration menus.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp

export SYSTUI_LIBDIR="$ROOT"
export SYSTUI_TMP="$tmp"
export SYSTUI_LOGFILE="$tmp/systui.log"
export SYSTUI_DESKTOP_ROOT="$tmp/root"
mkdir -p "$tmp/bin" "$tmp/root/bin" "$tmp/root/usr/bin" "$tmp/root/etc/systui" "$tmp/root/etc/sddm.conf.d" "$tmp/root/etc/gdm3"
export PATH="$tmp/bin:$PATH"
: > "$SYSTUI_LOGFILE"

log() { :; }
warn() { :; }
tui_msg() { :; }
tui_text() { :; }
tui_yesno() { return "${YESNO_RC:-1}"; }
tui_radio() { printf '%s\n' "${RADIO_RC:-back}"; }
tui_input() { printf '%s\n' "${INPUT_RC:-}"; }
tui_check() { printf 'xfce\n'; }
tui_menu_no_tags() { printf '%s\n' "${MENU_RC:-back}"; }
tui_capture_menu() { local -n _c=$1; _c=${MENU_RC:-back}; }
tui_call_menu() { :; }
tui_hint_line() { :; }
systui_refresh_cmd_status() { :; }
svc() { printf '%s %s\n' "$1" "$2" >> "$tmp/svc"; }
pm_install() { printf '%s\n' "$*" >> "$tmp/pm"; }
pm_remove() {
    printf '%s\n' "$*" >> "$tmp/pm-remove"
    case " $* " in *" xfce4-session "*) rm -f "$SYSTUI_DESKTOP_ROOT/usr/bin/xfce4-session" ;; esac
}
unset SYSTUI_DESKTOP_ALLOW_DM_SWITCH
local_pkg_map() { printf '%s\n' "$*"; }
parse_package_input() { local -n _arr=$2; read -ra _arr <<< "$1"; }
export -f log warn tui_msg tui_text tui_yesno tui_radio tui_input tui_check tui_menu_no_tags \
    tui_capture_menu tui_call_menu tui_hint_line systui_refresh_cmd_status svc \
    pm_install pm_remove local_pkg_map parse_package_input

# shellcheck source=../src/features/136-desktop-environments.sh
. "$ROOT/src/features/136-desktop-environments.sh"

check() { # <name> <condition...>
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"
    else printf 'FAIL - %s\n' "$name" >&2; exit 1; fi
}

check 'session types and display manager affinities are classified' bash -c '
    . "$1"
    [ "$(systui_desktop_session_type sway)" = wayland ]
    [ "$(systui_desktop_session_type cosmic)" = wayland ]
    [ "$(systui_desktop_session_type gnome)" = both ]
    [ "$(systui_desktop_session_type plasma)" = both ]
    [ "$(systui_desktop_session_type xfce)" = x11 ]
    [ "$(systui_desktop_default_dm gnome)" = gdm ]
    [ "$(systui_desktop_default_dm plasma)" = sddm ]
    [ "$(systui_desktop_default_dm xfce)" = lightdm ]
    [ "$(systui_desktop_default_dm sway)" = none ]
' _ "$ROOT/src/features/136-desktop-environments.sh"

check 'smart options persist and survive session reconfiguration' bash -c '
    . "$1"
    systui_desktop_set_opt DISPLAY_SERVER x11
    systui_desktop_set_opt XORG_DRIVER modesetting
    systui_desktop_set_opt AUTO_DM 1
    systui_desktop_set_opt CUSTOM_FLAG keep-me
    systui_desktop_configure_session xfce
    grep -Fxq "SESSION=\"xfce4-session\"" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "DISPLAY_SERVER=x11" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "XORG_DRIVER=modesetting" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "AUTO_DM=1" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "CUSTOM_FLAG=keep-me" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
' _ "$ROOT/src/features/136-desktop-environments.sh"

check 'GPU driver and Wayland policy honor overrides and fallbacks' bash -c '
    . "$1"
    [ "$(systui_desktop_gpu_driver)" = modesetting ] || exit 1
    export SYSTUI_DESKTOP_XORG_DRIVER=amdgpu
    [ "$(systui_desktop_gpu_driver)" = amdgpu ] || exit 1
    unset SYSTUI_DESKTOP_XORG_DRIVER
    [ "$(systui_desktop_wayland_mode)" = off ] || exit 1
    systui_desktop_set_opt WAYLAND on
    [ "$(systui_desktop_wayland_mode)" = on ]
' _ "$ROOT/src/features/136-desktop-environments.sh"

# Fixture with installed environments and a display manager.
for bin in xfce4-session gnome-shell sway lightdm; do
    : > "$tmp/bin/$bin"; chmod +x "$tmp/bin/$bin"
    cp -a "$tmp/bin/$bin" "$tmp/root/usr/bin/$bin"
done

check 'smart recommendation matches installed DM and Wayland policy' bash -c '
    . "$1"
    systui_desktop_set_opt WAYLAND off
    [ "$(systui_desktop_smart_recommend)" = xfce ] || exit 1
    systui_desktop_set_opt WAYLAND on
    [ "$(systui_desktop_smart_recommend)" = sway ]
' _ "$ROOT/src/features/136-desktop-environments.sh"

check 'X11 display mode writes Xorg driver and disables GDM Wayland' bash -c '
    . "$1"
    out=$(systui_desktop_smart_display_mode x11)
    [ "$out" = x11 ] || exit 1
    grep -Fxq "DISPLAY_SERVER=x11" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "XORG_DRIVER=fbdev" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fq "Driver \"fbdev\"" "$SYSTUI_DESKTOP_ROOT/etc/X11/xorg.conf.d/10-systui.conf"
    grep -Fxq "WaylandEnable=false" "$SYSTUI_DESKTOP_ROOT/etc/gdm3/custom.conf"
' _ "$ROOT/src/features/136-desktop-environments.sh"

check 'Wayland display mode enables GDM Wayland and creates a conditional Sway wrapper' bash -c '
    . "$1"
    out=$(systui_desktop_smart_display_mode wayland)
    [ "$out" = wayland ] || exit 1
    grep -Fxq "DISPLAY_SERVER=wayland" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "WaylandEnable=true" "$SYSTUI_DESKTOP_ROOT/etc/gdm3/custom.conf"
    grep -Fq "sway --unsupported-gpu" "$SYSTUI_DESKTOP_ROOT/usr/local/bin/systui-sway"
' _ "$ROOT/src/features/136-desktop-environments.sh"

check 'SDDM session dropin records mode-specific default session' bash -c '
    . "$1"
    systui_desktop_write_sddm_session wayland plasma
    grep -Fxq "Session=plasma" "$SYSTUI_DESKTOP_ROOT/etc/sddm.conf.d/10-systui-session.conf"
    grep -Fxq "[Wayland]" "$SYSTUI_DESKTOP_ROOT/etc/sddm.conf.d/10-systui-session.conf"
' _ "$ROOT/src/features/136-desktop-environments.sh"

check 'smart switch matches session, display mode and display manager' bash -c '
    . "$1"
    systui_desktop_set_dm() { printf "%s\n" "$1" >> "$2/dm-switch"; }
    export SYSTUI_DESKTOP_ALLOW_DM_SWITCH=1
    : > "$SYSTUI_DESKTOP_ROOT/dm-switch"
    systui_desktop_smart_switch xfce auto
    grep -Fxq "DISPLAY_SERVER=x11" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "SESSION=\"xfce4-session\"" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "lightdm" "$SYSTUI_DESKTOP_ROOT/dm-switch"
    systui_desktop_smart_switch sway auto
    grep -Fxq "DISPLAY_SERVER=wayland" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    grep -Fxq "SESSION=\"sway\"" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
' _ "$ROOT/src/features/136-desktop-environments.sh"

check 'smart report includes profile, recommended session and capabilities' bash -c '
    . "$1"
    systui_desktop_smart_report "$2/report"
    grep -Fq "SMART DESKTOP & DISPLAY PROFILE" "$2/report"
    grep -Fq "Recommended env" "$2/report"
    grep -Fq "ENVIRONMENT CAPABILITIES" "$2/report"
' _ "$ROOT/src/features/136-desktop-environments.sh" "$tmp"

check 'desktop menu exposes smart switching and configuration options' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    grep -Fq "smart        \"Smart desktop switch" "$1/src/features/136-desktop-environments.sh"
    declare -F menu_desktop_smart >/dev/null
    declare -F menu_desktop_smart_settings >/dev/null
    body=$(sed -n "/^menu_desktop_smart_settings()/,/^}/p" "$1/src/features/136-desktop-environments.sh")
    for tag in autodm liverestart wayland xorgdriver; do
        grep -Fq "$tag" <<< "$body" || exit 1
    done
' _ "$ROOT"

check 'smart settings menu persists Wayland policy through mocked dialog' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    tags="$SYSTUI_TMP/settings-tags"
    printf "wayland\nback\n" > "$tags"
    tui_menu_no_tags() { local t; IFS= read -r t < "$tags"; tail -n +2 "$tags" > "$tags.n"; mv -f "$tags.n" "$tags"; printf "%s\n" "$t"; }
    tui_radio() { printf "on\n"; }
    menu_desktop_smart_settings
    grep -Fxq "WAYLAND=on" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
' _ "$ROOT"

check 'smart desktop menu applies display mode through mocked dialog' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    tags="$SYSTUI_TMP/smart-tags"
    printf "display\nback\n" > "$tags"
    tui_menu_no_tags() { local t; IFS= read -r t < "$tags"; tail -n +2 "$tags" > "$tags.n"; mv -f "$tags.n" "$tags"; printf "%s\n" "$t"; }
    tui_radio() { printf "x11\n"; }
    menu_desktop_smart
    grep -Fxq "DISPLAY_SERVER=x11" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
' _ "$ROOT"

check 'autologin validates usernames and session identifiers' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    systui_desktop_valid_username dillin
    systui_desktop_valid_username _svc-user
    ! systui_desktop_valid_username "root;echo pwned"
    ! systui_desktop_valid_username "Upper"
    systui_desktop_valid_session xfce4-session
    ! systui_desktop_valid_session "xfce;rm -rf /"
' _ "$ROOT"

check 'autologin writes LightDM and SDDM dropins and rejects GDM' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    systui_desktop_write_autologin dillin xfce4-session
    grep -Fxq "autologin-user=dillin" "$SYSTUI_DESKTOP_ROOT/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf"
    grep -Fxq "autologin-user-timeout=0" "$SYSTUI_DESKTOP_ROOT/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf"
    [ "$(systui_desktop_opt AUTOLOGIN_USER)" = dillin ] || exit 1
    systui_desktop_dm() { printf "sddm (enabled)\n"; }
    systui_desktop_write_autologin dillin plasma
    grep -Fxq "User=dillin" "$SYSTUI_DESKTOP_ROOT/etc/sddm.conf.d/99-systui-autologin.conf"
    grep -Fxq "Session=plasma" "$SYSTUI_DESKTOP_ROOT/etc/sddm.conf.d/99-systui-autologin.conf"
    systui_desktop_dm() { printf "gdm (enabled)\n"; }
    ! systui_desktop_write_autologin dillin gnome
' _ "$ROOT"

check 'clearing autologin removes managed dropins and config keys' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    systui_desktop_write_autologin dillin xfce4-session
    systui_desktop_clear_autologin
    [ ! -e "$SYSTUI_DESKTOP_ROOT/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf" ]
    [ ! -e "$SYSTUI_DESKTOP_ROOT/etc/sddm.conf.d/99-systui-autologin.conf" ]
    [ -z "$(systui_desktop_opt AUTOLOGIN_USER)" ]
    [ -z "$(systui_desktop_opt AUTOLOGIN_SESSION)" ]
' _ "$ROOT"

check 'smart switch updates autologin session when autologin is enabled' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    systui_desktop_dm() { printf "lightdm\n"; }
    systui_desktop_write_autologin dillin xfce4-session
    systui_desktop_smart_switch xfce auto
    [ "$(systui_desktop_opt AUTOLOGIN_USER)" = dillin ] || exit 1
    [ "$(systui_desktop_opt AUTOLOGIN_SESSION)" = xfce4-session ]
' _ "$ROOT"

check 'autologin menu wiring and mocked-dialog enable/disable flows' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    grep -Fq "autologin \"Automatic login" "$1/src/features/136-desktop-environments.sh"
    declare -F menu_desktop_autologin >/dev/null || exit 1
    tags="$SYSTUI_TMP/autologin-tags"
    printf "enable\ndisable\nback\n" > "$tags"
    tui_menu_no_tags() { local t; IFS= read -r t < "$tags"; tail -n +2 "$tags" > "$tags.n"; mv -f "$tags.n" "$tags"; printf "%s\n" "$t"; }
    tui_input() {
        if [ -n "$INPUT_SEEN" ]; then printf "xfce4-session\n"
        else INPUT_SEEN=1; printf "dillin\n"; fi
    }
    menu_desktop_autologin
    [ -z "$(systui_desktop_opt AUTOLOGIN_USER)" ]
' _ "$ROOT"

check 'variant catalogue defines minimal, desktop, standard and full' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    for v in minimal desktop standard full; do
        systui_desktop_variant_row "$v" >/dev/null || exit 1
    done
    util_tags=''
    systui_desktop_variant_utility_tags full util_tags
    utils=$util_tags
    [ "$(printf "%s\n" "$utils" | wc -w)" -eq "${#SYSTUI_DESKTOP_UTILS[@]}" ] || exit 1
    systui_desktop_variant_utility_tags minimal util_tags
    [ -z "$util_tags" ]
' _ "$ROOT"

check 'variant packages grow monotonically without duplicates' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    PM=apt
    counts=()
    for v in minimal desktop standard full; do
        pkgs=''
        systui_desktop_variant_packages xfce "$v" pkgs || exit 1
        total=$(printf "%s\n" "$pkgs" | wc -w)
        unique=$(printf "%s\n" "$pkgs" | tr " " "\n" | sort -u | wc -l)
        [ "$total" -eq "$unique" ] || { echo "duplicate packages in $v" >&2; exit 1; }
        counts+=("$total")
    done
    [ "${counts[0]}" -lt "${counts[1]}" ] && [ "${counts[1]}" -lt "${counts[2]}" ] && [ "${counts[2]}" -lt "${counts[3]}" ]
' _ "$ROOT"

check 'variant packages resolve on every supported package manager' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    for family in apt apk pacman dnf zypper xbps; do
        PM=$family
        for v in minimal desktop standard full; do
            pkgs=''
            systui_desktop_variant_packages xfce "$v" pkgs || { echo "$family/$v unavailable" >&2; exit 1; }
            [ -n "${pkgs// }" ] || exit 1
        done
    done
' _ "$ROOT"

check 'variant install applies packages and persists the chosen profile' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    PM=apt
    RADIO_RC=standard YESNO_RC=0
    : > "$SYSTUI_TMP/pm"
    menu_desktop_variant_install
    grep -q "xfce4-session" "$SYSTUI_TMP/pm" || exit 1
    grep -q "network-manager" "$SYSTUI_TMP/pm" || exit 1
    grep -q "pipewire" "$SYSTUI_TMP/pm" || exit 1
    [ "$(systui_desktop_opt VARIANT)" = standard ] || exit 1
    grep -Fxq "SESSION=\"xfce4-session\"" "$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
' _ "$ROOT"

check 'desktop menu exposes variant installs' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    grep -Fq "variants     \"Install a desktop variant" "$1/src/features/136-desktop-environments.sh"
    grep -Fq "variants) menu_desktop_variant_install" "$1/src/features/136-desktop-environments.sh"
    declare -F menu_desktop_variant_install >/dev/null
' _ "$ROOT"

check 'uninstall computes exclusive packages and never removes shared ones' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    PM=apt
    exclusive=""
    systui_desktop_unique_packages xfce exclusive
    case " $exclusive " in
        *" xfce4-session "*) ;; *) exit 1 ;;
    esac
    case " $exclusive " in
        *" gnome-shell "*) echo "shared package leaked" >&2; exit 1 ;;
    esac
' _ "$ROOT"

check 'uninstalling an environment removes packages and reconfigures the session' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    PM=apt YESNO_RC=0
    : > "$SYSTUI_TMP/pm-remove"
    systui_desktop_configure_session xfce
    systui_desktop_uninstall_env xfce
    grep -q "xfce4-session" "$SYSTUI_TMP/pm-remove" || exit 1
    case "$(systui_desktop_opt SESSION)" in
        ""|gnome|sway) ;;
        *) echo "stale session after uninstall: $(systui_desktop_opt SESSION) env=$(systui_desktop_opt ENVIRONMENT) allow=$SYSTUI_DESKTOP_ALLOW_DM_SWITCH" >&2; exit 1 ;;
    esac
' _ "$ROOT"

check 'clearing desktop configuration removes managed preferences and dropins' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    systui_desktop_set_opt VARIANT standard
    systui_desktop_set_opt AUTOLOGIN_USER dillin
    systui_desktop_write_autologin dillin xfce4-session
    systui_desktop_clear_session_config
    [ -z "$(systui_desktop_opt VARIANT)" ] && [ -z "$(systui_desktop_opt AUTOLOGIN_USER)" ] && \
    [ ! -e "$SYSTUI_DESKTOP_ROOT/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf" ]
' _ "$ROOT"

check 'uninstall menu exposes environments, utilities and config cleanup' bash -c '
    . "$1/src/features/136-desktop-environments.sh"
    grep -Fq "uninstall    \"Uninstall desktop environments" "$1/src/features/136-desktop-environments.sh"
    grep -Fq "uninstall) menu_desktop_uninstall" "$1/src/features/136-desktop-environments.sh"
    declare -F menu_desktop_uninstall >/dev/null
    PM=apt YESNO_RC=0
    : > "$SYSTUI_TMP/pm-remove"
    tags="$SYSTUI_TMP/uninstall-tags"
    printf "config\nback\n" > "$tags"
    tui_menu_no_tags() { local t; IFS= read -r t < "$tags"; tail -n +2 "$tags" > "$tags.n"; mv -f "$tags.n" "$tags"; printf "%s\n" "$t"; }
    systui_desktop_set_opt VARIANT full
    menu_desktop_uninstall
    [ -z "$(systui_desktop_opt VARIANT)" ] && [ ! -s "$SYSTUI_TMP/pm-remove" ]
' _ "$ROOT"

printf 'smart desktop: all checks passed\n'
