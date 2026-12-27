#!/usr/bin/env bash
# shellcheck shell=bash
# System Configuration — Desktop environments and associated utilities.
#
# Installs, configures and manages desktop environments (GNOME, KDE Plasma,
# Xfce, LXQt, Cinnamon, MATE, Budgie, Deepin, COSMIC, i3, Sway), display
# servers (Xorg, Wayland), display managers (GDM, SDDM, LightDM, Ly),
# and everyday desktop utilities (file managers, terminals, browsers,
# network/audio/Bluetooth stacks, printing and screenshot tools).
#
# All package names are per package-manager family; user choices never become
# shell code. Services are controlled through systui's svc() dispatcher.

# ---------------------------------------------------------------------------
# Desktop environment catalogue
# tag|title|description|apt|apk|pacman|dnf|zypper|xbps|dm|session
# '*' in a package field means the environment is not offered for that family.
# ---------------------------------------------------------------------------
SYSTUI_DESKTOP_CATALOG='
gnome|GNOME|Modern GTK desktop, Activities overview|gnome-shell gnome-session gnome-terminal nautilus gdm3|gnome gnome-shell gnome-terminal nautilus gdm|gnome gnome-shell gnome-terminal nautilus gdm|gnome-shell gnome-session gnome-terminal nautilus gdm|gnome-shell gnome-session gnome-terminal nautilus gdm|gnome gnome-shell gnome-terminal nautilus gdm|gdm|gnome
plasma|KDE Plasma|Feature-rich Qt desktop|kde-plasma-desktop plasma-desktop konsole dolphin sddm|plasma-desktop plasma-workspace konsole dolphin sddm|plasma-desktop konsole dolphin sddm|plasma-desktop plasma-workspace konsole dolphin sddm|plasma-desktop plasma-workspace konsole dolphin sddm|plasma-desktop plasma-workspace konsole dolphin sddm|sddm|plasma
xfce|Xfce|Lightweight, fast classic desktop|xfce4 xfce4-goodies xfce4-session xfce4-terminal thunar lightdm|xfce4 xfce4-terminal thunar lightdm|xfce4 xfce4-goodies xfce4-session xfce4-terminal thunar lightdm|xfce4 xfce4-terminal thunar lightdm|xfce4 xfce4-terminal thunar lightdm|xfce4 xfce4-terminal thunar lightdm|lightdm|xfce4-session
lxqt|LXQt|Very light Qt desktop|lxqt lxqt-session qterminal pcmanfm-qt sddm|lxqt qterminal pcmanfm-qt sddm|lxqt qterminal pcmanfm-qt sddm|lxqt qterminal pcmanfm-qt sddm|lxqt qterminal pcmanfm-qt sddm|lxqt qterminal pcmanfm-qt sddm|sddm|lxqt
cinnamon|Cinnamon|Traditional GNOME-based desktop|cinnamon cinnamon-desktop-environment nemo lightdm|*|cinnamon nemo lightdm|cinnamon nemo lightdm|cinnamon nemo lightdm|*|lightdm|cinnamon
mate|MATE|Classic GNOME 2 continuation|mate-desktop-environment mate-terminal caja lightdm|mate mate-terminal caja lightdm|mate mate-terminal caja lightdm|mate-desktop-environment mate-terminal caja lightdm|mate-desktop-environment mate-terminal caja lightdm|mate-desktop mate-terminal caja lightdm|lightdm|mate-session
budgie|Budgie|Elegant Solus desktop|budgie-desktop budgie-desktop-environment tilix nautilus lightdm|*|budgie-desktop tilix nautilus lightdm|budgie-desktop tilix nautilus lightdm|budgie-desktop tilix nautilus lightdm|*|lightdm|budgie-desktop
deepin|Deepin|Polished DDE desktop|deepin-desktop-environment deepin-terminal dde-file-manager lightdm|*|deepin deepin-terminal dde-file-manager lightdm|deepin-desktop-environment deepin-terminal dde-file-manager lightdm|deepin-desktop-environment deepin-terminal dde-file-manager lightdm|*|lightdm|deepin
cosmic|COSMIC|Modern Rust desktop (Pop!_OS)|cosmic-desktop cosmic-session cosmic-term cosmic-files|*|cosmic-session cosmic-term cosmic-files|cosmic-desktop cosmic-session cosmic-term cosmic-files|cosmic-desktop cosmic-session cosmic-term cosmic-files|cosmic-session cosmic-term cosmic-files|sddm|cosmic
i3|i3|Manual tiling window manager|i3 i3-wm i3status dmenu xterm lightdm|i3 i3status dmenu xterm lightdm|i3-wm i3status dmenu xterm lightdm|i3 i3status dmenu xterm lightdm|i3 i3status dmenu xterm lightdm|i3 i3status dmenu xterm lightdm|lightdm|i3
sway|Sway|Wayland tiling compositor|sway swaybg swayidle swaylock dmenu foot|sway swaybg swayidle swaylock dmenu foot|sway swaybg swayidle swaylock dmenu foot|sway swaybg swayidle swaylock dmenu foot|sway swaybg swayidle swaylock dmenu foot|sway swaybg swayidle swaylock dmenu foot|none|sway
'

