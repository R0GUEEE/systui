#!/usr/bin/env bash
# Automatic additional-repository parsing for packages with no installation candidate.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp
export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/log"
export SYSTUI_CONFIG_DIR="$tmp/etc" SYSTUI_REPO_STATE_DIR="$tmp/state"
export SYSTUI_REPO_APT_EXTRA="$tmp/apt-extra.list"
export SYSTUI_REPO_APK_FILE="$tmp/apk-repositories"
mkdir -p "$SYSTUI_CONFIG_DIR" "$SYSTUI_REPO_STATE_DIR" "$tmp/bin"
: > "$SYSTUI_LOGFILE"
: > "$SYSTUI_REPO_APT_EXTRA"
: > "$SYSTUI_REPO_APK_FILE"

# shellcheck disable=SC1090
. "$ROOT/src/features/019-package-install-recovery.sh"
# shellcheck disable=SC1090
. "$ROOT/src/features/137-smart-autofix.sh"

log() { :; }
warn() { :; }
tui_msg() { :; }
tui_text() { :; }
tui_yesno() { return 1; }
tui_input() { printf '%s\n' "${INPUT_RC:-}"; }
tui_hint_line() { :; }
tui_menu() { printf 'skip\n'; }
run_cmd() { printf 'RUN %s\n' "$*" >> "$tmp/runs"; return 0; }
systui_pm_refresh_indexes() { printf 'REFRESH\n' >> "$tmp/runs"; return 0; }
systui_pm_install_batch() { printf 'BATCH %s\n' "$*" >> "$tmp/runs"; return 1; }
pm_install() { printf 'PM %s\n' "$*" >> "$tmp/runs"; }
systui_pkg_is_installed() { return 1; }
get_config() { printf '%s\n' "${2:-}"; }
validate_packages() { return 0; }
: > "$tmp/runs"

export -f log warn tui_msg tui_text tui_yesno tui_input tui_hint_line tui_menu \
    run_cmd systui_pm_refresh_indexes systui_pm_install_batch pm_install \
    systui_pkg_is_installed get_config validate_packages

check() { # <name> <condition...>
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"
    else printf 'FAIL - %s\n' "$name" >&2; exit 1; fi
}

check 'candidate catalogue covers Ubuntu, Debian, Alpine, XBPS and Pacman' bash -c '
    . "$1/src/features/019-package-install-recovery.sh"
    systui_pm_refresh_indexes() { printf "REFRESH\n" >> "$tmp/runs"; return 0; }
    systui_os_id() { printf "ubuntu"; }
    systui_os_codename() { printf "noble"; }
    PM=apt
    c=$(systui_repo_auto_candidates foo)
    grep -Fxq "apt-comp:universe" <<< "$c" || exit 1
    systui_os_id() { printf "debian"; }
    systui_os_codename() { printf "trixie"; }
    c=$(systui_repo_auto_candidates foo)
    grep -Fxq "apt-comp:contrib" <<< "$c" || exit 1
    PM=apk; printf "https://dl-cdn.alpinelinux.org/alpine/v3.21/main\n" > "$SYSTUI_REPO_APK_FILE"
    c=$(systui_repo_auto_candidates foo)
    grep -Fxq "apk-repo:https://dl-cdn.alpinelinux.org/alpine/v3.21/community" <<< "$c" || exit 1
    PM=xbps; c=$(systui_repo_auto_candidates foo)
    grep -Fq "xbps-repo:" <<< "$c" || exit 1
    PM=pacman; c=$(systui_repo_auto_candidates foo)
    grep -Fxq "pacman-block:multilib" <<< "$c"
' _ "$ROOT"

check 'auto-parse enables official components, rotates and respects the cap' bash -c '
    . "$1/src/features/019-package-install-recovery.sh"
    systui_pm_refresh_indexes() { printf "REFRESH\n" >> "$tmp/runs"; return 0; }
    systui_os_id() { printf "ubuntu"; }
    systui_os_codename() { printf "noble"; }
    PM=apt
    : > "$SYSTUI_REPO_APT_EXTRA"
    : > "$tmp/runs"
    systui_repo_parse_additional foo
    grep -Fq "universe" "$SYSTUI_REPO_APT_EXTRA" || exit 1
    grep -Fq "REFRESH" "$tmp/runs" || exit 1
    systui_repo_parse_additional foo
    grep -Fq "multiverse" "$SYSTUI_REPO_APT_EXTRA" || exit 1
    ! systui_repo_parse_additional foo
' _ "$ROOT"

