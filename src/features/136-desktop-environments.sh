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
touch|Touch screen & input stack|libinput-tools evtest xinput xserver-xorg-input-libinput xinput-calibrator|libinput libinput-tools evtest xinput xf86-input-libinput xinput-calibrator|libinput evtest xorg-xinput xf86-input-libinput xinput-calibrator|libinput evtest xorg-x11-utils xorg-x11-drv-libinput xinput-calibrator|libinput evtest xinput xorg-x11-driver-input xinput-calibrator|libinput evtest xinput xf86-input-libinput xinput-calibrator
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
    local _row="" _col=4 _family _offset=4
    if [ "$1" = "$SYSTUI_DESKTOP_UTILITY_CATALOG" ]; then
        _row=${SYSTUI_DESKTOP_UTILS[$2]:-}
        _offset=3   # utility rows have no description column
    else
        _row=${SYSTUI_DESKTOP_ROWS[$2]:-}
    fi
    case "${PM:-}" in
        apk) _family=apk ;; pacman) _family=pacman ;;
        dnf|yum) _family=dnf ;; zypper) _family=zypper ;;
        xbps) _family=xbps ;; *) _family=apt ;;
    esac
    case "$_family" in
        apt)    _col=$_offset ;;
        apk)    _col=$((_offset + 1)) ;;
        pacman) _col=$((_offset + 2)) ;;
        dnf)    _col=$((_offset + 3)) ;;
        zypper) _col=$((_offset + 4)) ;;
        xbps)   _col=$((_offset + 5)) ;;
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
    local bin root="${SYSTUI_DESKTOP_ROOT:-/}"
    case "$1" in
        gnome) bin=gnome-shell ;; plasma) bin=plasmashell ;; xfce) bin=xfce4-session ;;
        lxqt) bin=lxqt-session ;; cinnamon) bin=cinnamon ;; mate) bin=mate-session ;;
        budgie) bin=budgie-desktop ;; deepin) bin=dde-desktop ;; cosmic) bin=cosmic-session ;;
        i3) bin=i3 ;; sway) bin=sway ;;
        *) return 1 ;;
    esac
    if [ "$root" != / ]; then
        [ -x "$root/bin/$bin" ] || [ -x "$root/usr/bin/$bin" ] || [ -x "$root/usr/local/bin/$bin" ]
        return $?
    fi
    command -v "$bin" >/dev/null 2>&1
}

systui_desktop_status() {
    systui_desktop_installed "$1" && printf '[installed]' || printf '[not installed]'
}

systui_desktop_install_packages() { # <native package names>
    local pkgs="$1" token
    [ -n "${pkgs// }" ] || return 0
    local -a args=()
    # Names in the desktop catalogue are already native for the active PM;
    # split into separate argv elements without re-mapping them.
    for token in $pkgs; do
        case "$token" in
            [A-Za-z0-9]*) args+=("$token") ;;
        esac
    done
    ((${#args[@]})) || return 1
    pm_install "${args[@]}"
}

# Print the active display manager, if one is detected.
systui_desktop_dm() {
    local dm root="${SYSTUI_DESKTOP_ROOT:-/}"
    for dm in gdm3 gdm sddm lightdm ly xdm; do
        if [ "$root" != / ]; then
            [ -x "$root/bin/$dm" ] || [ -x "$root/usr/bin/$dm" ] || \
                [ -x "$root/sbin/$dm" ] || [ -x "$root/usr/sbin/$dm" ] || continue
        else
            command -v "$dm" >/dev/null 2>&1 || continue
        fi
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
    if ! {
        printf '# Managed by systui — Desktop environments\nENVIRONMENT="%s"\nSESSION="%s"\nDISPLAY_MANAGER="%s"\n' "$1" "$session" "$dm"
        # Preserve smart display options and any other keys the user set.
        if [ -f "$conf" ]; then
            while IFS= read -r _old || [ -n "$_old" ]; do
                case "$_old" in
                    ''|'#'*|ENVIRONMENT=*|SESSION=*|DISPLAY_MANAGER=*) continue ;;
                    *=*) printf '%s\n' "$_old" ;;
                esac
            done < "$conf"
        fi
    } > "$staged" || ! chmod 0644 "$staged"; then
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
    local c tag title desc row _rest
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
            variants     "Install a desktop variant (minimal, desktop, standard, full)" \
            uninstall    "Uninstall desktop environments, utilities or preferences" \
            environments "Open a specific desktop environment" \
            smart        "Smart desktop switch and display configuration" \
            configure    "Configure display manager and default session" \
            utilities    "Display servers, display managers and desktop utilities" \
            status       "Inspect desktop, display manager and init" \
            back         "Back to System Configuration"
        case "$c" in
            environments) menu_desktop_environment_list ;;
            variants) menu_desktop_variant_install ;;
            uninstall) menu_desktop_uninstall ;;
            smart) menu_desktop_smart ;;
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
                            mode       "Switch display mode (auto / X11 / Wayland)" \
                            driver     "Select Xorg driver (auto-detected: $(systui_desktop_gpu_driver))" \
                            xorg       "Write /etc/X11/xorg.conf.d/10-systui.conf ($(systui_desktop_gpu_driver))" \
                            xwayland   "Enable /usr/local/bin/systui-sway wrapper" \
                            back       "Back") || continue
                        case "$choice" in
                            mode) menu_desktop_smart ;;
                            driver)
                                local drv
                                drv=$(tui_radio "Xorg Driver" "Choose the Xorg device driver:" \
                                    auto        "Detect from graphics hardware" "$([ "$(systui_desktop_opt XORG_DRIVER auto)" = auto ] && echo on || echo off)" \
                                    modesetting "Kernel modesetting" "$([ "$(systui_desktop_opt XORG_DRIVER auto)" = modesetting ] && echo on || echo off)" \
                                    fbdev       "Framebuffer" "$([ "$(systui_desktop_opt XORG_DRIVER auto)" = fbdev ] && echo on || echo off)" \
                                    intel       "Intel i915 / Xe" "$([ "$(systui_desktop_opt XORG_DRIVER auto)" = intel ] && echo on || echo off)" \
                                    amdgpu      "AMD GPU" "$([ "$(systui_desktop_opt XORG_DRIVER auto)" = amdgpu ] && echo on || echo off)" \
                                    nouveau     "NVIDIA Nouveau" "$([ "$(systui_desktop_opt XORG_DRIVER auto)" = nouveau ] && echo on || echo off)" \
                                    vmwgfx      "VMware SVGA" "$([ "$(systui_desktop_opt XORG_DRIVER auto)" = vmwgfx ] && echo on || echo off)") || continue
                                [ -n "$drv" ] || continue
                                systui_desktop_set_opt XORG_DRIVER "$drv" || continue
                                if [ "$drv" = auto ]; then drv=$(systui_desktop_gpu_driver); fi
                                systui_desktop_write_xorg_conf "$drv" && \
                                    tui_msg "Xorg" "Wrote /etc/X11/xorg.conf.d/10-systui.conf (driver: $drv)." ;;
                            xorg)
                                local drv; drv=$(systui_desktop_gpu_driver)
                                systui_desktop_write_xorg_conf "$drv" && \
                                    tui_msg "Xorg" "Wrote /etc/X11/xorg.conf.d/10-systui.conf (driver: $drv)." ;;
                            xwayland)
                                systui_desktop_smart_display_mode wayland >/dev/null && \
                                    tui_msg "Sway" "Created ${SYSTUI_DESKTOP_ROOT:-/}/usr/local/bin/systui-sway wrapper." ;;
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

