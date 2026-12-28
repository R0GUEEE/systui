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
export SYSTUI_SMART_BACKOFF=0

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
    expect 2 "install" "E: Unable to locate package foo" repo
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
SYSTUI_SMART_RULES=index SYSTUI_SMART_FULL_RUN=0 rc=0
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
SYSTUI_SMART_MODE=ask SYSTUI_SMART_FULL_RUN=0
tui_yesno() { return 1; }
rc=0
run_cmd "Install package" apt-get install -y curl || rc=$?
check 'ask mode respects decline' bash -c '[ "$1" = 2 ] && [ "$2" = 0 ] && [ "$3" = 1 ]' _ "$rc" "$FIXES" "$CALLS"
tui_yesno() { return 0; }
unset SYSTUI_SMART_MODE

reset_state
SYSTUI_SMART_FULL_RUN=0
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

check 'extended classifiers map transport, git, mirror, archive, devnodes and locale' bash -c '
    . "$1"
    expect() {
        got=$(systui_smart_classify "$2" "tool" "$3")
        [ "$got" = "$4" ] || { printf "classify rc=%s text=%s -> %s (want %s)\n" "$2" "$3" "$got" "$4" >&2; return 1; }
    }
    expect 2 "tls" "curl: (60) SSL certificate problem: unable to get local issuer certificate" tls
    expect 128 "git" "error: RPC failed; curl 56 GnuTLS recv error" git
    expect 2 "mirror" "HTTP 503 Service Unavailable" mirror
    expect 2 "archive" "tar: Unexpected EOF in archive" archive
    expect 1 "devnodes" "mknod: /opt/rootfs/test/dev/null: No such file or directory" devnodes
    expect 2 "locale" "perl: warning: Setting locale failed." locale    [ "$(systui_smart_rule_ids | tr , " " | wc -w)" -eq 17 ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'git fix injects HTTP/1.1 transport flags into retry argv' bash -c '
    . "$1"
    SYSTUI_SMART_RETRY_ARGV=()
    systui_smart_fix_git 128 "Clone repo" "RPC failed" git clone https://example.invalid/repo.git
    [ "${SYSTUI_SMART_RETRY_ARGV[0]}" = git ]
    [ "${SYSTUI_SMART_RETRY_ARGV[1]}" = -c ]
    [ "${SYSTUI_SMART_RETRY_ARGV[2]}" = http.version=HTTP/1.1 ]
    [ "${SYSTUI_SMART_RETRY_ARGV[8]}" = https://example.invalid/repo.git ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'mirror fix rewrites URLs and refuses https downgrade' bash -c '
    . "$1"
    export SYSTUI_SMART_MIRRORS="https://bad.example=https://good.example"
    mapped=$(systui_smart_mirror_url "https://bad.example/file.tar.gz")
    [ "$mapped" = "https://good.example/file.tar.gz" ] || exit 1
    SYSTUI_SMART_RETRY_ARGV=()
    systui_smart_fix_mirror 22 "Download" "HTTP 503" curl -O https://bad.example/file.tar.gz
    [ "${SYSTUI_SMART_RETRY_ARGV[2]}" = "https://good.example/file.tar.gz" ] || exit 1
    unset SYSTUI_SMART_MIRRORS
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'archive fix removes only truncated downloads in safe dirs' bash -c '
    . "$1"
    archive="$SYSTUI_TMP_ROOT/truncated.tar.gz"
    outside="$SYSTUI_CONFIG_DIR/keep.tar.gz"
    : > "$archive"; : > "$outside"
    systui_smart_fix_archive 2 "Fetch" "tar: Unexpected EOF" curl -o "$archive" https://example.invalid/f.tar.gz
    [ ! -e "$archive" ] && [ -f "$outside" ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'devnodes fix creates minimal nodes in a target rootfs' bash -c '
    . "$1"
    target="$SYSTUI_TMP_ROOT/fixture-rootfs"
    mkdir -p "$target"
    systui_smart_fix_devnodes 1 "Bootstrap" "mknod: dev/null" chroot "$target" /bin/sh
    [ -d "$target/dev/pts" ] && [ -e "$target/dev/null" ] && [ -e "$target/dev/urandom" ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'locale fix sets a temporary C locale and restores the environment' bash -c '
    . "$1"
    export LC_ALL=en_US.UTF-8
    systui_smart_fix_locale 2 "Install" "Setting locale failed" true
    systui_smart_env_push
    [ "$LC_ALL" = C ] || exit 1
    systui_smart_env_pop
    [ "$LC_ALL" = en_US.UTF-8 ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'retry argv reaches the underlying runner end to end' bash -c '
    . "$1"
    LOGFILE="$2"; : > "$LOGFILE"
    calls=0
    _systui_base_run_cmd_smart_autofix() {
        local desc="$1"; shift
        calls=$((calls + 1))
        if [ "$calls" -eq 1 ]; then
            printf "error: RPC failed; curl 56 GnuTLS recv error\n" >> "$LOGFILE"
            return 128
        fi
        case " $* " in *" -c http.version=HTTP/1.1 "*) return 0 ;; *) return 2 ;; esac
    }
    run_cmd "Clone repo" git clone https://example.invalid/repo.git
    [ "$?" -eq 0 ] && [ "$calls" -eq 2 ]
' _ "$ROOT/src/features/137-smart-autofix.sh" "$LOGFILE"

check 'description is not duplicated into command argv' bash -c '
    run_cmd() { :; }
    . "$1"
    seen=""
    _systui_base_run_cmd_smart_autofix() { local d="$1"; shift; seen="$*"; return 0; }
    run_cmd "Install package" apt-get install -y curl
    [ "$seen" = "apt-get install -y curl" ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'distro classifiers map signing keys, pm databases and iSH mount failures' bash -c '
    . "$1"
    expect() {
        got=$(systui_smart_classify "$2" "tool" "$3")
        [ "$got" = "$4" ] || { printf "classify rc=%s text=%s -> %s (want %s)\n" "$2" "$3" "$got" "$4" >&2; return 1; }
    }
    expect 100 "update" "W: GPG error: InRelease: The following signatures couldn'\''t be verified because the public key is not available: NO_PUBKEY 1234ABCD" pkgkey
    expect 100 "install" "error: required key FOO missing from keyring" pkgkey
    expect 100 "update" "ERROR: UNTRUSTED signature" pkgkey
    expect 1 "install" "error: could not open package database" pmdb
    expect 1 "install" "rpmdb: Panel switching failed" pmdb
    expect 1 "chroot" "mount: permission denied" ishmount
    expect 1 "chroot" "unshare: operation not permitted" ishmount
    [ "$(systui_smart_rule_ids | tr , " " | wc -w)" -eq 22 ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'pmdb fix picks the right native database repair per package manager' bash -c '
    . "$1"
    calls=""
    systui_smart_run_fix() { calls+="$1|$2|$3"$'\''\n'\''; return 0; }
    PM=apk; systui_smart_fix_pmdb 1 "Install" "world file" true
    grep -Fxq "Repair APK database|apk|fix" <<< "$calls" || exit 1
    calls=""; PM=pacman; systui_smart_fix_pmdb 1 "Install" "database" true
    grep -Fxq "Upgrade Pacman database format|pacman-db-upgrade|" <<< "$calls" || exit 1
    calls=""; PM=dnf; systui_smart_fix_pmdb 1 "Install" "rpmdb" true
    grep -Fxq "Rebuild RPM database|rpm|--rebuilddb" <<< "$calls" || exit 1
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'pkgkey fix restores distro-native trust anchors' bash -c '
    . "$1"
    calls=""
    systui_smart_run_fix() { calls+="$1|$2|$3"$'\''\n'\''; return 0; }
    systui_pm_install_batch() { calls+="install|$*"$'\''\n'\''; return 0; }
    PM=apk; systui_smart_fix_pkgkey 100 "Update" "UNTRUSTED signature" apk update
    grep -Fxq "install|alpine-keys" <<< "$calls" || exit 1
    grep -Fxq "Refresh APK indexes after key repair|apk|update" <<< "$calls" || exit 1
    calls=""; PM=pacman; systui_smart_fix_pkgkey 100 "Update" "missing from keyring" pacman -Syu
    grep -Fxq "Initialize Pacman keyring|pacman-key|--init" <<< "$calls" || exit 1
    grep -Fxq "Populate Pacman keyring|pacman-key|--populate" <<< "$calls" || exit 1
    calls=""; export SYSTUI_SMART_KEY_IMPORT=0; PM=apt
    systui_smart_fix_pkgkey 100 "Update" "NO_PUBKEY 1234ABCD" apt-get update
    grep -Fxq "Refresh APT indexes after key repair|apt-get|update" <<< "$calls" || exit 1
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'ishmount fix only fires on iSH-AOK and rewrites chroot to proot' bash -c '
    . "$1"
    target="$SYSTUI_TMP_ROOT/fixture-rootfs"
    mkdir -p "$target"
    SYSTUI_SMART_RETRY_ARGV=()
    systui_smart_fix_ishmount 1 "Enter rootfs" "mount: permission denied" chroot "$target" /bin/sh
    [ "${#SYSTUI_SMART_RETRY_ARGV[@]}" -eq 0 ] || exit 1
    export SYSTUI_ISH_AOK=1
    mkdir -p "$SYSTUI_TMP_ROOT/bin"
    printf "#!/bin/sh\nexit 0\n" > "$SYSTUI_TMP_ROOT/bin/proot"
    chmod +x "$SYSTUI_TMP_ROOT/bin/proot"
    PATH="$SYSTUI_TMP_ROOT/bin:$PATH"
    systui_smart_fix_ishmount 1 "Enter rootfs" "mount: permission denied" chroot "$target" /bin/sh
    [ "${SYSTUI_SMART_RETRY_ARGV[0]}" = proot ] && \
    [ "${SYSTUI_SMART_RETRY_ARGV[1]}" = -R ] && \
    [ "${SYSTUI_SMART_RETRY_ARGV[2]}" = "$target" ] && \
    [ "${SYSTUI_SMART_RETRY_ARGV[3]}" = /bin/sh ] && \
    [ -d "$target/proc" ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'per-distro mirror catalogue covers Alpine, Arch Linux ARM, Debian and Ubuntu' bash -c '
    . "$1"
    unset SYSTUI_SMART_MIRRORS
    cands=$(systui_smart_mirror_candidates "https://dl-cdn.alpinelinux.org/alpine/v3.21/main/aarch64/APKINDEX.tar.gz")
    grep -Fxq "https://dl-2.alpinelinux.org/alpine/v3.21/main/aarch64/APKINDEX.tar.gz" <<< "$cands" || exit 1
    cands=$(systui_smart_mirror_candidates "https://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz")
    grep -Fxq "https://archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz" <<< "$cands" || exit 1
    grep -Fxq "https://ca.us.mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz" <<< "$cands" || exit 1
    cands=$(systui_smart_mirror_candidates "https://deb.debian.org/debian-security/dists/trixie-security/InRelease")
    grep -Fxq "https://security.debian.org/debian-security/dists/trixie-security/InRelease" <<< "$cands" || exit 1
    cands=$(systui_smart_mirror_candidates "https://archive.ubuntu.com/ubuntu-ports/dists/noble/InRelease")
    grep -Fxq "https://ports.ubuntu.com/ubuntu-ports/dists/noble/InRelease" <<< "$cands" || exit 1
    # Never downgrade https to http.
    while IFS= read -r line; do
        case "$line" in http://*) echo "https downgraded to http: $line" >&2; exit 1 ;; esac
    done <<< "$cands"
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'mirror rule rotates through catalogue candidates across retries' bash -c '
    run_cmd() { :; }
    . "$1"
    LOGFILE="$2"; : > "$LOGFILE"
    unset SYSTUI_SMART_MIRRORS
    attempt=0
    _systui_base_run_cmd_smart_autofix() {
        local desc="$1"; shift
        attempt=$((attempt + 1))
        case " $* " in
            *"https://dl-4.alpinelinux.org/alpine/v3.21/main/aarch64/APKINDEX.tar.gz "*)
                return 0 ;;
        esac
        printf "HTTP 503 Service Unavailable\n" >> "$LOGFILE"
        return 22
    }
    run_cmd "Download Alpine index" curl -fsSL https://dl-cdn.alpinelinux.org/alpine/v3.21/main/aarch64/APKINDEX.tar.gz
    [ "$?" -eq 0 ] && [ "$attempt" -eq 3 ]
' _ "$ROOT/src/features/137-smart-autofix.sh" "$LOGFILE"

check 'mirror settings validate prefix pairs and reject https downgrades' bash -c '
    . "$1"
    systui_smart_mirror_pairs_valid "" || exit 1
    systui_smart_mirror_pairs_valid "https://bad.example=https://good.example,https://a.example=https://b.example/path" || exit 1
    ! systui_smart_mirror_pairs_valid "https://bad.example=http://downgrade.example" || exit 1
    ! systui_smart_mirror_pairs_valid "garbage" || exit 1
    ! systui_smart_mirror_pairs_valid "=https://good.example" || exit 1
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'settings menu persists keyimport and mirror choices' bash -c '
    run_cmd() { :; }
    . "$1"
    tui_hint_line() { :; }
    set_config() { sed -i "/^$1=/d" "$SYSTUI_CONFIG_DIR/config" 2>/dev/null || true; printf "%s=%s\n" "$1" "$2" >> "$SYSTUI_CONFIG_DIR/config"; }
    answers="$SYSTUI_TMP/menu-tags"
    printf "keyimport\nmirrors\nback\n" > "$answers"
    tui_menu() { local tag; IFS= read -r tag < "$answers"; tail -n +2 "$answers" > "$answers.next"; mv -f "$answers.next" "$answers"; printf "%s\n" "$tag"; }
    tui_radio() { printf "off\n"; }
    tui_input() { printf "https://bad.example=https://good.example\n"; }
    tui_msg() { :; }
    systui_smart_settings_menu
    [ "$(systui_smart_cfg smart_key_import)" = off ] || exit 1
    [ "$(systui_smart_cfg smart_mirrors)" = "https://bad.example=https://good.example" ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'settings menu rejects an https-to-http mirror pair' bash -c '
    run_cmd() { :; }
    . "$1"
    : > "$SYSTUI_CONFIG_DIR/config"
    tui_hint_line() { :; }
    set_config() { sed -i "/^$1=/d" "$SYSTUI_CONFIG_DIR/config" 2>/dev/null || true; printf "%s=%s\n" "$1" "$2" >> "$SYSTUI_CONFIG_DIR/config"; }
    answers="$SYSTUI_TMP/menu-tags"
    printf "mirrors\nback\n" > "$answers"
    tui_menu() { local tag; IFS= read -r tag < "$answers"; tail -n +2 "$answers" > "$answers.next"; mv -f "$answers.next" "$answers"; printf "%s\n" "$tag"; }
    tui_input() { printf "https://bad.example=http://downgrade.example\n"; }
    tui_msg() { :; }
    systui_smart_settings_menu
    [ -z "$(systui_smart_cfg smart_mirrors)" ]
' _ "$ROOT/src/features/137-smart-autofix.sh"

check 'manifest, launcher and syntax are wired' bash -c '
    grep -Fxq "137-smart-autofix.sh" "$1/src/features/.load-order"
    bash -n "$1/src/features/137-smart-autofix.sh"
    bash -n "$1/src/core/tui-widgets.sh"
    bash -n "$1/src/features/062-sysconfig-install-execution-guard.sh"
    grep -Fq "tui_call_menu menu_smart_tools" "$1/install.sh"
' _ "$ROOT"

check 'unsafe and invalid package errors map to the unsafe_pkg rule' bash -c '
    . "$1/src/features/137-smart-autofix.sh"
    expect() {
        got=$(systui_smart_classify "$1" "Install foo" "$2")
        [ "$got" = "$3" ] || { printf "classify -> %s (want %s)\n" "$got" "$3" >&2; return 1; }
    }
    expect 100 "E: Unable to correct problems, you have held broken packages" unsafe_pkg
    expect 100 "E: Invalid package foo" unsafe_pkg
    expect 100 "error: invalid or corrupted package (PGP signature)" unsafe_pkg
    expect 100 "E: Signature is invalid" unsafe_pkg
' _ "$ROOT"

check 'dependency fulfillment and full run execute every repair stage' bash -c '
    . "$1/src/features/137-smart-autofix.sh"
    runs_file="$2/runs"
    : > "$runs_file"
    systui_smart_run_fix() { printf "FIX %s\n" "$1" >> "$runs_file"; return 0; }
    systui_smart_fix_index() { printf "INDEX\n" >> "$runs_file"; return 0; }
    systui_smart_fix_mirror() { printf "MIRROR\n" >> "$runs_file"; return 0; }
    systui_repo_parse_additional() { printf "REPO %s\n" "$1" >> "$runs_file"; return 0; }
    PM=apt
    systui_smart_fix_deps 100 "Install foo" "unmet deps" apt-get install -y foo || exit 1
    grep -Fq "FIX Configure dpkg packages" "$2/runs" || exit 1
    grep -Fq "FIX Fulfill APT dependencies" "$2/runs" || exit 1
    : > "$2/runs"
    systui_smart_full_run 100 "Install foo" "E: Invalid package foo" apt-get install -y foo || exit 1
    grep -Fq "INDEX" "$2/runs" || exit 1
    grep -Fq "MIRROR" "$2/runs" || exit 1
    grep -Fq "REPO foo" "$2/runs" || exit 1
    grep -Fq "FIX Fulfill APT dependencies" "$2/runs"
' _ "$ROOT" "$tmp"

check 'full run resolves a failure after targeted repairs are exhausted' bash -c '
    . "$1/src/features/137-smart-autofix.sh"
    LOGFILE="$2/full.log"; : > "$LOGFILE"
    SYSTUI_SMART_BACKOFF=0 SYSTUI_SMART_NOTIFY=0 SYSTUI_SMART_LOG=0
    attempt=0
    _systui_base_run_cmd_smart_autofix() {
        attempt=$((attempt + 1))
        [ "$attempt" -le 2 ] || return 0
        printf "E: Unable to correct problems, you have held broken packages\n" >> "$LOGFILE"
        return 100
    }
    marker_file="$2/marker"
    : > "$marker_file"
    systui_smart_full_run() { printf "FULL-RUN\n" >> "$marker_file"; return 0; }
    run_cmd "Install foo" apt-get install -y foo
    [ "$attempt" -eq 3 ] || exit 1
    grep -Fq "FULL-RUN" "$marker_file"
' _ "$ROOT" "$tmp"

printf 'smart adjustable tools: all checks passed\n'
