#!/usr/bin/env bash
# Full xcross/xtool capabilities and Linux installability.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp
export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/log"
export SYSTUI_BT_CONF="$tmp/build-tools.conf" SYSTUI_BT_PROFILE="$tmp/profile.sh"
export SYSTUI_CONFIG_DIR="$tmp/etc"
mkdir -p "$SYSTUI_CONFIG_DIR" "$tmp/xcross-bin" "$tmp/xcross-lib" "$tmp/xtool-bin" "$tmp/bin"
for b in usbmuxd ideviceinfo clang git curl ld64.lld lld fusermount3; do
    : > "$tmp/bin/$b"; chmod +x "$tmp/bin/$b"
done
export PATH="$tmp/bin:$PATH"
: > "$SYSTUI_LOGFILE"

log() { :; }
warn() { :; }
tui_msg() { :; }
tui_text() { cat -- "$2" > "$tmp/last-text"; }
tui_yesno() { return "${YESNO_RC:-0}"; }
tui_input() { printf '%s\n' "${INPUT_RC:-$3}"; }
tui_hint_line() { :; }
tui_capture_menu() { local -n _c=$1; _c=${MENU_CHOICE:-back}; }
tui_menu_no_tags() { queue_next "$tmp/menu-queue"; }
tui_check() { printf '"xfce"\n'; }
queue_next() {
    local file="$1" line=''
    [ -f "$file" ] || { printf 'back\n'; return 0; }
    IFS= read -r line < "$file" || line='back'
    tail -n +2 "$file" > "$file.next" 2>/dev/null || : > "$file.next"
    mv -f "$file.next" "$file"
    printf '%s\n' "$line"
}
queue_set() { local name="$1"; shift; printf '%s\n' "$@" > "$tmp/$name-queue"; }
run_cmd() {
    printf '%s\n' "$*" >> "$tmp/runs"
    case "$1" in
        "Install xtool binary"|"Download xtool AppImage"*)
            : > "${@: -1}"
            [ "$1" = "Install xtool binary" ] && chmod +x "${@: -1}" ;;
    esac
    return 0
}
xcross() { :; }
xtool() { :; }
is_pkg_installed() { return 0; }
pm_install() { printf 'PM %s\n' "$*" >> "$tmp/runs"; }
pm_remove() { printf 'RM %s\n' "$*" >> "$tmp/runs"; }
local_pkg_map() { printf '%s\n' "$*"; }
parse_package_input() { local -n _a=$2; read -ra _a <<< "$1"; }
systui_refresh_cmd_status() { :; }
uname() { [ "$1" = -s ] && printf 'Linux' || command uname "$@"; }
swift() {
    case "${1:-}" in
        --version) printf 'Swift version 6.4.3 (swift-6.4.3-RELEASE)\n' ;;
        *) /usr/bin/swift "$@" ;;
    esac
}
: > "$tmp/runs"
export -f log warn tui_msg tui_text tui_yesno tui_input tui_hint_line \
    tui_capture_menu tui_menu_no_tags tui_check queue_next queue_set \
    run_cmd is_pkg_installed pm_install pm_remove local_pkg_map \
    parse_package_input systui_refresh_cmd_status uname swift xcross xtool

# shellcheck disable=SC1090
. "$ROOT/src/features/137-build-utilities.sh"
# shellcheck disable=SC1090
. "$ROOT/src/features/137-apple-ios-build-tools.sh"

check() { # <name> <condition...>
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"
    else printf 'FAIL - %s\n' "$name" >&2; exit 1; fi
}

check 'Swift 6.4+ prerequisite detection' bash -c '
    . "$1"
    [ "$(systui_bt_apple_swift_version)" = 6.4 ] || exit 1
    systui_bt_apple_swift_ok || exit 1
    swift() { printf "Swift version 6.3.1\n"; }
    ! systui_bt_apple_swift_ok
' _ "$ROOT/src/features/137-apple-ios-build-tools.sh"

check 'prerequisite report and native package map cover Linux device tooling' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    systui_bt_apple_prereq_report "$2/report"
    grep -Fq "Swift toolchain: 6.4" "$2/report" || exit 1
    grep -Fq "usbmuxd" "$2/report" || exit 1
    PM=apt; case " $(systui_bt_apple_prereq_pkgs) " in *" usbmuxd "*|*" libimobiledevice-utils "*) ;; *) exit 1 ;; esac
    PM=apk; case " $(systui_bt_apple_prereq_pkgs) " in *" libimobiledevice-tools "*) ;; *) exit 1 ;; esac
' _ "$ROOT" "$tmp"

check 'xcross installs on Linux via the official installer with configured dir and version' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    : > "$2/runs"
    systui_bt_config_set XCROSS_INSTALL_DIR "$2/xcross-bin"
    systui_bt_config_set XCROSS_VERSION v2.4.2
    : > "$2/xcross-bin/xcross"; chmod +x "$2/xcross-bin/xcross"
    systui_bt_install_one xcross
    grep -Fq "raw.githubusercontent.com/arxdeus/xcross/main/install.sh" "$2/runs" || exit 1
    grep -Fq "INSTALL_DIR=$2/xcross-bin" "$2/runs" || exit 1
    grep -Fq "XCROSS_VERSION=v2.4.2" "$2/runs" || exit 1
    grep -Fq "xcross setup" "$2/runs"
