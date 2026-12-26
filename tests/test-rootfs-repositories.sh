#!/usr/bin/env bash
# Tests for src/rootfs/repositories.sh (mirror probing, Ubuntu deb822 pockets,
# APT CA trust bootstrap, strict refresh) and the shared guarantees it makes:
# no insecure apt option anywhere, a temporary CaInfo bundle that never lands
# in the tree's CA directories and is removed on every outcome, and a native
# bundle required after the bootstrap install.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MOD="$ROOT/src/rootfs/repositories.sh"
PKG="$ROOT/src/rootfs/packages.sh"
BASE="$ROOT/src/features/003-rootfs.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0
ok() { printf '  ok: %s\n' "$*"; }
bad() { printf '  FAIL: %s\n' "$*" >&2; fail=$((fail + 1)); }
check() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }

# --- standalone sourcing ------------------------------------------------------
check "repositories.sh is sourceable on its own (no logger/TUI/config)" \
    bash -c 'unset SYSTUI_TMP TMPDIR || true; . "$1"; declare -F rootfs_apt_prepare_trust >/dev/null && declare -F rootfs_probe_deb_mirror >/dev/null' _ "$MOD"
check "packages.sh is sourceable on its own" \
    bash -c 'unset SYSTUI_TMP TMPDIR || true; . "$1"; declare -F rootfs_install_deb_packages >/dev/null' _ "$PKG"
check "neither module exports functions" \
    bash -c '! grep -Eq "^[[:space:]]*export[[:space:]]+-f" "$1" "$2"' _ "$MOD" "$PKG"
check "no module disables TLS verification" \
    bash -c '! grep -Eq -- "--insecure|Verify-Peer[^;]*false|Verify-Host[^;]*false|trusted=yes|Acquire::AllowInsecureRepositories" "$1" "$2"' _ "$MOD" "$PKG"
check "the exact apt option name is Acquire::https::CaInfo everywhere" \
    bash -c 'grep -q "Acquire::https::CaInfo" "$1" && grep -q "Acquire::https::CaInfo" "$2" && ! grep -q "Apt::https::CaInfo" "$1" "$2"' _ "$MOD" "$PKG"

# --- the shared definition is the only one -----------------------------------
check "003 no longer defines rootfs_install_deb_packages" \
    bash -c '! grep -Eq "^rootfs_install_deb_packages\(\)" "$1"' _ "$BASE"
check "003 no longer defines rootfs_apt_force_ipv4 / rootfs_prepare_ubuntu_apt" \
    bash -c '! grep -Eq "^rootfs_apt_force_ipv4\(\)|^rootfs_prepare_ubuntu_apt\(\)|^rootfs_backend_require_ca_include\(\)" "$1"' _ "$BASE"
check "003 still has build_debfamily (reapplied after the region was reduced)" \
    grep -q '^build_debfamily()' "$BASE"
check "build_debfamily carries the ca-certificates include for every backend" \
    grep -q 'rootfs_backend_require_ca_include' "$BASE"
check "build_debfamily does not force IPv4 on the tree any more" \
    bash -c '! grep -q "rootfs_apt_force_ipv4" "$1"' _ "$BASE"

# --- ca-certificates include guard -------------------------------------------
out=$(bash -c 'ROOTFS_BACKEND_INCLUDE="$1"; . "$2"; rootfs_backend_require_ca_include; printf "%s" "$ROOTFS_BACKEND_INCLUDE"' _ "" "$MOD")
check "empty include gets ca-certificates" test "$out" = ca-certificates
out=$(bash -c 'ROOTFS_BACKEND_INCLUDE="$1"; . "$2"; rootfs_backend_require_ca_include; printf "%s" "$ROOTFS_BACKEND_INCLUDE"' _ "vim ca-certificates curl" "$MOD")
check "existing ca-certificates is not duplicated" bash -c '[ "$(printf "%s\n" "$1" | grep -o ca-certificates | wc -l)" -eq 1 ]' _ "$out"
out=$(bash -c 'ROOTFS_BACKEND_INCLUDE="$1"; . "$2"; rootfs_backend_require_ca_include; printf "%s" "$ROOTFS_BACKEND_INCLUDE"' _ "vim curl" "$MOD")
check "other include words are preserved" bash -c 'case " $1 " in *" vim "*) ;; *) exit 1;; esac; case " $1 " in *" curl "*) ;; *) exit 1;; esac' _ "$out"

