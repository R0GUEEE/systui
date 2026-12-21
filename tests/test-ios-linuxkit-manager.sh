#!/usr/bin/env bash
# Guards for the iOS LinuxKit manager feature:
#   * the module is registered and loads before the ARG_MAX cleanup pass;
#   * the System Configuration front door keeps every shipped entry and adds
#     exactly one (so a future base-menu change cannot silently drop a section);
#   * the helpers that decide what to install, what an image is called and what
#     architecture an archive carries behave honestly on partial hosts;
#   * every menu it owns keeps the dialog argument shape (tag/description pairs
#     for tui_menu, triplets for radiolist/checklist) -- the failure mode that
#     has broken these menus more than once.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
module_name='126-ios-linuxkit-manager.sh'
module="$repo_root/src/features/$module_name"
manifest="$repo_root/src/features/.load-order"
base_file="$repo_root/src/features/101-menu-consolidation.sh"
integration="$repo_root/src/features/129-ish-aok-sysconfig-integration.sh"

[ -f "$module" ] || { echo "missing $module" >&2; exit 1; }
bash -n "$module"

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
pass() { printf '  ok: %s\n' "$1"; }

###############################################################################
# Manifest wiring
###############################################################################
grep -Fxq "$module_name" "$manifest" || fail 'module is not listed in .load-order'
last=$(grep -vE '^[[:space:]]*(#|$)' "$manifest" | tail -n1)
case "$last" in
    *-rootfs-ish-argmax-cleanup.sh) ;;
    *) fail "ARG_MAX cleanup is no longer last: $last" ;;
esac
mine=$(grep -nFx "$module_name" "$manifest" | cut -d: -f1)
argmax=$(grep -nF "$last" "$manifest" | cut -d: -f1)
[ -n "$mine" ] && [ -n "$argmax" ] && [ "$mine" -lt "$argmax" ] \
    || fail 'module must load before the ARG_MAX cleanup pass'
pass 'manifest ordering'

# The alias helper has to be reachable when the feature is sourced standalone.
grep -Fq 'src/core/alias.sh' "$module" || fail 'missing standalone alias.sh preamble'
pass 'standalone alias preamble'

# Modern features must not export Bash functions.
if grep -nE '^[[:space:]]*export[[:space:]]+-f([[:space:]]|$)' "$module"; then
    fail 'module exports Bash functions'
fi
pass 'no exported functions'

###############################################################################
# Rootfs ownership and Config separation
###############################################################################
[ -f "$integration" ] || fail 'missing late iSH-AOK/iOS-linuxkit integration layer'
bash -n "$integration"

grep -Fq 'menu_rootfs()' "$integration" || fail 'late integration does not own the Rootfs menu'
# Rootfs groups iSH-AOK applications under one iOS-linuxkit entry; the
# iOS-linuxkit front door in turn owns the AOT JIT pipeline.
grep -Fq 'ish       "iSH-AOK — AOT, Bedrock-AOK, app roots and iOS-linuxkit"' "$integration" || fail 'Rootfs does not expose the iSH-AOK group'
grep -Fq 'ioskit     "iOS-linuxkit — runtime, guest images, AOT and tuning"' "$integration" || fail 'iSH-AOK group does not expose the combined runtime and AOT tool'
grep -Fq 'tui_call_menu menu_ios_linuxkit "iOS-linuxkit / AOT JIT"' "$integration" || fail 'Rootfs combined entry is not dispatched'
grep -Fq 'aot      "AOT JIT — guided pipeline, stages, workspace and status"' "$integration" || fail 'Unified iOS-linuxkit menu does not expose the AOT pipeline'
# The System Configuration front door must not grow its own iOS-Linuxkit entry.
# Only $base_file is inspected: the Rootfs integration owns the AOT section,
# so include it only in the route assertions above, not in this legacy check.
if grep -Eq '^[[:space:]]*aok[[:space:]]+.*iSH-AOK / iOS LinuxKit|^[[:space:]]*ioskit[[:space:]]+.*iOS-linuxkit' "$base_file"; then
    fail 'iOS-linuxkit leaked back into System Configuration'