check 'auto-parse first reuses commented-out admin repository lines' bash -c '
    . "$1/src/features/019-package-install-recovery.sh"
    systui_pm_refresh_indexes() { printf "REFRESH\n" >> "$tmp/runs"; return 0; }
    systui_os_id() { printf "ubuntu"; }
    systui_os_codename() { printf "noble"; }
    PM=apt
    : > "$SYSTUI_REPO_APT_EXTRA"
    : > "$SYSTUI_REPO_STATE_DIR/repo-auto.state"
    mkdir -p "$tmp/apt.d"
    printf "# deb http://archive.ubuntu.com/ubuntu noble restricted\n" > "$tmp/apt.d/test.list"
    export SYSTUI_REPO_APT_DIR="$tmp/apt.d" SYSTUI_REPO_APT_MAIN="$tmp/no-main.list"
    c=$(systui_repo_auto_candidates foo)
    grep -Fxq "apt-line:deb http://archive.ubuntu.com/ubuntu noble restricted" <<< "$c"
' _ "$ROOT"

check 'auto-parse can be disabled by configuration' bash -c '
    . "$1/src/features/019-package-install-recovery.sh"
    export SYSTUI_REPO_AUTO_ENABLE=0
    : > "$SYSTUI_REPO_STATE_DIR/repo-auto.state"
    ! systui_repo_parse_additional foo
' _ "$ROOT"

check 'smart classifier extracts package and maps no-candidate errors to repo rule' bash -c '
    . "$1/src/features/137-smart-autofix.sh"
    [ "$(systui_smart_classify 100 "Install foo" "E: Package '\''foo'\'' has no installation candidate")" = repo ] || exit 1
    [ "$(systui_smart_classify 100 "Install foo" "E: Unable to locate package foo")" = repo ] || exit 1
    [ "$(systui_smart_package_from_error "E: Unable to locate package lynx" apt-get install -y lynx)" = lynx ]
' _ "$ROOT"

check 'smart fix applies additional repo and retries the failing install' bash -c '
    . "$1/src/features/019-package-install-recovery.sh"
    . "$1/src/features/137-smart-autofix.sh"
    systui_pm_refresh_indexes() { printf "REFRESH\n" >> "$tmp/runs"; return 0; }
    systui_os_id() { printf "ubuntu"; }
    systui_os_codename() { printf "noble"; }
    PM=apt LOGFILE="$SYSTUI_LOGFILE"
    : > "$SYSTUI_REPO_APT_EXTRA"
    : > "$SYSTUI_REPO_STATE_DIR/repo-auto.state"
    attempt=0
    _systui_base_run_cmd_smart_autofix() {
        attempt=$((attempt + 1))
        [ "$attempt" -eq 1 ] || return 0
        printf "E: Package '\''foo'\'' has no installation candidate\n" >> "$LOGFILE"
        return 100
    }
    run_cmd "Install foo" apt-get install -y foo
    [ "$attempt" -eq 2 ] || exit 1
    grep -Fq "universe" "$SYSTUI_REPO_APT_EXTRA" || exit 1
    grep -Fq "REFRESH" "$tmp/runs"
' _ "$ROOT"

check 'pm_install recovery parses additional repos before interactive prompt' bash -c '
    . "$1/src/features/019-package-install-recovery.sh"
    systui_pm_refresh_indexes() { printf "REFRESH\n" >> "$tmp/runs"; return 0; }
    systui_os_id() { printf "ubuntu"; }
    systui_os_codename() { printf "noble"; }
    PM=apt
    : > "$SYSTUI_REPO_APT_EXTRA"
    : > "$SYSTUI_REPO_STATE_DIR/repo-auto.state"
    count=0
    systui_pm_install_batch() {
        count=$((count + 1))
        grep -Fq 'universe' "$SYSTUI_REPO_APT_EXTRA" && return 0
        return 100
    }
    systui_missing_packages() { printf '%s\n' "$1"; }
    pm_install foo
    grep -Fq "universe" "$SYSTUI_REPO_APT_EXTRA"
' _ "$ROOT"

check 'system configuration repository menu and smart rules expose auto-parse' bash -c '
    grep -Fq "autoparse \"Auto-parse additional repos" "$1/src/features/055-sysconfig-audit-polish.sh"
    body=$(sed -n "/^systui_smart_rule_ids()/,/^}/p" "$1/src/features/137-smart-autofix.sh")
    grep -Fq ",repo," <<< "$body"
' _ "$ROOT"

check 'pm_install runs a full resolution pass before declaring failure' bash -c '
    . "$1/src/features/019-package-install-recovery.sh"
    . "$1/src/features/137-smart-autofix.sh"
    runs_file="$2/runs"
    : > "$runs_file"
    systui_pm_refresh_indexes() { printf "REFRESH\n" >> "$runs_file"; return 0; }
    systui_pm_install_batch() { printf "BATCH\n" >> "$runs_file"; return 100; }
    systui_missing_packages() { printf "%s\n" "$1"; }
    systui_offer_repository_for_package() { return 1; }
    systui_smart_full_run() { printf "FULL\n" >> "$runs_file"; return 0; }
    PM=apt
    ! pm_install foo || exit 1
    grep -Fq "FULL" "$runs_file"
' _ "$ROOT" "$tmp"

printf 'repo candidate fix: all checks passed\n'
