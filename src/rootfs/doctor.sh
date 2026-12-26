#!/usr/bin/env bash
# shellcheck shell=bash
# Rootfs build preflight ("doctor"). One authoritative host check used by the
# builder menu, the Workbench and the Python front door.
#
# rootfs_doctor_report <distro> <release> <arch> <backend> <compression>
#   Writes a plain-text report to stdout; returns 0 when all checks pass.
# rootfs_doctor_summary
#   Prints one line per check for machine consumption.

rootfs_doctor_host_tools() {
    local t
    for t in bash tar gzip xz curl wget awk sed grep; do
        command -v "$t" >/dev/null 2>&1 || printf '%s\n' "$t"
    done
    case "${1:-gz}" in
        gz)  command -v gzip >/dev/null 2>&1 || printf '%s\n' gzip ;;
        xz)  command -v xz >/dev/null 2>&1 || printf '%s\n' xz ;;
        zst) command -v zstd >/dev/null 2>&1 || printf '%s\n' zstd ;;
    esac
}

rootfs_doctor_report() { # <distro> <release> <arch> <backend> <compression>
    local distro="${1:-}" release="${2:-}" arch="${3:-}" backend="${4:-}" comp="${5:-gz}"
    local missing report rc=0
    report=$(mktemp "${SYSTUI_TMP:-/tmp}/systui-doctor.XXXXXX") || return 1
    {
        printf 'systui rootfs doctor\n====================\n\n'
        printf 'Target   : %s %s / %s (backend: %s, archive: %s)\n' \
            "$distro" "$release" "$arch" "$backend" "$comp"
        printf 'Host     : %s (%s)\n' "$(uname -s)" "$(uname -m)"
        printf 'Runtime  : %s\n' "${SYSTUI_ENVIRONMENT:-unknown}"
        printf 'Init     : %s\n\n' "${INIT:-unknown}"

        printf 'Core tools\n'
        missing=$(rootfs_doctor_host_tools "$comp")
        if [ -n "$missing" ]; then
            printf '  MISSING: %s\n' "$missing"; rc=1
        else
            printf '  OK: bash, tar, gzip, xz, curl/wget and compression tool present\n'
        fi

        printf 'Release / architecture\n'
        if [ -n "$distro" ] && declare -F rootfs_release_compatible >/dev/null 2>&1; then
            if rootfs_release_compatible "$distro" "$arch" "$release"; then
                printf '  OK: %s %s supports %s\n' "$distro" "$release" "$arch"
            else
                printf '  FAIL: %s %s does not support %s\n' "$distro" "$release" "$arch"; rc=1
            fi
        else
            printf '  Unknown target (run a full build to validate)\n'
        fi

        if [ -n "$distro" ] && declare -F rootfs_backend_supported >/dev/null 2>&1; then
            printf 'Backend\n'
            if rootfs_backend_supported "$distro" "$backend" "$arch" "$release"; then
                printf '  OK: %s backend available for %s\n' "$backend" "$distro"
            else
                printf '  FAIL: %s backend cannot build %s %s\n' "$backend" "$distro" "$release"; rc=1
            fi
        fi

        printf 'Execution\n'
        if declare -F needs_qemu >/dev/null 2>&1 && needs_qemu "$arch"; then
            if command -v qemu-aarch64-static >/dev/null 2>&1 || command -v qemu-x86_64-static >/dev/null 2>&1 ||
               command -v qemu-riscv64-static >/dev/null 2>&1; then
                printf '  QEMU user emulation available\n'
            else
                printf '  WARN: foreign architecture; qemu-user-static may be required\n'
            fi
        else
            printf '  Native execution\n'
        fi
    } > "$report"
    cat -- "$report"
    rm -f -- "$report"
    return "$rc"
}

rootfs_doctor_summary() { # -> machine-readable key=value lines
    local missing
    printf 'host_arch=%s\n' "$(uname -m)"
    printf 'runtime=%s\n' "${SYSTUI_ENVIRONMENT:-unknown}"
    printf 'init=%s\n' "${INIT:-unknown}"
    printf 'features=%s\n' "$(grep -vcE '^[[:space:]]*(#|$)' "${SYSTUI_LIBDIR:-/usr/local/lib/systui}/src/features/.load-order" 2>/dev/null || echo 0)"
    missing=$(rootfs_doctor_host_tools gz)
    printf 'core_tools=%s\n' "${missing:-ok}"
    if command -v zstd >/dev/null 2>&1; then printf 'zstd=ok\n'; else printf 'zstd=missing\n'; fi
    if command -v qemu-aarch64-static >/dev/null 2>&1; then printf 'qemu_aarch64=ok\n'; else printf 'qemu_aarch64=missing\n'; fi
}
