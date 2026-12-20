# shellcheck shell=bash
# PHASE 85 — full Bedrock strata capability integration.
# When Bedrock is installed, inspect every stratum and surface discovered
# package managers/configuration paths directly in Systui's Packages menu.

BEDROCK_SYSTUI_CAP_CACHE=${BEDROCK_SYSTUI_CAP_CACHE:-/bedrock/etc/systui-strata-capabilities.cache}

bedrock_systui_is_installed() {
    [ -d /bedrock/strata ] && declare -F bedrock_aok_brl >/dev/null 2>&1 && bedrock_aok_brl >/dev/null 2>&1
}

bedrock_systui_strata() {
    local p
    [ -d /bedrock/strata ] || return 0
    for p in /bedrock/strata/*; do
        [ -d "$p" ] || continue
        case "${p##*/}" in .*|bedrock) continue ;; esac
        printf '%s\n' "${p##*/}"
    done | LC_ALL=C sort -u
}

bedrock_systui_stratum_root() { printf '/bedrock/strata/%s\n' "$1"; }

bedrock_systui_has_cmd() { # <stratum> <command>
    local root cmd p
    root=$(bedrock_systui_stratum_root "$1")
    cmd="$2"
    for p in bin sbin usr/bin usr/sbin usr/local/bin usr/local/sbin nix/var/nix/profiles/default/bin; do
        [ -x "$root/$p/$cmd" ] && return 0
    done
    return 1
}

bedrock_systui_pm_config_path() { # <stratum> <manager>
    local st="$1" pm="$2" root
    root=$(bedrock_systui_stratum_root "$st")
    case "$pm" in
        apt) [ -e "$root/etc/apt/apt.conf" ] && printf '/etc/apt/apt.conf\n' || printf '/etc/apt/sources.list\n' ;;
        aptfast) printf '/etc/apt-fast.conf\n' ;;
        aptitude) printf '/etc/apt/apt.conf\n' ;;
        nala) printf '/etc/nala/nala.conf\n' ;;
        yay) printf '/root/.config/yay/config.json\n' ;;
        paru) printf '/etc/paru.conf\n' ;;
        snap) printf '/etc/snapd/snapd.conf\n' ;;
        apk) printf '/etc/apk/repositories\n' ;;
        pacman) printf '/etc/pacman.conf\n' ;;
        dnf) printf '/etc/dnf/dnf.conf\n' ;;
        yum) printf '/etc/yum.conf\n' ;;
        zypper) printf '/etc/zypp/zypper.conf\n' ;;
        xbps) printf '/etc/xbps.d/00-repository-main.conf\n' ;;
        emerge) printf '/etc/portage/make.conf\n' ;;
        opkg) printf '/etc/opkg/opkg.conf\n' ;;
        nix) printf '/etc/nix/nix.conf\n' ;;
        flatpak) printf '/var/lib/flatpak/repo/config\n' ;;
        pip|pip3) printf '/etc/pip.conf\n' ;;
        npm) printf '/etc/npmrc\n' ;;
        yarn) printf '/etc/yarnrc\n' ;;
        pnpm) printf '/etc/pnpmrc\n' ;;
        cargo) printf '/root/.cargo/config.toml\n' ;;
        go) printf '/root/.config/go/env\n' ;;
        gem) printf '/etc/gemrc\n' ;;
        composer) printf '/root/.config/composer/config.json\n' ;;
        pipx) printf '/root/.config/pipx/config\n' ;;
        brew) printf '/root/.config/homebrew/brew.env\n' ;;
        *) return 1 ;;
    esac
}

