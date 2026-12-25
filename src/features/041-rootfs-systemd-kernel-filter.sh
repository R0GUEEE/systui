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

rootfs_ensure_systemd_selected() { # <target> <distro>
    local target="$1" distro="$2"

    if [ -x "$target/lib/systemd/systemd" ] || [ -x "$target/usr/lib/systemd/systemd" ]; then
        return 0
    fi

    log "rootfs: systemd selected; installing systemd into $target"
    # A bootstrap tree has no package index yet. Refresh it before the install,
    # for the same reason the pacman helper never runs -Sy alone: a partial sync
    # followed by an install can leave the image half-upgraded.
    case "$distro" in
        debian|ubuntu|kali|bedrock)
            rootfs_install_deb_packages "$target" "systemd systemd-sysv" || return 1
            ;;
        arch)
            in_chroot "$target" pacman -Syu --noconfirm || warn "pacman refresh failed in $target; retrying the install"
            in_chroot "$target" pacman -S --needed --noconfirm systemd || {
                warn "pacman could not install systemd in $target"; return 1; }
            ;;
        fedora)
            in_chroot "$target" dnf -y makecache || warn "dnf metadata refresh failed in $target"
            in_chroot "$target" dnf -y install systemd || {
                warn "dnf could not install systemd in $target"; return 1; }
            ;;
        opensuse|tumbleweed)
            in_chroot "$target" zypper --non-interactive refresh || warn "zypper refresh failed in $target"
            in_chroot "$target" zypper --non-interactive install systemd || {
                warn "zypper could not install systemd in $target"; return 1; }
            ;;
        *)
            warn "systemd was selected for $distro, but Systui has no automatic package installer for that distro."
            return 1
            ;;
    esac

    [ -x "$target/lib/systemd/systemd" ] || [ -x "$target/usr/lib/systemd/systemd" ] || {
        warn "systemd package installation completed but no systemd executable exists in $target"
        return 1
    }
}

# Filter requested kernel packages before the canonical postconfig package pass.
# After base postconfig has prepared repositories/DNS and installed normal
# packages, guarantee systemd is present and refresh the iSH compatibility init.
if declare -F rootfs_postconfig >/dev/null 2>&1 && \
   ! declare -F _systui_systemd_base_rootfs_postconfig >/dev/null 2>&1; then
    systui_alias_function rootfs_postconfig _systui_systemd_base_rootfs_postconfig
fi

rootfs_postconfig() {
    local target="$1" distro="$2" init_choice="$5" filtered_pkgs rc=0
    local -a args=("$@")

    filtered_pkgs=$(rootfs_filter_unsupported_kernel_packages "${14:-}")
    args[13]="$filtered_pkgs"

    _systui_systemd_base_rootfs_postconfig "${args[@]}" || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"

    if [ "$init_choice" = systemd ]; then
        rootfs_ensure_systemd_selected "$target" "$distro" || {
            warn "Could not install the selected systemd init system into the new rootfs."
            return 1
        }

        # The earlier compatibility wrapper may have run before systemd existed.
        # Refresh it now against the installed systemd binary so the new image
        # always leaves postconfig with a direct executable /sbin/init.
        if declare -F rootfs_install_ish_systemd_compat >/dev/null 2>&1; then
            SYSTUI_ISH_COMPAT_SKIP_COREUTILS_MIGRATION=1 \
                rootfs_install_ish_systemd_compat "$target" || return 1
        fi

        [ -x "$target/sbin/init" ] || {
            warn "systemd rootfs completed without executable /sbin/init"
            return 1
        }
        [ ! -L "$target/sbin/init" ] || {
            warn "systemd rootfs /sbin/init is unexpectedly a symlink"
            return 1
        }
    fi
    return 0
}

export -f rootfs_pkg_is_unsupported_kernel rootfs_filter_unsupported_kernel_packages \
    rootfs_append_exclude_pkg rootfs_ensure_systemd_selected build_debfamily rootfs_postconfig