# Utilities grouped by purpose.
# tag|title|apt|apk|pacman|dnf|zypper|xbps
SYSTUI_DESKTOP_UTILITY_CATALOG='
xorg|Xorg display server|xorg xserver-xorg-input-libinput xserver-xorg-video-fbdev|xorg-server xf86-input-libinput xf86-video-fbdev|xorg-server xf86-input-libinput xf86-video-fbdev|xorg-x11-server-Xorg xorg-x11-drv-libinput|xorg-x11-server xorg-x11-driver-input|xorg-server xf86-input-libinput
wayland|Wayland session support|wayland wayland-protocols xdg-desktop-portal|wayland wayland-protocols xdg-desktop-portal|wayland wayland-protocols xdg-desktop-portal|wayland wayland-protocols xdg-desktop-portal|wayland wayland-protocols xdg-desktop-portal|wayland wayland-protocols xdg-desktop-portal
gdm|GDM display manager|gdm3|gdm|gdm|gdm|gdm|gdm
sddm|SDDM display manager|sddm|sddm|sddm|sddm|sddm|sddm
lightdm|LightDM display manager|lightdm lightdm-gtk-greeter|lightdm lightdm-gtk-greeter|lightdm lightdm-gtk-greeter|lightdm lightdm-gtk-greeter|lightdm lightdm-gtk-greeter|lightdm lightdm-gtk-greeter
ly|Ly TUI display manager|ly|ly|ly|ly|ly|ly
network|NetworkManager + applets|network-manager network-manager-gnome|networkmanager network-manager-applet|networkmanager network-manager-applet|NetworkManager NetworkManager-wifi|NetworkManager NetworkManager-wifi|NetworkManager network-manager-applet
bluetooth|BlueZ + desktop applet|bluez bluez-utils blueman|bluez bluez-utils blueman|bluez bluez-utils blueman|bluez bluez-tools blueman|bluez bluez-tools blueman|bluez bluez-utils blueman
audio|PipeWire audio + GUI mixer|pipewire pipewire-pulse wireplumber pavucontrol|pipewire pipewire-pulse wireplumber pavucontrol|pipewire pipewire-pulse wireplumber pavucontrol|pipewire pipewire-pulse wireplumber pavucontrol|pipewire pipewire-pulse wireplumber pavucontrol|pipewire pipewire-pulse wireplumber pavucontrol
printing|CUPS printing + admin|cups cups-pdf system-config-printer|cups cups-filters system-config-printer|cups cups-pdf system-config-printer|cups cups-pdf system-config-printer|cups cups-pdf system-config-printer|cups cups-pdf system-config-printer
fonts|Fonts and icon themes|fonts-dejavu fonts-noto fonts-font-awesome papirus-icon-theme|font-dejavu font-noto font-awesome papirus-icon-theme|ttf-dejavu ttf-noto-fonts ttf-font-awesome papirus-icon-theme|dejavu-sans-fonts google-noto-sans-fonts fontawesome-fonts papirus-icon-theme|dejavu-fonts google-noto-sans-fonts papirus-icon-theme|dejavu-fonts noto-fonts papirus-icon-theme
filemgrs|Graphical file managers|thunar nautilus dolphin pcmanfm|thunar nautilus dolphin pcmanfm|thunar nautilus dolphin pcmanfm|thunar nautilus dolphin pcmanfm|thunar nautilus dolphin pcmanfm|thunar nautilus dolphin pcmanfm
terminals|Graphical terminal emulators|gnome-terminal xfce4-terminal konsole tilix alacritty|gnome-terminal xfce4-terminal konsole tilix alacritty|gnome-terminal xfce4-terminal konsole tilix alacritty|gnome-terminal xfce4-terminal konsole tilix alacritty|gnome-terminal xfce4-terminal konsole tilix alacritty|gnome-terminal xfce4-terminal konsole tilix alacritty
screenshots|Screenshots and clipboard|flameshot gnome-screenshot Spectacle xclip wl-clipboard|flameshot spectacle xclip wl-clipboard|flameshot spectacle xclip wl-clipboard|flameshot spectacle xclip wl-clipboard|flameshot spectacle xclip wl-clipboard|flameshot spectacle xclip wl-clipboard
power|Power and login utilities|upower policykit-1 gnome-keyring acpid|upower polkit gnome-keyring acpid|upower polkit gnome-keyring acpid|upower polkit gnome-keyring acpid|upower polkit gnome-keyring acpid|upower polkit gnome-keyring acpid
'

