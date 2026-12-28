#!/usr/bin/env bash
# shellcheck shell=bash
###############################################################################
# System Configuration — Ventoy Suite bootstrap and drive management.
#
# Installs and updates the ventoy-suite fork (host toolkit, boot plugin pack and
# QEMU boot-test harness), installs/updates Ventoy on USB devices, generates ISO
# menu catalogs, installs the NOCTIS boot pack and runs QEMU mock checks.
# All external commands go through run_cmd so the smart auto-fix layer applies.
#
# Settings persist in /etc/systui/ventoy-suite.conf (override SYSTUI_VS_CONF).
###############################################################################

SYSTUI_VS_CONF="${SYSTUI_VS_CONF:-/etc/systui/ventoy-suite.conf}"

# key|title|default
SYSTUI_VS_KEYS='
VENTOY_SUITE_HOME|ventoy-suite checkout directory|/usr/local/share/ventoy-suite
VENTOY_SUITE_REPO|ventoy-suite git URL|https://github.com/R0GUEEE/ventoy-suite.git
VENTOY_SUITE_BRANCH|ventoy-suite git branch|main
VENTOY_RELEASE|Ventoy release version (auto or x.y.z)|auto
VENTOY_ROOT|Mounted Ventoy data partition root|
VENTOY_PACK_EXAMPLES|Merge optional plugin examples (0 or 1)|0
VENTOY_QEMU_RUNNER|QEMU harness mode (mock or real)|mock
'

declare -A SYSTUI_VS_CFG=()

systui_vs_conf_load() {
    local key val
    SYSTUI_VS_CFG=()
    while IFS='|' read -r key _title def; do
        [ -n "$key" ] || continue
        SYSTUI_VS_CFG[$key]=$def
    done <<EOF
$SYSTUI_VS_KEYS
EOF
    if [ -f "$SYSTUI_VS_CONF" ]; then
        while IFS='=' read -r key val; do
            case "$key" in ''|\#*) continue ;; esac
            key=${key//[[:space:]]/}
            [ -n "${SYSTUI_VS_CFG[$key]+set}" ] && SYSTUI_VS_CFG[$key]=$val
        done < "$SYSTUI_VS_CONF"
    fi
}

systui_vs_opt() {
    systui_vs_conf_load
    printf '%s\n' "${SYSTUI_VS_CFG[$1]:-}"
}

systui_vs_config_set() { # <key> <value> -> 0 on success
    local key=$1 val=$2 title def found=0 tmp
    while IFS='|' read -r k t d; do
        [ "$k" = "$key" ] && { title=$t; def=$d; found=1; break; }
    done <<EOF
$SYSTUI_VS_KEYS
EOF
    [ "$found" = 1 ] || return 1
    case "$key" in
        VENTOY_PACK_EXAMPLES) case "$val" in 0|1) ;; *) return 1 ;; esac ;;
        VENTOY_QEMU_RUNNER)   case "$val" in mock|real) ;; *) return 1 ;; esac ;;
        *) printf '%s\n' "$val" | grep -Eq '[\$`\\;|]' && return 1 ;;
    esac
    mkdir -p "$(dirname -- "$SYSTUI_VS_CONF")"
    tmp=$(mktemp)
    if [ -f "$SYSTUI_VS_CONF" ]; then
        awk -v k="$key" -v v="$val" '
            index($0,"=")>0 {
                key=substr($0,1,index($0,"=")-1); gsub(/[[:space:]]/,"",key)
                if (key==k) { print k "=" v; seen=1; next }
            }
            { print }
            END { if (!seen) print k "=" v }
        ' "$SYSTUI_VS_CONF" > "$tmp"
    else
        printf '# systui ventoy-suite settings\n%s=%s\n' "$key" "$val" > "$tmp"
    fi
    mv -f -- "$tmp" "$SYSTUI_VS_CONF"
    return 0
}

systui_vs_bin() {
    printf '%s/bin/ventoy-suite\n' "$(systui_vs_opt VENTOY_SUITE_HOME)"
}

systui_vs_installed() {
    local bin
    bin=$(systui_vs_bin)
    [ -x "$bin" ] && return 0
    command -v ventoy-suite >/dev/null 2>&1
}

systui_vs_prereqs() {
    local pkgs='git curl tar python3 bash'
    case "${PM:-}" in
        apt)   pm_install "Ventoy suite prerequisites" git curl tar python3 bash util-linux ;;
        apk)   pm_install "Ventoy suite prerequisites" git curl tar python3 bash util-linux ;;
        pacman) pm_install "Ventoy suite prerequisites" git curl tar python3 bash util-linux ;;
        dnf|zypper|xbps) pm_install "Ventoy suite prerequisites" $pkgs ;;
        *) pm_install "Ventoy suite prerequisites" $pkgs ;;
    esac
}