' _ "$ROOT" "$tmp"

check 'xtool installs on Linux via architecture-specific AppImage' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    : > "$2/runs"
    systui_bt_config_set XTOOL_INSTALL_DIR "$2/xtool-bin"
    systui_bt_config_set XTOOL_VERSION latest
    systui_bt_install_one xtool
    arch=$(command uname -m); case "$arch" in aarch64|arm64) arch=arm64 ;; *) arch=x86_64 ;; esac
    grep -Fq "xtool-$arch.AppImage" "$2/runs" || exit 1
    grep -Fq "$2/xtool-bin/xtool" "$2/runs" || exit 1
    [ -x "$2/xtool-bin/xtool" ]
' _ "$ROOT" "$tmp"

check 'removed launchers and runtime libs from configured install dirs' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    mkdir -p "$2/lib"
    : > "$2/xcross-bin/xcross"; : > "$2/xcross-bin/xcrun"
    : > "$2/lib/libdartaot.so"
    systui_bt_config_set XCROSS_INSTALL_DIR "$2/xcross-bin"
    systui_bt_remove_one xcross
    [ ! -e "$2/xcross-bin/xcross" ] && [ ! -e "$2/xcross-bin/xcrun" ] && [ ! -e "$2/lib/libdartaot.so" ]
' _ "$ROOT" "$tmp"

check 'xcross and xtool expose all new config keys in their settings and reports' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    for key in XCROSS_INSTALL_DIR XCROSS_INSTALL_METHOD XCROSS_XCODE_XIP XCROSS_CACHE_DIR XCROSS_OFFLINE XCROSS_TUNNEL_MODE; do
        case " $(systui_bt_row xcross | cut -d"|" -f12) " in *" $key "*) ;; *) echo "missing $key" >&2; exit 1 ;; esac
    done
    for key in XTOOL_VERSION XTOOL_INSTALL_DIR XTOOL_AUTH_MODE XTOOL_XCODE_XIP; do
        case " $(systui_bt_row xtool | cut -d"|" -f12) " in *" $key "*) ;; *) echo "missing $key" >&2; exit 1 ;; esac
    done
    systui_bt_config_set XCROSS_OFFLINE 1
    [ "$(systui_bt_config_get XCROSS_OFFLINE 0)" = 1 ]
' _ "$ROOT"

check 'xcross management menu covers setup, SDK, auth, config, cache, devices and frameworks' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    : > "$2/runs"
    queue_set menu setup sdk install auth clean config validate cache devices list inspect bundle flutter doctor swift new back back back back back back back back back back back back back back back
    INPUT_RC="$2/report.xip"
    : > "$INPUT_RC"
    systui_bt_xcross_menu
    grep -Fq "xcross sdk install $2/report.xip" "$2/runs" || exit 1
    grep -Fq "xcross auth clean" "$2/runs" || exit 1
    grep -Fq "xcross config validate" "$2/runs" || exit 1
    grep -Fq "xcross cache prune" "$2/runs" || exit 1
    grep -Fq "xcross inspect devices" "$2/runs" || exit 1
    grep -Fq "xcross inspect $2/report.xip" "$2/runs" || exit 1
    grep -Fq "xcross flutter doctor" "$2/runs" || exit 1
    grep -Fq "xcross swift new" "$2/runs"
' _ "$ROOT" "$tmp"

check 'xtool management menu covers setup, new, devices, install, uninstall, launch and ds' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    : > "$2/runs"
    queue_set menu setup new devices install uninstall launch ds back back back back back back back back
    INPUT_RC="com.example.app"
    systui_bt_xtool_menu
    grep -Fq "xtool setup" "$2/runs" || exit 1
    grep -Fq "xtool new com.example.app" "$2/runs" || exit 1
    grep -Fq "xtool devices" "$2/runs" || exit 1
    grep -Fq "xtool install com.example.app" "$2/runs" || exit 1
    grep -Fq "xtool uninstall com.example.app" "$2/runs" || exit 1
    grep -Fq "xtool launch com.example.app" "$2/runs" || exit 1
    grep -Fq "xtool ds" "$2/runs"
' _ "$ROOT" "$tmp"

check 'apple-ios preset wires both Linux-installable tools' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    row=$(awk -F"|" "\$1==\"apple-ios\"" <<< "$SYSTUI_BT_PRESETS")
    case "$row" in *xcross*xtool*) ;; *) exit 1 ;; esac
    systui_bt_preset_pkgs apple-ios
    case " $SYSTUI_BT_TOOLS " in *" xcross "*|*" xtool "*) ;; *) exit 1 ;; esac
' _ "$ROOT"

check 'manifest and CI wiring' bash -c '
    grep -Fxq "137-apple-ios-build-tools.sh" "$1/src/features/.load-order"
    grep -Fq "137-apple-ios-build-tools.sh" "$1/.github/workflows/ci.yml"
' _ "$ROOT"

