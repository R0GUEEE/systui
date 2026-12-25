# shellcheck shell=bash
###############################################################################
# ROOTFS — iSH-safe Debian package configuration
#
# Debian package postinst scripts for systemd/dbus/openssh expect procfs and
# related virtual filesystems to exist, and often attempt to start services.
# iSH-AOK cannot run those service starts normally. The behaviour this feature
# used to implement (runtime scaffolding before the install, a policy-rc.d
# guard that never replaces a user policy, virtual filesystems mounted when
# the tree has none, one bounded repair pass after a real apt failure, and the
# original apt status preserved) now lives in src/rootfs/packages.sh, which
# every Debian-family backend and the systemd installer share. This file is
# the compatibility layer: it loads the module when it is not already in
# memory (reduced builds and tests that source feature files directly) and
# keeps the helper names old callers may use.
###############################################################################


_systui_ishpkg_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/rootfs/packages.sh"
if ! declare -F rootfs_install_deb_packages >/dev/null 2>&1 && [ -r "$_systui_ishpkg_mod" ]; then
    # shellcheck disable=SC1090
    . "$_systui_ishpkg_mod"
fi
unset _systui_ishpkg_mod

# Compatibility aliases: these names were defined by the old 053 wrapper and
# exported for child shells. They now forward to the module helpers.
_rootfs_ish_pkg_runtime_prepare() { rootfs_deb_runtime_prepare "$@"; }
_rootfs_ish_pkg_policy_prepare() { _systui_pkg_policy_prepare "$@"; }
_rootfs_ish_pkg_policy_cleanup() { _systui_pkg_policy_remove "$@"; }
_rootfs_ish_pkg_repair() { # <target>: one bounded repair pass, original status
    local t="${1%/}"
    rootfs_deb_run_in_target "$t" "Repair pending Debian package configuration" \
        /bin/sh -c 'export DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true SYSTEMD_OFFLINE=1 SYSTEMD_IN_CHROOT=1 SYSTEMD_IGNORE_CHROOT=1; dpkg --configure -a || true; apt-get -o Dpkg::Use-Pty=0 -o Dpkg::Options::=--force-confold -f install -y || exit $?; dpkg --configure -a'
}

# State that the shared module owns the single definition. Do not wrap
# rootfs_install_deb_packages here any more: 003, 077 and this file used to
# define three competing versions and the winner depended on load order.
return 0 2>/dev/null || true
