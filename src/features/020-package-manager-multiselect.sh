# shellcheck shell=bash
###############################################################################
# SYSTEM CONFIGURATION — PACKAGE MANAGER MULTI-INSTALL / UNINSTALL
###############################################################################

# The distribution-native managers come first so the full manager set (the same
# 26 managers the Package Managers menu lists) is visible in the checklist.
sysconfig_pm_multi_catalogue() {
    printf '%s\n' \
        'apt|apt-get|APT' 'pacman|pacman|pacman' 'dnf|dnf|DNF' 'yum|yum|YUM' \
        'zypper|zypper|zypper' 'apk|apk|apk' 'xbps|xbps-install|XBPS' 'emerge|emerge|Portage/emerge' \
        'aptfast|apt-fast|apt-fast' 'nala|nala|Nala' 'aptitude|aptitude|aptitude' \
        'flatpak|flatpak|Flatpak' 'snap|snap|Snap' 'pip|pip3|pip' 'pipx|pipx|pipx' \
        'npm|npm|npm' 'pnpm|pnpm|pnpm' 'yarn|yarn|Yarn' 'cargo|cargo|Cargo' \
        'gem|gem|RubyGems' 'composer|composer|Composer' 'go|go|Go' \
        'yay|yay|yay' 'paru|paru|paru' 'nix|nix|Nix' 'brew|brew|Homebrew/Linuxbrew'
}

# Distribution-native managers: listed in the install checklist, never offered
# for bulk removal (they belong to their own package manager's menu).
sysconfig_pm_multi_native() { # <tag>
    case "$1" in
        apt|pacman|dnf|yum|zypper|apk|xbps|emerge) return 0 ;;
        *) return 1 ;;
    esac
}

sysconfig_pm_multi_package() {
    case "$1" in
        aptfast) [ "${PM:-}" = apt ] && printf 'apt-fast\n' ;;
        nala) [ "${PM:-}" = apt ] && printf 'nala\n' ;;
        aptitude) [ "${PM:-}" = apt ] && printf 'aptitude\n' ;;
        flatpak) printf 'flatpak\n' ;; snap) printf 'snapd\n' ;;
        pip) case "${PM:-}" in apk) printf 'py3-pip\n';; pacman) printf 'python-pip\n';; *) printf 'python3-pip\n';; esac ;;
        pipx) case "${PM:-}" in pacman) printf 'python-pipx\n';; apk) printf 'py3-pipx\n';; *) printf 'pipx\n';; esac ;;
        npm) printf 'npm\n' ;; cargo) printf 'cargo\n' ;; gem) printf 'ruby\n' ;; composer) printf 'composer\n' ;;
        go) case "${PM:-}" in apt) printf 'golang-go\n';; dnf|yum|zypper) printf 'golang\n';; *) printf 'go\n';; esac ;;
        # Distribution-native managers: only where this host's package manager
        # is known to carry the other distribution's manager.
        apt)    case "${PM:-}" in apt|dnf|yum|apk) printf 'apt\n' ;; *) return 1 ;; esac ;;
        pacman) case "${PM:-}" in pacman) printf 'pacman\n' ;; apt) printf 'pacman-package-manager\n' ;; apk) printf 'pacman\n' ;; *) return 1 ;; esac ;;
        dnf)    case "${PM:-}" in dnf|apt|pacman) printf 'dnf\n' ;; *) return 1 ;; esac ;;
        yum)    case "${PM:-}" in yum|dnf|apt) printf 'yum\n' ;; *) return 1 ;; esac ;;
        zypper) case "${PM:-}" in zypper|apt|dnf|yum|pacman) printf 'zypper\n' ;; *) return 1 ;; esac ;;
        apk)    [ "${PM:-}" = apk ] && printf 'apk\n' || return 1 ;;
        xbps)   case "${PM:-}" in xbps|apk) printf 'xbps\n' ;; *) return 1 ;; esac ;;
        emerge) [ "${PM:-}" = emerge ] && printf 'portage\n' || return 1 ;;
        *) return 1 ;;
    esac
}

sysconfig_pm_multi_special_installer() {
    case "$1" in yay) printf 'menu_yay_install\n';; paru) printf 'menu_paru_install\n';; nix) printf 'menu_nix_install\n';; brew) printf 'menu_brew_install\n';; *) return 1;; esac
}

