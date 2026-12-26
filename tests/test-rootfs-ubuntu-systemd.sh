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
            mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd"; chmod 755 "$1/usr/lib/systemd/systemd"
            return 0 ;;
    esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }

# Detection lives in the core platform module, which the loader provides in
# production; load it the same way so the detection checks are real.
# shellcheck disable=SC1090
. "$ROOT/src/core/platform.sh"
# The shared repository/trust/package modules are loaded by feature 000 in
# production, before any feature that calls them.
# shellcheck disable=SC1090
. "$ROOT/src/rootfs/repositories.sh"
# shellcheck disable=SC1090
. "$ROOT/src/rootfs/packages.sh"
# Trust is the real function here; the install sections below run on trees
# that already carry a native bundle (see native_bundle), while the no-CA
# section exercises the real temporary-bundle bootstrap.
native_bundle() { mkdir -p "$1/etc/ssl/certs"; printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$1/etc/ssl/certs/ca-certificates.crt"; }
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
            mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd"; chmod 755 "$1/usr/lib/systemd/systemd"
            return 0 ;;
    esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }

ubuntu() { # <dir>
    bash "$ROOT/tests/fixtures/ubuntu-rootfs.sh" "$1"
}

# --- 1. a clean Ubuntu install succeeds and leaves systemd + no guard --------
t="$tmp/ub-ok"; ubuntu "$t"; MODE=ok; : > "$CALLS"; native_bundle "$t"
rootfs_ensure_systemd_manager "$t" systemd || fail "clean ubuntu install failed"
[ -x "$t/usr/lib/systemd/systemd" ] || fail 'systemd binary not present after install'
[ ! -e "$t/usr/sbin/policy-rc.d" ] || fail 'policy guard left behind'
grep -q 'apt-get install -y --no-install-recommends systemd systemd-sysv dbus' "$CALLS" \
    || fail 'ubuntu did not run the systemd install'
ok 'ubuntu: systemd installed, policy guard removed'

# --- 2. an apt install failure is reported, not hidden as "no systemd" -------
t="$tmp/ub-fail"; ubuntu "$t"; MODE=fail; : > "$WARNS"; native_bundle "$t"
set +e; rootfs_ensure_systemd_manager "$t" systemd; rc=$?; set -e
[ "$rc" -eq 12 ] || fail "install failure returned $rc, expected 12"
grep -Eq 'apt step code 12|step code 12' "$WARNS" || fail 'warning does not name the failing step'
[ ! -e "$t/usr/sbin/policy-rc.d" ] || fail 'guard left behind after a failure'
ok 'ubuntu install failure returns step 12 and says so'

# --- 3. an index refresh failure is named as such ----------------------------
t="$tmp/ub-noindex"; ubuntu "$t"; MODE=noindex; native_bundle "$t"
set +e; rootfs_ensure_systemd_manager "$t" systemd; rc=$?; set -e
[ "$rc" -eq 10 ] || fail "index failure returned $rc, expected 10"
ok 'index refresh failure returns step 10'

# --- 4. a pre-existing policy guard is never removed -------------------------
t="$tmp/ub-policy"; ubuntu "$t"; MODE=ok; native_bundle "$t"
printf '#!/bin/sh\nexit 101\n' > "$t/usr/sbin/policy-rc.d"
rootfs_apt_install_required "$t" "systemd systemd-sysv dbus" || true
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
t="$tmp/ub-stale"; ubuntu "$t"; MODE=ok; : > "$CALLS"; native_bundle "$t"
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

# --- 8. trust bootstrap + strict refresh + CaInfo ----------------------------
# The shared repositories/packages modules arrange trust for a tree without a
# native CA bundle: a dedicated temporary bundle inside the tree (mktemp) is
# passed to apt as Acquire::https::CaInfo for the bootstrap commands only,
# never by disabling verification and never written into /etc/ssl. A native
# bundle installed by dpkg afterwards ends the temporary use.
t="$tmp/ub-noca"; ubuntu "$t"; MODE=ok; : > "$CALLS"
CAFILE="$tmp/ca.bundle"
printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$CAFILE"
systui_apt_host_bundle() { printf '%s\n' "$CAFILE"; }
in_chroot() {
    printf '%s\n' "$*" >> "$CALLS"
    case "$*" in
        *"install"*ca-certificates*)
            # the real package installs the native bundle, as dpkg would
            mkdir -p "$1/etc/ssl/certs" "$1/var/lib/dpkg/info"
            printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$1/etc/ssl/certs/ca-certificates.crt"
            : > "$1/var/lib/dpkg/info/ca-certificates.list" ;;
        *"apt-get install"*systemd*)
            mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd"; chmod 755 "$1/usr/lib/systemd/systemd" ;;
    esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }
