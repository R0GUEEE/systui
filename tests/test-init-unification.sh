#!/usr/bin/env bash
# Phase 1: one init classifier, PID 1 vs choice, OpenRC on SysV, launcher,
# missing-init failure and qemu failure propagation.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "  ok: $*"; }
export SYSTUI_LIBDIR=$ROOT SYSTUI_TMP_ROOT=$tmp SYSTUI_LOGFILE=$tmp/build.log
for core in config tui-widgets common loader; do
    # shellcheck source=/dev/null
    . "$ROOT/src/core/$core.sh"
done
systui_load_features
trap 'rm -rf -- "$tmp"' EXIT

exe() { mkdir -p "${1%/*}"; printf '#!/bin/sh\n' > "$1"; chmod 755 "$1"; }

# --- 1. one classifier -------------------------------------------------------
[ "$(systui_init_kind_from_name /usr/lib/systemd/systemd)" = systemd ] || fail 'systemd path'
[ "$(systui_init_kind_from_name /usr/sbin/runit)" = runit ] || fail 'runit path'
[ "$(systui_init_kind_from_name /sbin/openrc-init)" = openrc ] || fail 'openrc path'
[ "$(systui_init_kind_from_name /lib/sysvinit/init)" = sysvinit ] || fail 'sysv path'
[ "$(systui_init_kind_from_name /bin/busybox)" = busybox ] || fail 'busybox path'
! systui_init_kind_from_name /sbin/init >/dev/null || fail 'plain /sbin/init must not classify'
ok 'one classifier maps every init path'

# --- 2. OpenRC on SysV: valid only with an openrc binary ----------------------
t="$tmp/orc"; mkdir -p "$t/etc"
exe "$t/lib/sysvinit/init"; mkdir -p "$t/sbin"; ln -sfn /lib/sysvinit/init "$t/sbin/init"   # Debian SysV PID 1
printf 'ID=debian\n' > "$t/etc/os-release"
! rootfs_init_matches "$t" openrc || fail 'sysv /sbin/init accepted as openrc without openrc'
exe "$t/sbin/openrc"
rootfs_init_matches "$t" openrc || fail 'openrc on sysv PID 1 rejected'
ok 'OpenRC on SysV PID 1 is accepted only when openrc is installed'

t="$tmp/alpine"; mkdir -p "$t/etc" "$t/sbin"
exe "$t/bin/busybox"; ln -s /bin/busybox "$t/sbin/init"; exe "$t/sbin/openrc"
! rootfs_init_matches "$t" openrc || fail 'busybox without inittab accepted as openrc'
printf '#::sysinit:/sbin/openrc sysinit\n' > "$t/etc/inittab"
! rootfs_init_matches "$t" openrc || fail 'commented inittab accepted as openrc'
printf '::sysinit:/sbin/openrc sysinit\n' > "$t/etc/inittab"
rootfs_init_matches "$t" openrc || fail 'Alpine busybox + openrc rejected'
ok 'BusyBox PID 1 counts as OpenRC only when inittab starts it'

t="$tmp/stale"; mkdir -p "$t/etc/systui" "$t/sbin"
exe "$t/usr/lib/systemd/systemd"; ln -s /usr/lib/systemd/systemd "$t/sbin/init"
printf 'init=openrc\n' > "$t/etc/systui/init-selection.conf"
! rootfs_init_matches "$t" openrc || fail 'recorded metadata overrode the real PID 1'
ok 'recorded metadata cannot override the real PID 1'

# --- 3. PID 1 vs choice ------------------------------------------------------
t="$tmp/choice"; mkdir -p "$t/etc"
exe "$t/usr/sbin/runit"; ln -sfn /usr/sbin/runit "$t/sbin/init" 2>/dev/null || { mkdir -p "$t/sbin"; ln -sfn /usr/sbin/runit "$t/sbin/init"; }
rootfs_init_matches "$t" runit || fail 'runit choice rejected'
! rootfs_init_matches "$t" systemd || fail 'runit tree accepted as systemd'
! rootfs_init_matches "$t" sysvinit || fail 'runit tree accepted as sysvinit'
ok 'final validation rejects a PID 1 that disagrees with the choice'

# --- 4. missing init fails finalize -----------------------------------------
t="$tmp/nois"; mkdir -p "$t/etc"
for init in systemd runit openrc sysvinit; do
    if rootfs_init_finalize "$t" debian "$init" 2>/dev/null; then fail "finalize passed with no /sbin/init ($init)"; fi
done
ok 'finalize fails when /sbin/init is missing for every known init'

# --- 5. systemd launcher: needs real systemd behind it -----------------------
t="$tmp/sd"; mkdir -p "$t/etc" "$t/sbin"
printf '#!/bin/sh\nREAL_SYSTEMD=/usr/lib/systemd/systemd\n' > "$t/sbin/init"; chmod 755 "$t/sbin/init"
! rootfs_init_matches "$t" systemd || fail 'launcher without real systemd accepted'
exe "$t/usr/lib/systemd/systemd"
rootfs_init_matches "$t" systemd || fail 'launcher with systemd rejected'
ok 'systemd launcher is accepted only with a real systemd binary'

# --- 6. qemu failure propagates through prepare -----------------------------
t="$tmp/qemu"; mkdir -p "$t"
setup_qemu_chroot() { return 1; }
if rootfs_init_prepare "$t" debian arm64 openrc 1 2>/dev/null; then fail 'qemu failure was swallowed'; fi
ok 'a failed qemu setup stops rootfs_init_prepare'

# --- 7. detection still agrees with the shared classifier --------------------
t="$tmp/det"; mkdir -p "$t/usr/lib/sysvinit" "$t/sbin"
exe "$t/usr/lib/sysvinit/init"; ln -sfn /usr/lib/sysvinit/init "$t/sbin/init"
[ "$(systui_rootfs_init_detect "$t")" = sysvinit ] || fail 'sysv detection'
ok 'detection of a SysV /sbin/init link'

echo 'PASS: init unification (phase 1)'
