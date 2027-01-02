#!/bin/sh
# shellcheck shell=sh
# `local` is not in POSIX, but every sh this script targets implements it
# (dash, ash/BusyBox, zsh, ksh, mksh, yash) and the alternative — leaking
# loop variables into the global scope — is worse. Everything else is POSIX.
# shellcheck disable=SC3043
# systui's installer is plain POSIX sh. It runs unchanged under sh (dash,
# ash/BusyBox), bash, zsh, ksh and mksh — no Bash required, no re-exec.
#
# zsh does not word-split an unquoted expansion by default, so it is asked for
# sh semantics before any code below relies on that. The same emulation turns
# off zsh's extended globbing, which would otherwise change what patterns such
# as `opensuse*` in the case statements match.
if [ -n "${ZSH_VERSION:-}" ]; then
    emulate -R sh 2>/dev/null || setopt sh_word_split 2>/dev/null || true
fi
###############################################################################
# systui — Installation Script
###############################################################################
set -e

PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
SYSTUI_VERSION=$(head -n1 "$PROJECT_DIR/src/VERSION" 2>/dev/null | tr -d '[:space:]')
[ -n "$SYSTUI_VERSION" ] || SYSTUI_VERSION=dev
INSTALL_PREFIX="${INSTALL_PREFIX:-/usr}"
BIN_DIR="$INSTALL_PREFIX/bin"
LIB_DIR="$INSTALL_PREFIX/lib/systui"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
# %b expands the colour codes in every shell; `echo -e` is bash-only and even
# there not portable across builds.
info() { printf '%b[INFO]%b %s\n' "$BLUE" "$NC" "$*"; }
success() { printf '%b[OK]%b %s\n' "$GREEN" "$NC" "$*"; }
warn() { printf '%b[WARN]%b %s\n' "$YELLOW" "$NC" "$*"; }
error() { printf '%b[ERROR]%b %s\n' "$RED" "$NC" "$*" >&2; exit 1; }

# Field separator for the dependency manifest. $'\t' is a bash/zsh quoting
# form, not POSIX, so the tab is produced once and reused.
TAB=$(printf '\t')

# Number of whitespace-separated words in a list string. POSIX sh has no
# arrays, so package lists are held as space-separated words instead.
list_count() { # <list>
    set -- $1
    printf '%s\n' "$#"
}

require_root() { [ "$(id -u)" -eq 0 ] || error "This script must be run as root. Try: sudo $0"; }

usage() {
    cat <<USAGE
Usage: $0 [options]

Options:
  --deps-only   Install and verify dependencies, then exit
  --print-deps  Print the exact dependency install command for this host and exit
  --dry-run     Print the dependency plan and the install plan; change nothing
  --minimal     Accepted for compatibility; the core tier is installed anyway
  --no-deps     Skip dependency installation
  -h, --help    Show this help.

All packages systui needs to run are declared in share/systui-deps.tsv and
installed up front. Optional tooling and toolchains are installed on demand
from the menus. Anything a distribution cannot provide is skipped, not fatal.

Environment:
  SYSTUI_SKIP_DEPS=1       skip dependency installation entirely
  SYSTUI_MINIMAL_DEPS=1    accepted for compatibility (core is the default)
  SYSTUI_DEPS_TIERS=core   explicit tier selection
  SYSTUI_DEPS_DRY_RUN=1    print what would be installed, change nothing
  SYSTUI_DEPS_STRICT=1     fail instead of skipping unavailable packages
  SYSTUI_PM_OVERRIDE=<pm>  force apt|apk|pacman|dnf|zypper|xbps|emerge
USAGE
}

detect_pm() {
    # The distribution's own manager wins over whatever tool happens to be on
    # PATH. A bare "apt-get first" order picked apt on Alpine/iSH whenever the
    # Alpine 'apt' package (or any Debian toolchain) was installed, and then
    # fed Debian package names to dpkg inside a musl root.
    local distro=""
    if [ -r /etc/os-release ]; then
        distro=$(. /etc/os-release 2>/dev/null; printf '%s' "${ID:-}")
    fi
    [ -n "$distro" ] || { [ -f /etc/alpine-release ] && distro=alpine; }
    case "$distro" in
        alpine)                     command -v apk    >/dev/null 2>&1 && { echo apk; return 0; } ;;
        arch|archarm|archlinux|manjaro|endeavouros)
                                    command -v pacman >/dev/null 2>&1 && { echo pacman; return 0; } ;;
        debian|ubuntu|kali|devuan|raspbian|linuxmint|pop)
                                    command -v apt-get >/dev/null 2>&1 && { echo apt; return 0; } ;;
        fedora|rhel|centos|rocky|almalinux|ol)
                                    command -v dnf    >/dev/null 2>&1 && { echo dnf; return 0; } ;;
        opensuse*|sles|suse)        command -v zypper >/dev/null 2>&1 && { echo zypper; return 0; } ;;
        void)                       command -v xbps-install >/dev/null 2>&1 && { echo xbps; return 0; } ;;
        gentoo)                     command -v emerge >/dev/null 2>&1 && { echo emerge; return 0; } ;;
    esac
    # Unknown distribution (or the manager is missing): fall back to presence,
    # but never let a foreign apt on an Alpine/musl host win.
    if [ -f /etc/alpine-release ] && command -v apk >/dev/null 2>&1; then echo apk; return 0; fi
    if command -v apt-get >/dev/null 2>&1; then echo apt
    elif command -v apk >/dev/null 2>&1; then echo apk
    elif command -v pacman >/dev/null 2>&1; then echo pacman
    elif command -v dnf >/dev/null 2>&1; then echo dnf
    elif command -v zypper >/dev/null 2>&1; then echo zypper
    elif command -v yum >/dev/null 2>&1; then echo yum
    elif command -v xbps-install >/dev/null 2>&1; then echo xbps
    elif command -v emerge >/dev/null 2>&1; then echo emerge
    else echo ""; fi
}

