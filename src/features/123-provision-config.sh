# shellcheck shell=bash
###############################################################################
# ULTIMATE PROVISION — package set, service configuration and status accuracy
#
# Two things this fixes:
#
#  1. `script_provision_tool_status` compared the installed tool with the
#     *pristine* bundled script, but the installer applies compatibility patches
#     (init detection, non-blocking APT, APT batching). The patched copy can
#     therefore never match, so every visit reported "update available or locally
#     modified" and Quick setup reinstalled every time. Status now compares
#     against the expected patched content.
#  2. The provisioned package set and service pass were fixed in the script with
#     no way to tune them from systui. Extra/excluded packages and the service
#     pass are now configurable, persisted with the other provision settings and
#     passed to the script through the environment; PROVISION_DRY_RUN=1 lets the
#     package set be previewed without changing anything.
###############################################################################

# standalone safety: pull in the alias helper when this feature is sourced
# without core/common.sh (tests, reduced builds).
if ! declare -F systui_alias_function >/dev/null 2>&1; then
    _systui_alias_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/core/alias.sh"
    # shellcheck disable=SC1090
    [ -r "$_systui_alias_mod" ] && . "$_systui_alias_mod"
    unset _systui_alias_mod
fi

# The installed tool with the same compatibility patches the installer applies.
# No process substitution: this runs on hosts without /dev/fd.
script_provision_expected_file() {
    local out fn
    out="${SYSTUI_TMP:-${TMPDIR:-/tmp}}/.systui-provision-expected.$$"
    install -m 0755 "$(script_provision_source_path)" "$out" 2>/dev/null || return 1
    for fn in script_provision_patch_init_detection \
              script_provision_patch_apt_nonblocking \
              script_provision_patch_apt_batches; do
        declare -F "$fn" >/dev/null 2>&1 || continue
        "$fn" "$out" >/dev/null 2>&1 || true
    done
    printf '%s\n' "$out"
}

# Compare against the expected content, not the pristine payload.
script_provision_tool_status() {
    local expected status
    if [ ! -f "$(script_provision_tool_path)" ]; then
        printf '%s\n' "not installed"
        return 0
    fi
    expected=$(script_provision_expected_file)
    if [ -n "$expected" ] && cmp -s "$expected" "$(script_provision_tool_path)"; then
        status="installed (current)"
    else
        status="installed (update available or locally modified)"
    fi
    [ -z "$expected" ] || rm -f -- "$expected" 2>/dev/null || true
    printf '%s\n' "$status"
}

# --- package set and service configuration -----------------------------------

script_provision_defaults_extra() {
    : "${SCRIPT_PROV_EXTRA_PKGS:=}"
    : "${SCRIPT_PROV_SKIP_PKGS:=}"
    : "${SCRIPT_PROV_SKIP_SERVICES:=0}"
}

if declare -F script_provision_load >/dev/null 2>&1 \
    && ! declare -F _systui_prov_base_load >/dev/null 2>&1; then
    systui_alias_function script_provision_load _systui_prov_base_load
fi
script_provision_load() {
    _systui_prov_base_load
    local config_file key value
    config_file=$(script_provision_config_file)
    if [ -r "$config_file" ]; then
        while IFS='=' read -r key value || [ -n "$key" ]; do
            case "$key" in
                SCRIPT_PROV_EXTRA_PKGS)     SCRIPT_PROV_EXTRA_PKGS="$value" ;;
                SCRIPT_PROV_SKIP_PKGS)      SCRIPT_PROV_SKIP_PKGS="$value" ;;
                SCRIPT_PROV_SKIP_SERVICES)  SCRIPT_PROV_SKIP_SERVICES="$value" ;;
            esac
        done < "$config_file"
    fi
    # Values edited by hand get the same checks as values typed in the menu.
    case "${SCRIPT_PROV_EXTRA_PKGS-}" in *[!\ A-Za-z0-9_.:@+/-]*) SCRIPT_PROV_EXTRA_PKGS='' ;; esac
    case "${SCRIPT_PROV_SKIP_PKGS-}" in *[!\ A-Za-z0-9_.:@+/-]*) SCRIPT_PROV_SKIP_PKGS='' ;; esac
    case "${SCRIPT_PROV_SKIP_SERVICES-}" in 0|1) ;; *) SCRIPT_PROV_SKIP_SERVICES=0 ;; esac
    script_provision_defaults_extra
}

# Called by the base script_provision_save, which stages and renames the file.
script_provision_save_extra() {
    local key value
    for key in SCRIPT_PROV_EXTRA_PKGS SCRIPT_PROV_SKIP_PKGS SCRIPT_PROV_SKIP_SERVICES; do
        value=${!key-}
        case "$value" in *[!\ A-Za-z0-9_.:@+/-]*) return 1 ;; esac
        printf '%s=%s\n' "$key" "$value" || return 1
    done
}