bedrock_systui_manager_rows_for() { # <stratum> -> stratum|manager|class|config
    local st="$1" pm cfg
    for pm in apt nala apk pacman dnf yum zypper xbps emerge opkg aptfast aptitude yay paru snap nix flatpak pip3 pip pipx npm yarn pnpm cargo go gem composer brew; do
        bedrock_systui_has_cmd "$st" "$pm" || continue
        cfg=$(bedrock_systui_pm_config_path "$st" "$pm" 2>/dev/null || true)
        case "$pm" in
            apt|nala|apk|pacman|dnf|yum|zypper|xbps|emerge|opkg|nix) printf '%s|%s|system|%s\n' "$st" "$pm" "$cfg" ;;
            *) printf '%s|%s|secondary|%s\n' "$st" "$pm" "$cfg" ;;
        esac
    done
}

bedrock_systui_scan_capabilities() {
    local tmp st
    bedrock_systui_is_installed || return 1
    mkdir -p "${BEDROCK_SYSTUI_CAP_CACHE%/*}" || return 1
    tmp=$(mktemp "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/bedrock-caps.XXXXXX") || return 1
    {
        printf '# schema=1\n'
        printf '# stratum|manager|class|config\n'
        while IFS= read -r st; do
            [ -n "$st" ] || continue
            bedrock_systui_manager_rows_for "$st"
        done <<< "$(bedrock_systui_strata)"
    } > "$tmp"
    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$BEDROCK_SYSTUI_CAP_CACHE"
}

bedrock_systui_capability_rows() {
    bedrock_systui_is_installed || return 0
    [ -r "$BEDROCK_SYSTUI_CAP_CACHE" ] || bedrock_systui_scan_capabilities >/dev/null 2>&1 || true
    grep -Ev '^[[:space:]]*(#|$)' "$BEDROCK_SYSTUI_CAP_CACHE" 2>/dev/null || true
}

bedrock_systui_exec() { # <stratum> <command-string>
    local st="$1" cmd="$2" brl
    brl=$(bedrock_aok_brl) || return 1
    "$brl" strat -r "$st" /bin/sh -lc "$cmd"
}

bedrock_systui_quote() {
    printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\''/g")"
}

bedrock_systui_install_command() { # <manager> <validated package list>
    local pm="$1" pkgs="$2"
    case "$pm" in
        apt) printf 'apt-get install -y -- %s\n' "$pkgs" ;;
        aptfast) printf 'apt-fast install -y %s\n' "$pkgs" ;;
        aptitude) printf 'aptitude install -y %s\n' "$pkgs" ;;
        nala) printf 'nala install -y %s\n' "$pkgs" ;;
        yay) printf 'yay -S --noconfirm %s\n' "$pkgs" ;;
        paru) printf 'paru -S --noconfirm %s\n' "$pkgs" ;;
        snap) printf 'snap install %s\n' "$pkgs" ;;
        apk) printf 'apk add -- %s\n' "$pkgs" ;;
        pacman) printf 'pacman -S --noconfirm --needed -- %s\n' "$pkgs" ;;
        dnf) printf 'dnf install -y -- %s\n' "$pkgs" ;;
        yum) printf 'yum install -y -- %s\n' "$pkgs" ;;
        zypper) printf 'zypper --non-interactive install -- %s\n' "$pkgs" ;;
        xbps) printf 'xbps-install -Sy -- %s\n' "$pkgs" ;;
        emerge) printf 'emerge --ask=n %s\n' "$pkgs" ;;
        opkg) printf 'opkg install %s\n' "$pkgs" ;;
        nix) printf 'nix profile install %s\n' "$pkgs" ;;
        flatpak) printf 'flatpak install -y %s\n' "$pkgs" ;;
        pip|pip3) printf '%s install %s\n' "$pm" "$pkgs" ;;
        pipx) printf 'pipx install %s\n' "$pkgs" ;;
        go) printf 'go install %s\n' "$pkgs" ;;
        npm) printf 'npm install -g %s\n' "$pkgs" ;;
        yarn) printf 'yarn global add %s\n' "$pkgs" ;;
        pnpm) printf 'pnpm add -g %s\n' "$pkgs" ;;
        cargo) printf 'cargo install %s\n' "$pkgs" ;;
        gem) printf 'gem install %s\n' "$pkgs" ;;
        composer) printf 'composer global require %s\n' "$pkgs" ;;
        brew) printf 'brew install %s\n' "$pkgs" ;;
        *) return 1 ;;
    esac
}

