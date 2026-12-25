# shellcheck shell=bash
###############################################################################
# ROOTFS BUILDER — guarantee selected systemd + skip host-kernel packages
###############################################################################


# standalone safety: pull in the alias helper when this feature is sourced
# without core/common.sh (tests, reduced builds).
if ! declare -F systui_alias_function >/dev/null 2>&1; then
    _systui_alias_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/core/alias.sh"
    # shellcheck disable=SC1090
    [ -r "$_systui_alias_mod" ] && . "$_systui_alias_mod"
    unset _systui_alias_mod
fi
rootfs_pkg_is_unsupported_kernel() { # <package>
    case "$1" in
        linux-image|linux-image-*|linux-headers|linux-headers-*|linux-modules|linux-modules-*|linux-generic|linux-generic-*|linux-virtual|linux-virtual-*|linux-lowlatency|linux-lowlatency-*|linux-oem-*|linux-raspi|linux-raspi-*|linux-kvm|linux-kvm-*|linux-aws|linux-aws-*|linux-azure|linux-azure-*|linux-gcp|linux-gcp-*|kernel|kernel-core|kernel-core-*|kernel-modules|kernel-modules-*|kernel-devel|kernel-devel-*|kernel-headers|kernel-headers-*|kernel-default|kernel-default-*|kernel-lts|kernel-lts-*|kernel-vanilla|kernel-vanilla-*|kernel-longterm|kernel-longterm-*)
            return 0 ;;
    esac
    return 1
}

rootfs_filter_unsupported_kernel_packages() { # <space-separated packages>
    local pkg out=""
    for pkg in $1; do
        if rootfs_pkg_is_unsupported_kernel "$pkg"; then
            log "rootfs: skipping unsupported kernel package: $pkg"
            continue
        fi
        out="${out:+$out }$pkg"
    done
    printf '%s\n' "$out"
}

rootfs_append_exclude_pkg() { # <current> <package>
    local current="$1" pkg="$2"
    case " $current " in
        *" $pkg "*) printf '%s\n' "$current" ;;
        *) printf '%s\n' "${current:+$current }$pkg" ;;
    esac
}

# Rootfs images use the host/iSH kernel. Do not let Debian-family bootstrap
# select common kernel meta packages that cannot be booted from inside a chroot.
if declare -F build_debfamily >/dev/null 2>&1 && \
   ! declare -F _systui_systemd_base_build_debfamily >/dev/null 2>&1; then
    systui_alias_function build_debfamily _systui_systemd_base_build_debfamily
fi

build_debfamily() {
    local saved_exclude="${ROOTFS_BACKEND_EXCLUDE:-}" rc=0 pkg
    for pkg in \
        linux-image-generic linux-headers-generic linux-generic \
        linux-image-arm64 linux-headers-arm64 \
        linux-image-amd64 linux-headers-amd64 \
        linux-image-cloud-arm64 linux-image-cloud-amd64 \
        linux-virtual linux-image-virtual linux-headers-virtual; do
        ROOTFS_BACKEND_EXCLUDE=$(rootfs_append_exclude_pkg "${ROOTFS_BACKEND_EXCLUDE:-}" "$pkg")
    done
    _systui_systemd_base_build_debfamily "$@" || rc=$?
    ROOTFS_BACKEND_EXCLUDE="$saved_exclude"
    return "$rc"
}

if ! declare -F rootfs_init_prepare >/dev/null 2>&1; then
    # shellcheck source=../rootfs/init.sh
    . "${BASH_SOURCE[0]%/*}/../rootfs/init.sh" || return 1
fi

export -f rootfs_pkg_is_unsupported_kernel rootfs_filter_unsupported_kernel_packages \
    rootfs_append_exclude_pkg build_debfamily