fi
if grep -q '^menu_sysconfig()' "$module"; then
    fail 'iOS-linuxkit manager still overrides System Configuration'
fi
pass 'iOS-linuxkit is owned by Rootfs and absent from Config'

grep -q '^menu_ios_linuxkit()' "$integration" || fail 'iOS-linuxkit front door is missing from the Rootfs integration'
grep -Fq 'systui_ioskit' "$module" || fail 'manager helpers are missing'
grep -Fq 'rcarmo/ios-linuxkit' "$module" || fail 'upstream reference is missing'
pass 'manager wiring'

###############################################################################
# Helper behaviour (module sourced directly)
###############################################################################
export SYSTUI_IOSKIT_CONF="$tmp/ios-linuxkit.conf"
export SYSTUI_TMP_ROOT="$tmp"
# shellcheck disable=SC1090
. "$module"
# The Rootfs menu (including the iOS-linuxkit front door) is owned by the late
# integration module, not by the manager module itself.
. "$integration"

# --- configuration round trip -------------------------------------------------
systui_ioskit_conf_set IOSKIT_BRANCH develop || fail 'conf_set rejected a known key'
systui_ioskit_conf_set IOSKIT_SRC_DIR "$tmp/src" || fail 'conf_set rejected a known key'
if systui_ioskit_conf_set NOT_OURS x 2>/dev/null; then fail 'conf_set accepted an unknown key'; fi
if systui_ioskit_conf_set IOSKIT_BRANCH "$(printf 'a\nb')" 2>/dev/null; then
    fail 'conf_set accepted a multi-line value'
fi
unset IOSKIT_BRANCH IOSKIT_SRC_DIR
systui_ioskit_load
[ "$IOSKIT_BRANCH" = develop ] || fail "settings did not reload (branch=$IOSKIT_BRANCH)"
[ "$IOSKIT_SRC_DIR" = "$tmp/src" ] || fail "settings did not reload (src=$IOSKIT_SRC_DIR)"
systui_ioskit_conf_unset IOSKIT_BRANCH
systui_ioskit_load
[ "$IOSKIT_BRANCH" = master ] || fail 'conf_unset did not restore the default'
pass 'settings round trip'

# --- root filesystem pin precedence ------------------------------------------
[ "$(systui_ioskit_rootfs_pin_source)" = 'built-in release pin' ] \
    || fail 'built-in pin is not the last resort'

# The built-in pin must be a complete, self-consistent aarch64 pair: a version
# in the URL, a 64-character checksum, and the release name in one place so the
# version is not spelled out twice.
pin_url=$(systui_ioskit_rootfs_pin | cut -d' ' -f1)
pin_sha=$(systui_ioskit_rootfs_pin | cut -d' ' -f2)
case "$pin_url" in
    *alpine-minirootfs-[0-9]*-aarch64.tar.gz) ;;
    *) fail "built-in pin is not an aarch64 minirootfs: $pin_url" ;;
esac
case "$pin_sha" in
    ????????????????????????????????????????????????????????????????) ;;
    *) fail "built-in pin checksum is not a sha256: $pin_sha" ;;
esac
pin_version=${pin_url##*minirootfs-}
pin_version=${pin_version%-aarch64.tar.gz}
[ "$pin_version" = "$SYSTUI_IOSKIT_FALLBACK_ROOTFS_RELEASE" ] \
    || fail "pin URL ($pin_version) and release constant ($SYSTUI_IOSKIT_FALLBACK_ROOTFS_RELEASE) disagree"
pin=$(systui_ioskit_rootfs_pin)
case "$pin" in
    https://*' '*[0-9a-f]*) ;;
    *) fail "pin is not url+sha: $pin" ;;
esac
mkdir -p "$IOSKIT_SRC_DIR/app"
cat > "$IOSKIT_SRC_DIR/app/GuestARM64.xcconfig" <<'XCCONFIG'
// ARM64 Guest Architecture Configuration
GUEST_ARCH = arm64
ROOTFS_URL = example.test/alpine/v9/releases/aarch64/minirootfs-9.9-aarch64.tar.gz
ROOTFS_SHA256 = abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789
XCCONFIG
[ "$(systui_ioskit_xcconfig_get ROOTFS_SHA256)" = 'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789' ] \
    || fail 'xcconfig parsing failed'
