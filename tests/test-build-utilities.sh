#!/usr/bin/env bash
# Build utilities manager: catalogue, config, dependencies, install/remove,
# xtool/xcross policies and System Configuration wiring.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$*"; }

export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/build.log"
export SYSTUI_BT_CONF="$tmp/build-tools.conf" SYSTUI_BT_PROFILE="$tmp/profile.sh"
: > "$SYSTUI_LOGFILE"
warn() { :; }
log() { :; }
tui_msg() { :; }
tui_text() { :; }
tui_yesno() { return 0; }
tui_input() { printf '%s' "$3"; }
tui_hint_line() { :; }
tui_capture_menu() { local -n _c=$1; _c=${MENU_CHOICE:-back}; }
tui_menu_no_tags() { :; }
tui_check() { printf 'make ninja\n'; }
tui_call_menu() { :; }
run_cmd() { shift; "$@" >> "$tmp/installed" 2>&1; }
is_pkg_installed() { grep -qx "$1" "$tmp/pkgs" 2>/dev/null; }
systui_refresh_cmd_status() { :; }
pm_install() { printf '%s\n' "$*" >> "$tmp/installed"; }
pm_remove() { printf 'REMOVE %s\n' "$*" >> "$tmp/installed"; }
local_pkg_map() { printf '%s\n' "$*"; }
: > "$tmp/pkgs"; : > "$tmp/installed"

# shellcheck disable=SC1090
. "$ROOT/src/features/126-ios-linuxkit-manager.sh"
# shellcheck disable=SC1090
. "$ROOT/src/features/137-build-utilities.sh"

count=0
for tag in make cmake ninja meson gcc clang pkg-config autotools source-tools ccache sccache xcross xtool; do
    row=$(systui_bt_row "$tag") || fail "missing row $tag"
    [ "$(printf '%s\n' "$row" | awk -F'|' '{print NF}')" -eq 12 ] || fail "bad columns $tag"
    count=$((count + 1))
done
[ "$count" -eq 13 ] || fail "expected 13 tools"
ok 'catalogue has 13 well-formed build tools'

for family in apt apk pacman dnf zypper xbps; do
    PM=$family
    for tag in make cmake ninja meson gcc clang pkg-config autotools source-tools ccache sccache; do
        systui_bt_pkgs_of "$tag" || fail "$family/$tag unavailable"
        [ -n "${SYSTUI_BT_OUT// }" ] || fail "$family/$tag empty"
    done
done
ok 'native tools map to packages on all 6 package-manager families'

PM=apt
systui_bt_pkgs_of ninja; [ "$SYSTUI_BT_OUT" = ninja-build ] || fail 'apt ninja mapping'
systui_bt_pkgs_of make; [ "$SYSTUI_BT_OUT" = make ] || fail 'apt make mapping'
systui_bt_pkgs_of xcross || true
[ "$SYSTUI_BT_OUT" = '*' ] || fail 'xcross has no native package'
ok 'per-family package mapping and pip/host-only tools'

systui_bt_config_set BT_JOBS 8 || fail 'config set failed'
[ "$(systui_bt_config_get BT_JOBS 1)" = 8 ] || fail 'config get failed'
grep -q "export BT_JOBS='8'" "$SYSTUI_BT_PROFILE" || fail 'profile export missing'
! systui_bt_config_set BAD_KEY value 2>/dev/null && ok 'unknown config key rejected' || fail 'unknown key accepted'
! systui_bt_config_set BT_JOBS '$(touch /pwned)' 2>/dev/null && ok 'shell metacharacters rejected' || fail 'unsafe value accepted'
systui_bt_config_set MAKEFLAGS '-j8' || fail 'flag with spaces rejected'
systui_bt_config_load
[ "$(systui_bt_config_get MAKEFLAGS)" = '-j8' ] || fail 'flag roundtrip failed'
ok 'settings persist in conf and profile with validation'

systui_bt_dependency_pkgs cmake
case " $SYSTUI_BT_OUT " in *' gcc '*|*' make '*) ;; *) fail "cmake deps: $SYSTUI_BT_OUT" ;; esac
printf 'gcc\nmake\n' > "$tmp/pkgs"
: > "$tmp/installed"
systui_bt_install_deps cmake
grep -q 'ninja-build' "$tmp/installed" || fail 'missing dependency not installed'
grep -q 'pkg-config' "$tmp/installed" || fail 'pkg-config dependency not installed'
! grep -qE '(^| )gcc( |$)' "$tmp/installed" || fail 'installed dependency reinstalled'
ok 'dependency resolution installs only missing packages'

: > "$tmp/installed"
systui_bt_install_one make
grep -q '^make$' "$tmp/installed" || fail 'make not installed'
systui_bt_remove_one make
grep -q 'REMOVE make' "$tmp/installed" || fail 'make not removed'
ok 'native tool install and remove'

systui_bt_pkgs_of xcross || true
[ "$SYSTUI_BT_OUT" = '*' ] || fail 'xcross has native package'
# xtool and xcross are now Linux-installable via 137-apple-ios-build-tools.sh
# (official installers); that behavior is covered by test-apple-ios-build-tools.sh.
ok 'xcross and xtool have no native distro package'

systui_bt_report "$tmp/report.txt"
grep -q 'GNU Make' "$tmp/report.txt" || fail 'report missing tool'
grep -q 'BT_JOBS' "$tmp/report.txt" || fail 'report missing settings'
grep -Fq 'buildtools   "Build utilities' "$ROOT/src/features/101-menu-consolidation.sh" || fail 'menu entry missing'
grep -Fq 'menu_build_utilities' "$ROOT/src/features/101-menu-consolidation.sh" || fail 'menu dispatch missing'
grep -Fqx '137-build-utilities.sh' "$ROOT/src/features/.load-order" || fail 'manifest missing'
ok 'status report and System Configuration wiring'