# ---------------------------------------------------------------------------
# UNINSTALL (environments, utility bundles and managed configuration)
# ---------------------------------------------------------------------------

systui_desktop_uninstall_packages() { # <native package names>
    local native_pkgs="$1" token
    [ -n "${native_pkgs// }" ] || return 0
    local -a pkg_arr=()
    for token in $native_pkgs; do
        case "$token" in
            [A-Za-z0-9]*) pkg_arr+=("$token") ;;
        esac
    done
    ((${#pkg_arr[@]})) || return 1
    pm_remove "${pkg_arr[@]}"
}

systui_desktop_unique_packages() { # <env-tag> <outvar>
    local -n _result="$2"
    local tag core='' keep=' ' token
    local -a bundle=()
    core=$(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$1") || return 1
    for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
        [ "$tag" = "$1" ] && continue
        systui_desktop_installed "$tag" || continue
        keep+="$(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$tag" 2>/dev/null || true) "
    done
    for token in $core; do
        case "$keep" in *" $token "*) ;; *) bundle+=("$token") ;; esac
    done
    ((${#bundle[@]})) || return 1
    _result="${bundle[*]}"
}

systui_desktop_clear_session_config() {
    local base="${SYSTUI_DESKTOP_ROOT:-/}"
    systui_desktop_set_opt ENVIRONMENT ''
    systui_desktop_set_opt SESSION ''
    systui_desktop_set_opt VARIANT ''
    systui_desktop_set_opt AUTOLOGIN_USER ''
    systui_desktop_set_opt AUTOLOGIN_SESSION ''
    rm -f -- "$base/etc/lightdm/lightdm.conf.d/99-systui.conf" \
            "$base/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf" \
            "$base/etc/sddm.conf.d/10-systui-session.conf" \
            "$base/etc/sddm.conf.d/99-systui-autologin.conf" 2>/dev/null || true
    return 0
}

systui_desktop_uninstall_env() { # <env-tag>
    local tag="$1" title exclusive_pkgs='' row dm next
    local IFS='|'; local -a fields=()
    systui_desktop_installed "$tag" || {
        tui_msg "Uninstall desktop" "'$tag' is not installed."
        return 1
    }
    row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$tag" "$(systui_desktop_family)") || return 1
    read -ra fields <<< "$row"
    title=${fields[1]:-$tag}
    dm=${fields[9]:-}
    systui_desktop_unique_packages "$tag" exclusive_pkgs || {
        tui_msg "Uninstall desktop" "All '$title' packages are shared with other installed desktops; nothing was removed."
        return 1
    }
    tui_yesno "Uninstall $title" "Remove $title and its exclusive packages?\n\nPackages: $exclusive_pkgs" || return 0
    systui_desktop_uninstall_packages "$exclusive_pkgs" || return 1
    if [ "$(systui_desktop_opt ENVIRONMENT)" = "$tag" ]; then
        next=$(systui_desktop_smart_recommend || true)
        if [ -n "$next" ] && [ "$next" != "$tag" ]; then
            systui_desktop_smart_switch "$next" auto || systui_desktop_clear_session_config
        else
            systui_desktop_clear_session_config
            if [ "${SYSTUI_DESKTOP_ROOT:-/}" = / ] && \
               [ "$(systui_desktop_opt AUTO_DM 1)" = 1 ] && [ -n "$dm" ] && [ "$dm" != none ]; then
                tui_yesno "Display manager" "No managed desktop remains. Disable '$dm' at boot?" && svc disable "$dm" || true
            fi
        fi
    fi
    tui_msg "Uninstall desktop" "$title exclusive packages removed.\nShared packages and user data were left untouched."
    return 0
}

menu_desktop_uninstall() {
    local c sel tag title remove_pkgs='' keep=' ' util_pkgs row token
    local -a choices=()
    while true; do
        c=$(tui_menu_no_tags "Uninstall Desktop" "Remove desktop environments, utilities or saved preferences:" \
            environments "Uninstall desktop environments" \
            utilities    "Uninstall desktop utility bundles" \
            config       "Clear stored desktop/session/autologin configuration" \
            back         "Back") || return 0
        case "$c" in
            environments)
                choices=()
                while IFS='|' read -r tag title _rest; do
                    [ -n "$tag" ] || continue
                    systui_desktop_installed "$tag" || continue
                    choices+=("$tag" "$title" off)
                done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
                ((${#choices[@]})) || { tui_msg "Uninstall Desktop" "No managed desktop environment is installed."; continue; }
                sel=$(tui_check "Uninstall Desktop" "Select environments to remove (SPACE toggles):" "${choices[@]}") || continue
                sel=${sel//\"/}; sel=${sel//$'\n'/ }
                [ -n "${sel// }" ] || continue
                for tag in $sel; do systui_desktop_uninstall_env "$tag"; done ;;
            utilities)
                # Never offer packages still needed by installed environments.
                for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
                    systui_desktop_installed "$tag" || continue
                    keep+="$(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$tag" 2>/dev/null || true) "
                done
                choices=()
                while IFS='|' read -r tag title _rest; do
                    [ -n "$tag" ] || continue
                    util_pkgs=''
                    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$tag" util_pkgs || continue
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
                ((${#choices[@]})) || { tui_msg "Uninstall Desktop" "No removable utility bundles found."; continue; }
                sel=$(tui_check "Uninstall Utilities" "Select utility bundles to remove (SPACE toggles):" "${choices[@]}") || continue
                sel=${sel//\"/}; sel=${sel//$'\n'/ }
                [ -n "${sel// }" ] || continue
                remove_pkgs=''
                for tag in $sel; do
                    util_pkgs=''
                    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$tag" util_pkgs || continue
                    for token in $util_pkgs; do
                        case "$keep " in *" $token "*) ;; *) remove_pkgs+="${remove_pkgs:+ }$token" ;; esac
                    done
                done
                [ -n "$remove_pkgs" ] || continue
                tui_yesno "Uninstall Utilities" "Remove these utility packages?\n\n$remove_pkgs" || continue
                systui_desktop_uninstall_packages "$remove_pkgs" ;;
            config)
                tui_yesno "Clear Desktop Config" "Clear stored session, variant, display-manager and autologin preferences?\nPackages are not removed." || continue
                systui_desktop_clear_session_config && \
                    tui_msg "Clear Desktop Config" "Systui desktop preferences and managed dropins were cleared." ;;
            back|'') return 0 ;;
        esac
    done
}

# ---------------------------------------------------------------------------
# VARIANT INSTALLS (minimal / desktop / standard / full)
# ---------------------------------------------------------------------------
# tag|title|description|utility-tags
# '*' includes every entry from SYSTUI_DESKTOP_UTILITY_CATALOG.
SYSTUI_DESKTOP_VARIANTS='
minimal|Minimal|Core desktop session and its display manager only|
desktop|Desktop|Core session plus terminal, file manager and fonts|terminals,filemgrs,fonts
standard|Standard|Desktop plus network, audio, Bluetooth, power and screenshots|network,audio,bluetooth,power,screenshots
full|Full|Standard plus printing, display servers and every desktop utility|*
'

systui_desktop_variant_row() { # <variant tag>
    local line
    while IFS= read -r line; do
        [ "${line%%|*}" = "$1" ] && { printf '%s\n' "$line"; return 0; }
    done <<EOF
$SYSTUI_DESKTOP_VARIANTS
EOF
    return 1
}

systui_desktop_variant_default() {
    local val="${SYSTUI_DESKTOP_VARIANT:-$(systui_desktop_opt VARIANT desktop)}"
    case "$val" in minimal|desktop|standard|full) printf '%s\n' "$val" ;; *) printf 'desktop\n' ;; esac
}

systui_desktop_variant_utility_tags() { # <variant tag> <outvar>
    local -n _out="$2"
    local row spec
    row=$(systui_desktop_variant_row "$1") || return 1
    IFS='|' read -r _ _ _ spec <<< "$row"
    if [ "$spec" = '*' ]; then
        _out="${!SYSTUI_DESKTOP_UTILS[*]}"
    else
        _out="${spec//,/ }"
    fi
}

systui_desktop_variant_packages() { # <env-tag> <variant-tag> <outvar>
    local -n _result="$3"
    local env_tag="$1" variant="$2" core='' utils='' tag util_pkgs='' seen=' ' token
    local -a bundle=()
    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$env_tag" core || return 1
    [ "$core" != '*' ] && [ -n "${core// }" ] || return 1
    systui_desktop_variant_utility_tags "$variant" utils || return 1
    for token in $core; do
        case " $seen " in *" $token "*) ;; *) bundle+=("$token"); seen+="$token " ;; esac
    done
    for tag in $utils; do
        util_pkgs=''
        systui_desktop_pkgs_of "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$tag" util_pkgs || continue
        [ "$util_pkgs" != '*' ] || continue
        for token in $util_pkgs; do
            case " $seen " in *" $token "*) ;; *) bundle+=("$token"); seen+="$token " ;; esac
        done
    done
    ((${#bundle[@]})) || return 1
    _result="${bundle[*]}"
}

systui_desktop_variant_report() { # <report-file> <variant> <env-tag...>
    local report_file="$1" variant="$2" env_tag variant_pkgs count
    shift 2
    {
        printf 'DESKTOP VARIANT INSTALL PREVIEW\n'
        printf 'Variant   : %s\n' "$variant"
        printf 'Package mgr: %s\n' "${PM:-unknown}"
        printf 'Environments: %s\n\n' "$*"
        for env_tag in "$@"; do
            variant_pkgs=''
            if systui_desktop_variant_packages "$env_tag" "$variant" variant_pkgs; then
                count=$(printf '%s\n' "$variant_pkgs" | wc -w)
                printf '  %-10s %s packages\n' "$env_tag" "$count"
            else
                printf '  %-10s unavailable for %s\n' "$env_tag" "${PM:-native}"
            fi
        done
    } > "$report_file"
}

menu_desktop_variant_install() {
    local variant c sel tag p all_pkgs='' dm_list='' dm first report
    local -a choices=() env_list=() fields=()
    variant=$(systui_desktop_variant_default)
    c=$(tui_radio "Desktop Variant" "Choose an installation profile:" \
        minimal  "$(systui_desktop_variant_row minimal | cut -d'|' -f3)" "$([ "$variant" = minimal ] && echo on || echo off)" \
        desktop  "$(systui_desktop_variant_row desktop | cut -d'|' -f3)" "$([ "$variant" = desktop ] && echo on || echo off)" \
        standard "$(systui_desktop_variant_row standard | cut -d'|' -f3)" "$([ "$variant" = standard ] && echo on || echo off)" \
        full     "$(systui_desktop_variant_row full | cut -d'|' -f3)" "$([ "$variant" = full ] && echo on || echo off)") || return 0
    case "$c" in minimal|desktop|standard|full) variant="$c" ;; *) return 0 ;; esac
    while IFS= read -r tag _rest; do
        [ -n "$tag" ] || continue
        systui_desktop_available "$tag" || continue
        choices+=("$tag" "$tag" off)
    done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
    sel=$(tui_check "Desktop Variant" "Select environments for the '$variant' variant (SPACE toggles):" "${choices[@]}") || return 0
    sel=${sel//\"/}; sel=${sel//$'\n'/ }
    [ -n "${sel// }" ] || return 0
    read -r -a env_list <<< "$sel"
    report="${SYSTUI_TMP:-/tmp}/systui-desktop-variant"
    systui_desktop_variant_report "$report" "$variant" "${env_list[@]}"
    tui_text "Variant Preview" "$report"
    tui_yesno "Install $variant variant" "Install '$variant' packages for: ${env_list[*]}?\n\nUse the preview above to review the package counts." || return 0
    for tag in "${env_list[@]}"; do
        p=''
        systui_desktop_variant_packages "$tag" "$variant" p || continue
        all_pkgs+="${all_pkgs:+ }$p"
        local row
        row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$tag" "$(systui_desktop_family)") || continue
        IFS='|' read -ra fields <<< "$row"
        [ "${fields[9]:-}" = none ] || dm_list+="${dm_list:+ }${fields[9]:-}"
    done
    [ -n "${all_pkgs// }" ] || { tui_msg "Desktop Variant" "No packages available for this variant."; return 1; }
    if systui_desktop_install_packages "$all_pkgs"; then
        systui_desktop_set_opt VARIANT "$variant"
        first="${env_list[0]}"
        dm=${dm_list%% *}
        if [ -n "$dm" ] && [ "$dm" != none ] && command -v "$dm" >/dev/null 2>&1; then
            tui_yesno "Enable display manager" "Enable '$dm' at boot?" && systui_desktop_set_dm "$dm"
        fi
        systui_desktop_configure_session "$first" || true
    fi
}

# ---------------------------------------------------------------------------
# SMART DESKTOP AND DISPLAY SWITCHING
#
# Detects installed environments, the active display server and graphics
# driver, then switches sessions / display managers / X11-vs-Wayland safely.
# Preferences live alongside the existing desktop.conf so they survive
# session switches and work for both the live host and a managed rootfs.
# ---------------------------------------------------------------------------

systui_desktop_conf_path() {
    printf '%s/etc/systui/desktop.conf\n' "${SYSTUI_DESKTOP_ROOT:-/}"
}

systui_desktop_opt() { # <key> [default]
    local key="$1" def="${2:-}" conf line val
    conf=$(systui_desktop_conf_path)
    [ -f "$conf" ] || { printf '%s\n' "$def"; return 0; }
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            "$key="*)
                val=${line#*=}
                case "$val" in
                    \"*\") val=${val#\"}; val=${val%\"} ;;
                    \'*\') val=${val#\'}; val=${val%\'} ;;
                esac
                printf '%s\n' "$val"; return 0 ;;
        esac
    done < "$conf"
    printf '%s\n' "$def"
}

systui_desktop_set_opt() { # <key> <value>
    local key="$1" val="$2" conf tmp line found=0
    conf=$(systui_desktop_conf_path)
    mkdir -p "$(dirname "$conf")" || return 1
    tmp=$(mktemp "${conf}.tmp.XXXXXX") || return 1
    if [ -f "$conf" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            if [[ "$line" == "$key="* ]]; then
                if [ "$found" -eq 0 ]; then printf '%s=%s\n' "$key" "$val"; fi
                found=1
            else
                printf '%s\n' "$line"
            fi
        done < "$conf" > "$tmp" || { rm -f -- "$tmp"; return 1; }
    fi
    [ "$found" -eq 1 ] || printf '%s=%s\n' "$key" "$val" >> "$tmp"
    if chmod 0644 "$tmp" && mv -fT -- "$tmp" "$conf"; then return 0; fi
    rm -f -- "$tmp"
    return 1
}

# Session capabilities by environment: wayland-only, x11-only, or both.
systui_desktop_session_type() {
    case "$1" in
        sway|cosmic) printf 'wayland' ;;
        gnome|plasma) printf 'both' ;;
        *) printf 'x11' ;;
    esac
}

