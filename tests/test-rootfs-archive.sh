#!/usr/bin/env bash
# Tests for rootfs_publish_archive (src/rootfs/archive.sh) using a real on-disk
# fixture tree with runtime mounts-point content, init, and symlinks.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

# shellcheck source=../src/rootfs/filesystem.sh
. "$ROOT/src/rootfs/filesystem.sh"
# shellcheck source=../src/rootfs/archive.sh
. "$ROOT/src/rootfs/archive.sh"

fail() { printf 'not ok - %s\n' "$*" >&2; exit 1; }
pass() { printf 'ok - %s\n' "$*"; }

make_tree() { # <dir>
    local t="$1"
    rm -rf -- "$t"
    mkdir -p "$t/etc" "$t/usr/bin" "$t/usr/sbin" "$t/bin" "$t/sbin" "$t/var/log" \
        "$t/proc/1" "$t/sys/kernel" "$t/dev" "$t/run" "$t/tmp" "$t/var/run" "$t/var/tmp" "$t/mnt"
    printf 'ID=fixture\n' > "$t/etc/os-release"
    printf 'hello\n' > "$t/usr/bin/hello"; chmod 755 "$t/usr/bin/hello"
    printf '#!/bin/sh\nexec /bin/true\n' > "$t/sbin/init"; chmod 755 "$t/sbin/init"
    ln -s ../usr/bin/hello "$t/bin/hello-link"
    printf 'log\n' > "$t/var/log/boot.log"
    printf 'pid\n' > "$t/run/pidfile"
    printf 'mounted\n' > "$t/proc/1/status"
    printf 'tmp\n' > "$t/tmp/scratch"
    printf 'x\n' > "$t/var/run/x"
}

list_archive() { # <comp> <file>
    case "$1" in
        gz)  tar -tzf "$2" ;;
        xz)  tar -tJf "$2" ;;
        zst) tar --zstd -tf "$2" ;;
    esac
}

tree="$tmp/rootfs"
make_tree "$tree"

for comp in gz xz zst; do
    out="$tmp/out/rootfs.tar.$comp"
    rootfs_publish_archive "$tree" "$comp" "$out" || fail "publish $comp returned failure"
    [ -f "$out" ] || fail "$comp archive not published"
    [ -f "$out.sha256" ] || fail "$comp sidecar not published"
    list=$(list_archive "$comp" "$out")
    for bad in proc sys dev run tmp mnt var/run var/tmp; do
        if printf '%s\n' "$list" | grep -Eq "^\./$bad(/|$)"; then
            fail "$comp archive contains excluded $bad"
        fi
    done
    printf '%s\n' "$list" | grep -qx './sbin/init' || fail "$comp missing init"
    printf '%s\n' "$list" | grep -qx './etc/os-release' || fail "$comp missing etc/os-release"
    printf '%s\n' "$list" | grep -qx './var/log/boot.log' || fail "$comp dropped var/log"
    # Sidecar digest matches the published file.
    want=$(awk '{print $1}' "$out.sha256" 2>/dev/null || true)
    [ -n "$want" ] || want=$(sed 's/ .*//' "$out.sha256")
    got=$(sha256sum "$out" | sed 's/ .*//')
    [ "$want" = "$got" ] || fail "$comp checksum sidecar mismatch"
    # No leftover staging directories.
    if ls -A "$tmp/out" | grep -q '^\.'; then fail "$comp left staging files"; fi
    pass "$comp archive published with exclusions, init and verified checksum"
done

# Metadata: the symlink survives as a symlink with its target.
tar -tvzf "$tmp/out/rootfs.tar.gz" ./bin/hello-link | grep -q -- '-> ../usr/bin/hello' \
    || fail "symlink metadata lost"
pass "symlink metadata preserved"

# Prior good archive is preserved when the run fails verification.
prev_sum=$(sha256sum "$tmp/out/rootfs.tar.gz" | sed 's/ .*//')
rm -f -- "$tree/sbin/init"
if rootfs_publish_archive "$tree" gz "$tmp/out/rootfs.tar.gz" 2>/dev/null; then
    fail "publish without init succeeded"
fi
now_sum=$(sha256sum "$tmp/out/rootfs.tar.gz" | sed 's/ .*//')
[ "$prev_sum" = "$now_sum" ] || fail "prior archive modified after failed publish"
[ -f "$tmp/out/rootfs.tar.gz.sha256" ] || fail "prior sidecar removed"
ls -A "$tmp/out" | grep -q '^\.' && fail "staging left behind after failure"
pass "failed publish preserves prior archive and leaves no partial files"
printf '#!/bin/sh\nexec /bin/true\n' > "$tree/sbin/init"; chmod 755 "$tree/sbin/init"

# Bad usage and formats.
rootfs_publish_archive "$tree" bogus "$tmp/out/x.tar" 2>/dev/null && fail "bogus format accepted"
rootfs_publish_archive "" gz "$tmp/out/x.tar.gz" 2>/dev/null && fail "empty target accepted"
rootfs_publish_archive "$tmp/missing" gz "$tmp/out/x.tar.gz" 2>/dev/null && fail "missing target accepted"
[ ! -e "$tmp/out/x.tar" ] || fail "bad format created file"
pass "usage and format errors rejected"

# Fresh publish with no prior archive; failure leaves nothing at the final name.
fresh="$tmp/fresh/none.tar.gz"
rm -rf -- "$tree/etc"
if rootfs_publish_archive "$tree" gz "$fresh" 2>/dev/null; then fail "missing etc accepted"; fi
[ ! -e "$fresh" ] && [ ! -e "$fresh.sha256" ] || fail "partial file at final name"
mkdir -p "$tree/etc"; printf 'ID=fixture\n' > "$tree/etc/os-release"
pass "failed fresh publish leaves no final file"

printf 'rootfs archive publication tests passed\n'
