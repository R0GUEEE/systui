#!/usr/bin/env bash
# shellcheck shell=bash
# Rootfs build engine — one facade for the Bash menus and the Python front door.
#
#   rootfs_engine_doctor [distro release arch backend comp]  host preflight
#   rootfs_engine_status <target>                           guest + build state
#   rootfs_engine_build  <target> <distro> ... <comp>        full staged build
#   rootfs_engine_resume <target>                            resume after repair
#
# Business logic stays in src/rootfs/; this file provides a stable entry point.

_ROOTFS_ENGINE_DIR="${BASH_SOURCE[0]%/*}"
# shellcheck source=doctor.sh
. "$_ROOTFS_ENGINE_DIR/doctor.sh" || return 1
if ! declare -F rootfs_build_and_finish >/dev/null 2>&1; then
    # shellcheck source=pipeline.sh
    . "$_ROOTFS_ENGINE_DIR/pipeline.sh" || return 1
fi

rootfs_engine_doctor() {
    if (($#)); then
        rootfs_doctor_report "$@"
    else
        rootfs_doctor_summary
    fi
}

rootfs_engine_status() { # <target> -> plain text report
    local t="$1" out
    out=$(mktemp "${SYSTUI_TMP:-/tmp}/systui-engine.XXXXXX") || return 1
    {
        printf 'Rootfs: %s\n' "$t"
        printf 'Stage : %s\n' "$(rootfs_state_get "$t" STAGE 2>/dev/null || echo unknown)"
        printf 'Distro: %s %s\n' "$(rootfs_state_get "$t" DISTRO 2>/dev/null || echo unknown)" \
            "$(rootfs_state_get "$t" RELEASE 2>/dev/null || echo unknown)"
        printf 'Arch  : %s\n' "$(sysver_tree_arch "$t" 2>/dev/null || echo unknown)"
        printf 'Init  : %s\n' "$(systui_rootfs_init_detect "$t" 2>/dev/null || echo unknown)"
        printf 'PM    : %s\n' "$(rootfs_detect_pm "$t" 2>/dev/null || echo unknown)"
        if declare -F rootfs_validate_integrity >/dev/null 2>&1; then
            rootfs_validate_integrity "$t" "$(rootfs_state_get "$t" INIT 2>/dev/null || :)" >/dev/null 2>&1 &&
                printf 'Health: OK\n' || printf 'Health: FAILED (see build log)\n'
        fi
    } > "$out"
    cat -- "$out"
    rm -f -- "$out"
}

# Full staged build; delegates to the authoritative pipeline.
rootfs_engine_build() { rootfs_build_and_finish "$@"; }

# Targeted resume from a recorded checkpoint.
rootfs_engine_resume() { # <target>
    local t="$1" stage
    stage=$(rootfs_state_get "$t" STAGE 2>/dev/null || :)
    case "$stage" in
        packages-*|sources-*|guest-*|trust-*)
            declare -F rootfs_deb_finish >/dev/null 2>&1 || return 1
            rootfs_deb_finish "$t" \
                "$(rootfs_state_get "$t" DISTRO)" "$(rootfs_state_get "$t" RELEASE)" \
                "$(rootfs_state_get "$t" ARCH)" "$(rootfs_state_get "$t" MIRROR)" \
                "$(rootfs_state_get "$t" PACKAGES)" ;;
        *)
            declare -F rootfs_continue_generation >/dev/null 2>&1 || return 1
            rootfs_continue_generation "$t" ;;
    esac
}