package_is_installed() {
    local pm="$1" pkg="$2"
    case "$pm" in
        apt) dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed' ;;
        apk) apk info -e "$pkg" >/dev/null 2>&1 ;;
        pacman) pacman -Q "$pkg" >/dev/null 2>&1 ;;
        dnf|yum|zypper) rpm -q "$pkg" >/dev/null 2>&1 ;;
        xbps) xbps-query -p pkgver "$pkg" >/dev/null 2>&1 ;;
        emerge) [ -n "$(portageq match / "$pkg" 2>/dev/null)" ] ;;
        *) return 1 ;;
    esac
}

PACKAGE_METADATA_REFRESHED=0
refresh_package_metadata() {
    local pm="$1"
    [ "$PACKAGE_METADATA_REFRESHED" = 0 ] || return 0
    # A failed index refresh must never abort the install: the locate step and
    # the per-package retry still run, and any package that cannot be found is
    # reported and skipped.
    case "$pm" in
        apt) apt-get update ;;
        apk) apk update ;;
        pacman)
            # A full synchronized upgrade is a system-wide change; it must be
            # asked for, not a side effect of installing systui's dependencies.
            if [ "${SYSTUI_ALLOW_FULL_UPGRADE:-0}" = "1" ]; then
                warn "Running 'pacman -Syu' (SYSTUI_ALLOW_FULL_UPGRADE=1)."
                pacman -Syu --noconfirm
            else
                warn "Skipping 'pacman -Syu': Arch needs a full upgrade before new"
                warn "packages are installed. Run it yourself, or re-run with"
                warn "SYSTUI_ALLOW_FULL_UPGRADE=1 to let this script do it."
            fi ;;
        dnf) dnf makecache -y ;;
        yum) yum makecache -y ;;
        zypper) zypper --non-interactive refresh ;;
        xbps) xbps-install -S ;;
        emerge) return 0 ;;
    esac || warn "Package index refresh did not complete for $pm; continuing"
    PACKAGE_METADATA_REFRESHED=1
    return 0
}

# Locate a package in the configured repositories without installing it.
#   0 = located, 1 = not found, 2 = cannot tell (no usable query for this PM)
deps_package_available() { # <pm> <package>
    local pm="$1" pkg="$2"
    case "$pm" in
        apt)
            apt-cache show -- "$pkg" >/dev/null 2>&1 && return 0
            apt-cache policy -- "$pkg" 2>/dev/null | grep -q 'Candidate: [0-9]' && return 0
            return 1 ;;
        apk)
            apk info -e "$pkg" >/dev/null 2>&1 && return 0
            apk search -x -- "$pkg" 2>/dev/null | grep -q . && return 0
            return 1 ;;
        pacman) pacman -Si -- "$pkg" >/dev/null 2>&1 && return 0; return 1 ;;
        dnf) dnf -q list --available "$pkg" >/dev/null 2>&1 && return 0; return 1 ;;
        yum) yum -q list available "$pkg" >/dev/null 2>&1 && return 0; return 1 ;;
        zypper) zypper --non-interactive --no-refresh search -x "$pkg" >/dev/null 2>&1 && return 0; return 1 ;;
        xbps) xbps-query -Rs "$pkg" >/dev/null 2>&1 && return 0; return 1 ;;
        emerge) emerge --search "$pkg" >/dev/null 2>&1 && return 0; return 1 ;;
        *) return 2 ;;
    esac
}

deps_run_install_batch() { # <pm> <packages...>
    local pm="$1"
    shift
    case "$pm" in
        apt) DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$@" ;;
        apk) apk add --no-progress "$@" ;;
        pacman) pacman -S --noconfirm --needed "$@" ;;
        dnf) dnf install -y --setopt=install_weak_deps=False "$@" ;;
        yum) yum install -y "$@" ;;
        zypper) zypper --non-interactive install --no-recommends "$@" ;;
        xbps) xbps-install -y "$@" ;;
        emerge) emerge --noreplace "$@" ;;
        *) return 1 ;;
    esac
}

deps_run_install_one() { # <pm> <package>
    deps_run_install_batch "$1" "$2"
}

# Track packages that were unavailable so they are reported once, at the end.
deps_note_skipped() { # <packages...>
    local pkg
    for pkg in "$@"; do
        [ -n "$pkg" ] || continue
        case " ${SYSTUI_DEPS_SKIPPED:-} " in
            *" $pkg "*) ;;
            *) SYSTUI_DEPS_SKIPPED="${SYSTUI_DEPS_SKIPPED:+$SYSTUI_DEPS_SKIPPED }$pkg" ;;
        esac
    done
    return 0
}

deps_report_skipped() {
    [ -n "${SYSTUI_DEPS_SKIPPED:-}" ] || return 0
    warn "Skipped (not available for this distribution): $SYSTUI_DEPS_SKIPPED"
    warn "Related features will report their tool as unavailable; everything else works normally."
    return 0
}

