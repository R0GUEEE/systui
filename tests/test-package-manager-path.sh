#!/usr/bin/env bash
# Package-manager PATH integration: every manager installer must mirror newly
# installed binaries into /usr/local/bin, and the helper must do so without
# shadowing system commands or clobbering foreign files.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HELPER="$ROOT/share/systui-pm-path.sh"
AUTO="$ROOT/src/features/121-package-manager-auto-install.sh"

pass=0
fail=0
check() {
    local desc="$1"; shift
    if "$@"; then printf 'ok: %s\n' "$desc"; pass=$((pass + 1)); else printf 'not ok: %s\n' "$desc" >&2; fail=$((fail + 1)); fi
}
contains() { grep -Fq -- "$2" "$1"; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
home="$tmp/home"
lbin="$tmp/lbin"
lsbin="$tmp/lsbin"
profile="$tmp/profile.d/systui-pm-path.sh"
conf="$tmp/pm-path.conf"
cargo="$home/.cargo/bin"
local="$home/.local/bin"
gobin="$tmp/go/bin"
keg="$tmp/brew/opt/openjdk/bin"
kegsbin="$tmp/brew/opt/openjdk/sbin"
system="$tmp/system"
mkdir -p "$cargo" "$local" "$gobin" "$keg" "$kegsbin" "$system" "$lbin" "$lsbin"

mkbin() { printf '#!/bin/sh\nexit 0\n' > "$1"; chmod 0755 "$1"; }
mkbin "$cargo/cargo-tool"
mkbin "$cargo/sh"
mkbin "$local/pipx-tool"
mkbin "$gobin/go-tool"
mkbin "$keg/keg-java"
mkbin "$kegsbin/keg-jshell"
mkbin "$system/sort"
ln -s /bin/true "$lbin/foreign-tool"
printf 'foreign\n' > "$lbin/keep-me"

BASE_EXTRA="$gobin:$keg:$kegsbin:$system"
run_helper() {
    HOME="$home" \
    SYSTUI_PM_PATH_HOME="$home" \
    SYSTUI_PM_PATH_LINK_DIR="$lbin" \
    SYSTUI_PM_PATH_SBIN_DIR="$lsbin" \
    SYSTUI_PM_PATH_PROFILE="$profile" \
    SYSTUI_PM_PATH_CONF="$conf" \
    SYSTUI_PM_PATH_HOOKS=0 \
    SYSTUI_PM_PATH_EXTRA_DIRS="${EXTRA_OVERRIDE:-$BASE_EXTRA}" \
        bash "$HELPER" "$@"
}

# --- wiring ------------------------------------------------------------------
check "PATH helper exists" test -x "$HELPER"
check "installer ships the PATH helper" contains "$ROOT/install.sh" 'share/systui-pm-path.sh'
check "auto installer wires PATH sync" contains "$AUTO" 'sysconfig_pm_auto_path_sync()'
check "PATH sync refreshes after custom installs" contains "$AUTO" 'sysconfig_pm_auto_install()'
check "PATH sync runs after bulk installs" contains "$AUTO" 'sysconfig_pm_auto_path_sync'
check "PATH sync passes bash syntax" bash -n "$AUTO"
check "PATH helper passes bash syntax" bash -n "$HELPER"

# --- behaviour ---------------------------------------------------------------
PATH="$system:$PATH" run_helper --quiet >/dev/null

check "cargo binary is mirrored" test -L "$lbin/cargo-tool"
check "cargo mirror points at the source" test "$(readlink "$lbin/cargo-tool")" = "$cargo/cargo-tool"
check "pipx binary is mirrored" test -L "$lbin/pipx-tool"
check "extra manager dir binary is mirrored" test -L "$lbin/go-tool"
check "keg-only binary is mirrored" test -L "$lbin/keg-java"
check "keg-only sbin binary goes to sbin mirror" test -L "$lsbin/keg-jshell"
check "protected shell name is never mirrored" test ! -e "$lbin/sh"
check "system command keeps priority" test ! -e "$lbin/sort"
check "foreign file in mirror dir is untouched" test "$(cat "$lbin/keep-me")" = foreign
check "foreign symlink in mirror dir is untouched" test -L "$lbin/foreign-tool"

check "profile file is written" test -f "$profile"
profile_text=$(cat "$profile")
check "profile guards against double sourcing" contains "$profile" 'SYSTUI_PM_PATH_ENV'
check "profile adds cargo bin" bash -c 'printf %s "$1" | grep -Fq "$home/.cargo/bin"' _ "$profile_text"
check "profile adds local bin" bash -c 'printf %s "$1" | grep -Fq "$home/.local/bin"' _ "$profile_text"
check "profile adds extra manager dir" bash -c 'printf %s "$1" | grep -Fq "$tmp/go/bin"' _ "$profile_text"
check "profile adds brew keg-only dir" bash -c 'printf %s "$1" | grep -Fq "$tmp/brew/opt/openjdk/bin"' _ "$profile_text"

# Sourcing the profile must add each managed dir exactly once.
out=$(PATH="/usr/bin:/bin" HOME="$home" bash -c '
    . "$1"
    . "$1"
    printf "%s\n" "$PATH"
' _ "$profile")
check "sourcing profile adds manager dirs" bash -c 'printf %s "$1" | grep -Fq "$2/.cargo/bin"' _ "$out" "$home"
check "sourcing profile is idempotent" bash -c '
    n=$(printf %s "$1" | tr ":" "\n" | grep -Fxc "$2/.cargo/bin")
    [ "$n" = 1 ]' _ "$out" "$home"

# --- policy ------------------------------------------------------------------
PATH="$system:$PATH" run_helper --prefer-manager >/dev/null
check "--prefer-manager persists the policy" grep -qx 'PREFER_MANAGER=1' "$conf"
check "--prefer-manager mirrors the system name" test -L "$lbin/sort"
check "protected names survive --prefer-manager" test ! -e "$lbin/sh"

PATH="$system:$PATH" run_helper --prefer-system >/dev/null
check "--prefer-system persists the policy" grep -qx 'PREFER_MANAGER=0' "$conf"
check "--prefer-system removes the shadowing mirror" test ! -e "$lbin/sort" -a ! -L "$lbin/sort"
check "other mirrors survive policy change" test -L "$lbin/cargo-tool"

status_out=$(PATH="$system:$PATH" run_helper --status)
check "status reports the policy" bash -c 'printf %s "$1" | grep -q "system commands keep priority"' _ "$status_out"
check "status reports owned mirrors" bash -c 'printf %s "$1" | grep -Fq "cargo-tool"' _ "$status_out"

# --- refresh and uninstall ---------------------------------------------------
rm -f "$local/pipx-tool"
PATH="$system:$PATH" run_helper --quiet >/dev/null
check "uninstalled binary loses its mirror" test ! -e "$lbin/pipx-tool" -a ! -L "$lbin/pipx-tool"
check "surviving binary keeps its mirror" test -L "$lbin/cargo-tool"

# A newly installed manager directory is picked up by the next refresh.
mkdir -p "$tmp/newpm/bin"
mkbin "$tmp/newpm/bin/newpm"
EXTRA_OVERRIDE="$BASE_EXTRA:$tmp/newpm/bin" PATH="$system:$PATH" run_helper --quiet >/dev/null
check "new manager binary is picked up" test -L "$lbin/newpm"

PATH="$system:$PATH" run_helper --remove >/dev/null
check "remove deletes owned mirrors" test ! -L "$lbin/cargo-tool" -a ! -L "$lbin/newpm"
check "remove keeps foreign files" test "$(cat "$lbin/keep-me")" = foreign
check "remove keeps foreign symlinks" test -L "$lbin/foreign-tool"
check "remove deletes the profile" test ! -e "$profile"

# --- auto installer integration ----------------------------------------------
probe="$tmp/probe.sh"
cat > "$probe" <<PROBE
set -e
SYSTUI_LIBDIR='$ROOT'
SYSTUI_TMP='$tmp'
record='$tmp/auto-calls'
: > "\$record"
SYSTUI_PM_PATH_LINK_DIR='$lbin'
SYSTUI_PM_PATH_SBIN_DIR='$lsbin'
SYSTUI_PM_PATH_PROFILE='$profile'
SYSTUI_PM_PATH_CONF='$conf'
SYSTUI_PM_PATH_HOOKS=0
SYSTUI_PM_PATH_HOME='$home'
SYSTUI_PM_PATH_EXTRA_DIRS='$BASE_EXTRA'
log() { printf 'log %s\n' "\$*" >> "\$record"; }
run_cmd() { local d="\$1"; shift; printf 'run %s :: %s\n' "\$d" "\$*" >> "\$record"; return 0; }
pm_install() { printf 'pm_install %s\n' "\$*" >> "\$record"; return 0; }
tui_menu() { return 1; }
tui_check() { return 1; }
. '$AUTO'
PROBE

check "auto install triggers a PATH refresh" bash -c '
    . "$1"
    : > "$SYSTUI_TMP/auto-calls"
    sysconfig_pm_auto_present() { return 1; }
    sysconfig_pm_auto_install pip >/dev/null 2>&1 || true
    grep -q "Refresh system PATH for package managers" "$SYSTUI_TMP/auto-calls"
' _ "$probe"

check "custom command install triggers a PATH refresh" bash -c '
    . "$1"
    : > "$SYSTUI_TMP/auto-calls"
    SYSTUI_PM_AUTO_MYTOOL="true"
    sysconfig_pm_auto_install mytool >/dev/null 2>&1 || true
    grep -q "Refresh system PATH for package managers" "$SYSTUI_TMP/auto-calls"
' _ "$probe"

check "already-present manager does not trigger work" bash -c '
    . "$1"
    : > "$SYSTUI_TMP/auto-calls"
    sysconfig_pm_auto_present() { return 0; }
    sysconfig_pm_auto_install cargo >/dev/null 2>&1
    [ ! -s "$SYSTUI_TMP/auto-calls" ]
' _ "$probe"

printf '\nPackage manager PATH integration: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