# Display manager that natively pairs with an environment.
systui_desktop_default_dm() {
    case "$1" in
        gnome) printf 'gdm' ;;
        plasma|lxqt|cosmic) printf 'sddm' ;;
        sway) printf 'none' ;;
        *) printf 'lightdm' ;;
    esac
}

systui_desktop_display_server() {
    case "${XDG_SESSION_TYPE:-}" in
        wayland|x11) printf '%s\n' "$XDG_SESSION_TYPE"; return 0 ;;
    esac
    [ -z "${WAYLAND_DISPLAY:-}" ] || { printf 'wayland\n'; return 0; }
    [ -z "${DISPLAY:-}" ] || { printf 'x11\n'; return 0; }
    printf 'none\n'
}

# Detect the Xorg driver suited to this machine's graphics hardware.
systui_desktop_gpu_driver() {
    local configured drv='' link
    configured="${SYSTUI_DESKTOP_XORG_DRIVER:-$(systui_desktop_opt XORG_DRIVER auto)}"
    case "$configured" in
        modesetting|fbdev|intel|amdgpu|nouveau|vmwgfx|vesa)
            printf '%s\n' "$configured"; return 0 ;;
    esac
    if declare -F systui_is_ish >/dev/null 2>&1 && systui_is_ish; then
        printf 'fbdev\n'; return 0
    fi
    if [ ! -e /dev/dri/renderD128 ]; then
        printf 'fbdev\n'; return 0
    fi
    for link in /sys/class/drm/card*/device/driver; do
        [ -e "$link" ] || continue
        drv=$(basename "$(readlink -f "$link" 2>/dev/null || true)")
        case "$drv" in
            i915|xe) printf 'intel\n'; return 0 ;;
            amdgpu|nouveau|vmwgfx) printf '%s\n' "$drv"; return 0 ;;
        esac
    done
    printf 'modesetting\n'
}