# Install native packages. Packages a distribution cannot provide are located
# first and skipped with a report instead of failing the install: no missing
# package aborts the run. SYSTUI_DEPS_STRICT=1 turns skipped packages back into
# a hard error.
install_native_packages() {
    local pm="$1" pkg missing="" available="" unlocatable="" failed="" count
    shift
    [ "$#" -gt 0 ] || return 0
    for pkg in "$@"; do
        package_is_installed "$pm" "$pkg" || missing="$missing $pkg"
    done
    [ -n "$missing" ] || return 0
    # shellcheck disable=SC2086  # package names never contain whitespace
    count=$(list_count "$missing")
    info "Installing $count missing package(s):$missing"
    refresh_package_metadata "$pm"

    for pkg in $missing; do
        if deps_package_available "$pm" "$pkg"; then
            available="$available $pkg"
        else
            case $? in
                1) unlocatable="$unlocatable $pkg" ;;
                *) available="$available $pkg" ;;
            esac
        fi
    done
    if [ -n "$unlocatable" ]; then
        warn "Not found in any configured repository (skipped):$unlocatable"
        # shellcheck disable=SC2086
        deps_note_skipped $unlocatable
    fi

    if [ -n "$available" ]; then
        # shellcheck disable=SC2086
        if deps_run_install_batch "$pm" $available; then
            for pkg in $available; do
                package_is_installed "$pm" "$pkg" || failed="$failed $pkg"
            done
        else
            warn "The package batch did not complete; retrying one package at a time."
            for pkg in $available; do
                package_is_installed "$pm" "$pkg" && continue
                if deps_run_install_one "$pm" "$pkg" >/dev/null 2>&1; then
                    package_is_installed "$pm" "$pkg" || failed="$failed $pkg"
                else
                    failed="$failed $pkg"
                fi
            done
        fi
    fi

    if [ -n "$failed" ]; then
        warn "Could not install (skipped):$failed"
        # shellcheck disable=SC2086
        deps_note_skipped $failed
    fi

    if [ "${SYSTUI_DEPS_STRICT:-0}" = "1" ] && [ -n "${SYSTUI_DEPS_SKIPPED:-}" ]; then
        error "Dependencies could not be installed: $SYSTUI_DEPS_SKIPPED"
    fi
    return 0
}

###############################################################################
# Dependency installation (manifest driven)
#
# share/systui-deps.tsv is the single source of truth for systui's runtime
# dependencies: the core packages needed to start and operate the TUI. The
# former extra and build tiers were removed; anything else systui can use is
# installed on demand from the menus.
#
# Environment:
#   SYSTUI_SKIP_DEPS=1       skip dependency installation entirely
#   SYSTUI_MINIMAL_DEPS=1    accepted for compatibility (core is the default)
#   SYSTUI_DEPS_TIERS=core   explicit tier selection
#   SYSTUI_DEPS_DRY_RUN=1    print what would be installed, change nothing
#   SYSTUI_DEPS_STRICT=1     fail (instead of skipping) when a package or
#                            command is unavailable; the default skips
#   SYSTUI_PM_OVERRIDE=<pm>  force a package-manager backend
###############################################################################

deps_manifest_path() {
    if [ -r "$PROJECT_DIR/share/systui-deps.tsv" ]; then printf '%s\n' "$PROJECT_DIR/share/systui-deps.tsv"
    elif [ -n "${LIB_DIR:-}" ] && [ -r "$LIB_DIR/share/systui-deps.tsv" ]; then printf '%s\n' "$LIB_DIR/share/systui-deps.tsv"
    else return 1
    fi
}

deps_family_column() {
    case "$1" in
        apt) printf '2\n' ;; apk) printf '3\n' ;; pacman) printf '4\n' ;;
        # openSUSE gets its own optional column (10): it shares most names with
        # the dnf column but not all (ncurses-utils, procps).
        zypper) printf '10\n' ;;
        dnf|yum) printf '5\n' ;; xbps) printf '6\n' ;; emerge) printf '7\n' ;;
        *) return 1 ;;
    esac
}

# Only the core tier is installed. The extra and build tiers were removed, so
# tooling, compilers and language managers are installed on demand from the
# menus instead of up front. SYSTUI_DEPS_TIERS can still narrow or extend the
# selection for a custom manifest.
deps_tiers() {
    if [ -n "${SYSTUI_DEPS_TIERS:-}" ]; then printf '%s\n' "$SYSTUI_DEPS_TIERS"; return 0; fi
    printf 'core\n'
}

# Emit "tier<TAB>package" rows for the requested tiers on this package manager.
deps_rows() { # <column> <tiers-csv>
    local col="$1" tiers="$2" manifest canonical apt apk pacman dnf xbps emerge tier cmds zypper pkg one
    local old_ifs
    manifest=$(deps_manifest_path) || return 1
    while IFS=$TAB read -r canonical apt apk pacman dnf xbps emerge tier cmds zypper || [ -n "${canonical:-}" ]; do
        case "${canonical:-}" in ''|'#'*) continue ;; esac
        case ",${tiers}," in *",${tier:-},"*) ;; *) continue ;; esac
        case "$col" in
            2) pkg="$apt" ;; 3) pkg="$apk" ;; 4) pkg="$pacman" ;;
            5) pkg="$dnf" ;; 6) pkg="$xbps" ;; 7) pkg="$emerge" ;;
            10) pkg="${zypper:-}"; [ -n "$pkg" ] && [ "$pkg" != "-" ] || pkg="$dnf" ;;
            *) return 1 ;;
        esac
        [ -n "${pkg:-}" ] || continue
        # A family field may list several packages separated by "+" (Alpine
        # splits util-linux, for instance): emit one row per package.
        case "$pkg" in
            -) continue ;;
            *+*)
                old_ifs=$IFS; IFS='+'
                for one in $pkg; do
                    [ -n "$one" ] && printf '%s\t%s\n' "$tier" "$one"
                done
                IFS=$old_ifs
                ;;
            *) printf '%s\t%s\n' "$tier" "$pkg" ;;
        esac
    done < "$manifest"
}

