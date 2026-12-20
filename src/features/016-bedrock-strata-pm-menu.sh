# shellcheck shell=bash
# Bedrock stratum package-manager helpers for System Configuration.
#
# The scan-driven stratum menus live in 091-bedrock-full-strata-integration.sh
# (bedrock_systui_manager_menu) and 097-runtime-menu-cleanup.sh
# (bedrock_systui_package_managers_menu). This module is the helper library
# they use to run a stratum's own package manager through `brl`: command
# mapping, package-name validation, read-only queries, viewing and editing the
# stratum's configuration file. It no longer defines a second per-stratum menu
# or a second Package Configuration front door.

# Which Bedrock executable `brl` is available for stratum execution.
bedrock_stratum_pm_brl() { bedrock_aok_brl 2>/dev/null || return 1; }

# All installed strata, one per line (empty when inactive).
bedrock_stratum_pm_strata() {
    if declare -F bedrock_sysconfig_strata >/dev/null 2>&1; then
        bedrock_sysconfig_strata
    elif declare -F bedrock_aok_installed_strata >/dev/null 2>&1; then
        bedrock_aok_installed_strata
    fi
}

# Package manager name for a stratum (apt/apk/pacman/dnf/yum/zypper/xbps/emerge/opkg/unknown).
bedrock_stratum_pm_of() {
    local st="$1"
    if declare -F bedrock_sysconfig_stratum_pm >/dev/null 2>&1; then
        bedrock_sysconfig_stratum_pm "$st"
    else
        printf 'unknown\n'
    fi
}

# Run a read-only command inside a stratum and show it in a text viewer.
bedrock_stratum_pm_view() { # <title> <stratum> <shell-command...>
    local title="$1" st="$2" brl out rc=0
    shift 2
    brl=$(bedrock_stratum_pm_brl) || return 1
    out="${SYSTUI_TMP:?}/bedrock-stratum-pm.$$.txt"
    "$brl" strat -r "$st" /bin/sh -lc "$*" >"$out" 2>&1 || rc=$?
    sed -i 's/\x1b\[[0-9;]*[[:alpha:]]//g' "$out" 2>/dev/null || true
    [ -s "$out" ] || printf '(no output)\n' >"$out"
    tui_text "$title" "$out" || true
    rm -f "$out"
    return "$rc"
}