if systui_ioskit_xcconfig_get NOT_A_KEY >/dev/null 2>&1; then
    fail 'xcconfig returned a value for a missing key'
fi
[ "$(systui_ioskit_rootfs_pin_source)" = 'checkout (app/GuestARM64.xcconfig)' ] \
    || fail 'checkout pin did not take precedence over the built-in pin'
IOSKIT_ROOTFS_URL='https://override.test/root.tar.gz'
[ "$(systui_ioskit_rootfs_pin_source)" = 'settings override' ] \
    || fail 'settings did not take precedence over the checkout pin'
unset IOSKIT_ROOTFS_URL
pass 'root filesystem pin precedence'

# --- archive architecture probe (mirrors the app downloader) ------------------
mkdir -p "$tmp/elf/bin"
python3 - "$tmp/elf/bin/busybox" <<'PY'
import struct, sys
h = bytearray()
h += b'\x7fELF' + bytes([2, 1, 1, 0]) + b'\x00' * 8
h += struct.pack('<HHIQQQIHHHHHH', 2, 183, 1, 0, 0, 0, 0, 64, 56, 0, 64, 0, 0)
open(sys.argv[1], 'wb').write(bytes(h))
PY
tar -czf "$tmp/arm.tar.gz" -C "$tmp/elf" ./bin/busybox
[ "$(systui_ioskit_archive_arch "$tmp/arm.tar.gz")" = aarch64 ] \
    || fail 'aarch64 archive was not recognised'
tar -czf "$tmp/empty.tar.gz" -C "$tmp" ioskit-does-not-exist 2>/dev/null || true
[ "$(systui_ioskit_archive_arch "$tmp/empty.tar.gz")" = unknown ] \
    || fail 'an archive without bin/busybox must probe as unknown'
pass 'archive architecture probe'

# --- image names --------------------------------------------------------------
for good in alpine-arm64-fakefs rootfs_v2 a b; do
    systui_ioskit_image_name_ok "$good" || fail "valid image name rejected: $good"
done
for bad in '' '.' '..' '../escape' 'a/b' '/abs'; do
    if systui_ioskit_image_name_ok "$bad"; then fail "unsafe image name accepted: $bad"; fi
done
pass 'image name validation'

# --- package mapping ----------------------------------------------------------
[ "$(systui_ioskit_pkg_for ninja apk)" = ninja-build ] || fail 'Alpine ninja mapping is wrong'
[ "$(systui_ioskit_pkg_for ninja pacman)" = ninja ] || fail 'pacman ninja mapping is wrong'
[ "$(systui_ioskit_pkg_for pkg-config apk)" = pkgconf ] || fail 'Alpine pkg-config mapping is wrong'
[ "$(systui_ioskit_pkg_for pkg-config apt)" = pkg-config ] || fail 'Debian pkg-config mapping is wrong'
[ -z "$(systui_ioskit_pkg_for clang unknownpm)" ] || fail 'unknown managers must not invent package names'
pass 'package name mapping'

# --- honest missing-requirement reporting ------------------------------------
(
    empty="$tmp/emptypath"
    mkdir -p "$empty"
    PATH="$empty"
    PM=apk
    # Every probe now reports missing, not unknown, because nothing is on PATH.
    reqs=$(systui_ioskit_missing_requirements)
    case "$reqs" in
        *'git git'*) ;;
        *) echo "missing git was not reported with its package" >&2; exit 1 ;;
    esac
    case "$reqs" in
        *'sqlite3-dev -'*) ;;
        *) echo "unavailable dev library was not reported honestly" >&2; exit 1 ;;
    esac
    plan=$(systui_ioskit_install_plan)
    case "$plan" in
        *ninja-build*) ;;
        *) echo "install plan omitted the mapped package name" >&2; exit 1 ;;
    esac
    for pkg in $plan; do
        if [ "$pkg" = '-' ]; then
            echo "install plan leaked a placeholder as a package" >&2
            exit 1
        fi
    done
)
pass 'missing requirements are reported honestly'