# Missing commands declared by the manifest, one "tier:command" per line.
# The manifest may split a "commands" field on "|": entries before the bar are
# mandatory, entries after it are advisory and reported as "soft:tier:command".
deps_missing_commands() { # <tiers-csv>
    local tiers="$1" manifest canonical apt apk pacman dnf xbps emerge tier cmds _zypper
    manifest=$(deps_manifest_path) || return 1
    while IFS=$TAB read -r canonical apt apk pacman dnf xbps emerge tier cmds _zypper || [ -n "${canonical:-}" ]; do
        case "${canonical:-}" in ''|'#'*) continue ;; esac
        case ",${tiers}," in *",${tier:-},"*) ;; *) continue ;; esac
        [ -n "${cmds:-}" ] || continue
        [ "$cmds" = "-" ] && continue
        deps_missing_commands_group "$tier" '' "${cmds%%|*}"
        case "$cmds" in
            *'|'*) deps_missing_commands_group "$tier" 'soft:' "${cmds#*|}" ;;
        esac
    done < "$manifest"
}

deps_missing_commands_group() { # <tier> <prefix> <comma-list>
    local tier="$1" prefix="$2" list="$3" cmd
    while [ -n "$list" ]; do
        case "$list" in
            *,*) cmd=${list%%,*}; list=${list#*,} ;;
            *)   cmd=$list; list='' ;;
        esac
        [ -n "$cmd" ] || continue
        command -v "$cmd" >/dev/null 2>&1 || printf '%s%s:%s\n' "$prefix" "$tier" "$cmd"
    done
}

# Non-core packages are best-effort: a name a distribution does not ship must
# not abort the whole install. Unavailable packages are reported and skipped.
# Kept for compatibility with earlier callers: every tier now behaves this way
# (unavailable packages are skipped and reported), so this is a thin alias.
install_native_packages_tolerant() { # <pm> <label> <packages...>
    local pm="$1" label="$2"
    shift 2
    [ "$#" -gt 0 ] || return 0
    info "Installing $label package(s)"
    install_native_packages "$pm" "$@" || true
    return 0
}

deps_install_tier() { # <pm> <tier> <packages...>
    local pm="$1" tier="$2"
    shift 2
    [ "$#" -gt 0 ] || return 0
    if [ "${SYSTUI_DEPS_DRY_RUN:-0}" = "1" ]; then
        printf '[dry-run] %s (%s): %s\n' "$tier" "$pm" "$*"
        return 0
    fi
    case "$tier" in
        core) install_native_packages "$pm" "$@" ;;
        *)    install_native_packages_tolerant "$pm" "$tier" "$@" ;;
    esac
}

# Packages for one family and tier set, space separated.
#   <pm> <tiers-csv> <core|toolkit|all>
deps_package_list() {
    local pm="$1" tiers="$2" want="$3" col tier pkg core="" toolkit=""
    col=$(deps_family_column "$pm") || return 1
    while IFS=$TAB read -r tier pkg; do
        [ -n "$pkg" ] || continue
        case "$tier" in
            core) core="$core $pkg" ;;
            *)    toolkit="$toolkit $pkg" ;;
        esac
    done <<EOF
$(deps_rows "$col" "$tiers" 2>/dev/null || true)
EOF
    case "$want" in
        core)    printf '%s\n' "${core# }" ;;
        toolkit) printf '%s\n' "${toolkit# }" ;;
        all)     printf '%s\n' "${core# }${toolkit:+ }${toolkit# }" ;;
        *) return 1 ;;
    esac
}

# The exact command a user would type to install the dependency set. Kept in
# one place so --print-deps and the generated documentation cannot disagree.
deps_install_command() { # <pm> <packages...>
    local pm="$1"
    shift
    [ "$#" -gt 0 ] || return 1
    case "$pm" in
        apt) printf 'sudo apt-get update && sudo apt-get install -y --no-install-recommends %s' "$*" ;;
        apk) printf 'sudo apk add %s' "$*" ;;
        pacman) printf 'sudo pacman -S --needed --noconfirm %s' "$*" ;;
        dnf) printf 'sudo dnf install -y %s' "$*" ;;
        yum) printf 'sudo yum install -y %s' "$*" ;;
        zypper) printf 'sudo zypper --non-interactive install %s' "$*" ;;
        xbps) printf 'sudo xbps-install -Sy %s' "$*" ;;
        emerge) printf 'sudo emerge --noreplace %s' "$*" ;;
        *) return 1 ;;
    esac
}

