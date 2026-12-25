#!/usr/bin/env bash
# Ubuntu systemd install and detection. Covers the failure that used to be
# silent: apt errors were discarded and reported as "no systemd".
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$*"; }

export SYSTUI_LIBDIR="$ROOT" LOGFILE="$tmp/log" SYSTUI_TMP="$tmp"
WARNS="$tmp/warns"; : > "$WARNS"
log() { :; }
warn() { printf '%s\n' "$*" >> "$WARNS"; }
tui_msg() { :; }
systui_is_ish() { return 1; }
rootfs_apt_force_ipv4() { :; }
rootfs_install_ish_systemd_compat() { return 0; }
rootfs_install_deb_packages() { return 0; }

CALLS="$tmp/calls"; : > "$CALLS"
MODE=ok
in_chroot() {
    printf '%s\n' "$*" >> "$CALLS"
    case "$*" in
        *"apt-get update"*)
            [ "$MODE" = noindex ] && return 1
            return 0 ;;
        *"apt-get install"*systemd*)
            if [ "$MODE" = fail ]; then echo "E: dpkg error (1)" >&2; return 100; fi
            # A real install leaves the binary behind.
            mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd"
            return 0 ;;
    esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }

# Detection lives in the core platform module, which the loader provides in
# production; load it the same way so the detection checks are real.
# shellcheck disable=SC1090
. "$ROOT/src/core/platform.sh"
# Real modules; the stubs above are installed after sourcing.
# shellcheck disable=SC1090
. "$ROOT/src/features/041-rootfs-systemd-kernel-filter.sh" 2>/dev/null || true
# shellcheck disable=SC1090
. "$ROOT/src/features/063-rootfs-systemd-init-config.sh"
in_chroot() {
    printf '%s\n' "$*" >> "$CALLS"
    case "$*" in
        *"apt-get update"*) [ "$MODE" = noindex ] && return 1; return 0 ;;
        *"apt-get install"*systemd*)
            [ "$MODE" = fail ] && { echo "E: dpkg error (1)" >&2; return 100; }
            mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd"
            return 0 ;;
    esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }

ubuntu() { # <dir>
    bash "$ROOT/tests/fixtures/ubuntu-rootfs.sh" "$1"
}

# --- 1. a clean Ubuntu install succeeds and leaves systemd + no guard --------
t="$tmp/ub-ok"; ubuntu "$t"; MODE=ok; : > "$CALLS"
rootfs_ensure_systemd_manager "$t" systemd || fail "clean ubuntu install failed"
[ -x "$t/usr/lib/systemd/systemd" ] || fail 'systemd binary not present after install'
[ ! -e "$t/usr/sbin/policy-rc.d" ] || fail 'policy guard left behind'
grep -q 'apt-get install -y --no-install-recommends systemd systemd-sysv dbus' "$CALLS" \
    || fail 'ubuntu did not run the systemd install'
ok 'ubuntu: systemd installed, policy guard removed'

# --- 2. an apt install failure is reported, not hidden as "no systemd" -------
t="$tmp/ub-fail"; ubuntu "$t"; MODE=fail; : > "$WARNS"
set +e; rootfs_ensure_systemd_manager "$t" systemd; rc=$?; set -e
[ "$rc" -eq 12 ] || fail "install failure returned $rc, expected 12"
grep -q 'apt step code 12' "$WARNS" || fail 'warning does not name the failing step'
[ ! -e "$t/usr/sbin/policy-rc.d" ] || fail 'guard left behind after a failure'
ok 'ubuntu install failure returns step 12 and says so'

# --- 3. an index refresh failure is named as such ----------------------------
t="$tmp/ub-noindex"; ubuntu "$t"; MODE=noindex
set +e; rootfs_ensure_systemd_manager "$t" systemd; rc=$?; set -e
[ "$rc" -eq 10 ] || fail "index failure returned $rc, expected 10"
ok 'index refresh failure returns step 10'

# --- 4. a pre-existing policy guard is never removed -------------------------
t="$tmp/ub-policy"; ubuntu "$t"; MODE=ok
printf '#!/bin/sh\nexit 101\n' > "$t/usr/sbin/policy-rc.d"
rootfs_systemd_apt_install "$t" || true
[ -e "$t/usr/sbin/policy-rc.d" ] || fail 'a user-owned policy guard was removed'
ok 'an existing policy-rc.d is left in place'

# --- 5. detection: an Ubuntu tree with systemd installed reads as systemd ----
t="$tmp/ub-detect"; ubuntu "$t"
mkdir -p "$t/usr/lib/systemd" && : > "$t/usr/lib/systemd/systemd" && chmod 755 "$t/usr/lib/systemd/systemd"
mkdir -p "$t/lib"; ln -sfn ../usr/lib/systemd "$t/lib/systemd" 2>/dev/null || true
[ "$(systui_rootfs_init_detect "$t")" = systemd ] || fail 'ubuntu with systemd not detected as systemd'
ok 'detection: ubuntu with systemd reads as systemd'

# --- 6. detection: an Ubuntu tree with no init at all is not "systemd" ------
t="$tmp/ub-none"; ubuntu "$t"
got=$(systui_rootfs_init_detect "$t" || true)
[ "$got" != systemd ] || fail 'a tree with no init was detected as systemd'
ok "detection: ubuntu without an init reads as '${got:-unknown}', not systemd"

printf 'Ubuntu systemd install and detection: all checks passed\n'