# Translate a generic package action into an in-stratum shell command for a
# given stratum's package manager.  Prints the command executed as root inside
# the stratum, or returns 1 when the manager has no mapping for the action.
bedrock_stratum_pm_command() { # <stratum> <pm> <action> [extra]
    local pm="$2" act="$3" extra="${4:-}"
    case "$pm" in
        apt)
            case "$act" in
                update) echo "apt-get update -qq && apt-get -y -q upgrade" ;;
                install) echo "apt-get install -y $extra" ;;
                remove) echo "apt-get remove -y $extra" ;;
                clean) echo "apt-get clean && apt-get autoclean" ;;
                audit) echo "dpkg --audit" ;;
                autoremove) echo "apt-get autoremove -y" ;;
                *) return 1 ;;
            esac
            ;;
        apk)
            case "$act" in
                update) echo "apk update && apk upgrade" ;;
                install) echo "apk add $extra" ;;
                remove) echo "apk del $extra" ;;
                clean) echo "apk cache clean" ;;
                audit) echo "apk audit" ;;
                autoremove) echo "apk cache clean" ;;
                *) return 1 ;;
            esac
            ;;
        pacman)
            case "$act" in
                update) echo "pacman -Syu --noconfirm" ;;
                install) echo "pacman -S --noconfirm --needed $extra" ;;
                remove) echo "pacman -R --noconfirm $extra" ;;
                clean) echo "pacman -Sc --noconfirm" ;;
                audit) echo "pacman -Qk" ;;
                autoremove) echo "pacman -Rns --noconfirm \$(pacman -Qtdq) 2>/dev/null || true" ;;
                *) return 1 ;;
            esac
            ;;
        dnf)
            case "$act" in
                update) echo "dnf -y upgrade" ;;
                install) echo "dnf -y install $extra" ;;
                remove) echo "dnf -y remove $extra" ;;
                clean) echo "dnf clean all" ;;
                audit) echo "rpm -Va | head -50" ;;
                autoremove) echo "dnf -y autoremove" ;;
                *) return 1 ;;
            esac
            ;;
        yum)
            case "$act" in
                update) echo "yum -y update" ;;
                install) echo "yum -y install $extra" ;;
                remove) echo "yum -y remove $extra" ;;
                clean) echo "yum clean all" ;;
                audit) echo "rpm -Va | head -50" ;;
                autoremove) echo "yum -y autoremove" ;;
                *) return 1 ;;
            esac
            ;;
        zypper)
            case "$act" in
                update) echo "zypper --non-interactive --no-gpg-checks dup -y" ;;
                install) echo "zypper --non-interactive install -y $extra" ;;
                remove) echo "zypper --non-interactive remove -y $extra" ;;
                clean) echo "zypper clean --all" ;;
                audit) echo "rpm -Va | head -50" ;;
                autoremove) echo "zypper --non-interactive rm -y --clean-deps $extra" ;;
                *) return 1 ;;
            esac
            ;;
        xbps)
            case "$act" in
                update) echo "xbps-install -Syu" ;;
                install) echo "xbps-install -y $extra" ;;
                remove) echo "xbps-remove -y $extra" ;;
                clean) echo "xbps-remove -yO" ;;
                audit) echo "xbps-pkgdb -a | head -50" ;;
                autoremove) echo "xbps-remove -oo" ;;
                *) return 1 ;;
            esac
            ;;
        emerge)
            case "$act" in
                update) echo "emerge --sync && emerge -uDN @world" ;;
                install) echo "emerge --ask=n $extra" ;;
                remove) echo "emerge --unmerge $extra" ;;
                clean) echo "emerge --depclean" ;;
                audit) echo "equery check '*' 2>/dev/null || true" ;;
                autoremove) echo "emerge --depclean" ;;
                *) return 1 ;;
            esac
            ;;
        opkg)
            case "$act" in
                update) echo "opkg update" ;;
                install) echo "opkg install $extra" ;;
                remove) echo "opkg remove $extra" ;;
                clean) echo "opkg clean" ;;
                audit) echo "opkg list-installed | head -50" ;;
                autoremove) echo "opkg clean" ;;
                *) return 1 ;;
            esac
            ;;
        *) return 1 ;;
    esac
}

# Validate a package-name list strictly (letters, digits, + . _ : @ / -).
# Empty or whitespace-only lists are rejected; every space-separated token must
# be a well-formed package name.
bedrock_stratum_pm_valid_pkgs() { # <space-separated packages>
    local p bad=0
    [ -n "${1//[[:space:]]/}" ] || return 1
    for p in $1; do
        case "$p" in *[!A-Za-z0-9+._:@/-]*|'') bad=1 ;; esac
    done
    [ "$bad" = 0 ]
}

bedrock_stratum_install_packages() { # <stratum> <space-separated packages>
    local st="$1" pkgs="$2" pm brl cmd
    [ -n "$st" ] || return 1
    bedrock_stratum_pm_valid_pkgs "$pkgs" || return 2
    brl=$(bedrock_stratum_pm_brl) || return 1
    pm=$(bedrock_stratum_pm_of "$st")
    [ "$pm" != unknown ] || { tui_msg "Install unavailable" "No supported package manager was detected in Bedrock stratum '$st'."; return 1; }
    cmd=$(bedrock_stratum_pm_command "$st" "$pm" install "$pkgs") || return 1
    run_cmd "Install into $st [$pm]: $pkgs" "$brl" strat -r "$st" /bin/sh -lc "$cmd"
}