script_provision_packages_menu() {
    local c value
    while true; do
        c=$(tui_menu "Provision package set" \
            "Tune what Ultimate Provision installs. Names are space-separated and use the host distribution's own package names." \
            extra "Extra packages: ${SCRIPT_PROV_EXTRA_PKGS:-none}" \
            skip "Excluded packages: ${SCRIPT_PROV_SKIP_PKGS:-none}" \
            services "Service configuration: $([ "$SCRIPT_PROV_SKIP_SERVICES" = 1 ] && echo disabled || echo enabled)" \
            preview "Preview the package set (dry run, changes nothing)" \
            back "Save and return") || { script_provision_save; return 0; }
        case "$c" in
            extra)
                value=$(tui_input "Extra packages" \
                    "Packages to add to the provision set (space-separated; blank to clear):" \
                    "$SCRIPT_PROV_EXTRA_PKGS") || continue
                case "$value" in
                    *[!\ A-Za-z0-9_.:@+/-]*) tui_msg "Invalid package list" "Use package names separated by spaces." ;;
                    *) SCRIPT_PROV_EXTRA_PKGS="$value" ;;
                esac
                ;;
            skip)
                value=$(tui_input "Excluded packages" \
                    "Packages to leave out, e.g. openssh-server rsyslog chrony (blank to clear):" \
                    "$SCRIPT_PROV_SKIP_PKGS") || continue
                case "$value" in
                    *[!\ A-Za-z0-9_.:@+/-]*) tui_msg "Invalid package list" "Use package names separated by spaces." ;;
                    *) SCRIPT_PROV_SKIP_PKGS="$value" ;;
                esac
                ;;
            services)
                if [ "$SCRIPT_PROV_SKIP_SERVICES" = 1 ]; then
                    SCRIPT_PROV_SKIP_SERVICES=0
                else
                    tui_yesno "Service configuration" \
                        "Skip enabling and starting services (rsyslog, ssh, cron, chrony)?\n\nUseful in containers and under emulation where no service manager owns PID 1." \
                        && SCRIPT_PROV_SKIP_SERVICES=1 || true
                fi
                ;;
            preview) script_provision_preview ;;
            back|'') script_provision_save; return 0 ;;
        esac
        script_provision_save
    done
}

script_provision_preview() {
    local script out
    script=$(script_provision_tool_path)
    if [ ! -x "$script" ]; then
        tui_msg "Ultimate Provision Not Installed" "Install Ultimate Provision before previewing the package set."
        return 0
    fi
    out="${SYSTUI_TMP:-/tmp}/provision-preview.txt"
    env TZ_NAME="$SCRIPT_PROV_TZ" \
        TARGET_USER="$SCRIPT_PROV_USER" \
        NEW_HOSTNAME="$SCRIPT_PROV_HOST" \
        SUDO_NOPASSWD="$SCRIPT_PROV_NOPASS" \
        EXTRA_PKGS="$SCRIPT_PROV_EXTRA_PKGS" \
        SKIP_PKGS="$SCRIPT_PROV_SKIP_PKGS" \
        SKIP_SERVICES="$SCRIPT_PROV_SKIP_SERVICES" \
        PROVISION_DRY_RUN=1 \
        sh "$script" > "$out" 2>&1 || true
    [ -s "$out" ] || printf '%s\n' "(the provision tool produced no output)" > "$out"
    tui_text "Provision package set (dry run)" "$out" || true
}

# --- guided rootfs provisioning ---------------------------------------------

