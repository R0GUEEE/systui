#!/bin/bash
###############################################################################
# systui — Core Configuration & System Detection
###############################################################################

# Strict mode is deliberately NOT enabled here.
#
# config.sh is sourced by the interactive TUI, and `dialog` returns 1 on Cancel
# and 255 on ESC as ordinary control flow. Under a shell-wide `set -e` plus an
# ERR trap, any call site that forgets `|| ...` turns a user pressing Escape
# into a fatal error and a full exit. Provisioning routines -- which do want
# fail-fast semantics -- opt in explicitly via run_strict() below.

# Root of the installed tree, so run_strict can re-source it in a child shell.
SYSTUI_LIBDIR="${SYSTUI_LIBDIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
export SYSTUI_LIBDIR

# Project info
if [ -r "$SYSTUI_LIBDIR/src/VERSION" ]; then
    # builtin read + parameter expansion: avoids the head/tr pipeline forks.
    # `read` also sets the variable when the last line has no newline, but it
    # reports failure; the `|| true` keeps that good value instead of wiping it
    # (the old `|| SYSTUI_VERSION=""` silently downgraded the version to "dev").
    IFS= read -r SYSTUI_VERSION < "$SYSTUI_LIBDIR/src/VERSION" || true
    SYSTUI_VERSION=${SYSTUI_VERSION//[[:space:]]/}
    [ -n "$SYSTUI_VERSION" ] || SYSTUI_VERSION="dev"
else
    SYSTUI_VERSION="dev"
fi
SYSTUI_TITLE="systui — Linux System TUI"
BACKTITLE="iSH-AOK · systui v${SYSTUI_VERSION}"
export SYSTUI_TITLE BACKTITLE

# Logging. Never trust a caller-provided SYSTUI_TMP as an owned directory: the
# application runs as root and removes its workspace on exit. Callers may
# choose the parent directory through SYSTUI_TMP_ROOT or TMPDIR instead.
SYSTUI_TMP_ROOT="${SYSTUI_TMP_ROOT:-${TMPDIR:-/tmp}}"
[ -d "$SYSTUI_TMP_ROOT" ] || { echo "Temporary directory does not exist: $SYSTUI_TMP_ROOT" >&2; exit 1; }
    # canonicalise without a subshell fork ($PWD is maintained by bash)
    _systui_cwd=$PWD
    if cd -- "$SYSTUI_TMP_ROOT" 2>/dev/null; then
        SYSTUI_TMP_ROOT=$PWD
        # Returning to the launch directory is cosmetic; if it was removed
        # while the TUI ran, failing to cd back must not kill the application.
        cd -- "$_systui_cwd" 2>/dev/null || true
    fi
    unset _systui_cwd
if [ "${SYSTUI_STRICT_CHILD:-0}" = 1 ] && [ -n "${SYSTUI_TMP:-}" ] && [ -f "${SYSTUI_TMP}/.systui-owned" ]; then
    SYSTUI_TMP_INHERITED=1
else
    SYSTUI_TMP_INHERITED=0
    SYSTUI_TMP=$(mktemp -d "$SYSTUI_TMP_ROOT/systui.XXXXXX") || exit 1
    chmod 700 "$SYSTUI_TMP"
    : > "$SYSTUI_TMP/.systui-owned"
fi
export SYSTUI_TMP

systui_pick_logfile() {
    local candidate
    for candidate in "${SYSTUI_LOGFILE:-}" /var/log/systui.log "$HOME/.local/state/systui.log"; do
        [ -n "$candidate" ] || continue
        mkdir -p "$(dirname "$candidate")" 2>/dev/null || continue
        if { : >> "$candidate"; } 2>/dev/null; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    printf '%s\n' "$SYSTUI_TMP/systui.log"
}
LOGFILE=$(systui_pick_logfile)
WARNFILE="$SYSTUI_TMP/systui.warnings"
chmod 0640 "$LOGFILE" 2>/dev/null || true

log_rotate_if_large() {
    local max=$((5 * 1024 * 1024)) size
    size=$(wc -c < "$LOGFILE" 2>/dev/null || echo 0)
    [ "${size:-0}" -gt "$max" ] && mv -f "$LOGFILE" "$LOGFILE.1" 2>/dev/null && : > "$LOGFILE"
    return 0
}
log_rotate_if_large
: > "$WARNFILE"

cleanup_systui_tmp() {
    [ "${SYSTUI_TMP_INHERITED:-0}" = 1 ] && return 0
    case "${SYSTUI_TMP:-}" in
        "$SYSTUI_TMP_ROOT"/systui.*)
            [ -f "$SYSTUI_TMP/.systui-owned" ] && rm -rf -- "$SYSTUI_TMP"
            ;;
    esac
}
trap cleanup_systui_tmp EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