install_dependencies() {
    if [ "${SYSTUI_SKIP_DEPS:-0}" = "1" ]; then
        info "Skipping dependency installation (SYSTUI_SKIP_DEPS=1)"
        return 0
    fi
    local pm col tiers manifest tier pkg
    pm="${SYSTUI_PM_OVERRIDE:-$(detect_pm)}"
    [ -n "$pm" ] || error "Could not detect a package manager. Install dependencies manually or set SYSTUI_PM_OVERRIDE=<apt|apk|pacman|dnf|zypper|xbps|emerge>."
    col=$(deps_family_column "$pm") || error "Unsupported package manager: $pm"
    tiers=$(deps_tiers)

    if ! manifest=$(deps_manifest_path); then
        warn "Dependency manifest is missing (share/systui-deps.tsv); installing the built-in core list."
        # The built-in list must use each family's own package name: xz is
        # 'xz-utils' only on the apt/rpm families, and 'xz' everywhere else.
        case "$pm" in
            apt|dnf|yum|zypper) _fallback_xz=xz-utils ;;
            *)                  _fallback_xz=xz ;;
        esac
        install_native_packages "$pm" bash dialog coreutils grep sed gawk findutils tar gzip "$_fallback_xz" unzip ca-certificates curl
        return 0
    fi

    info "Detected package manager: $pm"
    info "Dependency tiers: $tiers"

    # No temporary file: mktemp is not guaranteed on a minimal host, and the
    # whole point of this step is to install the tools it would need.
    local core_pkgs toolkit_pkgs
    core_pkgs=$(deps_package_list "$pm" "$tiers" core 2>/dev/null || true)
    toolkit_pkgs=$(deps_package_list "$pm" "$tiers" toolkit 2>/dev/null || true)

    if [ -z "$core_pkgs$toolkit_pkgs" ]; then
        error "The dependency manifest produced no packages for $pm (tiers: $tiers)."
    fi

    # shellcheck disable=SC2086  # package names never contain whitespace
    deps_install_tier "$pm" core $core_pkgs
    [ -n "$toolkit_pkgs" ] || return 0
    # shellcheck disable=SC2086
    deps_install_tier "$pm" toolkit $toolkit_pkgs
    success "Dependency installation complete"
}

check_command() { command -v "$1" >/dev/null 2>&1; }

verify_dependencies() {
    info "Verifying dependencies..."
    local tiers manifest entry tier cmd missing_commands=""
    tiers=$(deps_tiers)
    if manifest=$(deps_manifest_path); then
        # Same reason as above: no mktemp, and no pipe (which would put the
        # loop in a subshell and discard missing_commands).
        while IFS= read -r entry; do
            [ -n "$entry" ] || continue
            case "$entry" in
                soft:*)
                    entry=${entry#soft:}
                    warn "Optional ${entry%%:*} command not available: ${entry#*:}"
                    ;;
                core:*) missing_commands="$missing_commands${entry#core:} " ;;
                *) warn "Optional ${entry%%:*} command not available: ${entry#*:}" ;;
            esac
        done <<EOF
$(deps_missing_commands "$tiers" 2>/dev/null || true)
EOF
    else
        for cmd in bash dialog sed awk grep cut tr head sort find; do check_command "$cmd" || missing_commands="$missing_commands$cmd "; done
    fi
    if ! check_command curl && ! check_command wget; then
        warn "Neither curl nor wget is available; network features will be unavailable."
    fi
    if [ -n "$missing_commands" ]; then
        warn "Commands still missing after the dependency step: $missing_commands"
        warn "Menus that need them report their tool as unavailable; the rest of systui works normally."
        if [ "${SYSTUI_DEPS_STRICT:-0}" = "1" ]; then
            error "Missing required commands: $missing_commands"
        fi
    fi
    deps_report_skipped
    success "Dependency check finished"
}