systui_desktop_family() {
    case "${PM:-}" in
        apk) printf 'apk' ;;
        pacman) printf 'pacman' ;;
        dnf|yum) printf 'dnf' ;;
        zypper) printf 'zypper' ;;
        xbps) printf 'xbps' ;;
        *) printf 'apt' ;;
    esac
}

# Parse both catalogues once at load time; no external process per menu row.
declare -gA SYSTUI_DESKTOP_ROWS=()
declare -gA SYSTUI_DESKTOP_UTILS=()
systui_desktop_index_env() { # <catalog> <dest-array-name>
    local _line _tag _catalog="$1" _dest="$2"
    while IFS= read -r _line; do
        _tag=${_line%%|*}
        [ -n "$_tag" ] || continue
        case "$_dest" in
            SYSTUI_DESKTOP_ROWS)  SYSTUI_DESKTOP_ROWS["$_tag"]=$_line ;;
            SYSTUI_DESKTOP_UTILS) SYSTUI_DESKTOP_UTILS["$_tag"]=$_line ;;
        esac
    done <<EOF
$_catalog
EOF
}
systui_desktop_index_env "$SYSTUI_DESKTOP_CATALOG" SYSTUI_DESKTOP_ROWS
systui_desktop_index_env "$SYSTUI_DESKTOP_UTILITY_CATALOG" SYSTUI_DESKTOP_UTILS

systui_desktop_row() { # <catalog> <tag> <family> -> prints the row
    local _row=""
    if [ "$1" = "$SYSTUI_DESKTOP_UTILITY_CATALOG" ]; then
        _row=${SYSTUI_DESKTOP_UTILS[$2]:-}
    else
        _row=${SYSTUI_DESKTOP_ROWS[$2]:-}
    fi
    [ -n "$_row" ] || return 1
    printf '%s\n' "$_row"
}

# Zero-subshell lookup: sets <outvar> to the native package list for <tag>,
# or to '*' if the environment is unavailable for this package manager.
systui_desktop_pkgs_of() { # <catalog> <tag> <outvar>
    local _row="" _col=4 _family
    if [ "$1" = "$SYSTUI_DESKTOP_UTILITY_CATALOG" ]; then
        _row=${SYSTUI_DESKTOP_UTILS[$2]:-}
    else
        _row=${SYSTUI_DESKTOP_ROWS[$2]:-}
    fi
    case "${PM:-}" in
        apk) _family=apk ;; pacman) _family=pacman ;;
        dnf|yum) _family=dnf ;; zypper) _family=zypper ;;
        xbps) _family=xbps ;; *) _family=apt ;;
    esac
    case "$_family" in
        apt)    _col=4 ;;
        apk)    _col=5 ;;
        pacman) _col=6 ;;
        dnf)    _col=7 ;;
        zypper) _col=8 ;;
        xbps)   _col=9 ;;
    esac
    local IFS='|'
    local -a _fields=()
    read -ra _fields <<< "$_row"
    printf -v "$3" '%s' "${_fields[_col - 1]:-*}"
}

