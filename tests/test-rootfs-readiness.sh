#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
cd "$repo"
. src/rootfs/readiness.sh
. src/rootfs/checkpoints.sh
. src/core/platform.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
LOGFILE=$tmp/build.log
tree=$tmp/guest
mkdir -p "$tree"/{etc,usr/bin,var/lib/dpkg,tmp}
printf 'ID=ubuntu\nVERSION_CODENAME="resolute"\n' > "$tree/etc/os-release"
printf test > "$tree/var/lib/dpkg/status"
touch "$tree/usr/bin/apt-get"; chmod 755 "$tree/usr/bin/apt-get"
warn(){ printf '%s\n' "$*" >>"$LOGFILE"; }
reject(){ if "$@"; then echo "unexpected success: $*"; exit 1; fi; }
rootfs_identity_check "$tree" ubuntu resolute
reject rootfs_identity_check "$tree" ubuntu noble
reject rootfs_identity_check "$tree" debian trixie
rootfs_verify_tree_arch(){ :; }
needs_qemu(){ return 0; }
setup_qemu_chroot(){ return 1; }
reject rootfs_guest_probe "$tree" ubuntu arm64 resolute
rootfs_detect_pm(){ echo apt; }
rootfs_active_apt_sources(){ :; }
systui_apt_has_bundle(){ :; }
rootfs_exec_raw(){ case $3 in --audit) printf '%s' "$audit_text" ;; check) return "$check_rc" ;; esac; }
audit_text=unconfigured; check_rc=0
reject rootfs_validate_integrity "$tree"
audit_text=''; check_rc=1
reject rootfs_validate_integrity "$tree"
check_rc=0
rootfs_validate_integrity "$tree"
touch "$tree/tmp/systui-ca-leftover.crt"
reject rootfs_validate_integrity "$tree"
rootfs_set_build_stage(){ echo "$2" > "$tmp/phase"; }
rootfs_guest_probe(){ :; }
rootfs_prepare_ubuntu_apt(){ return 1; }
reject rootfs_deb_finish "$tree" ubuntu resolute arm64 https://example.invalid nano
[[ $(cat "$tmp/phase") == sources-failed ]]
echo 'PASS: release, QEMU failure, dpkg output, dependency check, trust cleanup and source failures'
