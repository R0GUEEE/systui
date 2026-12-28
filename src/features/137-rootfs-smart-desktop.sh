# shellcheck shell=bash
###############################################################################
# ROOTFS WORKBENCH — smart desktop and display configuration for a target root
#
# Wraps rootfs_cfg_menu to expose the 136-desktop-environments smart profile,
# session switching, display mode and autologin against SYSTUI_DESKTOP_ROOT.
# Host display-manager services are never touched: SYSTUI_DESKTOP_ALLOW_DM_SWITCH
# and SYSTUI_DESKTOP_LIVE_RESTART are forced off for target roots.
###############################################################################

if declare -F rootfs_cfg_menu >/dev/null 2>&1 && \
   ! declare -F _systui_base_rootfs_cfg_menu_smart_desktop >/dev/null 2>&1; then
    _systui_rootfs_cfg_def=$(declare -f rootfs_cfg_menu)
    _systui_rootfs_cfg_def=${_systui_rootfs_cfg_def/#rootfs_cfg_menu ()/_systui_base_rootfs_cfg_menu_smart_desktop ()}
    _systui_rootfs_cfg_def=${_systui_rootfs_cfg_def/#rootfs_cfg_menu()/_systui_base_rootfs_cfg_menu_smart_desktop()}
    eval "$_systui_rootfs_cfg_def"
    unset _systui_rootfs_cfg_def
fi

# Guest PM helpers and uninstallation for target roots (no host packages touched).
rootfs_smart_desktop_pkgs_of() { # <target> <catalog> <tag> <outvar>
    local -n _out="$4"
    local t="$1" catalog="$2" tag="$3" pm result=''
    pm=$(rootfs_detect_pm "$t" 2>/dev/null || true)
    [ "$pm" != unknown ] && [ -n "$pm" ] || return 1
    PM="$pm" systui_desktop_pkgs_of "$catalog" "$tag" result || return 1
    _out="$result"
}

rootfs_smart_desktop_unique_packages() { # <target> <env-tag> <outvar>
    local -n _out="$3"
    local t="$1" tag="$2" pm core='' keep=' ' other token
    local -a bundle=()
    pm=$(rootfs_detect_pm "$t" 2>/dev/null || true)
    [ "$pm" != unknown ] && [ -n "$pm" ] || return 1
    core=$(PM="$pm" systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$tag") || return 1
    for other in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
        [ "$other" = "$tag" ] && continue
        systui_desktop_installed "$other" || continue
        keep+="$(PM="$pm" systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$other" 2>/dev/null || true) "
    done
    for token in $core; do
        case "$keep" in *" $token "*) ;; *) bundle+=("$token") ;; esac
    done
    ((${#bundle[@]})) || return 1
    _out="${bundle[*]}"
}

rootfs_smart_desktop_remove_packages() { # <target> <native packages>
    local t="$1" pkgs="$2" pm cmd
    [ -n "${pkgs// }" ] || return 0
    pkgs=$(rootfs_sanitize_packages "$pkgs") || return 1
    pm=$(rootfs_detect_pm "$t" 2>/dev/null || true)
    case "$pm" in
        apt)      cmd="DEBIAN_FRONTEND=noninteractive apt-get remove -y $pkgs" ;;
        apk)      cmd="apk del $pkgs" ;;
        pacman)   cmd="pacman -Rns --noconfirm $pkgs" ;;
        dnf|yum)  cmd="$pm remove -y $pkgs" ;;
        zypper)   cmd="zypper --non-interactive remove $pkgs" ;;
        xbps)     cmd="xbps-remove -Ry $pkgs" ;;
        emerge)   cmd="emerge --ask=n --unmerge $pkgs" ;;
        *) return 1 ;;
    esac
    rootfs_chroot_exec "$t" "remove desktop packages: $pkgs" "$cmd"
}