systui_vs_install_suite() {
    local home repo branch bin link
    home=$(systui_vs_opt VENTOY_SUITE_HOME)
    repo=$(systui_vs_opt VENTOY_SUITE_REPO)
    branch=$(systui_vs_opt VENTOY_SUITE_BRANCH)
    link=/usr/local/bin/ventoy-suite
    systui_vs_prereqs || return 1
    if [ -d "$home/.git" ]; then
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Update ventoy-suite" \
            git -C "$home" pull --ff-only origin "$branch" || return 1
    else
        mkdir -p "$(dirname -- "$home")"
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Clone ventoy-suite" \
            git clone --depth 1 -b "$branch" "$repo" "$home" || return 1
    fi
    bin="$home/bin/ventoy-suite"
    [ -x "$bin" ] || return 1
    if [ ! -e "$link" ]; then
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Link ventoy-suite" ln -s "$bin" "$link" || return 1
    fi
    SYSTUI_SMART_TAG=ventoy-suite run_cmd "Verify ventoy-suite" "$bin" --version
    return 0
}

systui_vs_update_suite() {
    systui_vs_installed || return 1
    systui_vs_install_suite
}

systui_vs_run() { # <description> <args...>
    local desc=$1 bin; shift
    bin=$(systui_vs_bin)
    SYSTUI_SMART_TAG=ventoy-suite run_cmd "$desc" "$bin" "$@"
}

systui_vs_devices() {
    local bin
    systui_vs_installed || return 1
    bin=$(systui_vs_bin)
    "$bin" list 2>&1
}