(
    empty="$tmp/emptypath2"
    mkdir -p "$empty"
    PATH="$empty"
    PM=''
    if systui_ioskit_install_plan >/dev/null 2>&1; then
        echo 'an unknown package manager produced an install plan' >&2
        exit 1
    fi
)
pass 'unknown package manager produces no install plan'

(
    empty="$tmp/emptypath3"
    mkdir -p "$empty"
    # A pkg-config binary that exists but reports nothing: the dev library is
    # "missing", never "unknown".
    cat > "$empty/pkg-config" <<'STUB'
#!/bin/sh
exit 1
STUB
    chmod +x "$empty/pkg-config"
    PATH="$empty"
    [ "$(systui_ioskit_devlib_state sqlite3)" = missing ] || \
        { echo 'dev library state was not missing' >&2; exit 1; }
)
pass 'dev library state distinguishes missing from unknown'

###############################################################################
# Menu argument shape
###############################################################################
(
    # shellcheck disable=SC1090
    . "$module"
    . "$repo_root/src/features/127-ios-linuxkit-autoconfig-aot.sh"
    . "$repo_root/src/features/132-ios-linuxkit-aot-utility.sh"
    tui_text() { :; }
    tui_msg() { :; }
    tui_yesno() { return 1; }
    tui_input() { return 1; }
    # No mirror probes: the menus must render on an offline host too.
    SYSTUI_IOSKIT_NO_NET=1
    export SYSTUI_IOSKIT_NO_NET
    # tui_capture_menu is called as: dest widget title text tag desc tag desc ...
    tui_capture_menu() {
        local dest="$1"
        shift 2
        [ "$#" -ge 2 ] || { echo 'menu without a title and text' >&2; return 9; }
        local rest=$(( $# - 2 ))
        if [ $(( rest % 2 )) -ne 0 ]; then
            echo "tui_capture_menu received $rest entry arguments (expected pairs)" >&2
            return 9
        fi
        printf -v "$dest" '%s' back
    }
    # tui_menu is called as: title text tag desc tag desc ...
    tui_menu() {
        local title="$1"
        shift 2
        if [ $(( $# % 2 )) -ne 0 ]; then
            echo "tui_menu received $# entry arguments (expected pairs)" >&2
            return 9
        fi
        printf '%s\n' "${1:-}"
    }

    # Every menu, so a re-nesting cannot leave a page unreachable.
    for fn in menu_ios_linuxkit systui_ioskit_status_menu systui_ioskit_setup_menu systui_ioskit_setup_config_menu \
              menu_ios_linuxkit_aot ios_aot_stages_menu systui_ioskit_guestfs_menu systui_ioskit_verify_menu systui_ioskit_settings_menu \
              systui_ioskit_source_menu systui_ioskit_build_menu systui_ioskit_maintenance_menu \
              systui_ioskit_settings_config_menu systui_ioskit_settings_guest_menu \
              systui_ioskit_settings_pin_menu systui_ioskit_images_menu systui_ioskit_image_add_menu \
              systui_ioskit_alpine_menu \
              systui_ioskit_run_menu systui_ioskit_session_menu systui_ioskit_host_menu \
              systui_ioskit_validation_menu systui_ioskit_app_menu systui_ioskit_app_guides_menu \
              systui_ioskit_aot_menu systui_ioskit_about systui_ioskit_pin_text ; do
        "$fn" >/dev/null 2>&1 || { echo "$fn failed under the stubbed widgets" >&2; exit 1; }
    done

    # No menu may grow past what the dialog shows at once: tui_geometry caps the
    # visible list at 14 entries, and a long list hides the entries at the
    # bottom (which is where the destructive ones live).
    #
    # The count comes from the tui_capture_menu call itself, not from the
    # reformatted output of `declare -f`, which re-wraps the arguments.
    for fn in menu_ios_linuxkit systui_ioskit_status_menu systui_ioskit_setup_menu systui_ioskit_setup_config_menu \
              systui_ioskit_guestfs_menu systui_ioskit_verify_menu systui_ioskit_settings_menu \
              systui_ioskit_source_menu systui_ioskit_build_menu systui_ioskit_maintenance_menu \
              systui_ioskit_settings_config_menu systui_ioskit_settings_guest_menu \
              systui_ioskit_settings_pin_menu systui_ioskit_images_menu systui_ioskit_image_add_menu \
              systui_ioskit_alpine_menu \
              systui_ioskit_run_menu systui_ioskit_session_menu systui_ioskit_host_menu \
              systui_ioskit_validation_menu systui_ioskit_app_menu systui_ioskit_app_guides_menu \
              systui_ioskit_aot_menu; do
        n=$(declare -f "$fn" | tr -d '\n' | sed 's/tui_capture_menu/\n&/' | tail -n1 \
            | sed 's/|| return.*//' | grep -o ' [a-z_][a-z0-9_]* "' | wc -l | tr -d ' ')
        [ -n "$n" ] || n=0
        if [ "$n" -gt 14 ]; then
            echo "$fn has $n entries; the dialog shows 14 and the rest are hidden" >&2
            exit 1
        fi
    done

    # tui_check takes tag/description triplets, never pairs.
    tui_check() {
        shift 2
        if [ $(( $# % 3 )) -ne 0 ]; then
            echo "tui_check received $# entry arguments (expected triplets)" >&2
            return 9
        fi
        printf '%s\n' "$1"
    }
    mkdir -p "$tmp/check/.git"
    IOSKIT_SRC_DIR="$tmp/check"
    systui_ioskit_run_gates || { echo 'gate chooser failed' >&2; exit 1; }

    IOSKIT_IMAGES_DIR="$tmp/images"
    mkdir -p "$IOSKIT_IMAGES_DIR/alpha"
    [ "$(systui_ioskit_choose_image)" = alpha ] || { echo 'image chooser returned the wrong tag' >&2; exit 1; }
    [ "$(systui_ioskit_choose_image allow-host)" = alpha ] || { echo 'image chooser lost the host option shape' >&2; exit 1; }
    mkdir -p "$tmp/no-images"
    IOSKIT_IMAGES_DIR="$tmp/no-images"
    if systui_ioskit_choose_image >/dev/null 2>&1; then
        echo 'empty image list should fail' >&2
        exit 1
    fi
)
pass 'menus keep the dialog argument shape'

###############################################################################
# Bind mount validation
###############################################################################
(
    # shellcheck disable=SC1090
    . "$module"
    for good in '/mnt/src=/tmp:ro' '/mnt/out=/tmp:rw' '/a=/b'; do
        systui_ioskit_bind_spec_ok "$good" || { echo "valid bind spec rejected: $good" >&2; exit 1; }
    done
    for bad in 'relative=/tmp' '/x=relative' 'no-equals' '/x=' '=tmp'; do
        if systui_ioskit_bind_spec_ok "$bad"; then
            echo "invalid bind spec accepted: $bad" >&2
            exit 1
        fi
    done
    # A readable report must name the mode and the failure for each entry.
    report=$(systui_ioskit_bind_mounts_state "/mnt/a=$tmp:ro,/mnt/b=/does/not/exist:rw")
    case "$report" in
        *'ro'*'ok'*) ;;
        *) echo 'bind report did not mark the good entry' >&2; exit 1 ;;
    esac
    case "$report" in
        *'does not exist'*) ;;
        *) echo 'bind report did not explain the missing host path' >&2; exit 1 ;;
    esac
)
pass 'bind mount validation'

###############################################################################
# Guest runs carry the session switches
###############################################################################
(
    # shellcheck disable=SC1090
    . "$module"
    run_cmd() { printf '%s\n' "$*"; }
    IOSKIT_BIND_MOUNTS='/mnt/x=/tmp:ro'
    IOSKIT_NETLINK=1
    out=$(systui_ioskit_guest_run "desc" /bin/true -f /img /bin/sh)
    case "$out" in
        *'ISH_BIND_MOUNTS=/mnt/x=/tmp:ro'*) ;;
        *) echo "bind mounts were not passed to the run: $out" >&2; exit 1 ;;
    esac
    case "$out" in
        *'ISH_NETLINK_STUB=1'*) ;;
        *) echo "the netlink switch was not passed to the run: $out" >&2; exit 1 ;;
    esac
    IOSKIT_BIND_MOUNTS=''
    IOSKIT_NETLINK=0
    out=$(systui_ioskit_guest_run "desc" /bin/true -f /img /bin/sh)
    case "$out" in
        *ISH_BIND_MOUNTS*|*ISH_NETLINK_STUB*)
            echo "a disabled switch was still exported: $out" >&2
            exit 1
            ;;
    esac
)
pass 'guest runs carry the session switches'

