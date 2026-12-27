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

# Exercise failed saves without touching the running machine.
(
    export SYSTUI_DESKTOP_ROOT="$tmp/desktop-fixture"
    PM=apt
    pref="$SYSTUI_DESKTOP_ROOT/etc/systui/desktop.conf"
    drop="$SYSTUI_DESKTOP_ROOT/etc/lightdm/lightdm.conf.d/99-systui.conf"
    mkdir -p "$pref" "${drop%/*}"
    printf 'keep old LightDM setting\n' > "$drop"
    tui_msg() { printf '%s\n' "$1" > "$tmp/desktop-message"; }
    systui_desktop_dm() { printf 'lightdm\n'; }
    systui_desktop_configure_session xfce && fail 'desktop directory accepted as a config file'
    [ "$(cat "$tmp/desktop-message")" = 'Save failed' ] || fail 'desktop showed success on failure'
    [ "$(cat "$drop")" = 'keep old LightDM setting' ] || fail 'desktop failure changed LightDM'
    rmdir "$pref"; printf 'old desktop\n' > "$pref"
    systui_desktop_write_dropin() { return 1; }
    systui_desktop_configure_session xfce && fail 'failed LightDM save reported success'
    [ "$(cat "$pref")" = 'old desktop' ] || fail 'desktop preference not restored'
) || fail 'desktop failure tests'
echo 'ok: failed desktop and LightDM saves preserve previous settings'

(
    PM=apt
    pm_install() { return 0; }
    tui_msg() { printf '%s\n' "$1" > "$tmp/preset-message"; }
    systui_bt_config_set() { return 1; }
    systui_bt_preset_install c-cpp all && fail 'preset swallowed failed default save'
    [ "$(cat "$tmp/preset-message")" = 'Preset partially applied' ] || fail 'preset did not report partial save'
    tui_yesno() { return 1; }
    systui_bt_preset_install ios all || fail 'declined optional xcross treated as failure'
    tui_yesno() { return 0; }
    systui_bt_install_one() { return 1; }
    systui_bt_preset_install ios all && fail 'preset swallowed failed xcross install'
    :
) || fail 'preset failure tests'
echo 'ok: presets report partial failure and accept optional cancellation'

fixture="$tmp/static"
sysconfig_static_save "$fixture" ifupdown eth0 2001:db8::2/64 '' inet6 || fail 'static IPv6 save'
grep -qx 'iface eth0 inet6 static' "$fixture/network/interfaces.d/systui-eth0" || fail 'IPv6 stanza missing'
sysconfig_static_save "$fixture" networkd eth1 192.0.2.2/24 192.0.2.1 inet || fail 'networkd save'
grep -qx 'Gateway=192.0.2.1' "$fixture/systemd/network/90-systui-eth1.network" || fail 'networkd gateway missing'
mkdir "$fixture/systemd/network/90-systui-eth2.network"
sysconfig_static_save "$fixture" networkd eth2 192.0.2.2/24 '' inet && fail 'networkd accepted directory as file'
: > "$tmp/blocked"
sysconfig_static_save "$tmp/blocked" ifupdown eth0 192.0.2.2/24 '' inet && fail 'static accepted failed directory creation'
echo 'ok: static IP writes use explicit backend and report failed saves'

(
    mkdir "$tmp/basics"
    # Run the actual handlers with only their file paths redirected to fixtures.
    body=$(declare -f sysconfig_set_hostname)
    body=${body//\/etc\/hostname/$tmp\/basics\/hostname}
    body=${body//\/etc\/hosts/$tmp\/basics\/hosts}
    eval "$body"
    sysconfig_systemd_usable() { return 1; }
    tui_input() { printf 'fixture-host\n'; }
    tui_msg() { printf '%s\n' "$1" > "$tmp/basics-message"; }
    hostname() { if [ "$#" = 0 ]; then printf 'original\n'; else return 1; fi; }
    sysconfig_set_hostname && fail 'hostname that did not apply reported success'
    [ "$(cat "$tmp/basics-message")" = 'Hostname saved, not applied' ] || fail 'wrong hostname failure feedback'
    [ "$(cat "$tmp/basics/hostname")" = 'fixture-host' ] || fail 'persistent hostname not saved'
    body=$(declare -f sysconfig_set_timezone)
    body=${body//\/etc\/localtime/$tmp\/basics\/localtime}
    body=${body//\/etc\/timezone/$tmp\/basics\/timezone}
    body=${body//\/usr\/share\/zoneinfo/$tmp\/basics\/zoneinfo}
    eval "$body"
    mkdir -p "$tmp/basics/localtime" "$tmp/basics/zoneinfo"
    : > "$tmp/basics/zoneinfo/UTC"
    tui_input() { printf 'UTC\n'; }
    sysconfig_set_timezone && fail 'failed timezone change reported success'
    [ "$(cat "$tmp/basics-message")" = 'Timezone change failed' ] || fail 'wrong timezone failure feedback'
) || fail 'System Basics failure tests'
echo 'ok: hostname and timezone distinguish saved from applied'