systui_desktop_wayland_mode() { # -> on|off
    local mode="${SYSTUI_DESKTOP_WAYLAND:-$(systui_desktop_opt WAYLAND auto)}"
    case "$mode" in on|off) printf '%s\n' "$mode"; return 0 ;; esac
    if [ -e /dev/dri/renderD128 ] && \
       { command -v sway >/dev/null 2>&1 || command -v gnome-shell >/dev/null 2>&1 || \
         command -v plasma-session >/dev/null 2>&1 || command -v cosmic-session >/dev/null 2>&1; }; then
        printf 'on\n'
    else
        printf 'off\n'
    fi
}

systui_desktop_installed_list() {
    local tag installed_tags=''
    for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
        systui_desktop_installed "$tag" && installed_tags+="${installed_tags:+ }$tag"
    done
    printf '%s\n' "$installed_tags"
}

systui_desktop_live_supported() {
    [ "${SYSTUI_DESKTOP_ROOT:-/}" = / ] || return 1
    if declare -F systui_is_ish >/dev/null 2>&1 && systui_is_ish; then return 1; fi
    return 0
}

# Recommend an installed environment from the active display mode and DM.
systui_desktop_smart_recommend() {
    local dm mode type tag
    local -a order=()
    dm=$(systui_desktop_dm); dm=${dm%% *}
    mode=$(systui_desktop_display_server)
    [ "$mode" = none ] && mode=$(systui_desktop_wayland_mode)
    [ "$mode" = on ] && mode=wayland
    [ "$mode" = off ] && mode=x11
    case "$dm" in
        sddm)    order=(plasma lxqt cosmic gnome xfce mate cinnamon budgie deepin i3 sway) ;;
        gdm)     order=(gnome plasma xfce mate lxqt cinnamon budgie deepin cosmic i3 sway) ;;
        lightdm) order=(xfce mate cinnamon budgie deepin lxqt i3 gnome plasma cosmic sway) ;;
        *)       order=(xfce lxqt mate gnome plasma cinnamon budgie deepin cosmic i3 sway) ;;
    esac
    if [ "$mode" = wayland ]; then
        order=(sway cosmic gnome plasma xfce lxqt mate cinnamon budgie deepin i3)
    fi
    for tag in "${order[@]}"; do
        systui_desktop_installed "$tag" || continue
        type=$(systui_desktop_session_type "$tag")
        case "$type:$mode" in
            both:*|wayland:wayland|x11:x11) printf '%s\n' "$tag"; return 0 ;;
        esac
    done
    for tag in "${order[@]}"; do
        systui_desktop_installed "$tag" && { printf '%s\n' "$tag"; return 0; }
    done
    return 1
}

