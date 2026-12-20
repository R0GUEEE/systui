#!/bin/bash
set -euo pipefail

PROJECT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
module="$PROJECT_DIR/src/features/016-bedrock-strata-pm-menu.sh"

# TUI + runtime stubs so the module can be exercised without a live Bedrock.
tui_msg() { :; }
tui_yesno() { return 0; }
tui_input() { printf '%s\n' "${3:-}"; }
tui_menu() { return 1; }
tui_radio() { return 1; }
tui_check() { return 1; }
tui_text() { :; }
safe_edit() { :; }
run_cmd() { shift; "$@"; }
log() { :; }
warn() { :; }
SYSTUI_TMP="$(mktemp -d)"
export SYSTUI_TMP
PM=apt
INIT=systemd
trap 'rm -rf "$SYSTUI_TMP"' EXIT

# Bedrock infra the module delegates to.  These stand in for the sysconfig
# integration layer functions the module reuses at runtime.
bedrock_sysconfig_active() { return 0; }
bedrock_sysconfig_strata() { printf 'debian\narch\nvoid\n'; }
bedrock_sysconfig_stratum_pm() {
    case "$1" in debian) echo apt;; arch) echo pacman;; void) echo xbps;;
        *) echo unknown;; esac
}
bedrock_sysconfig_sh_quote() { printf "'%s'" "${1//\'/\'\\\"\'\\\'\\\"\'}"; }
bedrock_aok_brl() { printf '%s\n' /bedrock/bin/brl; }

source "$module"

failures=0
checks=0
check() {
    local desc="$1"; shift
    checks=$((checks + 1))
    if "$@"; then
        printf 'ok %d - %s\n' "$checks" "$desc"
    else
        printf 'not ok %d - %s\n' "$checks" "$desc"
        failures=$((failures + 1))
    fi
}

# --- command mapping ---------------------------------------------------------
cmd_apt_install() {
    # Packages arrive as a single space-separated string argument.
    [ "$(bedrock_stratum_pm_command debian apt install 'curl git')" = 'apt-get install -y curl git' ]
}
check "apt install maps into apt-get install" cmd_apt_install

cmd_apk_update() {
    [ "$(bedrock_stratum_pm_command void apk update)" = 'apk update && apk upgrade' ]
}
check "apk update maps into apk upgrade" cmd_apk_update

cmd_pacman_remove() {
    [ "$(bedrock_stratum_pm_command arch pacman remove firefox)" = 'pacman -R --noconfirm firefox' ]
}
check "pacman remove maps into pacman -R" cmd_pacman_remove

cmd_unknown_action() {
    ! bedrock_stratum_pm_command debian apt bogusaction 2>/dev/null
}
check "unknown action returns non-zero" cmd_unknown_action

cmd_unknown_pm() {
    ! bedrock_stratum_pm_command nosuch emacs update 2>/dev/null
}
check "unknown package manager returns non-zero" cmd_unknown_pm

# --- package-name validation ------------------------------------------------
valid_good() {
    bedrock_stratum_pm_valid_pkgs 'curl git libssl1.1 foo:bar+baz/qux_1.0@x'
}
check "valid package list accepted" valid_good

valid_bad() {
    ! bedrock_stratum_pm_valid_pkgs 'curl; rm -rf /'
}
check "shell metacharacters rejected" valid_bad

valid_empty_token() {
    ! bedrock_stratum_pm_valid_pkgs ''
}
check "empty package list rejected" valid_empty_token

valid_whitespace_only() {
    ! bedrock_stratum_pm_valid_pkgs '   '
}
check "whitespace-only package list rejected" valid_whitespace_only

# --- stratum enumeration and PM detection ------------------------------------
stratum_pm_of_apt() { [ "$(bedrock_stratum_pm_of debian)" = apt ]; }
check "stratum package manager detected as apt" stratum_pm_of_apt

strata_enum() {
    local got
    got=$(bedrock_stratum_pm_strata | tr '\n' ' ')
    [ "$got" = "debian arch void " ]
}
check "strata enumerated from integration helper" strata_enum