bedrock_systui_valid_packages() {
    local p
    [ -n "${1//[[:space:]]/}" ] || return 1
    for p in $1; do
        case "$p" in *[!A-Za-z0-9+._:@/=-]*|'') return 1 ;; esac
    done
}

bedrock_systui_edit_config() { # <stratum> <manager> <config-path>
    local st="$1" pm="$2" cfg="$3" root file
    [ -n "$cfg" ] || { tui_msg "Bedrock config" "No known config path for $pm in $st."; return 1; }
    root=$(bedrock_systui_stratum_root "$st")
    file="$root$cfg"
    mkdir -p "${file%/*}" || return 1
    [ -e "$file" ] || : > "$file"
    if declare -F safe_edit >/dev/null 2>&1; then safe_edit "$file"; else "${EDITOR:-vi}" "$file"; fi
}

# The one per-stratum package-manager menu. It is driven by the capability scan
# (stratum, manager, class, config path) and covers the configuration checklist,
# install, update, remove, search, info, list, autoremove, clean, audit, the raw
# config file, a stratum shell and a rescans. The in-stratum commands come from
# 016-bedrock-strata-pm-menu.sh (bedrock_stratum_pm_command / _query / _view).
bedrock_systui_manager_menu() { # <stratum> <manager> <class> <config>
    local st="$1" pm="$2" class="$3" cfg="$4" c pkgs cmd out t
    while true; do
        c=$(tui_menu "Bedrock: $st [$pm]" "Detected in stratum '$st' ($class manager)." \
            config "Configuration options (SPACE to select)" \
            install "Install package(s) with $pm" \
            update "Update and upgrade packages in $st" \
            remove "Remove package(s) from $st" \
            search "Search for a package" \
            info "Show package information" \
            list "List installed packages" \
            autoremove "Remove orphaned packages" \
            clean "Clean package caches" \
            audit "Verify package database" \
            file "View/edit $pm configuration file" \
            shell "Open shell in $st" \
            refresh "Rescan all Bedrock strata" \
            back "Back") || return 0
        case "$c" in
            config)
                # Native managers get the same space-to-select checklist as the
                # host, evaluated against the stratum's own configuration files.
                if declare -F pm_stratum_advanced_menu >/dev/null 2>&1; then
                    pm_stratum_advanced_menu "$st" "$pm" || true
                else
                    tui_msg "Stratum configuration" "The configuration checklists are unavailable."
                fi
                ;;
            install)
                pkgs=$(tui_input "Install via $st/$pm" "Package names:" "") || continue
                bedrock_systui_valid_packages "$pkgs" || { tui_msg "Invalid packages" "Use package-name tokens only."; continue; }
                cmd=$(bedrock_systui_install_command "$pm" "$pkgs") || { tui_msg "Unsupported" "No install mapping for $pm."; continue; }
                run_cmd "Install in Bedrock stratum $st via $pm" bedrock_systui_exec "$st" "$cmd" || true
                ;;
            update)
                cmd=$(bedrock_stratum_pm_command "$st" "$pm" update 2>/dev/null || true)
                if [ -n "$cmd" ]; then run_cmd "Update $st [$pm]" bedrock_systui_exec "$st" "$cmd" || true
                else tui_msg "Unavailable" "No update command is defined for $pm in $st."; fi
                ;;
            remove)
                pkgs=$(tui_input "Remove from $st" "Package names (space-separated):" "") || continue
                [ -n "${pkgs//[[:space:]]/}" ] || continue
                if ! bedrock_stratum_pm_valid_pkgs "$pkgs"; then tui_msg "Invalid packages" "Use package-name tokens only."; continue; fi
                cmd=$(bedrock_stratum_pm_command "$st" "$pm" remove "$pkgs" 2>/dev/null || true)
                if [ -z "$cmd" ]; then tui_msg "Unavailable" "No remove command is defined for $pm in $st."; continue; fi
                tui_yesno "Remove from $st" "Remove '$pkgs' from the '$st' stratum [$pm]?" || continue
                run_cmd "Remove from $st [$pm]: $pkgs" bedrock_systui_exec "$st" "$cmd" || true
                ;;
            search)
                t=$(tui_input "Search in $st" "Term:" "") || continue
                [ -n "$t" ] || continue
                cmd=$(bedrock_stratum_pm_query "$pm" search "$t" 2>/dev/null || true)
                if [ -n "$cmd" ]; then bedrock_stratum_pm_view "Search $st [$pm]: $t" "$st" "$cmd" || true; fi
                ;;
            info)
                t=$(tui_input "Info in $st" "Package:" "") || continue
                [ -n "$t" ] || continue
                cmd=$(bedrock_stratum_pm_query "$pm" info "$t" 2>/dev/null || true)
                if [ -n "$cmd" ]; then bedrock_stratum_pm_view "Info $st [$pm]: $t" "$st" "$cmd" || true; fi
                ;;
            list)
                cmd=$(bedrock_stratum_pm_query "$pm" list 2>/dev/null || true)
                if [ -n "$cmd" ]; then bedrock_stratum_pm_view "Installed in $st [$pm]" "$st" "$cmd" || true; fi
                ;;
            autoremove)
                cmd=$(bedrock_stratum_pm_command "$st" "$pm" autoremove 2>/dev/null || true)
                if [ -z "$cmd" ]; then tui_msg "Unavailable" "No autoremove command is defined for $pm in $st."; continue; fi
                tui_yesno "Autoremove in $st" "Remove orphaned packages from the '$st' stratum [$pm]?" || continue
                run_cmd "Autoremove in $st [$pm]" bedrock_systui_exec "$st" "$cmd" || true
                ;;
            clean)
                cmd=$(bedrock_stratum_pm_command "$st" "$pm" clean 2>/dev/null || true)
                if [ -n "$cmd" ]; then run_cmd "Clean caches in $st [$pm]" bedrock_systui_exec "$st" "$cmd" || true; fi
                ;;
            audit)
                cmd=$(bedrock_stratum_pm_command "$st" "$pm" audit 2>/dev/null || true)
                if [ -n "$cmd" ]; then bedrock_stratum_pm_view "Audit $st [$pm]" "$st" "$cmd" || true; fi
                ;;
            file)
                if [ -n "$cfg" ] && [ -r "$(bedrock_systui_stratum_root "$st")$cfg" ]; then
                    c=$(tui_menu "$st/$pm config" "Path: $cfg" view "View config" edit "Edit config" back "Back") || continue
                    case "$c" in
                        view)
                            out="${SYSTUI_TMP:?}/bedrock-config-${st}-${pm}"
                            cp "$(bedrock_systui_stratum_root "$st")$cfg" "$out" 2>/dev/null || printf '(not present)\n' > "$out"
                            tui_text "$st/$pm config" "$out"
                            ;;
                        edit) bedrock_systui_edit_config "$st" "$pm" "$cfg" ;;
                    esac
                else
                    bedrock_systui_edit_config "$st" "$pm" "$cfg"
                fi
                ;;
            shell)
                clear
                bedrock_systui_exec "$st" 'exec ${SHELL:-/bin/sh}' || true
                ;;
            refresh) bedrock_systui_scan_capabilities && tui_msg "Bedrock integration" "Strata capabilities rescanned." ;;
            back|'') return 0 ;;
        esac
    done
}