systui_desktop_write_xorg_conf() { # <driver>
    local driver="$1" file
    case "$driver" in
        modesetting|fbdev|intel|amdgpu|nouveau|vmwgfx|vesa) ;;
        *) return 1 ;;
    esac
    file="${SYSTUI_DESKTOP_ROOT:-/}/etc/X11/xorg.conf.d/10-systui.conf"
    mkdir -p "$(dirname "$file")" || return 1
    printf '# Generated by systui — Xorg display driver\nSection "Device"\n    Identifier "SystuiDisplay"\n    Driver "%s"\nEndSection\n' \
        "$driver" | systui_desktop_write_dropin "$file"
}

# ---------------------------------------------------------------------------
# Automatic login / user session preferences
# ---------------------------------------------------------------------------

systui_desktop_autologin_dropin() { # -> path for the active DM, or 1 if unsupported
    local dm
    dm=$(systui_desktop_dm); dm=${dm%% *}
    case "$dm" in
        lightdm) printf '%s/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf\n' "${SYSTUI_DESKTOP_ROOT:-/}" ;;
        sddm)    printf '%s/etc/sddm.conf.d/99-systui-autologin.conf\n' "${SYSTUI_DESKTOP_ROOT:-/}" ;;
        *) return 1 ;;
    esac
}

systui_desktop_valid_username() {
    [[ "${1:-}" =~ ^[a-z_][a-z0-9_-]*$ ]]
}

systui_desktop_valid_session() {
    [[ "${1:-}" =~ ^[A-Za-z0-9_.-]+$ ]]
}

systui_desktop_autologin_session() {
    local stored session='' row
    local IFS='|'; local -a fields=()
    stored=$(systui_desktop_opt AUTOLOGIN_SESSION '')
    if [ -n "$stored" ]; then
        systui_desktop_valid_session "$stored" && { printf '%s\n' "$stored"; return 0; }
    fi
    session=$(systui_desktop_opt SESSION '')
    [ -n "$session" ] && { printf '%s\n' "$session"; return 0; }
    stored=$(systui_desktop_smart_recommend || true)
    [ -n "$stored" ] || return 1
    row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$stored" "$(systui_desktop_family)") || return 1
    read -ra fields <<< "$row"
    printf '%s\n' "${fields[10]:-}"
}