###############################################################################
# Gate list is grounded in the checkout
###############################################################################
(
    # shellcheck disable=SC1090
    . "$module"
    rows=$(systui_ioskit_gates_rows)
    case "$rows" in
        *'test-arm64-fcvt-vector'*) ;;
        *) echo 'the gate list lost the AdvSIMD gate' >&2; exit 1 ;;
    esac
    case "$rows" in
        *'test-xcode-gadget-guard'*) ;;
        *) echo 'the gate list lost the Xcode gadget guard' >&2; exit 1 ;;
    esac
    # Every row must have four fields, so the report cannot print a broken line.
    printf '%s\n' "$rows" | while IFS='|' read -r id label target note; do
        [ -n "$id" ] && [ -n "$label" ] && [ -n "$target" ] && [ -n "$note" ] || {
            echo "gate row is missing a field: $id|$label|$target|$note" >&2
            exit 1
        }
    done
    # With no checkout, availability must report "missing" rather than succeed.
    IOSKIT_SRC_DIR="$tmp/no-such-checkout"
    if systui_ioskit_gate_available test-arm64-upstream; then
        echo 'a gate was reported available without a Makefile' >&2
        exit 1
    fi
    mkdir -p "$IOSKIT_SRC_DIR"
    printf 'test-arm64-upstream: build-arm64-linux\n\t@true\n' > "$IOSKIT_SRC_DIR/Makefile"
    systui_ioskit_gate_available test-arm64-upstream \
        || { echo 'a declared gate was not detected' >&2; exit 1; }
    if systui_ioskit_gate_available test-arm64-does-not-exist; then
        echo 'an undeclared gate was reported available' >&2
        exit 1
    fi
)
pass 'gate list is grounded in the checkout'