systui_desktop_packages_for() { # <catalog> <tag> -> space-separated native names
    local _pkgs=''
    systui_desktop_pkgs_of "$1" "$2" _pkgs
    [ "$_pkgs" != '*' ] || return 1
    printf '%s\n' "$_pkgs"
}

systui_desktop_available() { # <tag> -> 0 if offered by this package manager
    local pkgs=''
    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$1" pkgs
    [ "$pkgs" != '*' ] && [ -n "${pkgs// }" ]
}

systui_desktop_installed() { # <tag> -> checks a marker binary/package
    local bin
    case "$1" in
        gnome) bin=gnome-shell ;; plasma) bin=plasmashell ;; xfce) bin=xfce4-session ;;
        lxqt) bin=lxqt-session ;; cinnamon) bin=cinnamon ;; mate) bin=mate-session ;;
        budgie) bin=budgie-desktop ;; deepin) bin=dde-desktop ;; cosmic) bin=cosmic-session ;;
        i3) bin=i3 ;; sway) bin=sway ;;
        *) return 1 ;;
    esac
    command -v "$bin" >/dev/null 2>&1
}

systui_desktop_status() {
    systui_desktop_installed "$1" && printf '[installed]' || printf '[not installed]'
}

systui_desktop_install_packages() { # <native package names>
    local pkgs="$1" mapped=""
    [ -n "${pkgs// }" ] || return 0
    mapped=$(local_pkg_map "$pkgs")
    [ -n "${mapped// }" ] || return 1
    local -a args=()
    parse_package_input "$mapped" args || return 1
    ((${#args[@]})) || return 1
    pm_install "${args[@]}"
}

# Print the active display manager, if one is detected.
systui_desktop_dm() {
    local dm
    for dm in gdm3 gdm sddm lightdm ly xdm; do
        command -v "$dm" >/dev/null 2>&1 || continue
        if [ "$INIT" = systemd ] && systemctl is-enabled "$dm.service" >/dev/null 2>&1; then
            printf '%s (enabled)\n' "$dm"; return 0
        fi
        printf '%s\n' "$dm"; return 0
    done
    printf 'none\n'
}

systui_desktop_set_dm() { # <dm tag> -> enable chosen, disable others
    local dm="$1" d
    case "$dm" in gdm|gdm3|sddm|lightdm|ly|none) ;; *) return 1 ;; esac
    if [ "$dm" = none ]; then
        for d in gdm3 gdm sddm lightdm ly; do svc disable "$d" >/dev/null 2>&1 || true; done
        return 0
    fi
    if ! command -v "$dm" >/dev/null 2>&1; then
        tui_msg "Display manager" "$dm is not installed. Install it first from the utilities menu."
        return 1
    fi
    for d in gdm3 gdm sddm lightdm ly; do
        [ "$d" = "$dm" ] && continue
        svc disable "$d" >/dev/null 2>&1 || true
    done
    svc enable "$dm" || {
        tui_msg "Display manager" "Could not enable $dm via the current init system ($INIT)."
        return 1
    }
    tui_msg "Display manager" "$dm enabled at boot."
}

# Write a display-manager / greeter selection and default session.
systui_desktop_write_dropin() {
    local file="$1" tmp
    tmp=$(mktemp "${file}.tmp.XXXXXX") || return 1
    if cat > "$tmp" && chmod 0644 "$tmp" && mv -fT -- "$tmp" "$file"; then return 0; fi
    rm -f -- "$tmp"
    return 1
}

systui_desktop_configure_session() { # <environment tag>
    local session="" row
    row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$1" "$(systui_desktop_family)") || return 1
    local IFS='|'; read -ra _fields <<< "$row"; session=${_fields[10]:-}
    [ -n "$session" ] || return 1
    local root="${SYSTUI_DESKTOP_ROOT:-/}" dm
    dm=$(systui_desktop_dm)
    mkdir -p "$root/etc/systui" || { tui_msg "Save failed" "Could not create the desktop configuration directory."; return 1; }
    local conf="$root/etc/systui/desktop.conf" staged backup='' lightdm=''
    if [ "$dm" != sddm ] && [ -d "$root/etc/lightdm" ]; then
        lightdm="$root/etc/lightdm/lightdm.conf.d/99-systui.conf"
        mkdir -p "${lightdm%/*}" || { tui_msg "Save failed" "Could not create the LightDM configuration directory."; return 1; }
    fi
    staged=$(mktemp "${conf}.tmp.XXXXXX") || { tui_msg "Save failed" "Could not stage the desktop preference."; return 1; }
    if ! printf '# Managed by systui — Desktop environments\nENVIRONMENT="%s"\nSESSION="%s"\nDISPLAY_MANAGER="%s"\n' "$1" "$session" "$dm" > "$staged" || ! chmod 0644 "$staged"; then
        rm -f -- "$staged"
        tui_msg "Save failed" "Could not write the desktop preference."
        return 1
    fi
    if [ -n "$lightdm" ] && { [ -e "$conf" ] || [ -L "$conf" ]; }; then
        if ! { [ -f "$conf" ] && backup=$(mktemp "${conf}.backup.XXXXXX") && cp -Pp -- "$conf" "$backup"; }; then
            rm -f -- "$staged" ${backup:+"$backup"}
            tui_msg "Save failed" "Could not back up the current desktop preference."
            return 1
        fi
    fi
    if ! mv -fT -- "$staged" "$conf"; then
        rm -f -- "$staged" ${backup:+"$backup"}
        tui_msg "Save failed" "Could not replace the desktop preference. No display-manager changes were made."
        return 1
    fi
    if [ -n "$lightdm" ] && ! printf '[Seat:*]\nuser-session=%s\n' "$session" | systui_desktop_write_dropin "$lightdm"; then
        if { [ -n "$backup" ] && mv -fT -- "$backup" "$conf"; } || { [ -z "$backup" ] && rm -f -- "$conf"; }; then
            tui_msg "Save failed" "Could not save the LightDM default. The previous desktop preference was restored."
        else
            tui_msg "Partial save" "Could not save the LightDM default or restore the previous desktop preference. Backup: ${backup:-none}."
        fi
        return 1
    fi
    if [ -n "$backup" ]; then rm -f -- "$backup"; fi
    if [ "$dm" = sddm ] || { [ -d "$root/etc/sddm.conf.d" ] && [ ! -d "$root/etc/lightdm" ]; }; then
        tui_msg "Session preference" "Session '$session' saved in ${root%/}/etc/systui/desktop.conf. SDDM does not support a global default session setting here; choose the session at the login screen. Autologin was not changed."
    elif [ -d "$root/etc/lightdm" ]; then
        tui_msg "Default session" "LightDM default session set to '$session'.\nSaved in ${root%/}/etc/lightdm/lightdm.conf.d/99-systui.conf."
    else
        tui_msg "Session preference" "Session '$session' saved in ${root%/}/etc/systui/desktop.conf. No supported display-manager default session setting was applied."
    fi
}

# Dynamic list of available desktop environments (installed status shown).
menu_desktop_environment_list() {
    local c tag title desc row
    local IFS='|'
    local -a fields=() opts=()
    while true; do
        opts=()
        while IFS='|' read -r tag title desc _rest; do
            [ -n "$tag" ] || continue
            systui_desktop_available "$tag" || continue
            opts+=("$tag" "$title — $desc $(systui_desktop_status "$tag")")
        done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
        tui_capture_menu c tui_menu_no_tags "Desktop environments" \
            "Choose an environment to install or configure:$(tui_hint_line Open)" \
            "${opts[@]}" \
            back "Back" || return $?
        case "$c" in
            back|'') return 0 ;;
            *)
                systui_desktop_available "$c" || continue
                IFS='|' read -r tag title desc _rest <<< "$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$c" "$(systui_desktop_family)")"
                if systui_desktop_installed "$c"; then
                    tui_yesno "$title" "$title is already installed.\n\nSet it as the default session?" &&
                        systui_desktop_configure_session "$c"
                else
                    local p='' dm=''
                    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$c" p
                    tui_yesno "Install $title" "Install $title (${PM:-native} packages)?\n\n$desc" || continue
                    if systui_desktop_install_packages "$p"; then
                        row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$c" "$(systui_desktop_family)")
                        IFS='|' read -ra fields <<< "$row"
                        dm=${fields[9]:-}
                        if [ -n "$dm" ] && [ "$dm" != none ] && command -v "$dm" >/dev/null 2>&1; then
                            tui_yesno "Enable display manager" "Enable '$dm' at boot?" && systui_desktop_set_dm "$dm"
                        fi
                        systui_desktop_configure_session "$c" || true
                    fi
                fi
                ;;
        esac
    done
}