systui_vs_install_device() { # <device> <mbr|gpt> <yes|no>
    local dev=$1 style=$2 secure=$3 bin args=()
    systui_vs_installed || return 1
    case "$dev" in /dev/*) ;; *) printf 'invalid device: %s\n' "$dev" >&2; return 1 ;; esac
    case "$style" in mbr|gpt) ;; *) return 1 ;; esac
    bin=$(systui_vs_bin)
    args=(--release "$(systui_vs_opt VENTOY_RELEASE)" --yes install "$dev")
    [ "$style" = gpt ] && args+=(--gpt)
    case "$secure" in yes) args+=(--secure) ;; no) args+=(--no-secure) ;; esac
    tui_yesno "Install Ventoy" "Write Ventoy to $dev?\n\nALL DATA ON $dev WILL BE LOST." || return 0
    SYSTUI_SMART_TAG=ventoy-suite run_cmd "Install Ventoy on $dev" "$bin" "${args[@]}"
}

systui_vs_update_device() { # <device>
    local dev=$1 bin
    systui_vs_installed || return 1
    case "$dev" in /dev/*) ;; *) return 1 ;; esac
    bin=$(systui_vs_bin)
    tui_yesno "Update Ventoy" "Update Ventoy boot files on $dev?" || return 0
    SYSTUI_SMART_TAG=ventoy-suite run_cmd "Update Ventoy on $dev" "$bin" \
        --release "$(systui_vs_opt VENTOY_RELEASE)" --yes update "$dev"
}

systui_vs_iso_catalog() {
    local root bin
    systui_vs_installed || return 1
    root=$(systui_vs_opt VENTOY_ROOT)
    bin=$(systui_vs_bin)
    if [ -n "$root" ]; then
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Generate Ventoy ISO catalog" \
            "$bin" --root "$root" iso catalog --apply
    else
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Generate Ventoy ISO catalog" \
            "$bin" iso catalog --apply
    fi
}

systui_vs_pack_install() {
    local root bin args=(pack install --force)
    systui_vs_installed || return 1
    root=$(systui_vs_opt VENTOY_ROOT)
    bin=$(systui_vs_bin)
    [ "$(systui_vs_opt VENTOY_PACK_EXAMPLES)" = 1 ] && args+=(--with-examples)
    if [ -n "$root" ]; then
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Install NOCTIS Ventoy boot pack" \
            "$bin" --root "$root" "${args[@]}"
    else
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Install NOCTIS Ventoy boot pack" \
            "$bin" "${args[@]}"
    fi
}

systui_vs_qemu_smoke() {
    local bin mode
    systui_vs_installed || return 1
    bin=$(systui_vs_bin)
    mode=$(systui_vs_opt VENTOY_QEMU_RUNNER)
    if [ "$mode" = mock ]; then
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Ventoy QEMU mock test suite" \
            "$bin" --mock qemu all
    else
        SYSTUI_SMART_TAG=ventoy-suite run_cmd "Ventoy QEMU boot test suite" \
            "$bin" qemu all
    fi
}

systui_vs_status_text() {
    local home root rel
    home=$(systui_vs_opt VENTOY_SUITE_HOME)
    root=$(systui_vs_opt VENTOY_ROOT)
    rel=$(systui_vs_opt VENTOY_RELEASE)
    printf 'suite installed : %s\n' "$(systui_vs_installed && echo yes || echo no)"
    printf 'suite home      : %s\n' "$home"
    printf 'ventoy release  : %s\n' "$rel"
    printf 'volume root     : %s\n' "${root:-auto-detect}"
    printf 'pack examples   : %s\n' "$(systui_vs_opt VENTOY_PACK_EXAMPLES)"
    printf 'qemu mode       : %s\n' "$(systui_vs_opt VENTOY_QEMU_RUNNER)"
}

menu_ventoy_suite_settings() {
    local c key title def cur val
    systui_vs_conf_load
    while :; do
        local -a opts=()
        while IFS='|' read -r key title def; do
            [ -n "$key" ] || continue
            opts+=("$key" "$title (${SYSTUI_VS_CFG[$key]:-$def})")
        done <<EOF
$SYSTUI_VS_KEYS
EOF
        opts+=(back "Back")
        c=$(tui_menu_no_tags "Ventoy Suite settings" "Saved in $SYSTUI_VS_CONF:" "${opts[@]}") || return 0
        [ "$c" = back ] && return 0
        title=''; def=''
        while IFS='|' read -r key t d; do
            [ "$key" = "$c" ] && { title=$t; def=$d; }
        done <<EOF
$SYSTUI_VS_KEYS
EOF
        cur=${SYSTUI_VS_CFG[$c]:-$def}
        val=$(tui_input "$c" "$title\n\nDefault: $def" "$cur") || return 0
        if systui_vs_config_set "$c" "$val"; then
            tui_msg "Setting saved" "$c='$val'\n\nSaved in $SYSTUI_VS_CONF."
        else
            tui_msg "Invalid value" "Rejected value for $c."
        fi
    done
}

menu_ventoy_suite_device() {
    local c dev style secure
    c=$(tui_menu_no_tags "Ventoy device" "Select partition style and Secure Boot:" \
        gpt_secure   "GPT + Secure Boot (UEFI)" \
        gpt_nosecure "GPT without Secure Boot" \
        mbr_secure   "MBR + Secure Boot" \
        mbr_nosecure "MBR without Secure Boot" \
        update       "Update Ventoy on an existing device" \
        back         "Back") || return 0
    [ "$c" = back ] && return 0
    if [ "$c" = update ]; then
        dev=$(tui_input "device" "Target Ventoy device:" "/dev/sdb") || return 0
        systui_vs_update_device "$dev"
        return 0
    fi
    case "$c" in
        gpt_secure)   style=gpt; secure=yes ;;
        gpt_nosecure) style=gpt; secure=no ;;
        mbr_secure)   style=mbr; secure=yes ;;
        mbr_nosecure) style=mbr; secure=no ;;
        *) return 0 ;;
    esac
    dev=$(tui_input "device" "Target USB device (ALL DATA WILL BE LOST):" "/dev/sdb") || return 0
    systui_vs_install_device "$dev" "$style" "$secure"
}

menu_ventoy_suite() {
    local c
    while :; do
        tui_capture_menu c tui_menu_no_tags "Ventoy Suite" \
            "Installed: $(systui_vs_installed && echo yes || echo no)  ·  Release: $(systui_vs_opt VENTOY_RELEASE)$(tui_hint_line Open)" \
            status       "Show status and configuration" \
            install      "Install or update ventoy-suite from upstream" \
            devices      "List block devices" \
            device       "Install / update Ventoy on a USB device" \
            catalog      "Regenerate ISO menu catalog (ventoy.json)" \
            pack         "Install NOCTIS boot plugin pack" \
            qemu         "Run QEMU boot-test harness" \
            settings     "Configure ventoy-suite settings" \
            back         "Back to System Configuration"
        case "$c" in
            status)
                tui_text "Ventoy Suite status" "$(systui_vs_status_text)" ;;
            install)
                tui_yesno "Install ventoy-suite" "Clone/update ventoy-suite and link /usr/local/bin/ventoy-suite?" && \
                    systui_vs_install_suite ;;
            devices) tui_text "Block devices" "$(systui_vs_devices)" ;;
            device) menu_ventoy_suite_device ;;
            catalog) systui_vs_iso_catalog ;;
            pack) systui_vs_pack_install ;;
            qemu) systui_vs_qemu_smoke ;;
            settings) menu_ventoy_suite_settings ;;
            back|'') return 0 ;;
        esac
    done
}