###############################################################################
# New settings keys round trip and stay whitelisted
###############################################################################
(
    export SYSTUI_IOSKIT_CONF="$tmp/settings2.conf"
    # shellcheck disable=SC1090
    . "$module"
    systui_ioskit_conf_set IOSKIT_BIND_MOUNTS '/mnt/x=/tmp:ro' || { echo 'bind mounts not persisted' >&2; exit 1; }
    systui_ioskit_conf_set IOSKIT_NETLINK 1 || { echo 'netlink flag not persisted' >&2; exit 1; }
    systui_ioskit_conf_set IOSKIT_RUNTIME debug || { echo 'runtime preference not persisted' >&2; exit 1; }
    unset IOSKIT_BIND_MOUNTS IOSKIT_NETLINK IOSKIT_RUNTIME
    systui_ioskit_load
    [ "$IOSKIT_BIND_MOUNTS" = '/mnt/x=/tmp:ro' ] || { echo 'bind mounts did not reload' >&2; exit 1; }
    [ "$IOSKIT_NETLINK" = 1 ] || { echo 'netlink flag did not reload' >&2; exit 1; }
    [ "$IOSKIT_RUNTIME" = debug ] || { echo 'runtime preference did not reload' >&2; exit 1; }
    systui_ioskit_conf_set IOSKIT_ANYTHING x 2>/dev/null && { echo 'unknown key accepted' >&2; exit 1; }
    systui_ioskit_conf_unset IOSKIT_RUNTIME
    systui_ioskit_load
    [ "$IOSKIT_RUNTIME" = release ] || { echo 'runtime default not restored' >&2; exit 1; }
    :
)
pass 'session settings round trip'