# Final nested Bedrock package-manager browser. Rebuild options each iteration
# so a rescan immediately updates the visible list and deduplicate identical
# stratum/manager rows produced by overlapping detection paths.
bedrock_systui_package_managers_menu() {
    local c st pm class cfg key seen rows

    if ! bedrock_systui_is_installed 2>/dev/null; then
        tui_msg "Bedrock package managers" "Bedrock is not installed or no Bedrock strata are available."
        return 0
    fi

    while true; do
        local -a opts=()
        seen='|'
        bedrock_systui_scan_capabilities >/dev/null 2>&1 || true
        rows=$(bedrock_systui_capability_rows)

        while IFS='|' read -r st pm class cfg; do
            [ -n "$st" ] && [ -n "$pm" ] || continue
            key="br_${st}_${pm}"
            key=${key//[^A-Za-z0-9_]/_}
            case "$seen" in *"|$key|"*) continue ;; esac
            seen+="$key|"
            opts+=("$key" "$st → $pm [$class]")
        done <<< "$rows"

        if [ "${#opts[@]}" -eq 0 ]; then
            tui_msg "Bedrock package managers" "No package managers were detected in the installed Bedrock strata."
            return 0
        fi

        opts+=(rescan "Rescan Bedrock strata capabilities" back "Back")
        c=$(tui_menu "Bedrock strata package managers" \
            "Package managers discovered across installed Bedrock strata:" \
            "${opts[@]}") || return 0

        case "$c" in
            rescan)
                if bedrock_systui_scan_capabilities; then
                    tui_msg "Bedrock integration" "Strata capabilities rescanned."
                fi
                continue
                ;;
            back|'') return 0 ;;
            br_*)
                while IFS='|' read -r st pm class cfg; do
                    key="br_${st}_${pm}"
                    key=${key//[^A-Za-z0-9_]/_}
                    [ "$key" = "$c" ] || continue
                    bedrock_systui_manager_menu "$st" "$pm" "$class" "$cfg"
                    break
                done <<< "$rows"
                ;;
        esac
    done
}