rootfs_ensure_systemd_manager "$t" systemd || fail "install with no CA bundle failed"
ca_line=$(grep -n 'apt-get.*install.*ca-certificates' "$CALLS" | sed -n 1p | cut -d: -f1)
sys_line=$(grep -n 'apt-get install' "$CALLS" | grep systemd | sed -n 1p | cut -d: -f1)
[ -n "$ca_line" ] && [ -n "$sys_line" ] && [ "$ca_line" -lt "$sys_line" ] || fail 'ca-certificates trust bootstrap not arranged before the systemd install'
grep -q 'Acquire::https::CaInfo=' "$CALLS" || fail 'the trust bootstrap did not pass Acquire::https::CaInfo'
grep -Eq -- '--insecure|Verify-Peer "false"|trusted=yes' "$CALLS" && fail 'verification was disabled'
[ -s "$t/etc/ssl/certs/ca-certificates.crt" ] || fail 'native CA bundle missing after bootstrap'
leftover=$(find "$t/tmp" -maxdepth 1 -name 'systui-ca-*.crt' 2>/dev/null | sed -n 1p)
[ -z "$leftover" ] || fail "temporary CA bundle left behind: $leftover"
ok 'a tree without a CA bundle gets ca-certificates via a temporary CaInfo bundle, then the native bundle is used'

# --- 9. an existing CA bundle is not reinstalled -----------------------------
t="$tmp/ub-hasca"; ubuntu "$t"
mkdir -p "$t/etc/ssl/certs"; printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$t/etc/ssl/certs/ca-certificates.crt"
: > "$CALLS"
rootfs_ensure_systemd_manager "$t" systemd || true
grep -q 'ca-certificates' "$CALLS" && fail 'ca-certificates bootstrap ran although a native bundle is present'
! grep -q 'CaInfo' "$CALLS" || fail 'a temporary bundle was used although a native bundle is present'
ok 'an existing CA bundle is left alone and no temporary bundle is created'

# --- 10. the exact option name reaches the refresh and the CA install --------
# Fail-closed: the CA install here leaves no native bundle, so nothing is
# installed with the temporary bundle (step 10), and the option name is still
# the exact one on every apt command that ran.
t="$tmp/ub-opt"; ubuntu "$t"; MODE=ok; : > "$CALLS"
systui_apt_host_bundle() { printf '%s\n' "$CAFILE"; }
in_chroot() { printf '%s\n' "$*" >> "$CALLS"; return 0; }
rootfs_exec_raw() { in_chroot "$@"; }
set +e; rootfs_apt_install_required "$t" "systemd systemd-sysv dbus" >/dev/null 2>&1; rc=$?; set -e
[ "$rc" -eq 10 ] || fail "no native bundle after CA install returned $rc, expected 10"
upd=$(grep 'apt-get update' "$CALLS" | sed -n 1p || true)
case "$upd" in *'Acquire::https::CaInfo='*) ;; *) fail "the CA bootstrap refresh did not receive Acquire::https::CaInfo: $upd" ;; esac
grep -q 'apt-get install.*systemd' "$CALLS" && fail 'systemd was installed without a native CA bundle'
grep -q 'Apt::https::CaInfo' "$CALLS" && fail 'wrong option name Apt::https::CaInfo reached apt (must be Acquire::https::CaInfo)'
ok 'Acquire::https::CaInfo (never Apt::https::CaInfo) reaches the refresh; no install without a native bundle'


# --- 11. the strict refresh output goes to the build log ----------------------
grep -q 'certificate verify failed' "$LOGFILE" 2>/dev/null && true
t="$tmp/ub-log"; ubuntu "$t"; MODE=noindex; : > "$CALLS"; : > "$LOGFILE"; native_bundle "$t"
systui_apt_host_bundle() { printf '%s\n' "$CAFILE"; }
in_chroot() {
    printf '%s\n' "$*" >> "$CALLS"
    printf 'E: Failed to fetch https://example.invalid/dists/noble/InRelease  certificate verify failed\n' >&2
    return 100
}
rootfs_exec_raw() { in_chroot "$@"; }
set +e; rootfs_apt_install_required "$t" "systemd systemd-sysv dbus" >/dev/null 2>&1; rc=$?; set -e
[ "$rc" -eq 10 ] || fail "refresh failure returned $rc, expected 10"
grep -q 'Failed to fetch' "$LOGFILE" || fail 'the strict refresh output did not reach the build log'
ok 'the strict refresh output goes to the build log the warning points at'

printf 'Ubuntu systemd install and detection: all checks passed\n'
