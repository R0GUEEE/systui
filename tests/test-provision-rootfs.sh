#!/usr/bin/env bash
# Ultimate Provision: argument checks, resume mapping, account and service steps.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
P=$ROOT/src/provision/provision-ultimate.sh
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
expect() { # <status> <args...>
    local want=$1 rc=0; shift
    bash "$P" "$@" >"$tmp/out" 2>&1 </dev/null || rc=$?
    [ "$rc" = "$want" ] || { cat "$tmp/out" >&2; fail "expected $want, got $rc: $*"; }
}

expect 0 --help
expect 2
expect 2 plan --target /
expect 2 plan --target relative/path
expect 2 plan --target "$tmp/../x"
expect 2 plan --target "$tmp/new" --package '-evil'
expect 2 plan --target "$tmp/new" --user root
expect 2 plan --target "$tmp/new" --user 'a;b'
expect 2 plan --target "$tmp/new" --admin
expect 2 plan --target "$tmp/new" --user dev --hostname
expect 2 apply --target "$tmp/new"
if [ "$(id -u)" = 0 ]; then expect 2 apply --target "$tmp/new" --user dev --password-stdin --yes; fi
mkdir "$tmp/real"; ln -s real "$tmp/link"
expect 2 plan --target "$tmp/link/guest"
[ ! -e "$tmp/new" ] || fail 'a rejected command created the target'
echo 'ok: invalid requests are refused before any change'

# shellcheck source=/dev/null
. "$P"
step() { provision_resume_step "$1" || echo none; }
[ "$(step packages-failed)" = 5 ] || fail 'package resume'
[ "$(step bootstrap-complete)" = 2 ] || fail 'bootstrap-complete resume'
[ "$(step validation-failed)" = 3 ] || fail 'validation resume'
[ "$(step bootstrap-started)" = none ] || fail 'unfinished bootstrap must not resume'
[ "$(step bootstrap-failed)" = none ] || fail 'failed bootstrap must not resume'
echo 'ok: only a finished bootstrap is resumed'

# Enabling SSH twice must succeed, and a real failure must still be reported.
target=$tmp/guest
systui_rootfs_init_detect() { echo openrc; }
# Runs the shipped guest command with its runlevel path moved into the fixture.
rootfs_exec_raw() { (PATH="$tmp/bin:$PATH" SVC="$tmp/svc" "$2" "$3" "${4//\/etc\/runlevels\/default\/sshd/$tmp/svc}"); }
mkdir -p "$tmp/bin"
cat >"$tmp/bin/rc-update" <<'E'
#!/bin/sh
case "$1" in
    add) if [ -L "$SVC" ] || [ -e "$SVC.broken" ]; then exit 1; fi; ln -s x "$SVC" ;;
esac
E
chmod +x "$tmp/bin/rc-update"
provision_enable_ssh || fail 'first enable'
provision_enable_ssh || fail 'second enable'
rm "$tmp/svc"; : >"$tmp/svc.broken"
if provision_enable_ssh; then fail 'broken enable reported success'; fi
echo 'ok: SSH enable is repeatable and reports failure'

grep -q 'install -m 0755 "$prov_wrapper" "$BIN_DIR/systui-provision"' "$ROOT/install.sh" || fail 'command not installed'
grep -q 'provision-ultimate.sh' "$ROOT/src/features/123-provision-config.sh" || fail 'menu not wired'
grep -q -- '--password-stdin' "$ROOT/src/features/123-provision-config.sh" || fail 'menu password path'
echo 'provision rootfs: all checks passed'
