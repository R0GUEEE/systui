#!/usr/bin/env bash
# Rootfs engine facade and doctor: one API for both frontends.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$*"; }

export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/build.log"
: > "$SYSTUI_LOGFILE"
warn() { :; }
log() { :; }
tui_msg() { :; }
systui_refresh_cmd_status() { :; }

# shellcheck disable=SC1090
. "$ROOT/src/core/platform.sh"
# shellcheck disable=SC1090
. "$ROOT/src/features/000-platform-bootstrap.sh"
# shellcheck disable=SC1090
. "$ROOT/src/features/003-rootfs.sh"

for fn in rootfs_engine_doctor rootfs_engine_status rootfs_engine_build \
          rootfs_engine_resume rootfs_doctor_report rootfs_doctor_summary \
          build_debfamily build_alpine build_arch build_fedora build_void \
          build_bedrock rootfs_build_and_finish rootfs_publish_archive; do
    declare -F "$fn" >/dev/null || fail "missing $fn"
done
ok 'engine, doctor and every bootstrap backend are loaded'

summary=$(rootfs_engine_doctor)
grep -q '^host_arch=' <<< "$summary" || fail 'doctor summary missing host_arch'
grep -q '^core_tools=ok' <<< "$summary" || fail 'doctor summary missing core_tools'
ok 'doctor summary reports host state'

report=$(rootfs_engine_doctor alpine v3.24 arm64 apk-static gz)
grep -q 'OK: alpine v3.24 supports arm64' <<< "$report" || fail 'valid target not recognised'
! rootfs_engine_doctor alpine v3.24 sparc64 apk-static gz >/dev/null 2>&1 || fail 'invalid arch accepted'
ok 'doctor validates release and architecture compatibility'

t="$tmp/guest"; mkdir -p "$t/etc" "$t/bin" "$t/sbin"
printf 'ID=alpine\nVERSION_ID=3.24.2\n' > "$t/etc/os-release"
printf '#!/bin/sh\n' > "$t/bin/sh"; chmod 755 "$t/bin/sh"
printf '#!/bin/sh\n' > "$t/bin/busybox"; chmod 755 "$t/bin/busybox"
ln -s /bin/busybox "$t/sbin/init"
printf 'v3.24.2\n' > "$t/etc/alpine-release"
: > "$t/sbin/apk"; chmod 755 "$t/sbin/apk"
rootfs_set_build_stage() { printf '%s\n' "$2" > "$tmp/stage"; }
rootfs_state_get() { case "$1" in *guest) cat "$tmp/stage" 2>/dev/null ;; esac; }
rootfs_set_build_stage "$t" packages-complete
status=$(rootfs_engine_status "$t")
grep -q 'Stage : packages-complete' <<< "$status" || fail 'engine status missing stage'
grep -q 'Init  : busybox' <<< "$status" || fail 'engine status wrong init'
ok 'engine status reports build state and guest detection'

rootfs_deb_finish() { printf '%s\n' "$*" > "$tmp/resumed"; }
rootfs_set_build_stage "$t" packages-failed
rootfs_engine_resume "$t"
grep -q 'packages-failed' "$tmp/stage" || fail 'stage not set for resume'
ok 'engine resume targets package configuration'

printf 'rootfs engine: all checks passed\n'