# --- Ubuntu deb822 pockets ---------------------------------------------------
u="$tmp/ubuntu"
mkdir -p "$u/etc/apt" "$u/usr/share/keyrings"
: > "$u/usr/share/keyrings/ubuntu-archive-keyring.gpg"
. "$MOD"

# --- network auto default (no forced IPv4) -----------------------------------
na="$tmp/net-auto"; mkdir -p "$na/etc/apt/apt.conf.d" "$na/tmp"
# first opt in (as an old build would have), then switch back to the default
SYSTUI_APT_FORCE_IPV4=1 rootfs_apt_force_ipv4 "$na"
[ -e "$na/etc/apt/apt.conf.d/99systui-force-ipv4" ] || bad "opt-in did not write the ForceIPv4 file"
SYSTUI_APT_FORCE_IPV4=0 rootfs_apt_force_ipv4 "$na"
check "default network mode is auto: the legacy ForceIPv4 file is removed" test ! -e "$na/etc/apt/apt.conf.d/99systui-force-ipv4"
na2="$tmp/net-auto2"; mkdir -p "$na2/etc/apt/apt.conf.d"
rootfs_apt_force_ipv4 "$na2"
check "with network auto nothing is written at all" test ! -e "$na2/etc/apt/apt.conf.d/99systui-force-ipv4"
na3="$tmp/net-force"; mkdir -p "$na3/etc/apt/apt.conf.d"
SYSTUI_APT_FORCE_IPV4=1 rootfs_apt_force_ipv4 "$na3"
check "SYSTUI_APT_FORCE_IPV4=1 opts back into forcing IPv4" bash -c 'grep -q "^Acquire::ForceIPv4 \"true\";" "$1"' _ "$na3/etc/apt/apt.conf.d/99systui-force-ipv4"
na4="$tmp/net-user"; mkdir -p "$na4/etc/apt/apt.conf.d"
printf '// my own\nAcquire::ForceIPv4 "true";\n' > "$na4/etc/apt/apt.conf.d/99systui-force-ipv4"
SYSTUI_APT_FORCE_IPV4=0 rootfs_apt_force_ipv4 "$na4"
check "an IPv4 setting the user wrote in another file is not touched" test -e "$na4/etc/apt/apt.conf.d/99systui-force-ipv4"
check "apt command lines do not force IPv4" bash -c '! grep -q "ForceIPv4=true" "$1" "$2"' _ "$MOD" "$PKG"

rootfs_prepare_ubuntu_apt "$u" noble amd64 "https://ports.ubuntu.com/ubuntu-ports"
f="$u/etc/apt/sources.list.d/systui-ubuntu.sources"
check "deb822 file is written (not a legacy one-line file)" test -s "$f"
check "no legacy sources.list is left next to it" test ! -e "$u/etc/apt/sources.list"
check "deb822 has Types/URIs/Components/Signed-By" bash -c 'grep -q "^Types: deb$" "$1" && grep -q "^URIs: https://ports.ubuntu.com/ubuntu-ports$" "$1" && grep -q "^Components: main restricted universe multiverse$" "$1" && grep -q "^Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg$" "$1"' _ "$f"
check "three pockets: base, -updates, -security" bash -c 'grep -q "^Suites: noble$" "$1" && grep -q "^Suites: noble-updates$" "$1" && grep -q "^Suites: noble-security$" "$1" && [ "$(grep -c "^Types: deb$" "$1")" -eq 3 ]' _ "$f"