bedrock_systui_integrated_packages_menu() {
    local c st pm class cfg key
    local -a opts=()
    bedrock_systui_scan_capabilities >/dev/null 2>&1 || true
    opts+=(native "Host package/config menus [${PM:-unknown}]")
    while IFS='|' read -r st pm class cfg; do
        [ -n "$st" ] && [ -n "$pm" ] || continue
        key="br_${st}_${pm}"
        key=${key//[^A-Za-z0-9_]/_}
        opts+=("$key" "$st → $pm [$class]")
    done <<< "$(bedrock_systui_capability_rows)"
    opts+=(rescan "Rescan Bedrock strata capabilities" back "Back")

    while true; do
        c=$(tui_menu "Packages — host + Bedrock" "Bedrock is installed; package managers discovered in strata are integrated below." "${opts[@]}") || return 0
        case "$c" in
            native) _systui_packages_before_bedrock_full_integration ;;
            rescan)
                bedrock_systui_scan_capabilities && tui_msg "Bedrock integration" "Strata capabilities rescanned. Reopen Packages to refresh the list."
                ;;
            back|'') return 0 ;;
            br_*)
                while IFS='|' read -r st pm class cfg; do
                    key="br_${st}_${pm}"; key=${key//[^A-Za-z0-9_]/_}
                    [ "$key" = "$c" ] || continue
                    bedrock_systui_manager_menu "$st" "$pm" "$class" "$cfg"
                    break
                done <<< "$(bedrock_systui_capability_rows)"
                ;;
        esac
    done
}

