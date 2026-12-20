#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
phase="$root/src/features/083-busybox-init-support.sh"
rootfs="$root/src/features/086-busybox-rootfs-init.sh"
manifest="$root/src/features/.load-order"

bash -n "$phase"
bash -n "$rootfs"

grep -q 'SYSTUI_INIT_PROVIDER=busybox' "$phase"
grep -q 'SYSTUI_SERVICE_RUNTIME=busybox' "$phase"
grep -q 'for p in systemd openrc runit sysvinit busybox; do' "$root/src/features/113-services-init-full-configuration.sh"
grep -q "busybox) printf 'BusyBox init" "$root/src/features/113-services-init-full-configuration.sh"
grep -q 'printf.*busybox' "$phase"
grep -q 'provider" = busybox' "$phase"
grep -q 'busybox "BusyBox init"' "$rootfs"
grep -q 'busybox-static' "$rootfs"
grep -q '/etc/inittab' "$rootfs"
grep -q '083-busybox-init-support.sh' "$manifest"
grep -q '086-busybox-rootfs-init.sh' "$manifest"

echo 'BusyBox init support regression checks passed.'