# The newest series needs its -updates pocket too.
u2="$tmp/ubuntu-dev"; mkdir -p "$u2/etc/apt"
rootfs_prepare_ubuntu_apt "$u2" resolute arm64 "https://ports.ubuntu.com/ubuntu-ports"
f2="$u2/etc/apt/sources.list.d/systui-ubuntu.sources"
check "newest release lists -updates" bash -c 'grep -q "^Suites: resolute-updates$" "$1" && grep -q "^Suites: resolute$" "$1" && grep -q "^Suites: resolute-security$" "$1"' _ "$f2"
check "no Signed-By when the keyring file is absent" bash -c '! grep -q Signed-By "$1"' _ "$f2"

# Existing native deb822 file: keep it, retarget URIs, drop legacy list.
u3="$tmp/ubuntu-native"; mkdir -p "$u3/etc/apt/sources.list.d"
cat > "$u3/etc/apt/sources.list.d/ubuntu.sources" <<'S'
Types: deb
URIs: http://old.invalid/ubuntu
Suites: noble noble-updates
Components: main universe
Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg
S
printf 'deb http://old.invalid/ubuntu noble main\n' > "$u3/etc/apt/sources.list"
rootfs_prepare_ubuntu_apt "$u3" noble amd64 "https://archive.ubuntu.com/ubuntu"
check "native ubuntu.sources is kept and retargeted" bash -c 'grep -q "^URIs: https://archive.ubuntu.com/ubuntu$" "$1" && ! grep -q old.invalid "$1" && grep -q "^Suites: noble noble-updates$" "$1"' _ "$u3/etc/apt/sources.list.d/ubuntu.sources"
check "legacy sources.list is removed when deb822 exists" test ! -e "$u3/etc/apt/sources.list"
check "no second systui-ubuntu.sources is written" test ! -e "$u3/etc/apt/sources.list.d/systui-ubuntu.sources"

# --- apt trust bootstrap: temporary CaInfo bundle, never /etc/ssl ------------
t="$tmp/tree"; mkdir -p "$t/etc/apt" "$t/tmp" "$t/usr/bin" "$t/var/lib/dpkg"
: > "$t/usr/bin/apt-get"; chmod +x "$t/usr/bin/apt-get"
HOSTBUNDLE="$tmp/host-ca.crt"
printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$HOSTBUNDLE"
export LOGFILE="$tmp/log"; : > "$LOGFILE"

# stub the host bundle and the chroot entry point
systui_apt_host_bundle() { printf '%s\n' "$HOSTBUNDLE"; }

CHROOT_CALLS="$tmp/chroot-calls"; : > "$CHROOT_CALLS"
in_chroot() {
    printf '%s\n' "$*" >> "$CHROOT_CALLS"
    case "$*" in
        *ca-certificates*)
            mkdir -p "$1/etc/ssl/certs" "$1/var/lib/dpkg/info"
            printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$1/etc/ssl/certs/ca-certificates.crt"
            : > "$1/var/lib/dpkg/info/ca-certificates.list" ;;
    esac
    return 0
}
set +e
rootfs_apt_prepare_trust "$t"; rc=$?
set -e
check "trust bootstrap succeeds when ca-certificates installs" test "$rc" -eq 0
check "the tree now has the native bundle" test -s "$t/etc/ssl/certs/ca-certificates.crt"
check "the delete-then-install command passes Acquire::https::CaInfo" bash -c 'grep -q "Acquire::https::CaInfo=" "$1"' _ "$CHROOT_CALLS"
check "the temporary bundle is removed after the native one arrives" bash -c '! find "$1/tmp" -maxdepth 1 -name "systui-ca-*.crt" 2>/dev/null | grep -q .' _ "$t"
check "no temporary bundle was written into /etc/ssl/certs" bash -c '[ "$(ls "$1/etc/ssl/certs" | grep -c "^systui-ca-")" -eq 0 ]' _ "$t"