install_project() {
    info "Installing systui to $LIB_DIR..."
    if [ "$PROJECT_DIR" = "$LIB_DIR" ]; then error "Refusing to install: the source directory and \$LIB_DIR are the same path ($LIB_DIR). Run install.sh from a separate checkout, or set INSTALL_PREFIX to another prefix."; fi
    mkdir -p "$BIN_DIR"
    # Build the new tree beside the old one and swap at the end. The previous
    # installation (which includes the update.sh the user may be running) stays
    # intact if the copy fails part-way, instead of being deleted up front.
    local stage="$LIB_DIR.new.$$" backup="$LIB_DIR.old.$$"
    rm -rf -- "$stage" "$backup"
    mkdir -p "$stage" || error "Could not create the staging directory $stage"
    if ! cp -r "$PROJECT_DIR/src" "$stage/"; then
        rm -rf -- "$stage"; error "Could not copy src into $stage"
    fi
    if [ -d "$PROJECT_DIR/share" ] && ! cp -r "$PROJECT_DIR/share" "$stage/"; then
        rm -rf -- "$stage"; error "Could not copy share into $stage"
    fi
    if [ -d "$PROJECT_DIR/docs" ] && ! cp -r "$PROJECT_DIR/docs" "$stage/"; then
        rm -rf -- "$stage"; error "Could not copy docs into $stage"
    fi
    if [ -f "$stage/share/homebrew/install-homebrew-root.sh" ]; then chmod 0755 "$stage/share/homebrew/install-homebrew-root.sh"; fi
    if [ -f "$stage/share/homebrew/systui-brew-path.sh" ]; then chmod 0755 "$stage/share/homebrew/systui-brew-path.sh"; fi
    if [ -f "$stage/share/systui-pm-path.sh" ]; then chmod 0755 "$stage/share/systui-pm-path.sh"; fi
    if [ -f "$stage/src/python/systui_python_bridge.sh" ]; then chmod 0755 "$stage/src/python/systui_python_bridge.sh"; fi
    if [ -f "$stage/src/python/systui_dialog.py" ]; then chmod 0755 "$stage/src/python/systui_dialog.py"; fi
    if [ -e "$LIB_DIR" ]; then
        if ! mv -- "$LIB_DIR" "$backup"; then
            rm -rf -- "$stage"
            error "Could not move the existing $LIB_DIR aside; nothing was changed"
        fi
    fi
    if ! mv -- "$stage" "$LIB_DIR"; then
        [ -e "$backup" ] && mv -- "$backup" "$LIB_DIR"
        rm -rf -- "$stage"
        error "Could not install the new tree at $LIB_DIR (previous installation restored)"
    fi
    rm -rf -- "$backup"
    if [ -f "$LIB_DIR/share/homebrew/install-homebrew-root.sh" ]; then chmod 0755 "$LIB_DIR/share/homebrew/install-homebrew-root.sh"; fi
    if [ -f "$LIB_DIR/share/homebrew/systui-brew-path.sh" ]; then chmod 0755 "$LIB_DIR/share/homebrew/systui-brew-path.sh"; fi
    if [ -f "$LIB_DIR/share/systui-pm-path.sh" ]; then chmod 0755 "$LIB_DIR/share/systui-pm-path.sh"; fi
    if [ -f "$LIB_DIR/src/python/systui_python_bridge.sh" ]; then chmod 0755 "$LIB_DIR/src/python/systui_python_bridge.sh"; fi
    if [ -f "$LIB_DIR/src/python/systui_dialog.py" ]; then chmod 0755 "$LIB_DIR/src/python/systui_dialog.py"; fi
    if [ -f "$PROJECT_DIR/update.sh" ]; then install -m 0755 "$PROJECT_DIR/update.sh" "$LIB_DIR/update.sh"; ln -sfn "$LIB_DIR/update.sh" "$BIN_DIR/systui-update"; fi
    local state_dir="${SYSTUI_STATE_DIR:-/etc/systui}" source_url="" source_branch=""
    mkdir -p "$state_dir"
    if command -v git >/dev/null 2>&1 && git -C "$PROJECT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        source_url=$(git -C "$PROJECT_DIR" remote get-url origin 2>/dev/null || true)
        source_branch=$(git -C "$PROJECT_DIR" symbolic-ref --quiet --short HEAD 2>/dev/null || true)
        printf '%s\n' "$(git -C "$PROJECT_DIR" rev-parse --show-toplevel)" > "$state_dir/source-dir"
        [ -n "$source_url" ] && printf '%s\n' "$source_url" > "$state_dir/source-url"
        [ -n "$source_branch" ] && printf '%s\n' "$source_branch" > "$state_dir/source-branch"
        chmod 0644 "$state_dir"/source-* 2>/dev/null || true
    fi
    success "Project files installed to $LIB_DIR"
}

