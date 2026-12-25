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

# --- 7. apt exits 0 but reports failed indexes: the install must stop --------
# The screenshot case: TLS verification fails for every index, apt only warns,
# and the exit status is 0. Installing then runs against stale lists.
t="$tmp/ub-stale"; ubuntu "$t"; MODE=ok; : > "$CALLS"
in_chroot() {
    printf '%s\n' "$*" >> "$CALLS"
    case "$*" in
        *"apt-get update"*)
            # write the output apt would print, then succeed like apt does
            out="$1/tmp/systui-apt-update.log"; mkdir -p "$1/tmp"
            cat > "$out" <<'APT'
Err:1 https://ports.ubuntu.com/ubuntu-ports resolute InRelease
  SSL connection failed: certificate verify failed
W: Failed to fetch https://ports.ubuntu.com/ubuntu-ports/dists/resolute/InRelease
W: Some index files failed to download. They have been ignored, or old ones used instead.
APT
            return 0 ;;
        *"apt-get install"*systemd*) echo "installed from stale lists" >> "$CALLS"; return 0 ;;
    esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }
set +e; rootfs_ensure_systemd_manager "$t" systemd; rc=$?; set -e
[ "$rc" -eq 10 ] || fail "stale index returned $rc, expected 10 (refresh failed)"
grep -q 'installed from stale lists' "$CALLS" && fail 'systemd was installed from stale indexes'
ok 'apt exit 0 with failed indexes stops the install (step 10)'

# --- 8. a tree without a CA bundle gets ca-certificates before the refresh ---
t="$tmp/ub-noca"; ubuntu "$t"; MODE=ok; : > "$CALLS"
in_chroot() {
    printf '%s\n' "$*" >> "$CALLS"
    case "$*" in *"install -y --no-install-recommends ca-certificates"*) mkdir -p "$1/etc/ssl/certs"; : > "$1/etc/ssl/certs/ca-certificates.crt" ;; esac
    case "$*" in *"apt-get update"*) mkdir -p "$1/tmp"; return 0 ;; esac
    case "$*" in *"apt-get install"*systemd*) mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd"; return 0 ;; esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }
rootfs_ensure_systemd_manager "$t" systemd || fail "install with no CA bundle failed"
ca_line=$(grep -n 'install -y --no-install-recommends ca-certificates' "$CALLS" | head -1 | cut -d: -f1)
up_line=$(grep -n 'apt-get update' "$CALLS" | head -1 | cut -d: -f1)
[ -n "$ca_line" ] && [ -n "$up_line" ] && [ "$ca_line" -lt "$up_line" ] || fail 'ca-certificates not installed before the index refresh'
ok 'a tree without a CA bundle gets ca-certificates before the refresh'

# --- 9. an existing CA bundle is not reinstalled -----------------------------
t="$tmp/ub-hasca"; ubuntu "$t"; mkdir -p "$t/etc/ssl/certs"; : > "$t/etc/ssl/certs/ca-certificates.crt"
: > "$CALLS"
rootfs_ensure_systemd_manager "$t" systemd || true
grep -q 'install -y --no-install-recommends ca-certificates' "$CALLS" && fail 'CA bundle reinstalled when present'
ok 'an existing CA bundle is left alone'

printf 'Ubuntu systemd install and detection: all checks passed\n'