systui_desktop_write_autologin() { # <user> [session]
    local user="$1" session="${2:-}" dm dropin
    systui_desktop_valid_username "$user" || {
        tui_msg "Automatic login" "Username must start with a lowercase letter or '_' and use only lowercase letters, digits, '_' or '-'."
        return 1
    }
    if [ "${SYSTUI_DESKTOP_ROOT:-/}" = / ] && ! id -u "$user" >/dev/null 2>&1; then
        tui_msg "Automatic login" "User '$user' does not exist on this system."
        return 1
    fi
    dm=$(systui_desktop_dm); dm=${dm%% *}
    dropin=$(systui_desktop_autologin_dropin) || {
        tui_msg "Automatic login" "Automatic login is not supported by display manager '$dm' (supported: LightDM, SDDM)."
        return 1
    }
    [ -n "$session" ] || session=$(systui_desktop_autologin_session || true)
    if [ -n "$session" ]; then
        systui_desktop_valid_session "$session" || {
            tui_msg "Automatic login" "Session name must contain only letters, digits, dots, underscores or hyphens."
            return 1
        }
    fi
    mkdir -p "$(dirname "$dropin")" || return 1
    case "$dm" in
        lightdm)
            printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$user" ;;
        sddm)
            { printf '[Autologin]\nUser=%s\n' "$user"
              [ -z "$session" ] || printf 'Session=%s\n' "$session" ; } ;;
        *) return 1 ;;
    esac | systui_desktop_write_dropin "$dropin" || return 1
    systui_desktop_set_opt AUTOLOGIN_USER "$user" || return 1
    if [ -n "$session" ]; then
        systui_desktop_set_opt AUTOLOGIN_SESSION "$session" || return 1
    else
        systui_desktop_set_opt AUTOLOGIN_SESSION ''
    fi
    return 0
}

systui_desktop_clear_autologin() {
    local dropin
    dropin=$(systui_desktop_autologin_dropin) || dropin=''
    if [ -n "$dropin" ] && [ -f "$dropin" ]; then
        rm -f -- "$dropin" || return 1
    else
        # Clear any previously managed dropin even if the DM changed.
        local base="${SYSTUI_DESKTOP_ROOT:-/}"
        rm -f -- "$base/etc/lightdm/lightdm.conf.d/99-systui-autologin.conf" \
                "$base/etc/sddm.conf.d/99-systui-autologin.conf" 2>/dev/null || true
    fi
    systui_desktop_set_opt AUTOLOGIN_USER ''
    systui_desktop_set_opt AUTOLOGIN_SESSION ''
}

systui_desktop_autologin_report() { # <output-file>
    local user session dm dropin supported
    user=$(systui_desktop_opt AUTOLOGIN_USER '')
    session=$(systui_desktop_opt AUTOLOGIN_SESSION '')
    dm=$(systui_desktop_dm); dm=${dm%% *}
    dropin=$(systui_desktop_autologin_dropin) || dropin=''
    case "$dm" in lightdm|sddm) supported=yes ;; *) supported=no ;; esac
    {
        printf 'AUTOMATIC LOGIN\n'
        printf 'Display manager : %s\n' "$dm"
        printf 'Supported       : %s\n' "$supported"
        printf 'Autologin user  : %s\n' "${user:-disabled}"
        printf 'Session         : %s\n' "${session:-auto}"
        printf 'Managed dropin  : %s\n' "${dropin:-none}"
    } > "$1"
}

menu_desktop_autologin() {
    local c user session
    while true; do
        c=$(tui_menu_no_tags "Automatic Login" \
            "Current: $(systui_desktop_opt AUTOLOGIN_USER 'disabled')  ·  DM: $(systui_desktop_dm)" \
            enable  "Configure automatic login for a user" \
            disable "Disable automatic login" \
            status  "Inspect autologin configuration" \
            back    "Back") || return 0
        case "$c" in
            enable)
                user=$(tui_input "Automatic Login" "Username to log in automatically (blank cancels):" \
                    "$(systui_desktop_opt AUTOLOGIN_USER '')") || continue
                [ -n "$user" ] || continue
                session=$(systui_desktop_autologin_session || true)
                session=$(tui_input "Automatic Login" "Session identifier (blank = current/recommended):" "$session") || continue
                systui_desktop_write_autologin "$user" "$session" ;;
            disable) systui_desktop_clear_autologin ;;
            status)
                local report="${SYSTUI_TMP:-/tmp}/systui-desktop-autologin"
                systui_desktop_autologin_report "$report"
                tui_text "Automatic Login" "$report" ;;
            back|'') return 0 ;;
        esac
    done
}

systui_desktop_write_sddm_session() { # <mode:wayland|x11> <session>
    local mode="$1" session="$2" file
    file="${SYSTUI_DESKTOP_ROOT:-/}/etc/sddm.conf.d/10-systui-session.conf"
    mkdir -p "$(dirname "$file")" || return 1
    case "$mode" in
        wayland) printf '[Wayland]\nSession=%s\n' "$session" ;;
        x11)     printf '[X11]\nSession=%s\n' "$session" ;;
        *) return 1 ;;
    esac | systui_desktop_write_dropin "$file"
}

systui_desktop_write_gdm_wayland() { # <on|off>
    local val="$1" file tmp backup='' line section='' found=0 daemon=0
    case "$val" in
        on)  val=true ;;
        off) val=false ;;
        *) return 1 ;;
    esac
    file="${SYSTUI_DESKTOP_ROOT:-/}/etc/gdm3/custom.conf"
    mkdir -p "$(dirname "$file")" || return 1
    if [ -f "$file" ]; then
        backup=$(mktemp "${file}.systui-backup.XXXXXX") || return 1
        cp -p -- "$file" "$backup" || { rm -f -- "$backup"; return 1; }
    fi
    tmp=$(mktemp "${file}.tmp.XXXXXX") || { [ -z "$backup" ] || rm -f -- "$backup"; return 1; }
    if [ -f "$file" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in \[*\]) section=${line#\[}; section=${section%\]} ;; esac
            if [ "$section" = daemon ] && [[ "$line" == WaylandEnable=* ]]; then
                if [ "$found" -eq 0 ]; then printf 'WaylandEnable=%s\n' "$val"; found=1; fi
            else
                printf '%s\n' "$line"
                if [ "$section" = daemon ] && [ "$line" = '[daemon]' ] && [ "$found" -eq 0 ]; then
                    printf 'WaylandEnable=%s\n' "$val"; found=1
                fi
            fi
            [ "$section" = daemon ] && daemon=1
        done < "$file" > "$tmp" || { rm -f -- "$tmp"; [ -z "$backup" ] || mv -fT -- "$backup" "$file"; return 1; }
    fi
    if [ "$found" -eq 0 ]; then
        [ "$daemon" -eq 1 ] || printf '[daemon]\n' >> "$tmp"
        printf 'WaylandEnable=%s\n' "$val" >> "$tmp"
    fi
    if chmod 0644 "$tmp" && mv -fT -- "$tmp" "$file"; then
        [ -z "$backup" ] || rm -f -- "$backup"
        return 0
    fi
    rm -f -- "$tmp"
    [ -z "$backup" ] || mv -fT -- "$backup" "$file"
    return 1
}

