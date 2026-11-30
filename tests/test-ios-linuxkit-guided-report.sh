#!/usr/bin/env bash
# shellcheck shell=bash
# The guided install used to fail with one anonymous sentence: "Setup stopped
# after a failed step". The operator had a cleared screen, no step name and no
# reason, and had to guess which of source/deps/build/aot/guest broke.
#
# These checks pin the contract of the report that now replaces it:
#   * run_profile names the step that failed and returns that step's status;
#   * the dialog carries the step name, the status, an actionable hint and the
#     tail of the run log;
#   * a step that succeeds is never reported, and steps after a failure do not
#     run (completed work is kept, so the retry resumes);
#   * the log tail is bounded, drops separator noise and tolerates a missing or
#     empty log.
set -eu
cd "$(dirname "$0")/.."
M=src/features/111-ios-linuxkit-autoconfig-aot.sh
bash -n "$M"

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

. "$M"
. src/core/tui-widgets.sh 2>/dev/null || true

LOGFILE="$T/run.log"
: > "$LOGFILE"

# --- stubs: no host probing, no package manager, no dialogs ------------------
log() { printf '[2026-11-29 18:00:00] %s\n' "$*" >> "$LOGFILE"; }
# Only the install dialog is the failure report; the summary/success boxes are
# written elsewhere so "no failure was reported" stays meaningful.
tui_msg() {
    case "$1" in
        "Install iOS-linuxkit") printf '%s\n' "$2" > "$T/dialog" ;;
        *) printf '%s\n' "$2" >> "$T/messages" ;;
    esac
}
tui_yesno() { return 0; }
run_cmd() { printf 'mock: %s\n' "$1"; return "${RUNCMD_RC:-0}"; }
systui_ioskit_profile() { printf '%s\n' "${PROFILE:-runtime}"; }
systui_ioskit_host_arch() { printf 'aarch64\n'; }
systui_ioskit_apply_discovery() { return 0; }
systui_ioskit_aot_root() { printf '%s\n' "$T/aot"; }
systui_ioskit_image_count() { printf '0\n'; }
systui_ioskit_source_update() { return 0; }
systui_ioskit_source_clone() { return 0; }
# Name must match the product: 4b87157 renamed it from
# systui_ioskit_install_dependencies, and a stale call site 127-ed the step.
systui_ioskit_install_deps() { return "${DEPS_RC:-0}"; }
systui_ioskit_run_build() { printf 'Building %s\n' "$1"; return "${BUILD_RC:-0}"; }
systui_ioskit_build_target_for() { printf 'build-arm64-linux\n'; }
systui_ioskit_cache_invalidate() { :; }
ios_aot_defaults() { :; }
ios_aot_save_paths() { return 0; }
# The real ios_aot_build() checks its preconditions before doing anything; the
# guided step's contract is "whatever it returns becomes the reported status".
ios_aot_host() { return 0; }
ios_aot_path() { return 0; }
ios_aot_error() { return 0; }
systui_ioskit_repo_present() { return 0; }
systui_ioskit_gate_available() { return 0; }
# The guided step calls ios_aot_build (from 117-…-aot-utility.sh), not the
# recorder helper, so stand that one in for the whole recorder pipeline.
ios_aot_build() { [ "${1:-}" = recorder ] || return 1; return "${AOT_RC:-0}"; }
systui_ioskit_download_pinned() { return "${GUEST_RC:-0}"; }
IOSKIT_SRC_DIR="$T/source"; mkdir -p "$IOSKIT_SRC_DIR/.git"; : > "$IOSKIT_SRC_DIR/Makefile"
IOSKIT_REPO_URL=u; IOSKIT_BRANCH=main; IOSKIT_IMAGES_DIR="$T/images"
IOSKIT_AUTO_DEPS=1; IOSKIT_AOT_DIR="$T/aot"

# --- 1. build step fails: the dialog names it and keeps the reason ----------
printf '[2026-11-29 18:00:00] RUN: Compile native/AOT recorder :: make -j1\n' >> "$LOGFILE"
printf 'cc: error: expected a register at operand 2\n' >> "$LOGFILE"
BUILD_RC=2 PROFILE=runtime
: > "$T/dialog"
systui_ioskit_run_profile >/dev/null 2>&1 && fail 'a failed build reported success'
rc=0; systui_ioskit_run_profile >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 2 ] || fail "run_profile flattened status 2 to $rc"
d=$(cat "$T/dialog")
case "$d" in *"step: build"*) ;; *) fail "dialog does not name the build step: $d" ;; esac
case "$d" in *"exit 2"*) ;; *) fail 'dialog does not carry the status' ;; esac
case "$d" in *"read the compiler errors"*) ;; *) fail 'dialog has no actionable hint' ;; esac
case "$d" in *"cc: error: expected a register"*) ;; *) fail 'dialog dropped the log tail' ;; esac
case "$d" in *"failed step"*) fail 'the anonymous sentence came back' ;; esac
grep -q "step 'build' failed with status 2" "$LOGFILE" || fail 'failure not logged'