sysconfig_pm_multi_install() {
    local tag cmd label state selected pkg fn p
    local -a opts=() packages=() npm_globals=() specials=() dedup=()
    while IFS='|' read -r tag cmd label; do
        [ -n "$tag" ] || continue
        if command -v "$cmd" >/dev/null 2>&1; then state='installed'
        elif sysconfig_pm_multi_native "$tag"; then
            if sysconfig_pm_multi_package "$tag" >/dev/null 2>&1; then state='not installed'
            else state='not available for this distro'; fi
        elif sysconfig_pm_multi_package "$tag" >/dev/null 2>&1; then state='not installed'
        elif sysconfig_pm_multi_special_installer "$tag" >/dev/null 2>&1; then state='not installed — upstream installer'
        elif [ "$tag" = pnpm ] || [ "$tag" = yarn ]; then state='not installed — npm global install'
        else state='not available for this distro'; fi
        opts+=("$tag" "$label — $state" off)
    done <<< "$(sysconfig_pm_multi_catalogue)"
    selected=$(tui_check "Install package managers" "SPACE selects managers; ENTER installs selected missing managers." "${opts[@]}") || return 0
    selected=${selected//\"/}; [ -n "${selected//[[:space:]]/}" ] || return 0
    for tag in $selected; do
        while IFS='|' read -r p cmd label; do [ "$p" = "$tag" ] || continue; command -v "$cmd" >/dev/null 2>&1 && continue 2; break; done <<< "$(sysconfig_pm_multi_catalogue)"
        case "$tag" in pnpm|yarn) npm_globals+=("$tag");; yay|paru|nix|brew) specials+=("$tag");; *) pkg=$(sysconfig_pm_multi_package "$tag" 2>/dev/null || true); [ -n "$pkg" ] && packages+=("$pkg");; esac
    done
    if [ "${#packages[@]}" -gt 0 ]; then
        for pkg in "${packages[@]}"; do case " ${dedup[*]} " in *" $pkg "*) ;; *) dedup+=("$pkg");; esac; done
        [ "${#dedup[@]}" -eq 0 ] || pm_install "${dedup[@]}" || true
    fi
    if [ "${#npm_globals[@]}" -gt 0 ]; then
        command -v npm >/dev/null 2>&1 || pm_install npm || true
        command -v npm >/dev/null 2>&1 && run_cmd "Install npm package managers: ${npm_globals[*]}" npm install -g "${npm_globals[@]}" || true
    fi
    for tag in "${specials[@]}"; do fn=$(sysconfig_pm_multi_special_installer "$tag" 2>/dev/null || true); [ -n "$fn" ] && declare -F "$fn" >/dev/null 2>&1 && "$fn" || true; done
}

sysconfig_pm_multi_uninstall() {
    local tag cmd label selected pkg p
    local -a opts=() packages=() npm_globals=() dedup=()
    while IFS='|' read -r tag cmd label; do
        [ -n "$tag" ] || continue
        command -v "$cmd" >/dev/null 2>&1 || continue
        # A distribution-native manager is never removed in bulk: removing apt,
        # pacman, dnf or apk with the host's package manager is how a system
        # stops being a system.
        sysconfig_pm_multi_native "$tag" && continue
        opts+=("$tag" "$label — installed" off)
    done <<< "$(sysconfig_pm_multi_catalogue)"
    if [ "${#opts[@]}" -eq 0 ]; then tui_msg "Package Managers" "No removable package managers from the catalogue were detected."; return 0; fi
    selected=$(tui_check "Uninstall package managers" "SPACE selects installed managers; ENTER removes all selected managers. Native distribution managers are not offered here." "${opts[@]}") || return 0
    selected=${selected//\"/}; [ -n "${selected//[[:space:]]/}" ] || return 0
    for tag in $selected; do
        case "$tag" in
            pnpm|yarn) npm_globals+=("$tag") ;;
            yay|paru)
                pkg=$(sysconfig_pm_multi_package "$tag" 2>/dev/null || true)
                [ -n "$pkg" ] && packages+=("$pkg") || { command -v "$tag" >/dev/null 2>&1 && run_cmd "Uninstall $tag" "$tag" -Rns --noconfirm "$tag" || true; }
                ;;
            nix)
                tui_msg "Nix" "Nix uses a standalone multi-user/single-user installation. Use its individual package-manager menu for a safe removal."
                ;;
            brew)
                tui_msg "Homebrew" "Homebrew uses a standalone installation. Use its individual package-manager menu for a safe removal."
                ;;
            *) pkg=$(sysconfig_pm_multi_package "$tag" 2>/dev/null || true); [ -n "$pkg" ] && packages+=("$pkg") ;;
        esac
    done
    if [ "${#npm_globals[@]}" -gt 0 ] && command -v npm >/dev/null 2>&1; then
        run_cmd "Uninstall npm package managers: ${npm_globals[*]}" npm uninstall -g "${npm_globals[@]}" || true
    fi
    if [ "${#packages[@]}" -gt 0 ]; then
        for pkg in "${packages[@]}"; do case " ${dedup[*]} " in *" $pkg "*) ;; *) dedup+=("$pkg");; esac; done
        [ "${#dedup[@]}" -eq 0 ] || pm_remove "${dedup[@]}" || true
    fi
}

return 0 2>/dev/null || true