export DIALOG="${DIALOG:-dialog}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'
export RED GREEN YELLOW BLUE CYAN NC

###############################################################################
# LOGGING & ERROR HANDLING
###############################################################################

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOGFILE"
}

warn() {
    echo "$*" >> "$WARNFILE"
    log "WARN: $*"
}

die() {
    log "FATAL: $*"
    echo -e "${RED}Fatal: $*${NC}" >&2
    exit 1
}

###############################################################################
# STRICT EXECUTION (opt-in)
###############################################################################

# The single definition. src/core/strict-exec.sh used to redefine run_strict
# with a second body, which silently shadowed this one; it now points here.
# Callers rely on: fail-fast inside the child, and the routine's own exit
# status class preserved (see the ERR trap below).
run_strict() {
    local desc="$1" fn="$2"; shift 2
    if ! declare -F "$fn" >/dev/null; then
        warn "run_strict: no such function: $fn"
        return 127
    fi
    SYSTUI_STRICT_CHILD=1 \
    SYSTUI_TMP="$SYSTUI_TMP" \
    SYSTUI_LIBDIR="$SYSTUI_LIBDIR" \
    SYSTUI_LOGFILE="$LOGFILE" \
    SYSTUI_STRICT_DESC="$desc" \
    bash -c '
        set -eE
        . "$SYSTUI_LIBDIR/src/core/config.sh"
        . "$SYSTUI_LIBDIR/src/core/tui-widgets.sh"
        . "$SYSTUI_LIBDIR/src/core/common.sh"
        # Prefer the central loader: it also performs the ARG_MAX export scrub
        # this child needs on constrained hosts. Fall back to an inline walk
        # when an older tree has no loader.sh.
        if [ -r "$SYSTUI_LIBDIR/src/core/loader.sh" ]; then
            . "$SYSTUI_LIBDIR/src/core/loader.sh" || exit 1
        fi
        if declare -F systui_load_features >/dev/null 2>&1; then
            systui_load_features || exit 1
        else
            _manifest="$SYSTUI_LIBDIR/src/features/.load-order"
            [ -r "$_manifest" ] || { echo "systui: missing feature load manifest" >&2; exit 1; }
            while IFS= read -r _rel || [ -n "$_rel" ]; do
                case "$_rel" in ""|\#*) continue ;; esac
                _f="$SYSTUI_LIBDIR/src/features/$_rel"
                [ -f "$_f" ] || { echo "systui: manifest references missing feature: $_rel" >&2; exit 1; }
                . "$_f" || exit 1
            done < "$_manifest"
        fi
        detect_pm; detect_init; detect_distro
        # Exit with the code that failed instead of flattening every failure to
        # 1, so callers can tell a validation code (64/66) or a cancel (1) from
        # a real fault. The message records the status rather than claiming
        # every non-zero return is an "unexpected error".
        trap '"'"'_systui_rc=$?; warn "$SYSTUI_STRICT_DESC: exit status $_systui_rc on line $LINENO"; exit "$_systui_rc"'"'"' ERR
        "$@"
    ' _ "$fn" "$@"
}

###############################################################################
# SYSTEM DETECTION
###############################################################################

detect_pm() {
    if command -v apt-get >/dev/null 2>&1; then
        PM="apt"
    elif command -v apk >/dev/null 2>&1; then
        PM="apk"
    elif command -v pacman >/dev/null 2>&1; then
        PM="pacman"
    elif command -v dnf >/dev/null 2>&1; then
        PM="dnf"
    elif command -v zypper >/dev/null 2>&1; then
        PM="zypper"
    elif command -v yum >/dev/null 2>&1; then
        PM="yum"
    elif command -v xbps-install >/dev/null 2>&1; then
        PM="xbps"
    elif command -v emerge >/dev/null 2>&1; then
        PM="emerge"
    else
        PM=""
    fi
    export PM
    log "Detected package manager: $PM"
}

detect_init() {
    if [ -d /run/systemd/system ]; then
        INIT="systemd"
    elif command -v rc-service >/dev/null 2>&1; then
        INIT="openrc"
    elif command -v service >/dev/null 2>&1 && [ -d /etc/init.d ]; then
        INIT="sysvinit"
    elif command -v sv >/dev/null 2>&1 && { [ -d /etc/sv ] || [ -d /var/service ] || [ -d /service ]; }; then
        INIT="runit"
    else
        INIT=""
    fi
    export INIT
    log "Detected init system: $INIT"
}

