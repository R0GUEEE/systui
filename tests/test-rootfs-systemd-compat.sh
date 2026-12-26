#!/usr/bin/env bash
# Rootfs systemd compatibility: the init choice decides whether systemd is
# installed, os-release is read without sed, the package index is refreshed
# before a systemd install, and units are enabled with systemctl --root.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$*"; }

LOGFILE="$tmp/log"; export LOGFILE
SYSTUI_TMP="$tmp"; export SYSTUI_TMP
SYSTUI_LIBDIR="$ROOT"
CALLS="$tmp/calls"; : > "$CALLS"

# Real modules first. 003 defines in_chroot and the builder; the stubs below
# are installed afterwards so the sourcing cannot replace them.
# shellcheck disable=SC1090
. "$ROOT/src/features/003-rootfs.sh" 2>/dev/null || true
# shellcheck disable=SC1090
. "$ROOT/src/features/041-rootfs-systemd-kernel-filter.sh"
# shellcheck disable=SC1090
. "$ROOT/src/features/063-rootfs-systemd-init-config.sh"

warn() { :; }
log() { :; }
tui_msg() { :; }
systui_is_ish() { return 1; }
rootfs_apt_force_ipv4() { :; }
rootfs_install_ish_systemd_compat() { return 0; }
rootfs_postconfig() { return 0; }
systemctl() { printf 'SYSTEMCTL %s\n' "$*" >> "$CALLS"; [ "${SYSTEMCTL_OK:-1}" = 1 ]; }

# A successful install leaves the systemd binary behind, as the real package
# manager does; the post-install check depends on it.
in_chroot() {
    printf 'CHROOT %s\n' "$*" >> "$CALLS"
    case "$*" in *install*systemd*) mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd" ;; esac
    return 0
}
rootfs_exec_raw() { in_chroot "$@"; }
rootfs_apt_prepare_trust() { return 0; }  # trust is tested in test-rootfs-repositories.sh
rootfs_apt_release_trust() { return 0; }
rootfs_install_deb_packages() {
    printf 'DEB %s\n' "$2" >> "$CALLS"
    mkdir -p "$1/usr/lib/systemd"; : > "$1/usr/lib/systemd/systemd"
    return 0
}

# --- 1. the chosen init decides whether systemd is installed ------------------
target="$tmp/root"
mkdir -p "$target/etc" "$target/usr/bin" "$target/usr/lib/systemd/system"
printf 'ID=debian\n' > "$target/etc/os-release"
: > "$target/usr/bin/apt-get"; chmod +x "$target/usr/bin/apt-get"

for init in openrc runit sysvinit custom; do
    : > "$CALLS"
    rootfs_ensure_systemd_manager "$target" "$init" || true
    if grep -Eq 'systemd|DEB' "$CALLS"; then
        fail "init=$init installed systemd: $(cat "$CALLS")"
    fi
done
ok 'openrc, runit, sysvinit and custom never install systemd'

rm -rf "$target/usr/lib/systemd/systemd"
: > "$CALLS"
rootfs_ensure_systemd_manager "$target" systemd || true
grep -q 'systemd systemd-sysv dbus' "$CALLS" || fail 'systemd choice did not install the manager'
ok 'systemd choice installs the Debian manager'

# --- 2. os-release is read without sed ---------------------------------------
printf 'NAME="Fedora Linux"\nID="fedora"\nVERSION_ID=41\n' > "$target/etc/os-release"
[ "$(systui_rootfs_os_id "$target")" = fedora ] || fail 'quoted ID not parsed'
printf "ID='arch'\n" > "$target/etc/os-release"
[ "$(systui_rootfs_os_id "$target")" = arch ] || fail 'single-quoted ID not parsed'
printf 'PRETTY_NAME=x\nID=alpine\n' > "$target/etc/os-release"
[ "$(systui_rootfs_os_id "$target")" = alpine ] || fail 'ID after other keys not parsed'
ok 'os-release ID parsing'

# --- 3. a systemd install on a bare index refreshes it first ----------------
: > "$CALLS"
rootfs_ensure_systemd_selected "$tmp/fedora" fedora || true
first=$(sed -n '1p' "$CALLS")
case "$first" in *makecache*) ;; *) fail "fedora did not refresh metadata first: $first" ;; esac
grep -q 'dnf -y install systemd' "$CALLS" || fail 'fedora systemd install missing'

: > "$CALLS"
rootfs_ensure_systemd_selected "$tmp/arch" arch || true
first=$(sed -n '1p' "$CALLS")
case "$first" in *'pacman -Syu'*) ;; *) fail "arch did not refresh with -Syu: $first" ;; esac

: > "$CALLS"
rootfs_ensure_systemd_selected "$tmp/suse" opensuse || true
first=$(sed -n '1p' "$CALLS")
case "$first" in *refresh*) ;; *) fail "opensuse did not refresh first: $first" ;; esac
ok 'fedora, arch and openSUSE refresh indexes before installing systemd'

# --- 4. units are enabled offline with systemctl --root ----------------------
: > "$CALLS"
printf '[Unit]\n' > "$target/usr/lib/systemd/system/cron.service"
rootfs_systemd_enable "$target" cron >/dev/null 2>&1 || fail 'enable of an existing unit failed'
grep -Fq "SYSTEMCTL --root=$target enable cron.service" "$CALLS" || fail 'enable was not offline'
ok 'units are enabled with systemctl --root'

: > "$CALLS"
if rootfs_systemd_enable "$target" nosuchunit >/dev/null 2>&1; then
    fail 'a missing unit reported as enabled'
fi
ok 'a missing unit is reported, not silently enabled'

: > "$CALLS"
if SYSTEMCTL_OK=0 rootfs_systemd_enable "$target" cron >/dev/null 2>&1; then
    fail 'a failed enable reported success'
fi
ok 'a failed enable is reported'

printf 'systemd rootfs compatibility: all checks passed\n'