# When the install does NOT happen, a temporary bundle is kept for the run and
# released explicitly; the tree's /etc/ssl is still untouched.
t2="$tmp/tree-noinstall"; mkdir -p "$t2/tmp" "$t2/usr/bin"; : > "$t2/usr/bin/apt-get"; chmod +x "$t2/usr/bin/apt-get"
in_chroot() { return 1; }
set +e
rootfs_apt_prepare_trust "$t2"; rc=$?
set -e
check "trust bootstrap fails strictly when no native bundle arrives" test "$rc" -eq 1
check "a failed trust step is fail-closed: no temporary CaInfo state is kept" test -z "${SYSTUI_APT_TEMP_BUNDLE:-}"
check "the temporary bundle is removed on failure" bash -c '! find "$1/tmp" -maxdepth 1 -name "systui-ca-*.crt" 2>/dev/null | grep -q .' _ "$t2"
check "nothing was written into /etc/ssl" test ! -e "$t2/etc/ssl"

# A tree that already has its bundle never invokes apt or the temporary path.
t3="$tmp/tree-native"; mkdir -p "$t3/etc/ssl/certs" "$t3/tmp" "$t3/usr/bin"; : > "$t3/usr/bin/apt-get"; chmod +x "$t3/usr/bin/apt-get"
printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$t3/etc/ssl/certs/ca-certificates.crt"
: > "$CHROOT_CALLS"
set +e; rootfs_apt_prepare_trust "$t3"; rc=$?; set -e
check "a tree with a native bundle is a no-op" test "$rc" -eq 0
check "no chroot command runs for it" test ! -s "$CHROOT_CALLS"
check "no temporary bundle is active" test -z "${SYSTUI_APT_TEMP_BUNDLE:-}"

# --- strict refresh ----------------------------------------------------------
t4="$tmp/tree-update"; mkdir -p "$t4/tmp"
in_chroot() { printf 'E: Failed to fetch https://example.invalid/x\n' >&2; return 0; }
set +e; out=$(rootfs_apt_update_strict "$t4" 2>&1); rc=$?; set -e
check "apt exit 0 with a failed index still fails the refresh" test "$rc" -eq 1
check "the failed output was surfaced" bash -c 'case "$1" in *"Failed to fetch"*) exit 0;; *) exit 1;; esac' _ "$out"
in_chroot() { printf 'Hit:1 https://example.invalid/x InRelease\n' >&2; return 0; }
set +e; rootfs_apt_update_strict "$t4" >/dev/null 2>&1; rc=$?; set -e
check "a clean refresh passes" test "$rc" -eq 0

# The CaInfo option reaches the refresh while a temporary bundle is active.
SYSTUI_APT_TEMP_BUNDLE=/tmp/systui-ca-test.crt
: > "$CHROOT_CALLS"
in_chroot() { printf '%s\n' "$*" >> "$CHROOT_CALLS"; return 0; }
rootfs_apt_update_strict "$t4" >/dev/null 2>&1 || true
check "the strict refresh carries Acquire::https::CaInfo while a temporary bundle is active" \
    bash -c 'grep -q "Acquire::https::CaInfo=/tmp/systui-ca-test.crt" "$1"' _ "$CHROOT_CALLS"
SYSTUI_APT_TEMP_BUNDLE=""

