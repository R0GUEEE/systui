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

_rootfs_smart_desktop_menu_inner() { # <target>
    local t="$1" c val report tag
    local -a opts=()
    while true; do
        c=$(tui_menu_no_tags "Rootfs Smart Desktop: $(basename "$t")" \
            "Config-only: session, display mode and autologin for this rootfs.$(tui_hint_line Open)" \
            status    "Inspect detected desktop, display server and driver" \
            switch    "Switch desktop session (matching display mode)" \
            display   "Switch display mode — auto, X11 or Wayland" \
            autologin "Automatic login and user session" \
            settings  "Smart desktop configuration options" \
            back      "Back") || return 0
        case "$c" in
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