rootfs_smart_desktop_uninstall_menu() { # <target>
    local t="$1" c sel tag title pkgs='' keep=' ' util_pkgs token next
    local -a choices=()
    while true; do
        c=$(tui_menu_no_tags "Uninstall Rootfs Desktop: $(basename "$t")" \
            "Remove guest packages using the rootfs package manager:" \
            environments "Uninstall desktop environments" \
            utilities    "Uninstall desktop utility bundles" \
            config       "Clear guest desktop/session/autologin configuration" \
            back         "Back") || return 0
        case "$c" in
            environments)
                choices=()
                for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
                    systui_desktop_installed "$tag" || continue
                    choices+=("$tag" "$tag" off)
                done
                ((${#choices[@]})) || { tui_msg "Uninstall Rootfs Desktop" "No managed desktop environment is installed in this rootfs."; continue; }
                sel=$(tui_check "Uninstall Rootfs Desktop" "Select environments to remove (SPACE toggles):" "${choices[@]}") || continue
                sel=${sel//\"/}; sel=${sel//$'\n'/ }
                [ -n "${sel// }" ] || continue
                pkgs=''
                for tag in $sel; do
                    util_pkgs=''
                    rootfs_smart_desktop_unique_packages "$t" "$tag" util_pkgs || continue
                    pkgs+="${pkgs:+ }$util_pkgs"
                done
                [ -n "$pkgs" ] || { tui_msg "Uninstall Rootfs Desktop" "Selected packages are shared with other installed desktops."; continue; }
                tui_yesno "Uninstall Rootfs Desktop" "Remove these guest packages?\n\n$pkgs" || continue
                rootfs_smart_desktop_remove_packages "$t" "$pkgs" || continue
                for tag in $sel; do
                    if [ "$(systui_desktop_opt ENVIRONMENT)" = "$tag" ]; then
                        next=$(systui_desktop_smart_recommend || true)
                        if [ -n "$next" ] && [ "$next" != "$tag" ]; then
                            systui_desktop_smart_switch "$next" auto || systui_desktop_clear_session_config
                        else
                            systui_desktop_clear_session_config
                        fi
                    fi
                done ;;
            utilities)
                for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
                    systui_desktop_installed "$tag" || continue
                    util_pkgs=''
                    rootfs_smart_desktop_pkgs_of "$t" "$SYSTUI_DESKTOP_CATALOG" "$tag" util_pkgs || continue
                    keep+="$util_pkgs "
                done
                choices=()
                while IFS='|' read -r tag title _rest; do
                    [ -n "$tag" ] || continue
                    util_pkgs=''
                    rootfs_smart_desktop_pkgs_of "$t" "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$tag" util_pkgs || continue
                    [ "$util_pkgs" != '*' ] || continue
                    local -a safe=()
                    for token in $util_pkgs; do
                        case "$keep" in *" $token "*) ;; *) safe+=("$token") ;; esac
                    done
                    ((${#safe[@]})) || continue
                    choices+=("$tag" "$title (${safe[*]})" off)
                done <<EOF
$SYSTUI_DESKTOP_UTILITY_CATALOG
EOF
                ((${#choices[@]})) || { tui_msg "Uninstall Rootfs Desktop" "No removable utility bundles found."; continue; }
                sel=$(tui_check "Uninstall Rootfs Utilities" "Select utility bundles to remove (SPACE toggles):" "${choices[@]}") || continue
                sel=${sel//\"/}; sel=${sel//$'\n'/ }
                [ -n "${sel// }" ] || continue
                pkgs=''
                for tag in $sel; do
                    util_pkgs=''
                    rootfs_smart_desktop_pkgs_of "$t" "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$tag" util_pkgs || continue
                    for token in $util_pkgs; do
                        case "$keep " in *" $token "*) ;; *) pkgs+="${pkgs:+ }$token" ;; esac
                    done
                done
                [ -n "$pkgs" ] || continue
                tui_yesno "Uninstall Rootfs Utilities" "Remove these guest packages?\n\n$pkgs" || continue
                rootfs_smart_desktop_remove_packages "$t" "$pkgs" ;;
            config)
                tui_yesno "Clear Desktop Config" "Clear guest session, variant and autologin preferences?\nPackages are not removed." || continue
                systui_desktop_clear_session_config && \
                    tui_msg "Clear Desktop Config" "Guest desktop preferences were cleared." ;;
            back|'') return 0 ;;
        esac
    done
}

_rootfs_smart_desktop_menu_inner() { # <target>
    local t="$1" c val report tag
    local -a opts=()
    while true; do
        c=$(tui_menu_no_tags "Rootfs Smart Desktop: $(basename "$t")" \
            "Config-only: session, display mode and autologin for this rootfs.$(tui_hint_line Open)" \
            status    "Inspect detected desktop, display server and driver" \
            install   "Install packages inside this rootfs (native package manager)" \
            uninstall "Uninstall desktop environments, utilities or preferences" \
            switch    "Switch desktop session (matching display mode)" \
            display   "Switch display mode — auto, X11 or Wayland" \
            autologin "Automatic login and user session" \
            settings  "Smart desktop configuration options" \
            back      "Back") || return 0
        case "$c" in
            install)  rootfs_pkg_menu "$t" ;;
            uninstall) rootfs_smart_desktop_uninstall_menu "$t" ;;
            status)
                report="${SYSTUI_TMP:-/tmp}/systui-rootfs-desktop-smart"
                systui_desktop_smart_report "$report"
                tui_text "Rootfs Smart Desktop Profile" "$report" ;;
            switch)
                opts=()
                for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
                    systui_desktop_installed "$tag" || continue
                    opts+=("$tag" "$(systui_desktop_status "$tag")" off)
                done
                ((${#opts[@]})) || { tui_msg "Rootfs Smart Desktop" "No desktop environment is installed in this rootfs."; continue; }
                val=$(tui_radio "Switch Rootfs Desktop" "Choose the session to activate:" "${opts[@]}") || continue
                [ -n "$val" ] || continue
                systui_desktop_smart_switch "$val" auto ;;
            display)
                val=$(tui_radio "Display Mode" "Choose the display server mode:" \
                    auto    "Auto-detect (currently $(systui_desktop_wayland_mode))" "$([ "$(systui_desktop_opt DISPLAY_SERVER auto)" = auto ] && echo on || echo off)" \
                    x11     "X11 (Xorg)" "$([ "$(systui_desktop_opt DISPLAY_SERVER auto)" = x11 ] && echo on || echo off)" \
                    wayland "Wayland" "$([ "$(systui_desktop_opt DISPLAY_SERVER auto)" = wayland ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                local applied
                applied=$(systui_desktop_smart_display_mode "$val") || { tui_msg "Display Mode" "Could not apply display mode '$val'."; continue; }
                tui_msg "Display Mode" "Display mode set to '$applied' (Xorg driver: $(systui_desktop_gpu_driver))." ;;
            autologin) menu_desktop_autologin ;;
            settings)  menu_desktop_smart_settings ;;
            back|'') return 0 ;;
        esac
    done
}

rootfs_smart_desktop_menu() { # <target>
    local t="$1"
    [ -d "$t" ] || { tui_msg "Rootfs Smart Desktop" "Target rootfs not found: $t"; return 1; }
    SYSTUI_DESKTOP_ROOT="$t" SYSTUI_DESKTOP_ALLOW_DM_SWITCH=0 SYSTUI_DESKTOP_LIVE_RESTART=0 \
        _rootfs_smart_desktop_menu_inner "$t"
}

rootfs_cfg_menu() { # <target>
    local t="$1" c
    while true; do
        c=$(tui_menu "Rootfs configuration: $(basename "$t")" "Choose configuration area:" \
            desktop "Smart desktop, display switching and autologin" \
            other   "Other in-rootfs configuration options" \
            back    "Back") || return 0
        case "$c" in
            desktop) rootfs_smart_desktop_menu "$t" ;;
            other)   _systui_base_rootfs_cfg_menu_smart_desktop "$t" ;;
            back|'') return 0 ;;
        esac
    done
}

export -n -f rootfs_cfg_menu 2>/dev/null || true
