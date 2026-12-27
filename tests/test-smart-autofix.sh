#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

export SYSTUI_CONFIG_DIR="$tmp/etc"
export SYSTUI_TMP_ROOT="$tmp"
export SYSTUI_TMP="$tmp/work"
mkdir -p "$SYSTUI_TMP" "$SYSTUI_CONFIG_DIR"
export SYSTUI_LOGFILE="$tmp/systui.log"
LOGFILE="$SYSTUI_LOGFILE"
: > "$LOGFILE"
export SYSTUI_SMART_NOTIFY=0
export SYSTUI_SMART_LOG=0

log() { :; }
warn() { :; }
tui_msg() { :; }
tui_yesno() { return 0; }
set_config() { printf '%s=%s\n' "$1" "$2" > "$SYSTUI_CONFIG_DIR/config"; }

CALLS=0
FIXES=0
FAIL_UNTIL=1
FAIL_OUTPUT='E: Could not get lock /var/lib/dpkg/lock-frontend'

# Base runner: logs each attempt and returns a simulated failure until
# FAIL_UNTIL attempts have elapsed.
run_cmd() {
    local desc="$1"; shift
    CALLS=$((CALLS + 1))
    if [ "$CALLS" -le "$FAIL_UNTIL" ]; then
        printf '%s\n' "$FAIL_OUTPUT" >> "$LOGFILE"
        return 2
    fi
    printf 'ok: %s\n' "$desc" >> "$LOGFILE"
    return 0
}

# shellcheck source=/dev/null
. "$ROOT/src/features/137-smart-autofix.sh"

check() { # <name> <condition...>
    local name="$1"; shift
    if "$@"; then
        printf 'ok - %s\n' "$name"
    else
        printf 'FAIL - %s\n' "$name" >&2
        exit 1
    fi
}

check 'final run_cmd is wrapped without recursion' bash -c '
    declare -F _systui_base_run_cmd_smart_autofix >/dev/null
    declare -f run_cmd | grep -Fq "_systui_base_run_cmd_smart_autofix"
    ! env | grep -q "^BASH_FUNC_"
'

check 'classifier maps failures to rules' bash -c '
    . "$1"
    expect() {
        got=$(systui_smart_classify "$1" "$2" "$3")
        [ "$got" = "$4" ] || { printf "classify rc=%s text=%s -> %s (want %s)\n" "$1" "$3" "$got" "$4" >&2; return 1; }
    }
    expect 124 "install" "" timeout
    expect 2 "cleanup" "No space left on device" disk
    expect 2 "install" "E: Could not get lock /var/lib/dpkg/lock-frontend" lock
    expect 2 "install" "dpkg: error processing package foo" dpkg
    expect 2 "install" "unmet dependencies" broken_pkg
    expect 2 "install" "E: Unable to locate package foo" index
    expect 127 "install" "bash: foo: command not found" missing_cmd
    expect 2 "download" "curl: (6) Could not resolve host" network
    expect 126 "run" "chmod: permission denied" perms
    expect 2 "service" "Job for sshd.service failed" service
    expect 2 "task" "unexpected status" transient
' _ "$ROOT/src/features/137-smart-autofix.sh"

# Replace the real lock fix with a counter so tests never touch host locks.
systui_smart_fix_lock() { FIXES=$((FIXES + 1)); return 0; }

reset_state() {
    CALLS=0; FIXES=0; FAIL_UNTIL=1
    FAIL_OUTPUT='E: Could not get lock /var/lib/dpkg/lock-frontend'
    : > "$LOGFILE"
    rm -f "$SYSTUI_CONFIG_DIR/config"
}

reset_state
rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'auto mode applies a fix and retries to success' bash -c '[ "$1" = 0 ] && [ "$2" = 1 ] && [ "$3" = 2 ]' _ "$rc" "$FIXES" "$CALLS"
check 'successful fix is recorded in history' bash -c 'grep -Fq "|Install package|lock|fixed|" "$1"' _ "$SYSTUI_CONFIG_DIR/smart-fix.log"

reset_state
SYSTUI_SMART_RULES=index rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'disabled rule blocks the fix' bash -c '[ "$1" = 2 ] && [ "$2" = 0 ] && [ "$3" = 1 ]' _ "$rc" "$FIXES" "$CALLS"
unset SYSTUI_SMART_RULES

reset_state
SYSTUI_SMART_MODE=off rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'off mode leaves the command untouched' bash -c '[ "$1" = 2 ] && [ "$2" = 1 ]' _ "$rc" "$CALLS"
unset SYSTUI_SMART_MODE

reset_state
set_config smart_tool.install-package off
rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'per-tool override disables auto-fix for that tool only' bash -c '[ "$1" = 2 ] && [ "$2" = 1 ]' _ "$rc" "$CALLS"

reset_state
set_config smart_tool.install-package auto
SYSTUI_SMART_SCOPE=rootfs rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'scope filtering blocks out-of-scope tools' bash -c '[ "$1" = 2 ] && [ "$2" = 0 ]' _ "$rc" "$FIXES"
unset SYSTUI_SMART_SCOPE

reset_state
SYSTUI_SMART_MODE=ask
tui_yesno() { return 1; }
rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'ask mode respects decline' bash -c '[ "$1" = 2 ] && [ "$2" = 0 ] && [ "$3" = 1 ]' _ "$rc" "$FIXES" "$CALLS"
tui_yesno() { return 0; }
unset SYSTUI_SMART_MODE

reset_state
systui_smart_fix_lock() { FIXES=$((FIXES + 1)); return 1; }
rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'failed fix preserves the original status without looping' bash -c '[ "$1" = 2 ] && [ "$2" = 1 ] && [ "$3" = 1 ]' _ "$rc" "$FIXES" "$CALLS"

reset_state
SYSTUI_SMART_INTERNAL=1 rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'internal execution never re-enters the fix layer' bash -c '[ "$1" = 2 ] && [ "$2" = 0 ] && [ "$3" = 1 ]' _ "$rc" "$FIXES" "$CALLS"
unset SYSTUI_SMART_INTERNAL

check 'numeric settings clamp to safe bounds' bash -c '
    . "$1"
    [ "$(systui_smart_whole_number 99 0 5 2)" = 5 ]
    [ "$(systui_smart_whole_number abc 0 5 2)" = 2 ]
    [ "$(systui_smart_whole_number 0 60 7200 2700)" = 60 ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'manifest, launcher and syntax are wired' bash -c '
    grep -Fxq "137-smart-autofix.sh" "$1/src/features/.load-order"
    bash -n "$1/src/features/137-smart-autofix.sh"
    bash -n "$1/src/core/tui-widgets.sh"
    bash -n "$1/src/features/062-sysconfig-install-execution-guard.sh"
    grep -Fq "tui_call_menu menu_smart_tools" "$1/install.sh"
' _ "$ROOT"

printf 'smart adjustable tools: all checks passed\n'