# --- packages installer: guard, no-replace, status, temporary bundle ---------
rootfs_apt_prepare_trust() { SYSTUI_APT_TEMP_BUNDLE=""; return 0; }
rootfs_apt_release_trust() { SYSTUI_APT_TEMP_BUNDLE=""; return 0; }
t5="$tmp/pkg-tree"; mkdir -p "$t5/tmp" "$t5/usr/sbin" "$t5/var/log" "$t5/etc/apt"
printf '#!/bin/sh\n# user policy\nexit 1\n' > "$t5/usr/sbin/policy-rc.d"; chmod 755 "$t5/usr/sbin/policy-rc.d"
# A user policy must survive the install and its cleanup.
. "$PKG"
SCRIPT_SAW="$tmp/script-saw"
rootfs_deb_run_in_target() {
    printf '%s\n' "$*" >> "$CHROOT_CALLS"
    # The installer script must exist (inside the target) when the run happens.
    [ -s "$1${3:-}" ] && cp "$1${3:-}" "$SCRIPT_SAW" 2>/dev/null
    return 0
}
: > "$CHROOT_CALLS"
RC=0
rootfs_install_deb_packages "$t5" "curl" || RC=$?
check "installer returns 0 when the in-target script succeeds" test "${RC:-0}" -eq 0
check "a pre-existing policy-rc.d is untouched" bash -c 'grep -q "user policy" "$1"' _ "$t5/usr/sbin/policy-rc.d"
check "the installer script is created inside the target" test -s "$SCRIPT_SAW"
check "the installer script is under <target>/tmp, not host /tmp" bash -c 'grep -q "^$1 .* /tmp/systui-install-packages.sh curl" "$2"' _ "$t5" "$CHROOT_CALLS"
check "the host /tmp is not used" test ! -e /tmp/systui-install-packages.sh
check "the installer script is removed after the run" test ! -e "$t5/tmp/systui-install-packages.sh"

# A failure preserves the original status and the guard it created is removed.
t6="$tmp/pkg-fail"; mkdir -p "$t6/tmp" "$t6/var/log"
RC=0
rootfs_deb_run_in_target() { return 100; }
rootfs_install_deb_packages "$t6" "does-not-exist" || RC=$?
check "the original apt status is returned (100)" test "$RC" -eq 100
check "the guard this run created is removed again" test ! -e "$t6/usr/sbin/policy-rc.d"

# Guard contents: exit 101, never a daemon start.
t7="$tmp/pkg-guard"; mkdir -p "$t7/tmp" "$t7/var/log"
rootfs_deb_run_in_target() {
    [ -r "$1/usr/sbin/policy-rc.d" ] || return 1
    grep -q '^exit 101$' "$1/usr/sbin/policy-rc.d" || return 1
    return 0
}
RC=0
rootfs_install_deb_packages "$t7" "curl" || RC=$?
check "the guard exits 101 while the install runs" test "${RC:-0}" -eq 0

# A tree with a temporary bundle: the installer script uses CaInfo, and the
# temporary bundle is removed on success and on failure.
t8="$tmp/pkg-cainfo"; mkdir -p "$t8/tmp" "$t8/var/log" "$t8/usr/bin"; : > "$t8/usr/bin/apt-get"; chmod +x "$t8/usr/bin/apt-get"
rootfs_apt_prepare_trust() {
    local b="$1/tmp/systui-ca-TEST.crt"
    printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$b"
    SYSTUI_APT_TEMP_BUNDLE="${b#"$1"}"
    return 0
}
rootfs_apt_release_trust() { rm -f -- "$1$SYSTUI_APT_TEMP_BUNDLE"; SYSTUI_APT_TEMP_BUNDLE=""; }
CAPTURED="$tmp/captured-script"
rootfs_deb_run_in_target() { [ "$#" -ge 3 ] && cp "$1$3" "$CAPTURED" 2>/dev/null; return 0; }
RC=0
rootfs_install_deb_packages "$t8" "curl" || RC=$?
check "installer ran with a temporary bundle" test "${RC:-0}" -eq 0
check "the generated script passes Acquire::https::CaInfo" bash -c 'grep -q "Acquire::https::CaInfo=" "$1"' _ "$CAPTURED"
check "the generated script keeps the literal apt-get install shape" bash -c 'grep -q "apt-get .*--no-install-recommends install -y\|apt-get .* install -y --no-install-recommends" "$1"' _ "$CAPTURED"
check "the generated script has the strict refresh" bash -c 'grep -q "APT::Update::Error-Mode=any" "$1" && grep -q "Some index files failed" "$1"' _ "$CAPTURED"
check "the generated script never disables verification" bash -c '! grep -Eq -- "--insecure|Verify-Peer|trusted=yes" "$1"' _ "$CAPTURED"
check "the temporary bundle is removed after the run" test ! -e "$t8/tmp/systui-ca-TEST.crt"