if declare -F menu_packages >/dev/null 2>&1 && ! declare -F _systui_packages_before_bedrock_full_integration >/dev/null 2>&1; then
    _systui_saved_fn=$(declare -f menu_packages)
    _systui_saved_fn=${_systui_saved_fn/#menu_packages /_systui_packages_before_bedrock_full_integration }
    eval "$_systui_saved_fn"
    unset _systui_saved_fn
fi
menu_packages() {
    if bedrock_systui_is_installed; then
        bedrock_systui_integrated_packages_menu
    else
        _systui_packages_before_bedrock_full_integration
    fi
}

if declare -F bedrock_aok_compat_finalize >/dev/null 2>&1 && ! declare -F _bedrock_aok_compat_finalize_before_full_integration >/dev/null 2>&1; then
    _systui_saved_fn=$(declare -f bedrock_aok_compat_finalize)
    _systui_saved_fn=${_systui_saved_fn/#bedrock_aok_compat_finalize /_bedrock_aok_compat_finalize_before_full_integration }
    eval "$_systui_saved_fn"
    unset _systui_saved_fn
    bedrock_aok_compat_finalize() {
        _bedrock_aok_compat_finalize_before_full_integration "$@"
        bedrock_systui_scan_capabilities >/dev/null 2>&1 || true
    }
fi


# --- install targets, stratum multi-install and the obsolete front door -----

# Only offer install targets that Systui can actually operate. Previously a
# stratum with no recognized system package manager appeared as [unknown] and
# failed only after the user selected it.
systui_bedrock_install_target_menu() { # [thing]
    local thing="${1:-software}" st pm picked
    local -a opts=(host "Host system [${PM:-native}]" on)

    systui_bedrock_install_active || {
        printf 'host\n'
        return 0
    }

    while IFS= read -r st; do
        [ -n "$st" ] || continue
        pm=$(systui_bedrock_stratum_pm "$st" 2>/dev/null || true)
        [ -n "$pm" ] || continue
        opts+=("stratum:$st" "Bedrock stratum: $st [$pm]" off)
    done <<< "$(systui_bedrock_install_strata)"

    [ "${#opts[@]}" -gt 3 ] || {
        printf 'host\n'
        return 0
    }

    picked=$(tui_radio "Install target — $thing" \
        "Choose where this installation should be performed (SPACE selects):" \
        "${opts[@]}") || return 1
    printf '%s\n' "$picked"
}

# Multi-select already expresses consent to install the selected managers. Use
# one confirmation for the whole batch instead of another yes/no per manager.
systui_bedrock_stratum_multi_pm_install() { # <stratum>
    local st="$1" selected tag label pm pkg summary=''
    local -a opts=() packages=()

    pm=$(systui_bedrock_stratum_pm "$st" 2>/dev/null || true)
    [ -n "$pm" ] || {
        tui_msg "Install unavailable" "No supported system package manager was detected in Bedrock stratum '$st'."
        return 1
    }

    while IFS='|' read -r tag _ label; do
        [ -n "$tag" ] || continue
        pkg=$(systui_bedrock_pkg_name "$pm" "$tag" 2>/dev/null || true)
        [ -n "$pkg" ] || continue
        opts+=("$tag" "$label → $pkg" off)
    done <<< "$(sysconfig_pm_multi_catalogue)"

    [ "${#opts[@]}" -gt 0 ] || {
        tui_msg "Package managers" "No package-manager installs are mapped for '$st' [$pm]."
        return 0
    }

    selected=$(tui_check "Install package managers in $st" \
        "SPACE selects managers; ENTER continues with the selected batch." \
        "${opts[@]}") || return 0
    selected=${selected//\"/}
    [ -n "${selected//[[:space:]]/}" ] || return 0

    for tag in $selected; do
        pkg=$(systui_bedrock_pkg_name "$pm" "$tag" 2>/dev/null || true)
        [ -n "$pkg" ] || continue
        packages+=("$pkg")
        summary+="${summary:+, }$tag"
    done

    [ "${#packages[@]}" -gt 0 ] || return 0
    tui_yesno "Install in $st" \
        "Install the selected package managers in Bedrock stratum '$st' using $pm?\n\n$summary" || return 0

    for pkg in "${packages[@]}"; do
        systui_bedrock_pm_install_raw "$st" "$pkg" || true
    done
}

# The phase-85 host+Bedrock front door was superseded by phase 86. Keeping the
# helper defined serves no runtime purpose and makes introspection report a
# second package front door, so remove only that obsolete private entry point.
unset -f bedrock_systui_integrated_packages_menu 2>/dev/null || true

return 0 2>/dev/null || true