# --- 2. each step gets its own report, and earlier steps still run ----------
# Step stub statuses are shell variables, so each case must clear the ones it
# does not set: a leaked BUILD_RC from case 1 would fail the build step of every
# later case and hide what the case is meant to prove.
reset_rcs() { BUILD_RC=0; DEPS_RC=0; AOT_RC=0; GUEST_RC=0; }
# source failure
systui_ioskit_source_clone() { return 7; }
rm -rf "$IOSKIT_SRC_DIR/.git"
: > "$T/dialog"
rc=0; systui_ioskit_run_profile runtime >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 7 ] || fail "source failure status $rc"
case "$(cat "$T/dialog")" in *"step: source"*) ;; *) fail 'source failure not named' ;; esac
mkdir -p "$IOSKIT_SRC_DIR/.git"
systui_ioskit_source_clone() { return 0; }

# deps failure
reset_rcs
DEPS_RC=3
: > "$T/dialog"
rc=0; systui_ioskit_run_profile runtime >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 3 ] || fail "deps failure status $rc"
case "$(cat "$T/dialog")" in *"step: deps"*) ;; *) fail 'deps failure not named' ;; esac
DEPS_RC=0

# aot failure, and it must not reach guest
reset_rcs
AOT_RC=9
: > "$T/dialog"
rc=0; systui_ioskit_run_profile aot >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 9 ] || fail "aot failure status $rc"
case "$(cat "$T/dialog")" in *"step: aot"*) ;; *) fail 'aot failure not named' ;; esac
case "$(cat "$T/dialog")" in *"step: guest"*) fail 'a later step ran after a failure' ;; esac
AOT_RC=0

# guest failure on the full profile
reset_rcs
GUEST_RC=5
: > "$T/dialog"
rc=0; systui_ioskit_run_profile full >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 5 ] || fail "guest failure status $rc"
case "$(cat "$T/dialog")" in *"step: guest"*) ;; *) fail 'guest failure not named' ;; esac
GUEST_RC=0

# --- 3. a clean run reports nothing and the successful path still works -----
: > "$T/dialog"; : > "$LOGFILE"
systui_ioskit_run_profile runtime >/dev/null 2>&1 || fail 'clean run failed'
[ ! -s "$T/dialog" ] || fail "clean run raised a failure dialog: $(cat "$T/dialog")"

# --- 4. log tail: bounded, no separators, survives a missing log ------------
for i in $(seq 1 200); do printf 'line %s\n' "$i" >> "$LOGFILE"; done
printf '=================================================================\n\n' >> "$LOGFILE"
tail_out=$(systui_ioskit_log_tail 12)
[ "$(printf '%s\n' "$tail_out" | grep -c .)" -le 12 ] || fail 'log tail is unbounded'
case "$tail_out" in *"===="*) fail 'log tail kept a separator line' ;; esac
case "$tail_out" in *"line 200"*) ;; *) fail 'log tail dropped the newest line' ;; esac
case "$tail_out" in *"line 1 "*) fail 'log tail reached the oldest line' ;; esac
out=$(LOGFILE="$T/nope.log" systui_ioskit_log_tail 12) || fail 'missing log is fatal'
[ -z "$out" ] || fail 'missing log produced text'
: > "$T/empty.log"
[ -z "$(LOGFILE="$T/empty.log" systui_ioskit_log_tail 12)" ] || fail 'empty log produced text'

# --- 5. every function the guided flow calls must exist in the real tree ---
# The deps step died with 127 for a rename that left one call site behind, and
# nothing caught it because the dialog only said "a failed step". Load the
# shipped feature tree and confirm each callee the guided flow names is defined.
repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
missing=$(
    cd "$repo_root" || exit 1
    SYSTUI_LIBDIR="$repo_root" exported=1
    export SYSTUI_LIBDIR
    . src/core/config.sh
    . src/core/tui-widgets.sh
    . src/core/common.sh
    . src/core/loader.sh
    systui_load_features >/dev/null 2>&1 || true
    for fn in systui_ioskit_install_deps systui_ioskit_run_build \
              systui_ioskit_source_update systui_ioskit_download_pinned \
              systui_ioskit_aot_root ios_aot_build; do
        declare -F "$fn" >/dev/null || printf '%s ' "$fn"
    done
)
[ -z "$missing" ] || fail "guided flow calls functions with no definition: $missing"
# The renamed dependency installer must not come back as a stale call site.
if grep -q 'systui_ioskit_install_dependencies' "$M"; then
    fail 'stale call to the pre-4b87157 dependency-installer name'
fi

# --- 6. the report never claims work was done that was not -----------------
systui_ioskit_step_advice build | grep -q 'compiler errors' || fail 'build advice changed'
systui_ioskit_report_step_failure build 1 >/dev/null 2>&1 || fail 'report helper returned non-zero'
case "$(cat "$T/dialog")" in *"Completed steps are kept"*) ;; *) fail 'report does not say work is retained' ;; esac

echo 'ios-linuxkit guided failure report: all checks passed'
