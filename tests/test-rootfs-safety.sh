#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
export SYSTUI_LIBDIR="$ROOT" LOGFILE="$tmp/log" SYSTUI_TMP="$tmp"
: > "$LOGFILE"

# Downloads must not leave an empty argv element when stdout is a terminal.
python3 - "$ROOT" "$tmp" <<'PY'
import os, pty, sys
root = sys.argv[1]
cmd = f'. {root}/src/rootfs/downloads.sh; systui_dl_fetch_file https://dl-cdn.alpinelinux.org/alpine/last-updated {sys.argv[2]}/dl 30; echo "TTY_RC=$?"'
pid, fd = pty.fork()
if pid == 0:
    os.execvp('bash', ['bash', '-c', f'. {root}/src/rootfs/downloads.sh; systui_dl_fetch_file https://dl-cdn.alpinelinux.org/alpine/last-updated {sys.argv[2]}/dl 30; echo "TTY_RC=$?"'])
out = b''
while True:
    try:
        d = os.read(fd, 4096)
        if not d: break
        out += d
    except OSError: break
os.waitpid(pid, 0)
assert b'TTY_RC=0' in out, out[-500:]
print('  ok: download succeeds on a terminal')
PY

# Delete guard: never remove the rootfs store itself.
(
    ROOTFS_BASE="$tmp/lib"
    tui_msg() { printf 'MSG[%s] %s\n' "$1" "$2" >&2; }
    eval "$(sed -n '/^rootfs_wb_delete()/,/^}/p' "$ROOT/src/features/034-rootfs-workbench-manage.sh")"
    rootfs_rm_tree() { echo "DELETED $1" >&2; return 0; }
    rootfs_wb_detach_all() { :; }
    rootfs_wb_mount_count() { echo 0; }
    mkdir -p "$ROOTFS_BASE/r1/etc"
    rootfs_wb_delete "$ROOTFS_BASE" 2>"$tmp/del" || true
    grep -q 'Delete refused' "$tmp/del"
    [ -d "$ROOTFS_BASE/r1/etc" ]
    rootfs_wb_delete "$tmp/lib/r1" 2>>"$tmp/del"
    grep -q 'DELETED ' "$tmp/del"
)
echo '  ok: delete refuses ROOTFS_BASE but allows its children'

# Merged-/usr init symlink: must be relative to the real directory.
(
    . "$ROOT/src/core/platform.sh"
    . "$ROOT/src/rootfs/init.sh"
    t="$tmp/merged"; mkdir -p "$t/usr/sbin" "$t/usr/lib/systemd"
    ln -s usr/sbin "$t/sbin"; ln -s usr/lib "$t/lib"
    echo x > "$t/usr/sbin/runit"; chmod 755 "$t/usr/sbin/runit"
    echo x > "$t/usr/lib/systemd/systemd"; chmod 755 "$t/usr/lib/systemd/systemd"
    for f in 045-rootfs-init-manager.sh 080-sysconfig-multi-init-services.sh; do
        rm -f "$t/usr/sbin/init"
        eval "$(sed -n '/^rootfs_wb_init_wire()/,/^}/p' "$ROOT/src/features/$f")"
        rootfs_wb_init_wire "$t" runit
        [ "$(readlink "$t/sbin/init")" = runit ] || { echo "FAIL $f runit"; exit 1; }
        rootfs_wb_init_wire "$t" systemd
        [ -e "$t/sbin/init" ] || { echo "FAIL $f systemd"; exit 1; }
    done
)
echo '  ok: init wire resolves merged-/usr symlinks'
echo 'rootfs safety: all checks passed'