menu_desktop_environments() {
    local c
    while true; do
        systui_refresh_cmd_status gdm3 gdm sddm lightdm ly
        local msg
        msg="Package manager: ${PM:-unknown}  ·  Init: ${INIT:-unknown}  ·  Display manager: $(systui_desktop_dm)$(tui_hint_line Open)"
        tui_capture_menu c tui_menu_no_tags "Desktop Environments" \
            "$msg" \
            install      "Install a desktop environment" \
            environments "Open a specific desktop environment" \
            configure    "Configure display manager and default session" \
            utilities    "Display servers, display managers and desktop utilities" \
            status       "Inspect desktop, display manager and init" \
            back         "Back to System Configuration"
        case "$c" in
            environments) menu_desktop_environment_list ;;
            install)
                local -a choices=()
                while IFS='|' read -r tag title desc _rest; do
                    [ -n "$tag" ] || continue
                    systui_desktop_available "$tag" || continue
                    choices+=("$tag" "$title — $desc" off)
                done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
                local sel
                sel=$(tui_check "Install desktop" "Select one or more environments (SPACE toggles):" "${choices[@]}") || continue
                sel=${sel//\"/}
                [ -n "${sel// }" ] || continue
                local -a pkgs=() dms=()
                for tag in $sel; do
                    local p=''
                    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$tag" p
                    local -a _more=(); read -ra _more <<< "$p"; pkgs+=("${_more[@]}")
                    row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$tag" "$(systui_desktop_family)") || continue
                    IFS='|' read -ra fields <<< "$row"
                    [ "${fields[9]:-}" = none ] || dms+=("${fields[9]:-}")
                done
                if systui_desktop_install_packages "${pkgs[*]}"; then
                    local dm="${dms[0]:-}"
                    if [ -n "$dm" ] && command -v "$dm" >/dev/null 2>&1; then
                        tui_yesno "Enable display manager" "Enable '$dm' to start at boot?" && systui_desktop_set_dm "$dm"
                    fi
                    local first="${sel%% *}"
                    systui_desktop_configure_session "$first" || true
                fi
                ;;
            configure)
                c=$(tui_menu_no_tags "Desktop configuration" "Choose what to configure:" \
                    dm      "Select and enable display manager" \
                    session "Set default desktop session" \
                    display "Configure Xorg / Wayland settings" \
                    back    "Back") || continue
                case "$c" in
                    dm) menu_desktop_display_manager ;;
                    session)
                        local -a sels=()
                        while IFS='|' read -r tag title desc _rest; do
                            [ -n "$tag" ] || continue
                            systui_desktop_installed "$tag" || continue
                            sels+=("$tag" "$title" off)
                        done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
                        ((${#sels[@]})) || { tui_msg "Default session" "No desktop environment is installed yet."; continue; }
                        local s
                        s=$(tui_radio "Default session" "Choose the session to start:" "${sels[@]}") || continue
                        systui_desktop_configure_session "$s" ;;
                    display)
                        local choice
                        choice=$(tui_menu_no_tags "Xorg / Wayland" "Display server settings:" \
                            xorg     "Generate /etc/X11/xorg.conf.d/10-systui.conf (fbdev)" \
                            xwayland "Enable XWayland wrapper for Sway" \
                            back     "Back") || continue
                        case "$choice" in
                            xorg)
                                mkdir -p /etc/X11/xorg.conf.d || continue
                                cat > /etc/X11/xorg.conf.d/10-systui.conf <<'EOF'
# Generated by systui for generic / framebuffer graphics.
Section "Device"
    Identifier "SystuiGeneric"
    Driver "fbdev"
EndSection
EOF
                                tui_msg "Xorg" "Wrote /etc/X11/xorg.conf.d/10-systui.conf (fbdev driver)." ;;
                            xwayland)
                                mkdir -p /usr/local/bin
                                cat > /usr/local/bin/systui-sway <<'EOF'
