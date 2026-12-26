#!/usr/bin/env bash
# Init order through the full production manifest: only package installation
# and chroot entry are replaced.
set -euo pipefail
repo=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
export SYSTUI_LIBDIR=$repo SYSTUI_TMP_ROOT=$tmp SYSTUI_LOGFILE=$tmp/build.log
for core in config tui-widgets common loader; do
    # shellcheck source=/dev/null
    . "$repo/src/core/$core.sh"
done
systui_load_features
trap 'rm -rf -- "$tmp"' EXIT

calls=$tmp/calls
install_ok=1
exe() { mkdir -p "${1%/*}"; printf '#!/bin/sh\n' > "$1"; chmod 755 "$1"; }
rootfs_apt_install_required() { # models what the real packages ship
    printf 'APT %s\n' "$2" >> "$calls"
    [ "$install_ok" = 1 ] || return 12
    case " $2 " in
        *' systemd '*) exe "$1/usr/lib/systemd/systemd"
            mkdir -p "$1/usr/lib/systemd/system"
            printf '[Unit]\n[Install]\nWantedBy=multi-user.target\nAlias=sshd.service\n' > "$1/usr/lib/systemd/system/ssh.service" ;;
        *' runit'*) exe "$1/usr/sbin/runit" ;;
        *' sysvinit-core '*) exe "$1/sbin/init"   # Debian ships it here directly
            printf 'Package: sysvinit-core\nStatus: install ok installed\n\n' >> "$1/var/lib/dpkg/status"
            case " $2 " in *' openrc '*) exe "$1/sbin/openrc" ;; esac ;;
    esac
}
in_chroot() { printf 'CHROOT %s\n' "${*:2}" >> "$calls"; }
rootfs_check_host_deps() { :; }
build_debfamily() { :; }
rootfs_verify_tree_arch() { :; }
rootfs_guest_probe() { :; } # Synthetic fixture, no guest ELF
rootfs_validate_integrity() { :; }
tui_msg() { :; }
tree() {
    t=$tmp/$1; mkdir -p "$t/etc" "$t/bin" "$t/usr/bin" "$t/var/lib/dpkg"
    exe "$t/bin/sh"; exe "$t/usr/bin/apt-get"; : > "$t/var/lib/dpkg/status"
    printf 'ID=ubuntu\n' > "$t/etc/os-release"; : > "$calls"
}
build() { # <init>
    rootfs_build_and_finish "$t" ubuntu resolute arm64 aarch64 aarch64 aarch64 https://example.invalid \
        openssh-server 0 debootstrap "$1" minimal test '' '' '' no sshdon '' C.UTF-8 bash nano 22 none
}

tree systemd
command -v systemctl >/dev/null && systemctl() { return 0; }
build systemd || fail 'a tree without systemd was not repaired'
grep -q '^APT .*systemd' "$calls" || fail 'systemd was never installed'
grep -q '^REAL_SYSTEMD=' "$t/sbin/init" || fail 'the launcher is not /sbin/init'
[ "$(systui_rootfs_init_detect "$t")" = systemd ] || fail 'systemd not detected'
rootfs_systemd_link_unit "$t" /usr/lib/systemd/system/ssh.service
[ "$(readlink "$t/etc/systemd/system/multi-user.target.wants/ssh.service")" = /usr/lib/systemd/system/ssh.service ] || fail 'unit not linked'
[ -L "$t/etc/systemd/system/sshd.service" ] || fail 'alias not linked'

tree broken; install_ok=0
if build systemd; then fail 'a failed systemd install reported success'; fi
[ ! -e "$t/sbin/init" ] || fail 'a launcher was written without systemd'
install_ok=1

for init in runit openrc sysvinit; do
    tree "$init"
    build "$init" || fail "$init build failed"
    if grep -Eq '(^| )systemd( |$)' "$calls"; then fail "$init installed systemd"; fi
    systui_target_executable "$t" /sbin/init || fail "$init has no /sbin/init"
    [ "$(systui_rootfs_init_detect "$t")" = "$init" ] || fail "$init detected as $(systui_rootfs_init_detect "$t")"
done

# Guest symlinks must never be followed on the host.
tree links; mkdir -p "$t/sbin"; ln -s "$tmp/systemd/usr/lib/systemd/systemd" "$t/sbin/init"
if systui_target_executable "$t" /sbin/init; then fail 'a guest link was followed on the host'; fi
ln -sfn /usr/sbin/runit "$t/sbin/init"; exe "$t/usr/sbin/runit"
[ "$(systui_rootfs_init_detect "$t")" = runit ] || fail 'absolute guest link not resolved in the guest'

# dpkg says installed but the files are gone: a plain install would do nothing.
tree ghost
printf 'Package: systemd\nStatus: install ok installed\n\n' > "$t/var/lib/dpkg/status"
rootfs_init_apt_install "$t" systemd || fail 'ghost package not repaired'
grep -q -- '--reinstall systemd' "$calls" || fail 'recorded package was not reinstalled'
echo 'PASS: init order, choice, detection, repair and offline units'