# Edit the stratum's primary package-manager configuration file via TUI:
# stage it out, edit, then copy it back into the stratum.
bedrock_stratum_pm_edit_config() { # <stratum> <pm>
    local st="$1" pm="$2" f brl src
    case "$pm" in
        apt)    f=/etc/apt/apt.conf ;;
        apk)    f=/etc/apk/repositories ;;
        pacman) f=/etc/pacman.conf ;;
        dnf)    f=/etc/dnf/dnf.conf ;;
        yum)    f=/etc/yum.conf ;;
        zypper) f=/etc/zypp/zypper.conf ;;
        xbps)   f=/etc/xbps.d/00-repository-main.conf ;;
        emerge) f=/etc/portage/make.conf ;;
        opkg)   f=/etc/opkg/opkg.conf ;;
        *) tui_msg "Config" "No known config path for $pm in $st."; return 1 ;;
    esac
    tui_yesno "Edit config for $st" "Open '$f' inside the '$st' stratum for editing?" || return 0
    brl=$(bedrock_stratum_pm_brl) || return 1
    src="${SYSTUI_TMP:?}/bedrock-stratum-${st}-pmconf"
    : >"$src"
    "$brl" strat -r "$st" /bin/sh -lc "cat '$f' 2>/dev/null" >"$src" 2>/dev/null || true
    safe_edit "$src" || { rm -f "$src"; return 0; }
    "$brl" strat -r "$st" /bin/sh -lc "cat > '$f' 2>/dev/null" <"$src" >>"${SYSTUI_TMP:?}/pkg" 2>&1 || true
    rm -f "$src"
}

# In-stratum shell command for a read-only query of a stratum's manager
# (search, info or list). Prints the command line; returns 1 for an unknown
# manager or action.
bedrock_stratum_pm_query() { # <pm> <search|info|list> [term]
    local pm="$1" act="$2" t="${3:-}" q
    if declare -F bedrock_sysconfig_sh_quote >/dev/null 2>&1; then
        q=$(bedrock_sysconfig_sh_quote "$t")
    else
        q="'$(printf '%s' "$t" | sed "s/'/'\\''/g")'"
    fi
    case "$pm:$act" in
        apt:search)    printf 'apt-cache search -- %s | head -30\n' "$q" ;;
        apt:info)      printf 'apt-cache show %s | head -80\n' "$q" ;;
        apt:list)      printf 'dpkg-query -W | head -200\n' ;;
        apk:search)    printf 'apk search -v -- %s | head -30\n' "$q" ;;
        apk:info)      printf 'apk info -a %s | head -80\n' "$q" ;;
        apk:list)      printf 'apk info -v | head -200\n' ;;
        pacman:search) printf 'pacman -Ss -- %s | head -30\n' "$q" ;;
        pacman:info)   printf 'pacman -Si %s | head -80\n' "$q" ;;
        pacman:list)   printf 'pacman -Q | head -200\n' ;;
        dnf:search)    printf 'dnf -q search %s | head -30\n' "$q" ;;
        dnf:info)      printf 'dnf -q info %s | head -80\n' "$q" ;;
        dnf:list)      printf 'rpm -qa | head -200\n' ;;
        yum:search)    printf 'yum -q search %s | head -30\n' "$q" ;;
        yum:info)      printf 'yum -q info %s | head -80\n' "$q" ;;
        yum:list)      printf 'rpm -qa | head -200\n' ;;
        zypper:search) printf 'zypper --non-interactive --no-refresh search %s | head -30\n' "$q" ;;
        zypper:info)   printf 'zypper --non-interactive --no-refresh info %s | head -80\n' "$q" ;;
        zypper:list)   printf 'rpm -qa | head -200\n' ;;
        xbps:search)   printf 'xbps-query -Rs %s | head -30\n' "$q" ;;
        xbps:info)     printf 'xbps-query -RS %s | head -80\n' "$q" ;;
        xbps:list)     printf 'xbps-query -l | head -200\n' ;;
        emerge:search) printf 'emerge --search %s | head -30\n' "$q" ;;
        emerge:info)   printf 'emerge --search %s | head -80\n' "$q" ;;
        emerge:list)   printf 'qlist -Iv 2>/dev/null | head -200\n' ;;
        opkg:search)   printf 'opkg list | grep -i -- %s | head -30\n' "$q" ;;
        opkg:info)     printf 'opkg info %s | head -80\n' "$q" ;;
        opkg:list)     printf 'opkg list-installed | head -200\n' ;;
        *) return 1 ;;
    esac
}

return 0 2>/dev/null || true
