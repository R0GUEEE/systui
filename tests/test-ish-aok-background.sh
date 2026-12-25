#!/usr/bin/env bash
# iSH-AOK background services: the method config, the per-init service wiring,
# the keepalive worker (location and silent audio) and the menu.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MODULE="$ROOT/src/features/135-ish-aok-background.sh"
MANIFEST="$ROOT/src/features/.load-order"

bash -n "$MODULE"
grep -Fxq '135-ish-aok-background.sh' "$MANIFEST" || { echo 'FAIL: module missing from .load-order' >&2; exit 1; }
grep -Fq 'menu_ish_aok_background' "$ROOT/src/features/131-ish-aok-tools.sh" ||
    { echo 'FAIL: iSH-AOK Tools has no Background services entry' >&2; exit 1; }

tmp=$(mktemp -d)
worker_pids=()
cleanup() {
    local pid
    for pid in ${worker_pids[@]+"${worker_pids[@]}"}; do
        kill "$pid" 2>/dev/null || true
    done
    rm -rf "$tmp"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$*"; }
fresh_root() { # wipe the installed tree and restore a location-method config
    rm -rf "$tmp/root"
    mkdir -p "$tmp/root"
    systui_aok_bg_set MODE location
    systui_aok_bg_set AUTOSTART off
}

# --- test doubles ------------------------------------------------------------
tui_text() { :; }
tui_msg() { :; }
tui_yesno() { return 0; }
tui_menu() { return 1; }
tui_hint_line() { :; }

export CALLS="$tmp/calls"
: > "$CALLS"
mkdir -p "$tmp/bin"
for stub in rc-update rc-service systemctl; do
    cat > "$tmp/bin/$stub" <<'STUB'
#!/bin/sh
printf '%s %s\n' "${0##*/}" "$*" >> "$CALLS"
exit 0
STUB
    chmod 0755 "$tmp/bin/$stub"
done
PATH="$tmp/bin:$PATH"
export PATH

export SYSTUI_AOK_BG_ROOT="$tmp/root"
export SYSTUI_AOK_BG_CONF="$tmp/root/etc/systui/ish-aok-background.conf"
export SYSTUI_AOK_BG_RUN_DIR="$tmp/root/run"
export SYSTUI_AOK_BG_LOCATION_DEV="$tmp/dev/location"
export SYSTUI_AOK_BG_AUDIO_DEV="$tmp/dev/dsp"
mkdir -p "$tmp/root" "$tmp/dev"
: > "$SYSTUI_AOK_BG_LOCATION_DEV"
: > "$SYSTUI_AOK_BG_AUDIO_DEV"

# shellcheck disable=SC1090
. "$MODULE"

# --- configuration -----------------------------------------------------------
[ "$(systui_aok_bg_mode)" = off ] || fail 'default method is not off'
systui_aok_bg_set MODE location
[ "$(systui_aok_bg_mode)" = location ] || fail 'method was not stored'
if systui_aok_bg_set MODE bogus 2>/dev/null; then fail 'invalid method accepted'; fi
[ "$(systui_aok_bg_mode)" = location ] || fail 'invalid method replaced the stored one'
systui_aok_bg_set AUTOSTART on
systui_aok_bg_set MODE audio
[ "$(systui_aok_bg_get AUTOSTART off)" = on ] || fail 'setting one key dropped another'
[ "$(grep -c '^MODE=' "$SYSTUI_AOK_BG_CONF")" -eq 1 ] || fail 'duplicate MODE lines in the config'
ok 'method and autostart config'

# --- enable refuses without a device ----------------------------------------
systui_aok_bg_set MODE location
systui_aok_bg_set AUTOSTART off
(
    export SYSTUI_AOK_BG_PROVIDER=openrc
    export SYSTUI_AOK_BG_LOCATION_DEV="$tmp/dev/missing"
    rc=0
    systui_aok_bg_enable || rc=$?
    [ "$rc" -eq 3 ] || { echo "FAIL: missing device should be status 3, got $rc" >&2; exit 1; }
    [ ! -e "$tmp/root/etc/init.d/systui-aok-keepalive" ] || { echo 'FAIL: service written despite a missing device' >&2; exit 1; }
)
ok 'enable refuses a missing device node'

# --- OpenRC: script, autostart, start, disable -------------------------------
export SYSTUI_AOK_BG_PROVIDER=openrc
systui_aok_bg_enable || fail 'openrc enable failed'
initd=$(systui_aok_bg_initd)
worker=$(systui_aok_bg_worker)
[ -x "$worker" ] || fail 'worker is not installed executable'
[ "$(head -n 1 "$initd")" = '#!/sbin/openrc-run' ] || fail 'openrc init script header'
grep -Fq "command_args=\"$worker\"" "$initd" || fail 'openrc init script does not name the worker'
grep -Fxq 'command_background="yes"' "$initd" || fail 'openrc init script is not a background service'
grep -Fxq "pidfile=\"$(systui_aok_bg_pidfile)\"" "$initd" || fail 'openrc init script pidfile'
grep -Fq 'rc-update add systui-aok-keepalive default' "$CALLS" || fail 'openrc autostart not registered'
grep -Fq 'rc-service systui-aok-keepalive start' "$CALLS" || fail 'openrc start not requested'
[ "$(systui_aok_bg_get AUTOSTART off)" = on ] || fail 'autostart flag not on after enable'
# Changing the method while enabled restarts the worker with the new mode.
: > "$CALLS"
tui_menu() { printf 'audio\n'; }
systui_aok_bg_method_menu
tui_menu() { return 1; }
[ "$(systui_aok_bg_mode)" = audio ] || fail 'method change was not stored'
grep -Fq 'rc-service systui-aok-keepalive stop' "$CALLS" || fail 'method change did not stop the worker'
grep -Fq 'rc-service systui-aok-keepalive start' "$CALLS" || fail 'method change did not restart the worker'
systui_aok_bg_set MODE location
: > "$CALLS"
systui_aok_bg_disable
grep -Fq 'rc-service systui-aok-keepalive stop' "$CALLS" || fail 'openrc stop not requested'
grep -Fq 'rc-update del systui-aok-keepalive default' "$CALLS" || fail 'openrc autostart not removed'
[ ! -e "$initd" ] || fail 'openrc init script left behind after disable'
[ "$(systui_aok_bg_get AUTOSTART off)" = off ] || fail 'autostart flag not off after disable'
ok 'OpenRC service definition, autostart wiring and removal'

# --- systemd: unit file, enable and disable ----------------------------------
fresh_root
: > "$CALLS"
export SYSTUI_AOK_BG_PROVIDER=systemd
systui_aok_bg_enable || fail 'systemd enable failed'
unit=$(systui_aok_bg_unit)
[ -f "$unit" ] || fail 'systemd unit not written'
grep -Fq "ExecStart=/bin/sh $(systui_aok_bg_worker)" "$unit" || fail 'unit ExecStart'
grep -Fq 'Restart=on-failure' "$unit" || fail 'unit Restart policy'
grep -Fq 'WantedBy=multi-user.target' "$unit" || fail 'unit WantedBy'
grep -Fq 'systemctl enable systui-aok-keepalive.service' "$CALLS" || fail 'systemctl enable not called'
grep -Fq 'systemctl start systui-aok-keepalive.service' "$CALLS" || fail 'systemctl start not called'
systui_aok_bg_disable
[ ! -e "$unit" ] || fail 'systemd unit left behind after disable'
grep -Fq 'systemctl disable systui-aok-keepalive.service' "$CALLS" || fail 'systemctl disable not called'
ok 'systemd unit and systemctl wiring'

# --- runit: run file and the service link ------------------------------------
fresh_root
export SYSTUI_AOK_BG_PROVIDER=runit
systui_aok_bg_enable || fail 'runit enable failed'
[ -x "$(systui_aok_bg_runit)" ] || fail 'runit run script not written'
grep -Fq "exec /bin/sh $(systui_aok_bg_worker)" "$(systui_aok_bg_runit)" || fail 'runit run script does not name the worker'
[ -L "$tmp/root/var/service/systui-aok-keepalive" ] || fail 'runit service link missing'
systui_aok_bg_disable
[ ! -e "$tmp/root/var/service/systui-aok-keepalive" ] || fail 'runit service link left behind'
[ ! -e "$(systui_aok_bg_runit)" ] || fail 'runit run script left behind'
ok 'runit service directory and link'

# --- iSH systemd compatibility: init script + /etc/rc.local, real worker -----
fresh_root
printf '37.774900,-122.419400\n' > "$SYSTUI_AOK_BG_LOCATION_DEV"
export SYSTUI_AOK_BG_PROVIDER=ish-systemd-compat
systui_aok_bg_enable || fail 'ish-systemd-compat enable failed'
initd=$(systui_aok_bg_initd)
[ "$(head -n 1 "$initd")" = '#!/bin/sh' ] || fail 'compat init script header'
grep -Fq 'BEGIN INIT INFO' "$initd" || fail 'compat init script lacks the LSB header'
grep -Fq "WORKER='$(systui_aok_bg_worker)'" "$initd" || fail 'compat init script worker path'
rc_local=$(systui_aok_bg_rc_local)
grep -Fq '# systui background services' "$rc_local" || fail 'rc.local hook missing'
[ -x "$rc_local" ] || fail 'rc.local is not executable'
[ -n "$(systui_aok_bg_running_pid)" ] || fail 'compat init script did not start the worker'
sleep 1
[ "$(cat "$(systui_aok_bg_fixfile)" 2>/dev/null || true)" = '37.774900,-122.419400' ] ||
    fail 'worker did not record the location fix'
systui_aok_bg_disable
[ -z "$(systui_aok_bg_running_pid || true)" ] || fail 'worker still running after disable'
grep -Fq '# systui background services' "$rc_local" && fail 'rc.local hook left behind'
[ ! -e "$initd" ] || fail 'compat init script left behind'
ok 'iSH systemd compatibility: init script, rc.local hook, worker lifecycle'

# --- no recognised init: start now, no boot entry -----------------------------
fresh_root
export SYSTUI_AOK_BG_PROVIDER=none
systui_aok_bg_enable || fail 'provider none enable failed'
[ "$(systui_aok_bg_get AUTOSTART off)" = off ] || fail 'autostart claimed without an init system'
[ -n "$(systui_aok_bg_running_pid)" ] || fail 'worker not started directly without an init system'
systui_aok_bg_disable
[ -z "$(systui_aok_bg_running_pid || true)" ] || fail 'direct-started worker survived disable'
ok 'no init system: start now, honest autostart state'

# --- worker: location ---------------------------------------------------------
mkdir -p "$tmp/w1"
printf 'MODE=location\n' > "$tmp/w1/conf"
printf '37.774900,-122.419400\n' > "$tmp/w1/location"
systui_aok_bg_worker_source > "$tmp/w1/worker.sh"
SYSTUI_AOK_BG_CONF="$tmp/w1/conf" SYSTUI_AOK_BG_RUN_DIR="$tmp/w1" \
    SYSTUI_AOK_BG_LOCATION_DEV="$tmp/w1/location" /bin/sh "$tmp/w1/worker.sh" &
wpid=$!
worker_pids+=("$wpid")
i=0
while [ "$i" -lt 20 ] && [ ! -f "$tmp/w1/systui-aok-keepalive.fix" ]; do sleep 0.1; i=$((i + 1)); done
[ -f "$tmp/w1/systui-aok-keepalive.pid" ] || fail 'location worker did not write its pidfile'
[ "$(cat "$tmp/w1/systui-aok-keepalive.fix" 2>/dev/null || true)" = '37.774900,-122.419400' ] ||
    fail 'location worker did not record the fix'
kill -0 "$wpid" 2>/dev/null || fail 'location worker exited while the device exists'
kill -TERM "$wpid"
wait "$wpid" 2>/dev/null || true
[ ! -e "$tmp/w1/systui-aok-keepalive.pid" ] || fail 'location worker left its pidfile after TERM'
ok 'location worker reads the node and records the fix'

# --- worker: silent audio -----------------------------------------------------
mkdir -p "$tmp/w2"
printf 'MODE=audio\n' > "$tmp/w2/conf"
mkfifo "$tmp/w2/dsp"
SYSTUI_AOK_BG_CONF="$tmp/w2/conf" SYSTUI_AOK_BG_RUN_DIR="$tmp/w2" \
    SYSTUI_AOK_BG_AUDIO_DEV="$tmp/w2/dsp" /bin/sh "$tmp/w1/worker.sh" &
wpid=$!
worker_pids+=("$wpid")
dd if="$tmp/w2/dsp" of="$tmp/w2/silence.bin" bs=512 count=1 2>/dev/null ||
    fail 'audio worker never wrote to the device'
[ "$(wc -c < "$tmp/w2/silence.bin")" -eq 512 ] || fail 'audio worker wrote the wrong amount'
[ "$(tr -d '\000' < "$tmp/w2/silence.bin" | wc -c)" -eq 0 ] || fail 'audio stream is not silent'
kill -0 "$wpid" 2>/dev/null || fail 'audio worker exited while the device exists'
kill -TERM "$wpid"
wait "$wpid" 2>/dev/null || true
[ ! -e "$tmp/w2/systui-aok-keepalive.pid" ] || fail 'audio worker left its pidfile after TERM'
ok 'silent audio worker writes zeros and stops cleanly'

# --- stale pidfile naming somebody else's process ----------------------------
fresh_root
mkdir -p "$(systui_aok_bg_rundir)"
sleep 30 &
other=$!
worker_pids+=("$other")
printf '%s\n' "$other" > "$(systui_aok_bg_pidfile)"
systui_aok_bg_running_pid >/dev/null 2>&1 && fail 'unrelated PID reported as the worker'
export SYSTUI_AOK_BG_PROVIDER=none
systui_aok_bg_disable
kill -0 "$other" 2>/dev/null || fail 'disable killed an unrelated process'
kill "$other" 2>/dev/null || true
ok 'stale pidfile cannot kill an unrelated process'

# --- baked paths and boot-hook honesty ---------------------------------------
worker_text=$(SYSTUI_STATE_DIR=/srv/state systui_aok_bg_worker_source)
case "$worker_text" in *"default_conf='$tmp/root/srv/state/ish-aok-background.conf'"*) ;; *) fail 'worker ignores SYSTUI_STATE_DIR' ;; esac
(
    unset SYSTUI_AOK_BG_PROVIDER
    # shellcheck disable=SC2034
    INIT=ish-systemd-compat
    [ "$(systui_aok_bg_provider)" = none ] || { echo 'FAIL: rc.local claimed without the launcher' >&2; exit 1; }
)
ok 'worker paths follow the menu; no boot claim without a launcher'