# Presets: catalogue, package collection, missing detection, targeted install
for tag in c-cpp llvm minimal ios caches; do
    row=$(awk -F'|' -v t="$tag" '$1==t' <<< "$SYSTUI_BT_PRESETS")
    [ -n "$row" ] || fail "missing preset $tag"
done
systui_bt_preset_pkgs c-cpp
case " $SYSTUI_BT_OUT " in *' make '*|*' cmake '*|*' ninja-build '*|*' gcc '*) ;; *) fail "c-cpp preset packages: $SYSTUI_BT_OUT" ;; esac
printf 'make
build-essential
' > "$tmp/pkgs"
: > "$tmp/installed"
systui_bt_preset_install c-cpp missing
grep -q 'cmake' "$tmp/installed" || fail 'preset did not install missing cmake'
! grep -qE '(^| )make( |$)' "$tmp/installed" || fail 'preset reinstalled make'
[ "$(systui_bt_config_get BT_JOBS)" = 1 ] || fail 'preset config default not applied'
systui_bt_preset_install llvm all
grep -q 'clang' "$tmp/installed" || fail 'llvm preset did not install clang'
[ "$(systui_bt_config_get CC)" = clang ] || fail 'llvm preset did not set CC'
grep -Fq 'presets      "Install a ready-made build toolchain preset"' "$ROOT/src/features/137-build-utilities.sh" || fail 'presets menu entry missing'
ok 'presets install missing packages and apply defaults'

# Regressions: config keys must be split (local IFS='|' must not leak), and
# package lists must be passed as separate argv elements to local_pkg_map.
tui_menu_no_tags() { printf '%s\n' "$*" > "$tmp/menu-args"; printf 'back\n'; }
systui_bt_tool_config_menu cmake
map_args=$(cat "$tmp/menu-args")
case " $map_args " in *' CMAKE_GENERATOR '*|*' CMAKE_BUILD_TYPE '*) ;; *) fail "config keys not split: $map_args" ;; esac
local_pkg_map() { printf '%s\n' "$#" > "$tmp/map-argc"; printf '%s\n' "$*"; }
: > "$tmp/installed"
systui_bt_preset_install c-cpp missing
[ "$(cat "$tmp/map-argc")" -gt 1 ] || fail 'preset passed packages as one argument'
MENU_CHOICE=presets
tui_check() { printf '"make ninja"\n'; }
: > "$tmp/installed"
menu_build_utilities_install
[ "$(cat "$tmp/map-argc")" -gt 1 ] || fail 'multi-select passed packages as one argument'
ok 'config keys and package arrays split correctly'

# Production loader: top-level `declare -A` must be global (declare -gA),
# otherwise sourcing features inside systui_load_features makes the maps local
# and they vanish before any menu is drawn.
loader_out=$(bash -c '
    export SYSTUI_LIBDIR="'"$ROOT"'" SYSTUI_TMP="'"$tmp"'"
    . "$SYSTUI_LIBDIR/src/core/config.sh"
    . "$SYSTUI_LIBDIR/src/core/tui-widgets.sh"
    . "$SYSTUI_LIBDIR/src/core/common.sh"
    . "$SYSTUI_LIBDIR/src/core/loader.sh"
    systui_load_features
    for n in CAT_APPS CAT_COLLECTIONS APT_CANDIDATES SYSTUI_DESKTOP_ROWS SYSTUI_DESKTOP_UTILS SYSTUI_BT_ROWS SYSTUI_BT_CFG; do
        declare -p "$n" >/dev/null 2>&1 || echo "MISSING $n"
    done
    printf "rows=%s\n" "${#SYSTUI_BT_ROWS[@]}"
' 2>/dev/null)
[ "$loader_out" = 'rows=13' ] || fail "feature maps not global after loader: $loader_out"
ok 'feature catalogues survive the production feature loader'

# Per-tool management: reset, verify, dependency submenu and tool extras.
systui_bt_config_set BT_JOBS 6
systui_bt_config_set CMAKE_GENERATOR Ninja
tui_yesno() { return 0; }
systui_bt_tool_reset cmake
[ "$(systui_bt_config_get BT_JOBS 1)" = 6 ] || fail 'reset removed another tool setting'
[ "$(systui_bt_config_get CMAKE_GENERATOR Unix)" = Unix ] || fail 'reset did not restore default'
run_cmd() { shift; printf 'RUN %s\n' "$*" >> "$tmp/actions"; printf 'RUN %s\n' "$*"; return 0; }
systui_bt_verify make
grep -q 'RUN make --version' "$tmp/actions" || fail 'verify did not run the tool'
printf 'stats\n' > "$tmp/e1"
tui_menu_no_tags() { IFS= read -r c < "$tmp/e1"; printf '%s\n' "$c"; }
systui_bt_tool_extras_menu ccache
grep -q 'RUN ccache -s' "$tmp/actions" || fail 'ccache stats action missing'
printf 'clear\n' > "$tmp/e1"
systui_bt_tool_extras_menu ccache
grep -q 'RUN ccache -C' "$tmp/actions" || fail 'ccache clear action missing'
printf 'sdk\n' > "$tmp/e1"
systui_bt_tool_extras_menu xcross
ok 'per-tool configuration, reset, verification and management actions'

printf 'build utilities: all checks passed\n'
