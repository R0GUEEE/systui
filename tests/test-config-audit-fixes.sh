#!/usr/bin/env bash
# Regressions for the configuration-tool audit, run through the production loader.
# shellcheck disable=SC2034
set -uo pipefail
ROOT=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export SYSTUI_LIBDIR=$ROOT SYSTUI_TMP_ROOT=$tmp SYSTUI_LOGFILE=$tmp/log
export SYSTUI_CONFIG_DIR=$tmp/cfg SYSTUI_STATE_DIR=$tmp/state
export SYSTUI_BT_CONF=$tmp/bt.conf SYSTUI_BT_PROFILE=$tmp/bt.sh
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
# shellcheck disable=SC1090
for c in config platform tui-widgets alias loader; do
    [ -f "$ROOT/src/core/$c.sh" ] && . "$ROOT/src/core/$c.sh"
done
systui_load_features >/dev/null 2>&1
set +e
tui_msg() { :; }

systui_bsc_set variant minbase || fail 'bootstrap write'
systui_bsc_set mirror $'https://a\nautomatic=1' && fail 'multiline bootstrap value accepted'
[ "$(systui_bsc_get automatic 0)" = 0 ] || fail 'injected bootstrap key'
systui_bt_config_set MAKEFLAGS $'-j2\nBT_JOBS=99' && fail 'multiline build value accepted'
echo 'ok: multiline values rejected'

[ "$(sysconfig_ip_family 10.0.0.1)" = 4 ] || fail 'IPv4'
[ "$(sysconfig_cidr_family 2001:db8::2/64)" = 6 ] || fail 'IPv6 CIDR'
sysconfig_ip_family 999.999.999.999 >/dev/null && fail 'bad address accepted'
sysconfig_ip_family example.com >/dev/null && fail 'hostname accepted'
: > "$tmp/real"; ln -s "$tmp/real" "$tmp/link"
echo 'nameserver 1.1.1.1' | sysconfig_network_write "$tmp/link" || fail 'resolver write'
[ -L "$tmp/link" ] && grep -q 1.1.1.1 "$tmp/real" || fail 'symlink replaced'
echo 'ok: numeric addresses and resolver writes'

printf '# defs\n' > "$tmp/login.defs"
sysconfig_login_defs_set "$tmp/login.defs" UMASK 077 || fail 'append'
sysconfig_login_defs_set "$tmp/login.defs" UMASK 027 || fail 'replace'
[ "$(awk '$1=="UMASK"{print $2}' "$tmp/login.defs")" = 027 ] || fail 'UMASK value'
echo 'ok: missing login.defs keys are added'

conf=$(script_provision_config_file)
mkdir -p "${conf%/*}"; printf 'CUSTOM=keep\nSCRIPT_PROV_SKIP_SERVICES=evil\n' > "$conf"
script_provision_load
[ "$SCRIPT_PROV_SKIP_SERVICES" = 0 ] || fail 'invalid service flag loaded'
SCRIPT_PROV_EXTRA_PKGS='vim git'
script_provision_save || fail 'provision save'
grep -qx 'CUSTOM=keep' "$conf" || fail 'unknown setting lost'
grep -qx 'SCRIPT_PROV_EXTRA_PKGS=vim git' "$conf" || fail 'extension setting lost'
cp "$conf" "$tmp/before"
mv() { return 1; }
script_provision_save && fail 'failed rename reported success'
unset -f mv
cmp -s "$conf" "$tmp/before" || fail 'old file damaged'
echo 'ok: provision save is atomic'

pm_remove() { printf '%s\n' "$#" > "$tmp/argc"; }
PM=apt systui_bt_remove_one autotools
[ "$(cat "$tmp/argc")" = 3 ] || fail 'packages passed as one argument'
echo 'ok: multi-package removal'

# The package installer must remember what it mounted, even after a nested run.
rootfs_wb_mount_count() { echo 0; }
rootfs_mount_chroot_fs() { ROOTFS_ACTIVE_MOUNTS="$1/proc "; ROOTFS_DNS_BACKUP=$tmp/dns; }
rootfs_unmount_chroot_fs() { printf '%s|%s' "$2" "$ROOTFS_DNS_BACKUP" > "$tmp/released"; }
_systui_pkg_mounts_acquire /t
acq=$_SYSTUI_PKG_ACQUIRED list=$_SYSTUI_PKG_MOUNTS dns=$_SYSTUI_PKG_DNS
ROOTFS_ACTIVE_MOUNTS='' ROOTFS_DNS_BACKUP=''
_systui_pkg_mounts_release /t "$acq" "$list" "$dns"
[ "$(cat "$tmp/released")" = "/t/proc |$tmp/dns" ] || fail 'installer mounts not released'
echo 'ok: package installer releases its mounts'