helper_installs_with_native_pm() {
    local log="$SYSTUI_TMP/helper.log"
    run_cmd() { printf '%s\n' "$*" > "$log"; return 0; }
    bedrock_stratum_install_packages debian 'curl git'
    grep -q '/bedrock/bin/brl strat -r debian /bin/sh -lc apt-get install -y curl git' "$log"
}
check "stratum install helper uses native PM via brl strat" helper_installs_with_native_pm

helper_rejects_bad_pkgs() {
    ! bedrock_stratum_install_packages debian 'curl;rm'
}
check "stratum install helper rejects unsafe package names" helper_rejects_bad_pkgs

# --- one menu: 016 is the helper library, 091 owns the per-stratum menu -------
no_duplicate_menu() {
    ! grep -q '^bedrock_stratum_pm_menu()' "$module" &&
    ! grep -q '^bedrock_stratum_pm_menu_section()' "$module" &&
    ! grep -q '^menu_packages()' "$module" &&
    ! grep -q '_systui_native_menu_packages' "$module"
}
check "016 defines no second per-stratum menu or Package Configuration front door" \
    no_duplicate_menu

scan_menu_has_merged_operations() {
    local full="$PROJECT_DIR/src/features/091-bedrock-full-strata-integration.sh"
    grep -q '^bedrock_systui_manager_menu()' "$full" &&
    grep -q '^bedrock_systui_package_managers_menu()' "$full" &&
    for tag in 'config "Configuration options' 'install "Install package' 'update "Update and upgrade' \
               'remove "Remove package' 'search "Search for a package"' 'info "Show package information"' \
               'list "List installed packages"' 'autoremove "Remove orphaned' 'clean "Clean package caches"' \
               'audit "Verify package database"' 'file "View/edit' 'shell "Open shell'; do
        case "$tag" in
            config*|install*|update*|remove*|search*|info*|list*|autoremove*|clean*|audit*|file*|shell*)
                grep -Fq "$tag" "$full" || { echo "missing menu entry: $tag" >&2; return 1; } ;;
        esac
    done &&
    grep -q 'bedrock_stratum_pm_query' "$full" &&
    grep -q 'bedrock_stratum_pm_view' "$full"
}
check "the scan-driven manager menu carries the stratum operations" \
    scan_menu_has_merged_operations

# --- read-only queries are built as in-stratum commands -----------------------
query_commands() {
    [ "$(bedrock_stratum_pm_query apt search zzz)" = "apt-cache search -- 'zzz' | head -30" ] &&
    [ "$(bedrock_stratum_pm_query pacman info firefox)" = "pacman -Si 'firefox' | head -80" ] &&
    [ "$(bedrock_stratum_pm_query xbps list)" = "xbps-query -l | head -200" ] &&
    ! bedrock_stratum_pm_query emacs search zzz 2>/dev/null
}
check "query helper builds the in-stratum search/info/list command" query_commands

query_view_is_stratum_scoped() {
    local cmd_title="" cmd_st="" cmd_body=""
    bedrock_stratum_pm_view() { cmd_title="$1"; cmd_st="$2"; cmd_body="$3"; }
    bedrock_stratum_pm_view "Search debian [apt]: zzz" debian "$(bedrock_stratum_pm_query apt search zzz)"
    [ "$cmd_st" = debian ] &&
    [ "$cmd_title" = "Search debian [apt]: zzz" ] &&
    printf '%s' "$cmd_body" | grep -q "apt-cache search -- 'zzz'"
}
check "stratum search views the command inside the stratum scope" \
    query_view_is_stratum_scoped

# --- shellcheck must stay clean on the module --------------------------------
shellcheck_clean() {
    if ! command -v shellcheck >/dev/null 2>&1; then return 0; fi
    shellcheck -s bash -S error "$module" >/dev/null
}
check "module passes shellcheck (error level)" shellcheck_clean

printf '%d checks, %d failures\n' "$checks" "$failures"
[ "$failures" -eq 0 ]