systui_desktop_smart_display_mode() { # <auto|x11|wayland> -> x11|wayland
    local req="$1" mode driver wayland
    case "$req" in auto|x11|wayland) ;; *) return 1 ;; esac
    driver=$(systui_desktop_gpu_driver)
    wayland=$(systui_desktop_wayland_mode)
    if [ "$req" = auto ]; then
        [ "$wayland" = on ] && mode=wayland || mode=x11
    else
        mode="$req"
    fi
    systui_desktop_set_opt XORG_DRIVER "$driver" || return 1
    systui_desktop_set_opt WAYLAND "$([ "$mode" = wayland ] && echo on || echo off)" || return 1
    systui_desktop_set_opt DISPLAY_SERVER "$mode" || return 1
    if [ "$mode" = wayland ]; then
        systui_desktop_write_gdm_wayland on || return 1
        if systui_desktop_installed sway; then
            mkdir -p "${SYSTUI_DESKTOP_ROOT:-/}/usr/local/bin" || true
            if [ -e /dev/dri/renderD128 ]; then
                printf '#!/bin/sh\nexec sway "$@"\n' > "${SYSTUI_DESKTOP_ROOT:-/}/usr/local/bin/systui-sway"
            else
                printf '#!/bin/sh\nexec sway --unsupported-gpu "$@"\n' > "${SYSTUI_DESKTOP_ROOT:-/}/usr/local/bin/systui-sway"
            fi
            chmod 0755 "${SYSTUI_DESKTOP_ROOT:-/}/usr/local/bin/systui-sway" 2>/dev/null || true
        fi
    else
        systui_desktop_write_xorg_conf "$driver" || return 1
        systui_desktop_write_gdm_wayland off || return 1
    fi
    printf '%s\n' "$mode"
}

# Switch the desktop session, matching display manager and display mode.
systui_desktop_smart_switch() { # <environment tag> [auto|x11|wayland]
    local tag="$1" req="${2:-auto}" row session type mode dm want_dm current_dm auto_dm
    local IFS='|'; local -a fields=()
    systui_desktop_installed "$tag" || {
        tui_msg "Smart desktop switch" "'$tag' is not installed. Install it first."
        return 1
    }
    row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$tag" "$(systui_desktop_family)") || return 1
    read -ra fields <<< "$row"
    session=${fields[10]:-}
    [ -n "$session" ] || return 1
    type=$(systui_desktop_session_type "$tag")
    mode=$(systui_desktop_display_server)
    [ "$mode" = none ] && mode=$(systui_desktop_wayland_mode)
    [ "$mode" = on ] && mode=wayland
    [ "$mode" = off ] && mode=x11
    # Respect the environment's hard display-server requirement.
    case "$type" in
        wayland) mode=wayland ;;
        x11)     mode=x11 ;;
    esac
    case "$req" in
        x11|wayland) [ "$type" = both ] && mode="$req" ;;
    esac

    want_dm=$(systui_desktop_default_dm "$tag")
    auto_dm="${SYSTUI_DESKTOP_AUTO_DM:-$(systui_desktop_opt AUTO_DM 1)}"
    current_dm=$(systui_desktop_dm); current_dm=${current_dm%% *}
    if [ "$auto_dm" = 1 ] && [ "$want_dm" != none ] && \
       { [ "${SYSTUI_DESKTOP_ROOT:-/}" = / ] || [ "${SYSTUI_DESKTOP_ALLOW_DM_SWITCH:-0}" = 1 ]; } && \
       [ "$current_dm" != "$want_dm" ]; then
        systui_desktop_set_dm "$want_dm" || return 1
    fi
    systui_desktop_smart_display_mode "$mode" || return 1
    systui_desktop_configure_session "$tag" || return 1
    dm=$(systui_desktop_dm); dm=${dm%% *}
    if [ "$dm" = sddm ]; then
        systui_desktop_write_sddm_session "$mode" "$session" || true
    fi
    if [ -n "$(systui_desktop_opt AUTOLOGIN_USER '')" ]; then
        systui_desktop_write_autologin "$(systui_desktop_opt AUTOLOGIN_USER '')" "$session" || true
    fi
    if [ "${SYSTUI_DESKTOP_LIVE_RESTART:-$(systui_desktop_opt LIVE_RESTART 0)}" = 1 ] && \
       systui_desktop_live_supported && [ "$dm" != none ]; then
        if tui_yesno "Apply desktop switch now" "Restart '$dm' now?\n\nThis ends the current graphical session. Your session preference is already saved."; then
            svc restart "$dm" || true
        fi
    fi
    return 0
}

