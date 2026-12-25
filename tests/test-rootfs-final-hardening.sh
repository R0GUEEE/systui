#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# Phase 73 must preserve the failed apt status in the else branch, not read $?
# after the if compound command has completed. The implementation moved to
# src/rootfs/packages.sh; 077 is now the compatibility shim that loads it.
F="$ROOT/src/rootfs/packages.sh"
SHIM="$ROOT/src/features/077-rootfs-deb-install.sh"
bash -n "$F" && bash -n "$SHIM"
grep -Fq 'else' "$F"
grep -Fq 'rc=$?' "$F"
grep -Fq 'return "$rc"' "$F"
if grep -Pzo 'fi\s*\n\s*rc=\$\?' "$F" >/dev/null 2>&1; then
    echo 'not ok - apt status is captured after the if compound command' >&2
    exit 1
fi
# The shim must not define its own competing installer.
if grep -Eq '^rootfs_install_deb_packages\(\)' "$SHIM"; then
    echo 'not ok - 077 defines a second installer instead of forwarding' >&2
    exit 1
fi
printf 'ok - Debian installer preserves the original apt failure status\n'

# Phase 74 must route legacy in_chroot calls through the guarded API.
called=''
systui_rootfs_exec_guarded() {
    called="$*"
    printf '%s\n' "$called" > "$TMPDIR/guard-call"
    return 0
}
TMPDIR=$(mktemp -d); export TMPDIR
trap 'rm -rf "$TMPDIR"' EXIT
LOGFILE="$TMPDIR/log"; export LOGFILE
# shellcheck source=../src/features/078-rootfs-guarded-chroot.sh
. "$ROOT/src/features/078-rootfs-guarded-chroot.sh"
in_chroot /opt/rootfs/test /bin/echo hello
[ "$(cat "$TMPDIR/guard-call")" = '1800 /opt/rootfs/test /bin/echo hello' ]
printf 'ok - legacy in_chroot uses guarded execution with a bounded timeout\n'

SYSTUI_ROOTFS_CHROOT_TIMEOUT=42
in_chroot /opt/rootfs/test /bin/true
[ "$(cat "$TMPDIR/guard-call")" = '42 /opt/rootfs/test /bin/true' ]
printf 'ok - rootfs chroot timeout is configurable\n'