check 'bootstrap exposes Xcode.xip guidance and shared config key' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    systui_bt_apple_xcode_guidance "$2/guide"
    grep -Fq "developer.apple.com/download/all/?q=Xcode" "$2/guide" || exit 1
    systui_bt_config_set APPLE_XCODE_XIP "$2/Xcode_27.1.xip"
    [ "$(systui_bt_apple_xcode_xip)" = "$2/Xcode_27.1.xip" ] || exit 1
' _ "$ROOT" "$tmp"

check 'one-command bootstrap installs tools, extracts SDK and prints next steps' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    : > "$2/runs"
    : > "$2/Xcode_27.1.xip"
    systui_bt_config_set APPLE_XCODE_XIP "$2/Xcode_27.1.xip"
    systui_bt_installed() { return 1; }
    systui_bt_install_one() { printf "INSTALL %s\n" "$1" >> "$tmp/runs"; }
    systui_bt_apple_bootstrap
    grep -Fq "INSTALL xcross" "$2/runs" || exit 1
    grep -Fq "INSTALL xtool" "$2/runs" || exit 1
    grep -Fq "xcross sdk install $2/Xcode_27.1.xip" "$2/runs" || exit 1
    grep -Fq "xtool setup" "$2/runs" || exit 1
    grep -Fq "NEXT STEPS" "$2/last-text"
' _ "$ROOT" "$tmp"

check 'build utilities menus expose the one-command Apple iOS bootstrap' bash -c '
    grep -Fq "appleios     \"Apple iOS one-command bootstrap" "$1/src/features/137-build-utilities.sh"
    grep -Fq "systui_bt_apple_bootstrap" "$1/src/features/137-build-utilities.sh"
    grep -Fq "One-command bootstrap: tools + Darwin Swift SDK" "$1/src/features/137-build-utilities.sh"
' _ "$ROOT"

check 'missing dependency detection distinguishes xcross and xtool requirements' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    export PATH="$2/empty-bin:/usr/bin:/bin"
    mkdir -p "$2/empty-bin"
    x=$(systui_bt_apple_missing_deps xcross)
    t=$(systui_bt_apple_missing_deps xtool)
    grep -Fxq 'bin:usbmuxd' <<< "$x" || exit 1
    ! grep -Fxq 'bin:fuse' <<< "$x" || exit 1
    grep -Fxq 'bin:fuse' <<< "$t" || exit 1
' _ "$ROOT" "$tmp"

check 'prereq install fails clearly when dependencies remain unresolved' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    export PATH="$2/empty-bin:/usr/bin:/bin"
    systui_bt_config_set APPLE_DEPS_AUTO_FIX 1
    ! systui_bt_apple_install_prereqs xcross || exit 1
    grep -Fq "MISSING DEPENDENCIES FOR xcross" "$2/last-text" || exit 1
    grep -Fq "https://swift.org/install/linux" "$2/last-text"
' _ "$ROOT" "$tmp"

check 'xcross install fails with dependency report when setup fails' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    : > "$2/xcross-bin/xcross"; chmod +x "$2/xcross-bin/xcross"
    systui_bt_config_set XCROSS_INSTALL_DIR "$2/xcross-bin"
    run_cmd() { case "$1" in *"xcross setup"*) return 1 ;; esac; return 0; }
    ! systui_bt_install_one xcross || exit 1
    grep -Fq "xcross setup failed" "$2/last-text"
' _ "$ROOT" "$tmp"

check 'xtool install fails with dependency report when AppImage cannot start' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    systui_bt_config_set XTOOL_INSTALL_DIR "$2/xtool-bin"
    run_cmd() { return 0; }
    printf "#!/bin/sh\nexit 1\n" > "$2/xtool-bin/xtool"; chmod +x "$2/xtool-bin/xtool"
    ! systui_bt_install_one xtool || exit 1
    grep -Fq "MISSING DEPENDENCIES FOR xtool" "$2/last-text"
' _ "$ROOT" "$tmp"

check 'Swift auto-installer unpacks toolchain and exports PATH' bash -c '
    . "$1/src/features/137-build-utilities.sh"
    . "$1/src/features/137-apple-ios-build-tools.sh"
    arch=$(command uname -m); case "$arch" in aarch64|arm64) arch=aarch64 ;; esac
    ver=$(systui_bt_config_get APPLE_SWIFT_VERSION 6.4.4)
    dest="$2/swift/swift-$ver-RELEASE-ubuntu24.04-$arch"
    run_cmd() { case "$1" in "Extract Swift"*) mkdir -p "$dest/usr/bin"; printf "#!/bin/sh\n" > "$dest/usr/bin/swift"; chmod +x "$dest/usr/bin/swift" ;; esac; return 0; }
    systui_bt_config_set APPLE_SWIFT_DIR "$2/swift"
    systui_bt_apple_install_swift
    [ -x "$dest/usr/bin/swift" ] || exit 1
    case ":$PATH:" in *":$dest/usr/bin:"*) ;; *) exit 1 ;; esac
' _ "$ROOT" "$tmp"

printf 'apple iOS build tools: all checks passed\n'