###############################################################################
# Export path refuses what it cannot do
###############################################################################
(
    # shellcheck disable=SC1090
    . "$module"
    tui_msg() { printf 'MSG:%s\n' "$2"; }
    tui_yesno() { return 1; }
    tui_input() { return 1; }
    IOSKIT_IMAGES_DIR="$tmp/export-images"
    mkdir -p "$IOSKIT_IMAGES_DIR/one"
    IOSKIT_SRC_DIR="$tmp/empty-checkout"
    mkdir -p "$IOSKIT_SRC_DIR"
    # With no build tree there is no unfakefsify, and the message must say why.
    out=$(systui_ioskit_export_image) || true
    case "$out" in
        *'unfakefsify is not available'*) ;;
        *) echo "export did not explain the missing tool: $out" >&2; exit 1 ;;
    esac
    case "$out" in
        *libarchive*) ;;
        *) echo "export did not name the libarchive requirement: $out" >&2; exit 1 ;;
    esac
)
pass 'export reports a missing tool instead of failing silently'

###############################################################################
# The redraw cache must speed up menus without going stale
###############################################################################
(
    # shellcheck disable=SC1090
    . "$module"
    IOSKIT_IMAGES_DIR="$tmp/cache-images"
    rm -rf "$IOSKIT_IMAGES_DIR"
    mkdir -p "$IOSKIT_IMAGES_DIR/one"
    systui_ioskit_cache_warm
    [ "$(systui_ioskit_image_count)" = 1 ] || { echo 'cache missed the first count' >&2; exit 1; }
    # A cached read is intentional: the menu redraw cost is the reason it exists.
    mkdir -p "$IOSKIT_IMAGES_DIR/two"
    [ "$(systui_ioskit_image_count)" = 1 ] || { echo 'cached count changed without invalidation' >&2; exit 1; }
    # ... and every mutation path must clear it, which is what the actions do.
    systui_ioskit_cache_invalidate
    systui_ioskit_cache_warm
    [ "$(systui_ioskit_image_count)" = 2 ] || { echo 'invalidation did not refresh the count' >&2; exit 1; }

    # The architecture is resolved by the warm pass, because a command
    # substitution runs in its own process and could never cache it.
    _SYSTUI_IOSKIT_ARCH=''
    systui_ioskit_cache_warm
    [ -n "$_SYSTUI_IOSKIT_ARCH" ] || { echo 'the warm pass did not resolve the architecture' >&2; exit 1; }
    first="$_SYSTUI_IOSKIT_ARCH"
    [ "$(systui_ioskit_host_arch)" = "$first" ] || { echo 'cached architecture changed' >&2; exit 1; }
    # And it must still answer when the cache is cold.
    _SYSTUI_IOSKIT_ARCH=''
    [ "$(systui_ioskit_host_arch)" = "$first" ] || { echo 'cold architecture probe was wrong' >&2; exit 1; }

    # Every action that can change what the probes report must invalidate.
    for fn in systui_ioskit_import_tarball systui_ioskit_remove_image \
              systui_ioskit_settings_reset systui_ioskit_uninstall \
              systui_ioskit_source_update systui_ioskit_source_clone; do
        declare -f "$fn" | grep -q 'cache_invalidate' \
            || { echo "$fn does not invalidate the redraw cache" >&2; exit 1; }
    done
    :
)
pass 'redraw cache refreshes on mutation'

###############################################################################
# The manager must stay out of System Configuration: the Sysconfig -> Rootfs
# move (1c6bdb7 / f17b1e9) made Rootfs the owner, so there is no menu_sysconfig
# alias left to preserve. The previous check asserted an alias
# (_systui_menu_sysconfig_before_ioskit) that the move deleted, so it rejected
# the post-move design instead of guarding it.
(
    # shellcheck disable=SC1090
    menu_sysconfig() { :; }
    . "$module"
    if declare -F _systui_menu_sysconfig_before_ioskit >/dev/null; then
        echo 'the manager still captures the System Configuration menu' >&2
        exit 1
    fi
    case "$(declare -f menu_sysconfig)" in
        *ioskit*|*aok*)
            echo 'the manager redefined the System Configuration menu' >&2
            exit 1 ;;
    esac
    :
)
pass 'manager leaves the System Configuration menu alone'

printf 'PASS: iOS LinuxKit manager\n'