# Failure path: the original status survives, the temporary bundle is gone.
t9="$tmp/pkg-cainfo-fail"; mkdir -p "$t9/tmp" "$t9/var/log" "$t9/usr/bin"; : > "$t9/usr/bin/apt-get"; chmod +x "$t9/usr/bin/apt-get"
rootfs_deb_run_in_target() { return 100; }
RC=0
rootfs_install_deb_packages "$t9" "curl" || RC=$?
check "failure keeps the original status even with a temporary bundle" test "$RC" -eq 100
check "failure still removes the temporary bundle" test ! -e "$t9/tmp/systui-ca-TEST.crt"
check "failure still removes the guard" test ! -e "$t9/usr/sbin/policy-rc.d"

# --- rootfs_apt_install_required step codes ---------------------------------
t10="$tmp/required"; mkdir -p "$t10/etc" "$t10/usr/bin" "$t10/tmp"; : > "$t10/usr/bin/apt-get"; chmod +x "$t10/usr/bin/apt-get"
rootfs_apt_prepare_trust() { systui_apt_has_bundle "$1" && return 0; return 1; }
rootfs_apt_update_strict() { return 1; }
set +e; rootfs_apt_install_required "$t10" "systemd systemd-sysv dbus" >/dev/null 2>&1; rc=$?; set -e
check "refresh failure -> step 10" test "$rc" -eq 10
check "a failed refresh leaves no guard behind" test ! -e "$t10/usr/sbin/policy-rc.d"
rootfs_apt_update_strict() { return 0; }
rootfs_deb_run_in_target() { return 0; }
mkdir -p "$t10/etc/ssl/certs"; printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$t10/etc/ssl/certs/ca-certificates.crt"
rc=0; rootfs_apt_install_required "$t10" "systemd systemd-sysv dbus" >/dev/null 2>&1 || rc=$?
check "successful install -> 0" test "$rc" -eq 0
check "no guard is left after a successful install" test ! -e "$t10/usr/sbin/policy-rc.d"
# Pre-existing policy must never be removed.
t11="$tmp/required-policy"; mkdir -p "$t11/usr/sbin" "$t11/tmp" "$t11/etc" "$t11/usr/bin"; : > "$t11/usr/bin/apt-get"; chmod +x "$t11/usr/bin/apt-get"
printf '#!/bin/sh\nexit 101\n' > "$t11/usr/sbin/policy-rc.d"
rootfs_apt_install_required "$t11" "systemd systemd-sysv dbus" >/dev/null 2>&1 || true
check "a user-owned policy guard is kept by the systemd install" test -e "$t11/usr/sbin/policy-rc.d"
t12="$tmp/required-fail"; mkdir -p "$t12/etc" "$t12/tmp" "$t12/usr/bin"; : > "$t12/usr/bin/apt-get"; chmod +x "$t12/usr/bin/apt-get"
rootfs_deb_run_in_target() { return 100; }
rootfs_apt_update_strict() { return 0; }
mkdir -p "$t12/etc/ssl/certs"; printf -- '-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n' > "$t12/etc/ssl/certs/ca-certificates.crt"
set +e; rootfs_apt_install_required "$t12" "systemd systemd-sysv dbus" >/dev/null 2>&1; rc=$?; set -e
check "install failure -> step 12" test "$rc" -eq 12
check "the install command carries no insecure verification option" \
    bash -c '. "$1"; c=$(rootfs_deb_install_command "" "systemd"); case "$c" in *"--insecure"*|*Verify-Peer*) exit 1;; esac' _ "$PKG"

# --- the systemd installer (063) uses the shared module ----------------------
check "063 forwards to the shared installer, not a private copy" \
    bash -c 'grep -q "rootfs_apt_install_required" "$1"' _ "$ROOT/src/features/063-rootfs-systemd-init-config.sh"

if [ "$fail" -gt 0 ]; then
    printf 'FAILED: %d check(s)\n' "$fail" >&2
    exit 1
fi
printf 'all rootfs repositories/trust/package checks passed\n'