script_provision_guided() {
    local mode="$1" title target distro release profile hostname timezone user='' password='' again=''
    local script="$SYSTUI_LIBDIR/src/provision/provision-ultimate.sh"
    local out plan_title rc=0 view_rc=0
    local -a args

    case "$mode" in
        create) title="Create a new rootfs" ;;
        existing) title="Install into an existing rootfs" ;;
        auto) title="Preview provisioning plan" ;;
        *) return 0 ;;
    esac
    if [[ ! -r "$script" ]]; then
        tui_msg "Ultimate Provision unavailable" "Cannot read the bundled provisioning script: $script"
        return 0
    fi

    target=$(tui_input "$title" "Absolute target directory (not /):" "") || return 0
    if [[ "$target" != /* || "$target" -ef / || "$target" == *[[:cntrl:]]* ]]; then
        tui_msg "Invalid target" "Enter an absolute directory path other than the running system root."
        return 0
    fi
    distro=$(tui_menu "Target distribution" "Use automatic detection or choose a distribution. For an empty target, automatic uses native Alpine." \
        auto "Detect the existing system or default to Alpine" \
        alpine "Alpine" debian "Debian" ubuntu "Ubuntu" devuan "Devuan" kali "Kali" \
        back "Cancel provisioning") || return 0
    case "$distro" in
        auto) distro='' ;;
        alpine|debian|ubuntu|devuan|kali) ;;
        *) return 0 ;;
    esac
    release=$(tui_input "Target release" "Release or suite (blank to use the detected or default release):" "") || return 0
    profile=$(tui_radio "Package profile" "Choose the package profile for the target:" \
        standard "Standard package set" on minimal "Minimal package set" off) || return 0
    case "$profile" in standard|minimal) ;; *) return 0 ;; esac
    hostname=$(tui_input "Target hostname" "Hostname for the target (optional):" "") || return 0
    timezone=$(tui_input "Target timezone" "Timezone, e.g. UTC or America/New_York (optional):" "") || return 0

    user=$(tui_input "Guest account" "User to create in the target (blank for none):" "") || return 0

    args=(--target "$target" --mode "$mode" --profile "$profile")
    if [[ -n "$user" ]]; then
        args+=(--user "$user")
        if tui_yesno "Administrator" "Give $user sudo rights in the target?"; then args+=(--admin); fi
        if [[ "$mode" != auto ]]; then
            password=$(tui_password "Password for $user" "Password (blank to leave it unset):") || return 0
            if [[ -n "$password" ]]; then
                again=$(tui_password "Password for $user" "Repeat the password:") || return 0
                if [[ "$password" != "$again" ]]; then tui_msg "Passwords differ" "Nothing was changed."; return 0; fi
                args+=(--password-stdin)
            fi
        fi
    fi
    if tui_yesno "SSH server" "Install the SSH server and enable it when the target boots?"; then args+=(--ssh); fi
    [[ -z "$distro" ]] || args+=(--distro "$distro")
    [[ -z "$release" ]] || args+=(--release "$release")
    [[ -z "$hostname" ]] || args+=(--hostname "$hostname")
    [[ -z "$timezone" ]] || args+=(--timezone "$timezone")

    if ! out=$(mktemp "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/provision-plan.XXXXXX"); then
        tui_msg "Provision plan unavailable" "Could not create a temporary file for the plan."
        return 0
    fi
    bash "$script" plan "${args[@]}" </dev/null >"$out" 2>&1 || rc=$?
    plan_title="Provision plan (no changes)"
    if (( rc != 0 )); then
        plan_title="Provision plan failed (exit $rc)"
    fi
    [[ -s "$out" ]] || printf '%s\n' "The provisioning script returned no plan output." >"$out"
    tui_text "$plan_title" "$out" || view_rc=$?
    rm -f -- "$out"
    if (( rc != 0 || view_rc != 0 )) || [[ "$mode" == auto ]]; then
        return 0
    fi

    DIALOGOPTS="${DIALOGOPTS:+$DIALOGOPTS }--defaultno" tui_yesno "Confirm target provisioning" \
        "$title?\n\nTarget: $target\nProfile: $profile\n\nApply the plan and make changes in this target?" || return 0

    if [[ -t 1 ]]; then clear || true; fi
    printf '%s\n' "$password" | bash "$script" apply "${args[@]}" --yes || rc=$?
    if (( rc == 0 )); then
        printf '\nProvisioning completed: %s\n' "$target"
    else
        printf '\nProvisioning failed (exit %s): %s\n' "$rc" "$target" >&2
    fi
    if [[ -t 0 && -t 1 ]]; then
        read -r -p "Press Enter to return to Ultimate Provision..." _ || true
    fi
    return 0
}

menu_ultimate_provision() {
    local choice
    while true; do
        choice=$(tui_menu "Ultimate Provision" \
            "Provision a separate Linux rootfs or preview its plan. To work on the running system, use the legacy tools." \
            create "Create a new Linux rootfs, or resume an interrupted one" \
            existing "Install into an existing rootfs" \
            assess "Preview provisioning plan (no changes)" \
            legacy "Legacy: current-system provisioning tools" \
            back "Back to main menu") || return 0
        case "$choice" in
            create|existing) script_provision_guided "$choice" ;;
            assess) script_provision_guided auto ;;
            legacy) script_provision_legacy_menu ;;
            back|'') return 0 ;;
        esac
    done
}

# --- legacy current-system provisioning -------------------------------------

script_provision_legacy_menu() {
    local choice
    script_provision_load
    while true; do
        choice=$(tui_menu "Ultimate Provision — Legacy tools" \
            "These tools provision the running system.\nTool: $(script_provision_tool_status) | System: $(script_provision_system_status)" \
            quick "Quick setup (install/update, configure, and run)" \
            install "Install or update Ultimate Provision" \
            packages "Package set — extra and excluded packages, service pass" \
            configure "Configure quick-setup settings" \
            status "Show status and current settings" \
            run "Run Ultimate Provision now" \
            remove "Remove installed Ultimate Provision" \
            back "Back to Ultimate Provision") || return 0
        case "$choice" in
            packages) script_provision_packages_menu ;;
            back|'') return 0 ;;
            *) _systui_prov_base_menu_from "$choice" ;;
        esac
    done
}

# Keep dispatch to the original actions unchanged.
_systui_prov_base_menu_from() {
    local choice="$1"
    case "$choice" in
        quick) script_provision_quick_setup ;;
        install) script_provision_install_action ;;
        configure) script_provision_configure ;;
        status) script_provision_status ;;
        run) script_provision_run ;;
        remove) script_provision_remove_action ;;
        back|'') return 0 ;;
        *) return 0 ;;
    esac
}

return 0 2>/dev/null || true
