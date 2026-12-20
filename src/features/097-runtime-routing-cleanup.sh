# shellcheck shell=bash
# PHASE 93 — final routing cleanup after menu consolidation.

# Translate only well-known distro-specific package aliases before a raw
# pm_install request crosses from the host into a different Bedrock stratum.
# Unknown package names are deliberately preserved verbatim.
systui_bedrock_cross_pkg_alias() { # <target-pm> <package>
    local pm="$1" pkg="$2" canonical=''
    case "$pkg" in
        tigervnc-standalone-server) canonical=tigervnc ;;
        python3-pip|python-pip|py3-pip) canonical=pip ;;
        golang-go|golang) canonical=go ;;
        docker.io|moby-engine) canonical=docker ;;
        python3) canonical=python ;;
        nodejs) canonical=node ;;
        ruby) canonical=gem ;;
        snapd) canonical=snap ;;
    esac
    if [ -n "$canonical" ]; then
        systui_bedrock_pkg_name "$pm" "$canonical" 2>/dev/null || printf '%s\n' "$pkg"
    else
        printf '%s\n' "$pkg"
    fi
}

if declare -F systui_bedrock_pm_install_raw >/dev/null 2>&1 \
    && ! declare -F _systui_bedrock_pm_install_raw_before_alias_cleanup >/dev/null 2>&1; then
    _systui_saved_fn=$(declare -f systui_bedrock_pm_install_raw)
    _systui_saved_fn=${_systui_saved_fn/#systui_bedrock_pm_install_raw /_systui_bedrock_pm_install_raw_before_alias_cleanup }
    eval "$_systui_saved_fn"
    unset _systui_saved_fn
fi

systui_bedrock_pm_install_raw() { # <stratum> <packages...>
    local st="$1" pm p mapped
    local -a normalized=()
    shift
    [ "$#" -gt 0 ] || return 1
    pm=$(systui_bedrock_stratum_pm "$st" 2>/dev/null || true)
    [ -n "$pm" ] || {
        tui_msg "Install unavailable" "No supported package manager was detected in Bedrock stratum '$st'."
        return 1
    }
    for p in "$@"; do
        mapped=$(systui_bedrock_cross_pkg_alias "$pm" "$p")
        normalized+=("$mapped")
    done
    _systui_bedrock_pm_install_raw_before_alias_cleanup "$st" "${normalized[@]}"
}

# Ensure the init utility installer feature is available even in builds where
# phase 80 was omitted from the generated/source list. This keeps the final
# Services menu from calling an undefined function.
systui_ensure_init_installer_loaded() {
    declare -F sysconfig_install_init_provider >/dev/null 2>&1 \
        && declare -F sysconfig_remove_init_provider >/dev/null 2>&1 \
        && return 0

    local f base
    for f in \
        "${SYSTUI_ROOT:-}/src/features/084-sysconfig-init-utility-installer.sh" \
        "${SCRIPT_DIR:-}/features/084-sysconfig-init-utility-installer.sh" \
        "${BASE_DIR:-}/src/features/084-sysconfig-init-utility-installer.sh"; do
        [ -n "$f" ] || continue
        [ -r "$f" ] || continue
        # shellcheck disable=SC1090
        . "$f"
        declare -F sysconfig_install_init_provider >/dev/null 2>&1 && return 0
    done

    # Resolve relative to this feature file when BASH_SOURCE is available.
    base=${BASH_SOURCE[0]%/*}
    f="$base/084-sysconfig-init-utility-installer.sh"
    if [ -r "$f" ]; then
        # shellcheck disable=SC1090
        . "$f"
    fi

    if ! declare -F sysconfig_install_init_provider >/dev/null 2>&1; then
        tui_msg "Init installer unavailable" \
            "SystUI could not load src/features/084-sysconfig-init-utility-installer.sh. Update/reinstall SystUI so the init installer feature is included."
        return 1
    fi
    return 0
}

return 0 2>/dev/null || true
