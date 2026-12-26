#!/usr/bin/env bash
# Load every override before replacing only the external build operations.
set -euo pipefail
repo=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export SYSTUI_LIBDIR=$repo SYSTUI_TMP_ROOT=$tmp SYSTUI_LOGFILE=$tmp/build.log
for core in config tui-widgets common loader; do
    # shellcheck source=/dev/null
    . "$repo/src/core/$core.sh"
done
systui_load_features
for fn in rootfs_verify_tree_arch rootfs_build_and_finish rootfs_fetch_file rootfs_deb_default_mirror; do
    declare -F "$fn" >/dev/null
done
[[ $(rootfs_deb_default_mirror ubuntu arm64) == https://ports.ubuntu.com/ubuntu-ports ]]
[[ $(rootfs_deb_default_mirror ubuntu amd64) == https://archive.ubuntu.com/ubuntu ]]
for key in "${!ROOTFS_ARCHES[@]}"; do
    for cpu in ${ROOTFS_ARCHES[$key]}; do
        supported=no
        for suite in ${ROOTFS_RELEASES[$key]}; do
            if rootfs_release_compatible "$key" "$cpu" "$suite"; then supported=yes; break; fi
        done
        [[ $supported == yes ]] || { echo "No releases: $key/$cpu"; exit 1; }
    done
done
if rootfs_release_compatible debian riscv64 bookworm || rootfs_release_compatible ubuntu i386 resolute; then exit 1; fi
for init in runit openrc sysvinit custom; do
    packages=$(SYSTUI_ROOTFS_AUTOMATIC_BUILD=1 rootfs_package_catalog ubuntu nano "$init")
    [[ " $packages " != *' systemd '* ]]
done
[[ $(SYSTUI_ROOTFS_AUTOMATIC_BUILD=1 rootfs_package_catalog ubuntu nano systemd) == *systemd-sysv* ]]
mkdir -p "$tmp/tree/etc/apt/sources.list.d"
sources=$tmp/tree/etc/apt/sources.list.d/ubuntu.sources
printf 'Types: deb\nURIs: https://example.invalid\nSuites: resolute\nEnabled: no\n' > "$sources"
if rootfs_active_apt_sources "$tmp/tree"; then exit 1; fi
printf '\nTypes: deb\nURIs: https://example.invalid\nSuites: resolute\n' >> "$sources"
rootfs_active_apt_sources "$tmp/tree"
# Simulate a transient postconfig failure, then a bad target architecture.
bootstrap_count=0
post_count=0
validated=0
rootfs_set_build_stage() { printf '%s\n' "$2" >> "$tmp/stages"; }
rootfs_check_host_deps() { :; }
build_debfamily() { bootstrap_count=$((bootstrap_count+1)); }
rootfs_postconfig() { post_count=$((post_count+1)); (( post_count > 1 )); }
rootfs_init_prepare() { :; }
rootfs_init_finalize() { :; }
rootfs_verify_tree_arch() { validated=$((validated+1)); (( validated > 1 )); }
rootfs_guest_probe() { :; } # Synthetic fixture, no guest ELF
rootfs_validate_integrity() { :; }
tui_msg() { :; }
tui_menu() { printf 'retry\n'; }
warn() { :; }
rootfs_build_recovery "$tmp/tree" ubuntu resolute arm64 aarch64 aarch64 aarch64 https://example.invalid nano 0 debootstrap systemd minimal test '' '' '' no '' UTC C.UTF-8 bash nano 22 none
[[ $bootstrap_count == 1 && $post_count == 2 && $validated == 2 ]]
[[ $(tail -1 "$tmp/stages") == complete ]]
echo 'PASS: loaded registry, release filters, init policy, deb822, stage recovery'
