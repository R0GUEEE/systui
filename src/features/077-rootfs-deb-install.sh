# shellcheck shell=bash
# PHASE 73 — final Debian-family rootfs package install path.
#
# shellcheck shell=bash
if ! declare -F systui_alias_function >/dev/null 2>&1; then
    _systui_pkg_alias_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/core/alias.sh"
    # shellcheck disable=SC1090
    [ -r "$_systui_pkg_alias_mod" ] && . "$_systui_pkg_alias_mod"
    unset _systui_pkg_alias_mod
fi

# The implementation moved to src/rootfs/packages.sh (rootfs_install_deb_packages)
# so it is shared with the systemd installer and every debfamily backend. The
# behaviour stays what this phase established:
#   * a successful install returns at once;
#   * repair is attempted only after a real apt failure;
#   * the original apt status is preserved across the repair pass (captured
#     in the else branch, never read after the if compound command).
# This file only provides the compatibility shim for reduced builds that load
# feature files without 000's core modules.

_systui_debinstall_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/rootfs/packages.sh"
if ! declare -F rootfs_install_deb_packages >/dev/null 2>&1 && [ -r "$_systui_debinstall_mod" ]; then
    # shellcheck disable=SC1090
    . "$_systui_debinstall_mod"
fi
unset _systui_debinstall_mod

# Preserve the alias chain 039/053/041 build on top of the single definition:
# the module function exists, so the wrapper layers in those features capture
# it with systui_alias_function and forward to it.
return 0 2>/dev/null || true