systui_desktop_smart_report() { # <output-file>
    local installed recommend mode driver wayland dm auto_dm live tag
    installed=$(systui_desktop_installed_list)
    recommend=$(systui_desktop_smart_recommend || true)
    mode=$(systui_desktop_display_server)
    driver=$(systui_desktop_gpu_driver)
    wayland=$(systui_desktop_wayland_mode)
    dm=$(systui_desktop_dm)
    auto_dm="${SYSTUI_DESKTOP_AUTO_DM:-$(systui_desktop_opt AUTO_DM 1)}"
    live="${SYSTUI_DESKTOP_LIVE_RESTART:-$(systui_desktop_opt LIVE_RESTART 0)}"
    {
        printf 'SMART DESKTOP & DISPLAY PROFILE\n'
        printf 'Generated: %s\n\n' "$(date '+%F %T')"
        printf 'Package manager   : %s\n' "${PM:-unknown}"
        printf 'Init system       : %s\n' "${INIT:-unknown}"
        printf 'Managed root      : %s\n' "${SYSTUI_DESKTOP_ROOT:-/}"
        printf 'Active display    : %s\n' "$mode"
        printf 'Display manager   : %s\n' "$dm"
        printf 'Auto-login user   : %s\n' "$(systui_desktop_opt AUTOLOGIN_USER 'disabled')"
        printf 'Wayland policy    : %s\n' "$wayland"
        printf 'Xorg driver       : %s\n' "$driver"
        printf 'Installed envs    : %s\n' "${installed:-none}"
        printf 'Recommended env   : %s\n' "${recommend:-none}"
        printf 'Variant           : %s\n' "$(systui_desktop_variant_default)"
        printf 'Auto-switch DM    : %s\n' "$auto_dm"
        printf 'Live DM restart   : %s\n' "$live"
        printf 'Live switching    : %s\n' "$(systui_desktop_live_supported && echo available || echo config-only)"
        printf '\nENVIRONMENT CAPABILITIES\n'
        for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
            printf '  %-10s %-8s dm=%-8s %s\n' "$tag" \
                "$(systui_desktop_session_type "$tag")" \
                "$(systui_desktop_default_dm "$tag")" \
                "$(systui_desktop_status "$tag")"
        done
    } > "$1"
}

menu_desktop_smart_settings() {
    local c val current
    while true; do
        c=$(tui_menu_no_tags "Smart Desktop Settings" \
            "Automatic display manager: $(systui_desktop_opt AUTO_DM 1)  ·  live restart: $(systui_desktop_opt LIVE_RESTART 0)$(tui_hint_line Change)" \
            autodm      "Automatically switch display manager to match the session" \
            autologin   "Configure automatic login and user session" \
            liverestart "Ask to restart the display manager immediately on switch" \
            wayland     "Wayland policy — auto, on or off" \
            xorgdriver  "Xorg driver — auto or specific driver" \
            back        "Back") || return 0
        case "$c" in
            autodm|liverestart)
                current=$(systui_desktop_opt "$([ "$c" = autodm ] && echo AUTO_DM || echo LIVE_RESTART)" "$([ "$c" = autodm ] && echo 1 || echo 0)")
                if tui_yesno "Smart Desktop Setting" "Enable this option? Currently: $current"; then
                    systui_desktop_set_opt "$([ "$c" = autodm ] && echo AUTO_DM || echo LIVE_RESTART)" 1
                else
                    systui_desktop_set_opt "$([ "$c" = autodm ] && echo AUTO_DM || echo LIVE_RESTART)" 0
                fi ;;
            autologin) menu_desktop_autologin ;;
            wayland)
                current=$(systui_desktop_opt WAYLAND auto)
                val=$(tui_radio "Wayland Policy" "Choose Wayland availability:" \
                    auto "Detect DRM/compositor capability" "$([ "$current" = auto ] && echo on || echo off)" \
                    on   "Prefer Wayland sessions" "$([ "$current" = on ] && echo on || echo off)" \
                    off  "Prefer X11 sessions" "$([ "$current" = off ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                systui_desktop_set_opt WAYLAND "$val"
                systui_desktop_smart_display_mode auto >/dev/null || true ;;
            xorgdriver)
                current=$(systui_desktop_opt XORG_DRIVER auto)
                val=$(tui_radio "Xorg Driver" "Choose the Xorg device driver:" \
                    auto       "Detect from graphics hardware" "$([ "$current" = auto ] && echo on || echo off)" \
                    modesetting "Kernel modesetting (generic)" "$([ "$current" = modesetting ] && echo on || echo off)" \
                    fbdev      "Framebuffer (virtual / constrained)" "$([ "$current" = fbdev ] && echo on || echo off)" \
                    intel      "Intel i915 / Xe" "$([ "$current" = intel ] && echo on || echo off)" \
                    amdgpu     "AMD GPU" "$([ "$current" = amdgpu ] && echo on || echo off)" \
                    nouveau    "NVIDIA Nouveau" "$([ "$current" = nouveau ] && echo on || echo off)" \
                    vmwgfx     "VMware SVGA" "$([ "$current" = vmwgfx ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                systui_desktop_set_opt XORG_DRIVER "$val"
                [ "$val" = auto ] || systui_desktop_write_xorg_conf "$val" ;;
            back|'') return 0 ;;
        esac
    done
}

menu_desktop_smart() {
    local c val recommended tag
    local -a opts=()
    while true; do
        recommended=$(systui_desktop_smart_recommend || true)
        c=$(tui_menu_no_tags "Smart Desktop" \
            "Recommended: ${recommended:-none}  ·  Display: $(systui_desktop_display_server)  ·  DM: $(systui_desktop_dm)$(tui_hint_line Open)" \
            detect   "Inspect detected desktop, display server and driver" \
            switch   "Switch desktop session (matching DM and display mode)" \
            display  "Switch display mode — auto, X11 or Wayland" \
            autologin "Automatic login and user session" \
            settings "Smart desktop configuration options" \
            back     "Back") || return 0
        case "$c" in
            detect)
                local report="${SYSTUI_TMP:-/tmp}/systui-desktop-smart"
                systui_desktop_smart_report "$report"
                tui_text "Smart Desktop Profile" "$report" ;;
            switch)
                opts=()
                for tag in gnome plasma xfce lxqt cinnamon mate budgie deepin cosmic i3 sway; do
                    systui_desktop_installed "$tag" || continue
                    opts+=("$tag" "$(systui_desktop_status "$tag") $([ "$tag" = "$recommended" ] && echo '(recommended)')" "$([ "$tag" = "$recommended" ] && echo on || echo off)")
                done
                ((${#opts[@]})) || { tui_msg "Smart Desktop" "No desktop environment is installed yet."; continue; }
                val=$(tui_radio "Switch Desktop" "Choose the session to activate:" \
                    "${opts[@]}") || continue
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
                tui_msg "Display Mode" "Display mode set to '$applied' (Xorg driver: $(systui_desktop_gpu_driver)).\nA display manager restart or re-login is required to take effect." ;;
            autologin) menu_desktop_autologin ;;
            settings) menu_desktop_smart_settings ;;
            back|'') return 0 ;;
        esac
    done
}