# --- menu: method choice, status text and dispatch ---------------------------
fresh_root
SYSTUI_AOK_BG_PROVIDER=openrc
systui_aok_bg_set MODE off
systui_aok_bg_set AUTOSTART off
tui_menu() { printf 'audio\n'; }
systui_aok_bg_method_menu
[ "$(systui_aok_bg_mode)" = audio ] || fail 'method menu did not store the choice'

status=$(systui_aok_bg_status_text)
case "$status" in *'Method       : Silent audio'*) ;; *) fail 'status method line' ;; esac
case "$status" in *'Start at boot: off'*) ;; *) fail 'status autostart line' ;; esac
case "$status" in *'Device       : '"$SYSTUI_AOK_BG_AUDIO_DEV"' (present)'*) ;; *) fail 'status device line' ;; esac

menu_step=0
tui_capture_menu() {
    menu_step=$((menu_step + 1))
    printf '%s\n' "$@" > "$tmp/menu-args"
    if [ "$menu_step" -eq 1 ]; then printf -v "$1" '%s' status; else printf -v "$1" '%s' back; fi
}
text_calls=0
tui_text() { text_calls=$((text_calls + 1)); }
menu_ish_aok_background
[ "$text_calls" -eq 1 ] || fail 'status entry did not open the text view'
grep -Fq 'Silent audio' "$tmp/menu-args" || fail 'menu header does not name the method'
for tag in method enable disable status back; do
    grep -Fxq "$tag" "$tmp/menu-args" || fail "menu lacks the $tag entry"
done
ok 'method menu, status text and menu dispatch'

printf 'iSH-AOK background services: all checks passed\n'