create_executable() {
    local wrapper_tmp="$BIN_DIR/.systui.$$"
    info "Creating the latest executable wrapper..."
    rm -f -- "$wrapper_tmp"
    cat > "$wrapper_tmp" << 'WRAPPER'
#!/bin/sh
# systui is implemented in Bash. This POSIX preamble lets the launcher be
# started by sh, dash, zsh, ash, ksh or any other shell and re-execs Bash
# before any Bash-only syntax is parsed.
if [ -z "${BASH_VERSION:-}" ]; then
    if ! command -v bash >/dev/null 2>&1; then
        printf '%s\n' 'systui requires Bash. Install it (apk add bash, apt-get install bash, ...) and retry.' >&2
        exit 127
    fi
    exec bash "$0" "$@"
fi
LIBDIR="__SYSTUI_LIBDIR__"
SYSTUI_LIBDIR="$LIBDIR"
export SYSTUI_LIBDIR

startup_die() {
    printf 'systui: startup failed: %s\n' "$*" >&2
    exit 1
}
startup_stage() {
    [ "${SYSTUI_DEBUG_STARTUP:-0}" = 1 ] && printf 'systui: startup: %s\n' "$*" >&2 || true
}

startup_stage "loading config"
. "$LIBDIR/src/core/config.sh" || startup_die "could not load core/config.sh"
startup_stage "loading TUI widgets"
. "$LIBDIR/src/core/tui-widgets.sh" || startup_die "could not load core/tui-widgets.sh"
startup_stage "loading common helpers"
. "$LIBDIR/src/core/common.sh" || startup_die "could not load core/common.sh"
startup_stage "loading feature loader"
. "$LIBDIR/src/core/loader.sh" || startup_die "could not load core/loader.sh"
startup_stage "loading features"
systui_load_features || startup_die "feature loading failed"
startup_stage "detecting platform"
detect_pm || startup_die "package manager detection failed"
detect_init || startup_die "init detection failed"
detect_distro || startup_die "distribution detection failed"
BACKTITLE="${SYSTUI_ENVIRONMENT:-linux} · systui v${SYSTUI_VERSION:-dev}"
export BACKTITLE
require_root || startup_die "root privileges are required"

# A terminal UI only needs somewhere to draw (stdout) and a terminal for
# input. dialog itself reads keystrokes from the tty device, so a launcher that
# pipes stdin in (an app exec channel, `... | systui`) still works; the strict
# three-descriptor gate did not, and refused to start on a host that had
# "tty yes/no/yes". Missing descriptors are attached to /dev/tty when one
# exists; only a process with no controlling terminal is a real error.
systui_ensure_tty() {
    local fd
    for fd in 0 1 2; do
        eval "[ -t $fd ]" && continue
        if (: < /dev/tty) 2>/dev/null; then
            eval "exec $fd<>/dev/tty"
        fi
    done
}

systui_startup_check() {
    command -v "$DIALOG" >/dev/null 2>&1 || startup_die "dialog executable not found: $DIALOG"
    systui_ensure_tty
    [ -n "${TERM:-}" ] || startup_die "TERM is not set"
    # stdout/stderr carry the interface and stdin is its input. Reattached
    # descriptors above also satisfy this; only a process with no terminal at
    # all reaches the message.
    [ -t 1 ] || [ -t 2 ] || startup_die "neither stdout nor stderr is a terminal — start systui from an interactive terminal"
    [ -t 0 ] || [ -t 2 ] || startup_die "neither stdin nor stderr is a terminal — start systui from an interactive terminal"
    if command -v tput >/dev/null 2>&1 && ! tput cols >/dev/null 2>&1; then
        startup_die "terminal type '$TERM' has no usable terminfo entry"
    fi
}

systui_diagnose() {
    printf 'systui diagnostics\n'
    printf '  library: %s\n' "$LIBDIR"
    printf '  version: %s\n' "${SYSTUI_VERSION:-unknown}"
    printf '  uid: %s\n' "$(id -u 2>/dev/null || echo unknown)"
    printf '  TERM: %s\n' "${TERM:-unset}"
    printf '  tty stdin/stdout/stderr: %s/%s/%s\n' "$([ -t 0 ] && echo yes || echo no)" "$([ -t 1 ] && echo yes || echo no)" "$([ -t 2 ] && echo yes || echo no)"
    printf '  dialog: %s\n' "$(command -v "$DIALOG" 2>/dev/null || echo missing)"
    printf '  runtime: %s\n' "${SYSTUI_ENVIRONMENT:-unknown}"
    printf '  init: %s\n' "${INIT:-unknown}"
    printf '  init provider: %s\n' "${SYSTUI_INIT_PROVIDER:-unknown}"
    printf '  package manager: %s\n' "${PM:-unknown}"
    printf '  distro: %s\n' "${DISTRO:-unknown}"
    printf '  logfile: %s\n' "${LOGFILE:-unknown}"
}

case "${1:-}" in
    --diagnose|--doctor) systui_diagnose; exit 0 ;;
esac

systui_startup_check
tui_refresh_terminal_size >/dev/null
startup_stage "opening main menu"
main_menu() {
    while true; do
        local choice runtime rc
        runtime="${SYSTUI_ENVIRONMENT:-unknown}"
        choice=$(tui_menu "Main Menu" "Runtime: $runtime  ·  Init: ${INIT:-unknown}  ·  Packages: ${PM:-unknown}\n\nPick a section to manage this host." \
            health "System Health & diagnostics" \
            ish_aok "iSH-AOK Tools" \
            rootfs "Root Filesystems — build, enter and manage" \
            config "System Configuration" \
            smart "Smart Tools — auto-fix & adjustable settings" \
            quit "Quit")
        rc=$?
        case "$rc" in
            0) ;;
            1|255) return 0 ;;
            *)
                printf 'systui: dialog failed to open the main menu (exit %s)\n' "$rc" >&2
                [ -n "$choice" ] && printf '%s\n' "$choice" >&2
                return "$rc"
                ;;
        esac
        case "$choice" in
            health) tui_call_menu menu_health "System Health" ;;
            ish_aok) tui_call_menu menu_ish_aok_tools "iSH-AOK Tools" ;;
            rootfs) tui_call_menu menu_rootfs "Root Filesystems" ;;
            config) tui_call_menu menu_sysconfig "System Configuration" ;;
            smart) tui_call_menu menu_smart_tools "Smart Tools" ;;
            quit) return ;;
            *) printf 'systui: unexpected main-menu selection: %s\n' "$choice" >&2; return 1 ;;
        esac
    done
}
main_menu
WRAPPER
    local lib_dir_escaped
    lib_dir_escaped=$(printf '%s' "$LIB_DIR" | sed -e 's/[\\&|]/\\&/g')
    sed -i "s|__SYSTUI_LIBDIR__|$lib_dir_escaped|g" "$wrapper_tmp"
    install -m 0755 "$wrapper_tmp" "$BIN_DIR/systui"
    rm -f -- "$wrapper_tmp"
    success "Executable installed/replaced at $BIN_DIR/systui"
    if [ -f "$LIB_DIR/src/python/systui_python.py" ]; then
        local py_wrapper="$BIN_DIR/.systui-python.$$"
        cat > "$py_wrapper" <<'PYWRAPPER'