#!/bin/sh
exec sway --unsupported-gpu "$@"
EOF
                                chmod 0755 /usr/local/bin/systui-sway
                                tui_msg "Sway" "Created /usr/local/bin/systui-sway wrapper." ;;
                        esac ;;
                esac
                ;;
            utilities) menu_desktop_utilities ;;
            status)
                local report="${SYSTUI_TMP:-/tmp}/systui-desktop-status"
                {
                    printf 'Package manager : %s\n' "${PM:-unknown}"
                    printf 'Init system     : %s\n' "${INIT:-unknown}"
                    printf 'Display manager : %s\n' "$(systui_desktop_dm)"
                    printf 'Session config  : %s\n' "$([ -r /etc/systui/desktop.conf ] && sed -n 's/^SESSION=//p' /etc/systui/desktop.conf || echo none)"
                    printf '\nEnvironments:\n'
                    while IFS='|' read -r tag title desc _rest; do
                        [ -n "$tag" ] || continue
                        systui_desktop_available "$tag" || continue
                        printf '  %-12s %-24s %s\n' "$tag" "$title" "$(systui_desktop_status "$tag")"
                    done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
                } > "$report"
                tui_text "Desktop status" "$report"
                ;;
            back|'') return 0 ;;
        esac
    done
}

menu_desktop_display_manager() {
    local c current
    current=$(systui_desktop_dm)
    c=$(tui_radio "Display manager" "Current: $current\n\nChoose the login manager to enable:" \
        gdm3    "GDM (GNOME)" \
        sddm    "SDDM (KDE / LXQt / Plasma)" \
        lightdm "LightDM (Xfce / MATE / Cinnamon)" \
        ly      "Ly (TUI login)" \
        none    "None — start desktop with startx / sway" \
        back    "Back") || return 0
    [ "$c" = back ] && return 0
    systui_desktop_set_dm "$c"
}

menu_desktop_utilities() {
    local c tag title list family
    family=$(systui_desktop_family)
    while true; do
        local -a opts=()
        while IFS='|' read -r tag title _rest; do
            [ -n "$tag" ] || continue
            opts+=("$tag" "$title")
        done <<EOF
$SYSTUI_DESKTOP_UTILITY_CATALOG
EOF
        opts+=(back "Back")
        c=$(tui_menu_no_tags "Desktop utilities" "Install display servers, login managers and desktop stacks:" "${opts[@]}") || return 0
        [ "$c" = back ] && return 0
        local list=''
        systui_desktop_pkgs_of "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$c" list
        [ "$list" != '*' ] && [ -n "$list" ] || { tui_msg "Unavailable" "Not available for $PM."; continue; }
        title=$(systui_desktop_row "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$c" "$family" | cut -d'|' -f2)
        tui_yesno "Install $title" "Install $title?\n\nPackages: $list" || continue
        systui_desktop_install_packages "$list" && case "$c" in
            gdm|sddm|lightdm|ly) tui_yesno "Enable at boot" "Enable '$c' as the display manager?" && systui_desktop_set_dm "$c" ;;
        esac
    done
}