detect_distro() {
    local os_release="" id="" id_like="" version_id="" pretty_name=""

    if [ -r /etc/os-release ]; then
        os_release=/etc/os-release
    elif [ -r /usr/lib/os-release ]; then
        os_release=/usr/lib/os-release
    fi

    if [ -n "$os_release" ]; then
        id=$(sed -n 's/^ID=//p' "$os_release" | head -n1 | tr -d '"' | tr '[:upper:]' '[:lower:]')
        id_like=$(sed -n 's/^ID_LIKE=//p' "$os_release" | head -n1 | tr -d '"' | tr '[:upper:]' '[:lower:]')
        version_id=$(sed -n 's/^VERSION_ID=//p' "$os_release" | head -n1 | tr -d '"')
        pretty_name=$(sed -n 's/^PRETTY_NAME=//p' "$os_release" | head -n1 | sed 's/^"//;s/"$//')
    fi

    if [ -z "$id" ]; then
        if [ -r /etc/devuan_version ]; then id=devuan
        elif [ -r /etc/debian_version ]; then id=debian
        elif [ -r /etc/alpine-release ]; then id=alpine
        elif [ -r /etc/arch-release ]; then id=archlinux
        elif [ -r /etc/fedora-release ]; then id=fedora
        elif [ -r /etc/gentoo-release ]; then id=gentoo
        elif command -v xbps-install >/dev/null 2>&1; then id=void
        else id=unknown
        fi
    fi

    DISTRO="$id"
    DISTRO_ID_LIKE="$id_like"
    DISTRO_VERSION="${version_id:-unknown}"
    DISTRO_PRETTY_NAME="${pretty_name:-$id}"
    export DISTRO DISTRO_ID_LIKE DISTRO_VERSION DISTRO_PRETTY_NAME
    log "Detected distro: $DISTRO_PRETTY_NAME (id=$DISTRO, like=${DISTRO_ID_LIKE:-none}, version=$DISTRO_VERSION)"
}

require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        die "systui must run as root (rootfs builds and system config need it).\nTry: sudo $0"
    fi
}

###############################################################################
# UTILITY FUNCTIONS
###############################################################################

show_warnings() {
    if [ -s "$WARNFILE" ]; then
        local text=""
        while IFS= read -r w; do text+="* $w\n"; done < "$WARNFILE"
        echo -e "${YELLOW}Warnings:${NC}\n$text" >&2
        : > "$WARNFILE"
    fi
}

systui_config_dir() {
    if [ -n "${SYSTUI_CONFIG_DIR:-}" ]; then
        printf '%s\n' "$SYSTUI_CONFIG_DIR"
    elif [ "$(id -u)" -eq 0 ]; then
        printf '%s\n' /etc/systui
    else
        printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/systui"
    fi
}

systui_config_file() {
    printf '%s/config\n' "$(systui_config_dir)"
}

get_config() {
    local key="$1" default="${2:-}" file line
    file=$(systui_config_file)
    [ -f "$file" ] || { printf '%s\n' "$default"; return 0; }
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            "$key="*) printf '%s\n' "${line#*=}"; return 0 ;;
        esac
    done < "$file"
    printf '%s\n' "$default"
}

set_config() {
    local key="$1" value="$2" file dir tmp
    case "$key" in ''|*[!A-Za-z0-9_.-]*) return 2 ;; esac
    case "$value" in *$'\n'*|*$'\r'*) return 2 ;; esac
    dir=$(systui_config_dir); file="$dir/config"
    mkdir -p "$dir" || return 1
    tmp=$(mktemp "$dir/.config.XXXXXX") || return 1
    if [ -f "$file" ]; then
        SYSTUI_CFG_KEY="$key" SYSTUI_CFG_VAL="$value" awk '
            BEGIN { key = ENVIRON["SYSTUI_CFG_KEY"]; val = ENVIRON["SYSTUI_CFG_VAL"]; done = 0 }
            index($0, key "=") == 1 { if (!done) { print key "=" val; done = 1 } ; next }
            { print }
            END { if (!done) print key "=" val }
        ' "$file" > "$tmp" || { rm -f "$tmp"; return 1; }
    else
        printf '%s=%s\n' "$key" "$value" > "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    chmod 0644 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$file"
}

# Legacy export remains for compatibility on native Linux. The central loader
# scrubs exported functions after each feature on iSH, and new core modules do
# not export functions.
export -f log warn die get_config set_config systui_config_dir systui_config_file run_strict