#!/bin/sh
# systui-python: run the alternative Python/curses front door from this
# installation's library tree, never from a different systui on the host.
SYSTUI_LIBDIR="__SYSTUI_LIBDIR__"
export SYSTUI_LIBDIR
exec python3 "$SYSTUI_LIBDIR/src/python/systui_python.py" "$@"
PYWRAPPER
        sed -i "s|__SYSTUI_LIBDIR__|$lib_dir_escaped|g" "$py_wrapper"
        install -m 0755 "$py_wrapper" "$BIN_DIR/systui-python"
        rm -f -- "$py_wrapper"
        success "Alternative Python front door installed at $BIN_DIR/systui-python"
    fi
    if [ -f "$LIB_DIR/src/provision/provision-ultimate.sh" ]; then
        local prov_wrapper="$BIN_DIR/.systui-provision.$$"
        cat > "$prov_wrapper" <<'PROVWRAPPER'
#!/bin/sh
# systui-provision: build and configure a rootfs with this installation's engine.
SYSTUI_LIBDIR="__SYSTUI_LIBDIR__"
export SYSTUI_LIBDIR
exec bash "$SYSTUI_LIBDIR/src/provision/provision-ultimate.sh" "$@"
PROVWRAPPER
        sed -i "s|__SYSTUI_LIBDIR__|$lib_dir_escaped|g" "$prov_wrapper"
        install -m 0755 "$prov_wrapper" "$BIN_DIR/systui-provision"
        rm -f -- "$prov_wrapper"
        success "Rootfs provisioner installed at $BIN_DIR/systui-provision"
    fi
}

create_manpage() {
    mkdir -p "$INSTALL_PREFIX/share/man/man1"
    cat > "$INSTALL_PREFIX/share/man/man1/systui.1" << 'MANPAGE'
.TH SYSTUI 1 "2026-08-30" "systui __SYSTUI_VERSION__" "User Commands"
.SH NAME
systui \- Linux System Administration Terminal UI
.SH SYNOPSIS
.B systui
.SH DESCRIPTION
systui is a terminal-based user interface for Linux system configuration, provisioning, and management.
.SH ALTERNATIVE FRONT DOOR
.B systui-python
provides an alternative Python/curses front door using the same Bash feature
stack. Run it with --list, --status or --version for non-interactive output.
.SH REQUIREMENTS
Root access, Bash, dialog, Python 3, and standard Unix tools.
MANPAGE
    # Escape the replacement: a version containing / & or \ would abort or
    # corrupt the page after the tree had already been installed.
    _version_escaped=$(printf '%s' "$SYSTUI_VERSION" | sed 's/[\\&|]/\\&/g')
    sed -i "s/__SYSTUI_VERSION__/$_version_escaped/g" "$INSTALL_PREFIX/share/man/man1/systui.1"
}

cleanup() {
    [ -x "$BIN_DIR/systui" ] || error "Failed to create systui executable"
    if ! command -v systui >/dev/null 2>&1; then warn "systui not in PATH. Add $BIN_DIR to PATH."; fi
    success "Installation complete!"
}

main() {
    local deps_only=0 print_deps=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --deps-only) deps_only=1 ;;
            --print-deps) print_deps=1 ;;
            --dry-run) SYSTUI_DEPS_DRY_RUN=1; SYSTUI_DRY_RUN=1 ;;
            # Exported, not merely assigned: the flag is accepted for
            # compatibility with callers that pass it through (core is the
            # default dependency tier), so it is part of the environment.
            --minimal) export SYSTUI_MINIMAL_DEPS=1 ;;
            --no-deps) SYSTUI_SKIP_DEPS=1 ;;
            -h|--help) usage; return 0 ;;
            *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; return 2 ;;
        esac
        shift
    done
    if [ "$print_deps" -eq 1 ]; then
        # No root, no system change: print what this host needs.
        _pm="${SYSTUI_PM_OVERRIDE:-$(detect_pm)}"
        if [ -z "$_pm" ]; then
            printf 'Could not detect a package manager. Set SYSTUI_PM_OVERRIDE=<apt|apk|pacman|dnf|zypper|xbps|emerge>.\n' >&2
            return 1
        fi
        _pkgs=$(deps_package_list "$_pm" "$(deps_tiers)" core 2>/dev/null || true)
        if [ -z "$_pkgs" ]; then
            printf 'The dependency manifest produced no packages for %s.\n' "$_pm" >&2
            return 1
        fi
        # shellcheck disable=SC2086  # package names never contain whitespace
        deps_install_command "$_pm" $_pkgs || {
            printf 'No install command is defined for %s.\n' "$_pm" >&2
            return 1
        }
        printf '\n'
        return 0
    fi

    echo "========== systui Installation =========="
    echo "Version: $SYSTUI_VERSION"
    if [ "${SYSTUI_DRY_RUN:-0}" = "1" ]; then
        info "Dry run: nothing on the system will be changed (root not required)"
    else
        require_root
    fi
    install_dependencies
    if [ "${SYSTUI_DEPS_DRY_RUN:-0}" != "1" ]; then
        verify_dependencies
    fi
    if [ "$deps_only" -eq 1 ]; then
        success "Dependency setup complete (--deps-only)"
        return 0
    fi
    if [ "${SYSTUI_DRY_RUN:-0}" = "1" ]; then
        # The dependency step was only a preview; the project install must be
        # one too, otherwise --dry-run overwrites the installed tree.
        info "[dry-run] would install project files to $LIB_DIR"
        info "[dry-run] would install $BIN_DIR/systui and $BIN_DIR/systui-update"
        info "[dry-run] would write $SYSTUI_VERSION to the man page"
        success "Dry run complete; the system was not changed"
        return 0
    fi
    install_project
    create_executable
    create_manpage
    cleanup
}

main "$@"