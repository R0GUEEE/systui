#!/usr/bin/env bash
# shellcheck shell=bash
# System Configuration — Build utilities: install, configure and manage build
# tools and their dependencies (make, cmake, ninja, meson, gcc/clang,
# pkg-config, autotools, source tools, ccache/sccache, xcross and xtool).
#
# Settings persist in /etc/systui/build-tools.conf and are exported to shells
# via /etc/profile.d/systui-build-tools.sh. Override paths with SYSTUI_BT_CONF
# and SYSTUI_BT_PROFILE for testing.

SYSTUI_BT_CONF="${SYSTUI_BT_CONF:-/etc/systui/build-tools.conf}"
SYSTUI_BT_PROFILE="${SYSTUI_BT_PROFILE:-/etc/profile.d/systui-build-tools.sh}"

# tag|title|description|apt|apk|pacman|dnf|zypper|xbps|bin|deps|config-keys
SYSTUI_BT_CATALOG='
make|GNU Make|Recursive make builds|make|make|make|make|make|make|make|gcc,pkg-config|MAKEFLAGS BT_JOBS
cmake|CMake|Cross-platform build generator|cmake|cmake|cmake|cmake|cmake|cmake|cmake|make,ninja,gcc,pkg-config|CMAKE_GENERATOR CMAKE_BUILD_TYPE CMAKE_INSTALL_PREFIX
ninja|Ninja|Fast incremental build tool|ninja-build|ninja-build|ninja|ninja-build|ninja-build|ninja-build|ninja|make|BUILDER_JOBS NINJAFLAGS NINJA_STATUS
meson|Meson|Modern build system (uses Ninja)|meson|meson|meson|meson|meson|meson|meson|ninja,pkg-config,python3|MESON_BUILD_TYPE MESONFLAGS
gcc|GCC toolchain|GNU C/C++ compiler|build-essential gcc g++|build-base gcc g++|base-devel gcc|gcc gcc-c++|gcc gcc-c++|gcc gcc-c++|gcc|make,binutils,pkg-config|CC CXX CFLAGS CXXFLAGS
clang|Clang/LLVM|LLVM C/C++ compiler|clang lld|clang lld|clang lld|clang lld|clang lld|clang lld|clang|make,llvm,pkg-config|CC CXX CFLAGS CXXFLAGS
pkg-config|pkg-config|Library metadata helper|pkg-config|pkgconf|pkgconf|pkgconf-pkg-config|pkg-config|pkg-config|pkg-config|gcc|PKG_CONFIG_PATH
autotools|Autotools|autoconf, automake, libtool|autoconf automake libtool|autoconf automake libtool|autoconf automake libtool|autoconf automake libtool|autoconf automake libtool|autoconf automake libtool|autoreconf|make,gcc,pkg-config|ACLOCAL_PATH AUTOMAKE_OPTIONS
source-tools|Source & archive tools|git, curl, tar, xz, zstd, patch, unzip|git curl tar xz-utils zstd patch unzip|git curl tar xz zstd patch unzip|git curl tar xz zstd patch unzip|git curl tar xz zstd patch unzip|git curl tar xz zstd patch unzip|git curl tar xz zstd patch unzip|git|*|BT_CLONE_DEPTH
ccache|ccache|Compiler result cache|ccache|ccache|ccache|ccache|ccache|ccache|ccache|gcc|CCACHE_DIR CCACHE_MAXSIZE
sccache|sccache|Shared compiler cache (Rust)|sccache|sccache|sccache|sccache|sccache|sccache|sccache|gcc|RUSTC_WRAPPER SCCACHE_CACHE_SIZE
xcross|xcross|Build iOS/macOS binaries from SwiftPM on Linux|*|*|*|*|*|*|xcross|python3,pip,clang,lld,git|XCROSS_VERSION XCROSS_SDK_PATH XCROSS_TOOLSET XCROSS_BUILD_SYSTEM XCROSS_JOBS
xtool|xtool|Swift-based iOS toolchain (macOS host)|*|*|*|*|*|*|xtool|swift,git,curl|XTOOL_PATH XTOOL_SWIFT_PATH XTOOL_IOS_SDK
'

SYSTUI_BT_KEYS='
BT_JOBS|Parallel build jobs (make -j / ninja -j)|1
MAKEFLAGS|Extra flags passed to make|
CMAKE_GENERATOR|CMake generator|Unix Makefiles
CMAKE_BUILD_TYPE|Default CMake build type|Release
CMAKE_INSTALL_PREFIX|Default CMake install prefix|/usr/local
BUILDER_JOBS|Ninja / meson jobs|1
NINJAFLAGS|Extra ninja flags|
NINJA_STATUS|Ninja progress format|[%f/%t] 
MESON_BUILD_TYPE|Default meson setup buildtype|debugoptimized
MESONFLAGS|Extra meson flags|
CC|C compiler|gcc
CXX|C++ compiler|g++
CFLAGS|C compiler flags|-O2
CXXFLAGS|C++ compiler flags|-O2
PKG_CONFIG_PATH|Extra pkg-config search paths|
ACLOCAL_PATH|Autoconf macro search path|
AUTOMAKE_OPTIONS|Default automake options|foreign
BT_CLONE_DEPTH|git clone --depth for source builds|1
CCACHE_DIR|ccache cache directory|/var/cache/ccache
CCACHE_MAXSIZE|ccache max size|5G
RUSTC_WRAPPER|Rust compiler wrapper|sccache
SCCACHE_CACHE_SIZE|sccache max size|10G
XCROSS_VERSION|xcross PyPI version|latest
XCROSS_SDK_PATH|Darwin Swift SDK bundle path|
XCROSS_TOOLSET|SwiftPM toolset JSON path|
XCROSS_BUILD_SYSTEM|xcross build system (swiftbuild/native)|native
XCROSS_JOBS|xcross parallel jobs|1
XTOOL_PATH|Path to the xtool binary|
XTOOL_SWIFT_PATH|Swift toolchain path|
XTOOL_IOS_SDK|iOS SDK path|
'

# Presets: tag|title|description|tools|config defaults (key=value,space separated)
SYSTUI_BT_PRESETS='
c-cpp|Standard C/C++ toolchain|make, cmake, ninja, meson, GCC, pkg-config, Autotools, source tools|make cmake ninja meson gcc pkg-config autotools source-tools|BT_JOBS=1
llvm|Clang/LLVM toolchain|Clang, make, ninja, meson, CMake, pkg-config, source tools|clang make ninja meson cmake pkg-config source-tools|CC=clang CXX=clang++
minimal|Minimal build stack|make, GCC, pkg-config and source tools|make gcc pkg-config source-tools|
ios|iOS cross-build tools|xcross plus source tools and LLVM|xcross source-tools clang|
caches|Compiler caches|ccache and sccache|ccache sccache|RUSTC_WRAPPER=sccache
'

systui_bt_family() {
    case "${PM:-}" in
        apk) printf 'apk' ;; pacman) printf 'pacman' ;;
        dnf|yum) printf 'dnf' ;; zypper) printf 'zypper' ;;
        xbps) printf 'xbps' ;; *) printf 'apt' ;;
    esac
}

declare -gA SYSTUI_BT_ROWS=()
systui_bt_index() {
    local line tag
    while IFS= read -r line; do
        tag=${line%%|*}
        [ -n "$tag" ] || continue
        SYSTUI_BT_ROWS["$tag"]=$line
    done <<EOF
$SYSTUI_BT_CATALOG
EOF
}
systui_bt_index

systui_bt_row() { # <tag> -> prints the row
    local row=${SYSTUI_BT_ROWS[$1]:-}
    [ -n "$row" ] || return 1
    printf '%s\n' "$row"
}

# Sets SYSTUI_BT_OUT to native package list (or '*' when unavailable).
systui_bt_pkgs_of() {
    local row col _family
    row=${SYSTUI_BT_ROWS[$1]:-} || return 1
    case "$(systui_bt_family)" in
        apt) col=4 ;; apk) col=5 ;; pacman) col=6 ;;
        dnf) col=7 ;; zypper) col=8 ;; xbps) col=9 ;;
    esac
    local IFS='|'; local -a f=(); read -ra f <<< "$row"
    SYSTUI_BT_OUT=${f[col - 1]:-* }
    [ "$SYSTUI_BT_OUT" != '*' ]
}

systui_bt_bin_of() {
    local row=${SYSTUI_BT_ROWS[$1]:-} || return 1
    local IFS='|'; local -a f=(); read -ra f <<< "$row"
    SYSTUI_BT_OUT=${f[9]:-}
}

systui_bt_deps_of() {
    local row=${SYSTUI_BT_ROWS[$1]:-} || return 1
    local IFS='|'; local -a f=(); read -ra f <<< "$row"
    SYSTUI_BT_OUT=${f[10]:-}
}

# --- configuration -----------------------------------------------------------

declare -gA SYSTUI_BT_CFG=()
systui_bt_config_load() {
    local line key value
    [ -r "$SYSTUI_BT_CONF" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*|*=*) ;; *) continue ;; esac
        key=${line%%=*}; value=${line#*=}
        value=${value#\"}; value=${value%\"}
        SYSTUI_BT_CFG["$key"]=$value
    done < "$SYSTUI_BT_CONF"
}
systui_bt_config_load

systui_bt_config_get() { printf '%s\n' "${SYSTUI_BT_CFG[$1]:-$2}"; }

systui_bt_config_set() { # <key> <value>
    local key="$1" value="$2" line found=0 tmp out
    case "$key" in *[!A-Za-z0-9_]*|'') return 2 ;; esac
    for line in $SYSTUI_BT_KEYS; do
        [ "${line%%|*}" = "$key" ] && found=1
    done
    [ "$found" -eq 1 ] || return 2
    case "$value" in
        *'$'*|*'`'*|*'\'*|*'"'*|*"'"*|*';'*|*'|'*|*'&'*|*'<'*|*'>'*|*'('*|*')'*|*$'\n'*|*$'\r'*) return 2 ;;
    esac
    mkdir -p "${SYSTUI_BT_CONF%/*}" "${SYSTUI_BT_PROFILE%/*}" || return 1
    tmp="$SYSTUI_BT_CONF.tmp.$$"
    {
        if [ -r "$SYSTUI_BT_CONF" ]; then
            while IFS= read -r line || [ -n "$line" ]; do
                case "$line" in "$key="*) continue ;; esac
                printf '%s\n' "$line"
            done < "$SYSTUI_BT_CONF"
        fi
        printf '%s=%s\n' "$key" "$value"
    } > "$tmp" || return 1
    mv -fT -- "$tmp" "$SYSTUI_BT_CONF" || { rm -f -- "$tmp"; return 1; }
    SYSTUI_BT_CFG["$key"]=$value
    out="$SYSTUI_BT_PROFILE.tmp.$$"
    {
        printf '# Generated by systui — Build utilities\n'
        while IFS= read -r line; do
            key=${line%%|*}
            case "$key" in ''|*'|'*) continue ;; esac
            [ -n "${SYSTUI_BT_CFG[$key]:-}" ] || continue
            printf "export %s='%s'\n" "$key" "${SYSTUI_BT_CFG[$key]}"
        done <<EOF
$SYSTUI_BT_KEYS
EOF
    } > "$out" || return 1
    if chmod 0644 "$out" && mv -fT -- "$out" "$SYSTUI_BT_PROFILE"; then return 0; fi
    rm -f -- "$out"
    return 1
}

systui_bt_config_menu() {
    local c key title def cur val
    local -a opts=()
    while IFS='|' read -r key title def; do
        [ -n "$key" ] || continue
        opts+=("$key" "$title (${SYSTUI_BT_CFG[$key]:-$def})")
    done <<EOF
$SYSTUI_BT_KEYS
EOF
    opts+=(back "Back")
    c=$(tui_menu_no_tags "Build settings" "Saved in $SYSTUI_BT_CONF and exported by $SYSTUI_BT_PROFILE:" "${opts[@]}") || return 0
    [ "$c" = back ] && return 0
    title=''; def=''
    while IFS='|' read -r key t d; do
        [ "$key" = "$c" ] && { title=$t; def=$d; }
    done <<EOF
$SYSTUI_BT_KEYS
EOF
    cur=${SYSTUI_BT_CFG[$c]:-$def}
    val=$(tui_input "$c" "$title\n\nDefault: $def" "$cur") || return 0
    if systui_bt_config_set "$c" "$val"; then
        tui_msg "Setting saved" "$c='$val'\n\nSaved in $SYSTUI_BT_CONF.\nOpen a new shell or source $SYSTUI_BT_PROFILE."
    else
        tui_msg "Invalid value" "Rejected value for $c. Avoid shell metacharacters."
    fi
}

# --- dependency resolution ---------------------------------------------------

systui_bt_requirement_pkgs() { # <requirement> -> native packages
    local req="$1" fam; fam=$(systui_bt_family)
    if declare -F systui_ioskit_pkg_for >/dev/null 2>&1; then
        systui_ioskit_pkg_for "$req" "$fam" && return 0
    fi
    case "$req:$fam" in
        python3:*) printf 'python3\n' ;;
        pip:apt|pip:dnf|pip:zypper|pip:xbps) printf 'python3-pip\n' ;;
        pip:apk) printf 'py3-pip\n' ;; pip:pacman) printf 'python-pip\n' ;;
        llvm:*) printf 'llvm\n' ;; binutils:*) printf 'binutils\n' ;;
    esac
}

systui_bt_dependency_pkgs() { # <tag> -> sets SYSTUI_BT_OUT
    local req list='' out='' pkg
    systui_bt_deps_of "$1"
    list=${SYSTUI_BT_OUT//,/ }
    for req in $list; do
        [ "$req" != '*' ] || continue
        pkg=$(systui_bt_requirement_pkgs "$req")
        [ -n "$pkg" ] || continue
        out="$out $pkg"
    done
    SYSTUI_BT_OUT=${out# }
}

systui_bt_installed() {
    local bin
    systui_bt_bin_of "$1"
    bin=${SYSTUI_BT_OUT:-}
    [ -n "$bin" ] || return 1
    command -v "$bin" >/dev/null 2>&1
}

systui_bt_status() { systui_bt_installed "$1" && printf '[installed]' || printf '[missing]'; }

systui_bt_native_install() {
    local pkgs=''
    local -a args=()
    systui_bt_pkgs_of "$1" || { tui_msg "Unavailable" "No native package for '$1' under ${PM:-unknown}."; return 1; }
    pkgs=$SYSTUI_BT_OUT
    read -ra args <<< "$pkgs"
    pm_install "${args[@]}"
}

systui_bt_install_deps() { # <tag>
    local pkgs='' p=''
    local -a missing=()
    systui_bt_dependency_pkgs "$1"
    pkgs=$SYSTUI_BT_OUT
    for p in $pkgs; do
        is_pkg_installed "$p" || missing+=("$p")
    done
    ((${#missing[@]})) || { printf 'Dependency check: all dependencies present.\n'; return 0; }
    printf 'Installing dependencies: %s\n' "${missing[*]}"
    pm_install "${missing[@]}"
}

systui_bt_pip_install() { # <package> [version]
    local pkg="$1" ver="${2:-latest}"
    local -a cmd=(python3 -m pip install --user)
    command -v python3 >/dev/null 2>&1 || { tui_msg "Missing Python" "python3 is required."; return 1; }
    python3 -m pip --version >/dev/null 2>&1 || { tui_msg "Missing pip" "python3-pip is required."; return 1; }
    [ "$ver" = latest ] || cmd+=("$pkg==$ver")
    [ "$ver" = latest ] && cmd+=("$pkg")
    run_cmd "Install $pkg" "${cmd[@]}"
}

systui_bt_install_one() {
    case "$1" in
        xcross) systui_bt_install_deps xcross && systui_bt_pip_install xcross "$(systui_bt_config_get XCROSS_VERSION latest)" ;;
        xtool)
            if [ "$(uname -s)" != Darwin ]; then
                tui_msg "xtool is macOS-hosted" \
                    "xtool builds iOS apps with Xcode and Swift on macOS.\n\nInside a Linux guest you can configure paths for remote builds, but it cannot be installed here."
                return 1
            fi
            run_cmd "Install xtool" sh -c 'curl -fsSL https://xtool.dev/install.sh | sh' ;;
        *) systui_bt_native_install "$1" ;;
    esac
}

systui_bt_remove_one() {
    case "$1" in
        xcross) python3 -m pip uninstall -y xcross ;;
        xtool) tui_msg "xtool" "Remove the macOS installation of xtool on the host."; return 0 ;;
        *) local pkgs=''; local -a args=(); systui_bt_pkgs_of "$1" || return 1; pkgs=$SYSTUI_BT_OUT; read -ra args <<< "$pkgs"; pm_remove "${args[@]}" ;;
    esac
}

# --- presets ------------------------------------------------------------------

# Collect native packages for a preset. Sets SYSTUI_BT_OUT and SYSTUI_BT_TOOLS.
systui_bt_preset_pkgs() { # <preset-tag>
    local row='' tag out='' p
    while IFS='|' read -r t title desc tools defaults; do
        [ "$t" = "$1" ] && { row=$1; SYSTUI_BT_TOOLS=$tools; break; }
    done <<EOF
$SYSTUI_BT_PRESETS
EOF
    [ -n "$row" ] || return 1
    for tag in $SYSTUI_BT_TOOLS; do
        case "$tag" in
            xcross|xtool) continue ;;
            *) systui_bt_pkgs_of "$tag" || continue
               out="$out $SYSTUI_BT_OUT" ;;
        esac
    done
    # Deduplicate while preserving order (pure bash).
    local -a seen=()
    local -a uniq=()
    # shellcheck disable=SC2206
    seen=($out)
    for p in "${seen[@]}"; do
        case " ${uniq[*]} " in *" $p "*) continue ;; esac
        uniq+=("$p")
    done
    SYSTUI_BT_OUT=${uniq[*]}
    return 0
}

systui_bt_preset_missing() { # <preset-tag> -> missing native packages in SYSTUI_BT_OUT
    local all='' p='' missing_pkgs=''
    systui_bt_preset_pkgs "$1" || return 1
    all=$SYSTUI_BT_OUT
    for p in $all; do
        is_pkg_installed "$p" || missing_pkgs="$missing_pkgs $p"
    done
    SYSTUI_BT_OUT=${missing_pkgs# }
}

systui_bt_preset_install() { # <preset-tag> <missing|all>
    local mode="$2" pkgs='' pair key val
    local -a args=()
    if [ "$mode" = missing ]; then
        systui_bt_preset_missing "$1" || return 1
        pkgs=$SYSTUI_BT_OUT
    else
        systui_bt_preset_pkgs "$1" || return 1
        pkgs=$SYSTUI_BT_OUT
    fi
    read -ra args <<< "$pkgs"
    if declare -F local_pkg_map >/dev/null 2>&1; then
        read -ra args <<< "$(local_pkg_map "${args[@]}")"
    fi
    if ((${#args[@]})); then
        pm_install "${args[@]}" || return 1
    else
        printf 'All packages in this preset are already installed.\n'
    fi
    local defaults=''
    while IFS='|' read -r t title desc tools defs; do
        [ "$t" = "$1" ] && { defaults=$defs; break; }
    done <<EOF
$SYSTUI_BT_PRESETS
EOF
    if [ -n "$defaults" ]; then
        for pair in $defaults; do
            key=${pair%%=*}; val=${pair#*=}
            if ! systui_bt_config_set "$key" "$val"; then
                tui_msg "Preset partially applied" "The package step finished, but saving $key failed. Earlier defaults may have been saved."
                return 1
            fi
        done
    fi
    local tag
    for tag in $SYSTUI_BT_TOOLS; do
        case "$tag" in
            xcross|xtool)
                if tui_yesno "Install $tag" "Install $tag as part of this preset?"; then
                    systui_bt_install_one "$tag" || {
                        tui_msg "Preset partially applied" "The native package step finished, but $tag installation failed."
                        return 1
                    }
                fi ;;
        esac
    done
    return 0
}

# --- menus -------------------------------------------------------------------

systui_bt_report() { # <file>
    local tag title desc row pkgs deps key t def
    {
        printf 'Build utilities — %s\n' "${PM:-unknown}"
        printf 'Config: %s\nProfile: %s\n\n' "$SYSTUI_BT_CONF" "$SYSTUI_BT_PROFILE"
        printf '%-14s %-22s %-12s %-34s %s\n' 'TOOL' 'TITLE' 'STATUS' 'PACKAGE' 'DEPENDENCIES'
        while IFS='|' read -r tag title desc _rest; do
            [ -n "$tag" ] || continue
            row=${SYSTUI_BT_ROWS[$tag]:-}
            local IFS='|'; local -a f=(); read -ra f <<< "$row"
            pkgs=${f[3]}; deps=${f[10]}
            printf '%-14s %-22s %-12s %-34s %s\n' "$tag" "$title" "$(systui_bt_status "$tag")" "$pkgs" "$deps"
        done <<EOF
$SYSTUI_BT_CATALOG
EOF
        printf '\nSettings:\n'
        while IFS='|' read -r key t def; do
            [ -n "$key" ] || continue
            printf '  %-24s %s\n' "$key" "${SYSTUI_BT_CFG[$key]:-$def}"
        done <<EOF
$SYSTUI_BT_KEYS
EOF
    } > "$1"
}

systui_bt_count_installed() {
    local n=0 tag
    while IFS='|' read -r tag _rest; do
        [ -n "$tag" ] || continue
        systui_bt_installed "$tag" && n=$((n + 1))
    done <<EOF
$SYSTUI_BT_CATALOG
EOF
    printf '%s\n' "$n"
}

systui_bt_count_total() { grep -c '^[a-z0-9_-]*|' <<< "$SYSTUI_BT_CATALOG" || true; }

menu_build_utilities() {
    local c msg
    while true; do
        msg="Package manager: ${PM:-unknown}  ·  Tools: $(systui_bt_count_installed)/$(systui_bt_count_total) installed"
        tui_capture_menu c tui_menu_no_tags "Build Utilities" \
            "$msg$(tui_hint_line Open)" \
            presets      "Install a ready-made build toolchain preset" \
            appleios     "Apple iOS one-command bootstrap (xcross, xtool, SDK)" \
            install      "Install multiple build tools (SPACE to select)" \
            tools        "Manage an individual build tool" \
            config       "Configure global build settings" \
            dependencies "Dependency check and install missing dependencies" \
            verify       "Verify every installed build tool" \
            reset        "Reset all build settings to defaults" \
            status       "Show all tools, packages and settings" \
            back         "Back to System Configuration"
        case "$c" in
            presets) menu_build_utilities_presets ;;
            appleios)
                if declare -F systui_bt_apple_bootstrap >/dev/null 2>&1; then
                    systui_bt_apple_bootstrap
                else
                    tui_msg "Unavailable" "Apple iOS build tools module is not loaded."
                fi ;;
            install) menu_build_utilities_install ;;
            tools) menu_build_utilities_list ;;
            config) systui_bt_config_menu ;;
            dependencies) menu_build_utilities_deps ;;
            verify)
                local tag
                while IFS='|' read -r tag _rest; do
                    [ -n "$tag" ] || continue
                    systui_bt_installed "$tag" && systui_bt_verify "$tag"
                done <<EOF
$SYSTUI_BT_CATALOG
EOF
                tui_msg "Verify" "Installed build tool check complete." ;;
            reset)
                if tui_yesno "Reset build settings" "Clear every saved build utility setting?"; then
                    rm -f -- "$SYSTUI_BT_CONF"
                    printf '# Generated by systui — Build utilities\n' > "$SYSTUI_BT_PROFILE"
                    SYSTUI_BT_CFG=()
                    tui_msg "Reset" "All build utility settings cleared."
                fi ;;
            status)
                local report="${SYSTUI_TMP:-/tmp}/systui-build-tools.txt"
                systui_bt_report "$report"; tui_text "Build utilities" "$report" ;;
            back|'') return 0 ;;
        esac
    done
}

menu_build_utilities_install() {
    local c tag title desc p
    local -a choices=() pkgargs=() special=()
    while IFS='|' read -r tag title desc _rest; do
        [ -n "$tag" ] || continue
        if [ "$tag" = xcross ] || [ "$tag" = xtool ]; then
            choices+=("$tag" "$title — $(systui_bt_status "$tag")" off)
        else
            systui_bt_pkgs_of "$tag" || continue
            choices+=("$tag" "$title — $(systui_bt_status "$tag")" off)
        fi
    done <<EOF
$SYSTUI_BT_CATALOG
EOF
    c=$(tui_check "Install build tools" "Select tools to install (SPACE toggles):" "${choices[@]}") || return 0
    c=${c//\"/}
    [ -n "${c// }" ] || return 0
    for tag in $c; do
        case "$tag" in
            xcross|xtool) special+=("$tag") ;;
            *) systui_bt_pkgs_of "$tag" || continue
               local -a _more=(); read -ra _more <<< "$SYSTUI_BT_OUT"; pkgargs+=("${_more[@]}") ;;
        esac
    done
    if ((${#pkgargs[@]})); then
        local -a mapped=()
        if declare -F local_pkg_map >/dev/null 2>&1; then
            read -ra mapped <<< "$(local_pkg_map "${pkgargs[@]}")"
        else
            mapped=("${pkgargs[@]}")
        fi
        pm_install "${mapped[@]}"
    fi
    for tag in "${special[@]}"; do
        tui_yesno "Install $tag" "Install $tag now?" && systui_bt_install_one "$tag"
    done
}

menu_build_utilities_list() {
    local c tag title desc
    while true; do
        local -a opts=()
        while IFS='|' read -r tag title desc _rest; do
            [ -n "$tag" ] || continue
            opts+=("$tag" "$title — $(systui_bt_status "$tag")")
        done <<EOF
$SYSTUI_BT_CATALOG
EOF
        tui_capture_menu c tui_menu_no_tags "Build tools" \
            "Select a tool to install, configure or remove:$(tui_hint_line Open)" \
            "${opts[@]}" back "Back" || return $?
        case "$c" in
            back|'') return 0 ;;
            *) systui_bt_menu_one "$c" ;;
        esac
    done
}

systui_bt_menu_one() {
    local tag="$1" row title desc bin pkgs='' deps='' c ver
    row=$(systui_bt_row "$tag") || return 1
    local IFS='|'; local -a f=(); read -ra f <<< "$row"
    title=${f[1]}; desc=${f[2]}; bin=${f[9]}; deps=${f[10]}
    systui_bt_pkgs_of "$tag" && pkgs=$SYSTUI_BT_OUT || pkgs='unavailable natively'
    ver=''
    if systui_bt_installed "$tag"; then
        ver=$("$bin" --version 2>/dev/null | head -n1 || :)
    fi
    while true; do
        tui_capture_menu c tui_menu_no_tags "$title" \
            "$desc\nStatus: $(systui_bt_status "$tag") ${ver}\nBinary: $bin\nPackages: $pkgs\nDependencies: $deps$(tui_hint_line Open)" \
            install "Install / update $title" \
            remove "Remove $title" \
            configure "Configure $title" \
            reset "Reset $title settings to defaults" \
            dependencies "Check or install missing dependencies" \
            verify "Verify the installed binary" \
            manage "Tool-specific management actions" \
            status "Show dependency and configuration details" \
            back "Back"
        case "$c" in
            install) systui_bt_install_one "$tag" ;;
            remove) tui_yesno "Remove $title" "Remove $title?" && systui_bt_remove_one "$tag" ;;
            configure) systui_bt_tool_config_menu "$tag" ;;
            reset) systui_bt_tool_reset "$tag" ;;
            dependencies) systui_bt_tool_deps_menu "$tag" ;;
            verify) systui_bt_verify "$tag" ;;
            manage) systui_bt_tool_extras_menu "$tag" ;;
            status) systui_bt_tool_report "$tag" ;;
            back|'') return 0 ;;
        esac
    done
}

systui_bt_tool_reset() { # <tag> -> remove that tool's keys from the config
    local tag="$1" row keys='' key line tmp
    row=$(systui_bt_row "$tag") || return 1
    local IFS='|'; local -a f=(); read -ra f <<< "$row"; keys=${f[11]}
    IFS=$' \t\n'
    [ -n "$keys" ] || { tui_msg "Reset" "No settings to reset for $tag."; return 0; }
    tui_yesno "Reset $tag settings" "Remove all $tag settings from $SYSTUI_BT_CONF?" || return 0
    tmp="$SYSTUI_BT_CONF.tmp.$$"
    {
        if [ -r "$SYSTUI_BT_CONF" ]; then
            while IFS= read -r line || [ -n "$line" ]; do
                case "$line" in
                    ''|'#'*) printf '%s\n' "$line"; continue ;;
                esac
                key=${line%%=*}
                case " $keys " in *" $key "*) continue ;; esac
                printf '%s\n' "$line"
            done < "$SYSTUI_BT_CONF"
        fi
    } > "$tmp" || return 1
    mv -fT -- "$tmp" "$SYSTUI_BT_CONF" || { rm -f -- "$tmp"; return 1; }
    SYSTUI_BT_CFG=()
    systui_bt_config_load
    # Rewrite the profile from the remaining settings.
    local out="$SYSTUI_BT_PROFILE.tmp.$$"
    {
        printf '# Generated by systui — Build utilities\n'
        while IFS='|' read -r key t d; do
            case "$key" in ''|*'|'*) continue ;; esac
            [ -n "${SYSTUI_BT_CFG[$key]:-}" ] || continue
            printf "export %s='%s'\n" "$key" "${SYSTUI_BT_CFG[$key]}"
        done <<EOF
$SYSTUI_BT_KEYS
EOF
    } > "$out" || return 1
    if chmod 0644 "$out" && mv -fT -- "$out" "$SYSTUI_BT_PROFILE"; then
        tui_msg "Reset" "$tag settings reset to defaults."
        return 0
    fi
    rm -f -- "$out"
    tui_msg "Reset failed" "Could not rewrite $SYSTUI_BT_PROFILE."
    return 1
}

systui_bt_verify() { # <tag> -> smoke-test the installed binary
    local tag="$1" bin
    systui_bt_bin_of "$tag"; bin=$SYSTUI_BT_OUT
    if ! systui_bt_installed "$tag"; then
        tui_msg "Verify $tag" "$tag is not installed."
        return 1
    fi
    local out
    out=$(run_cmd "Verify $tag" "$bin" --version 2>&1) || {
        tui_msg "Verify failed" "$bin --version failed."
        return 1
    }
    tui_msg "Verify $tag" "$out"
}

systui_bt_tool_extras_menu() { # <tag> -> tool-specific management actions
    local tag="$1" c
    case "$tag" in
        ccache)
            c=$(tui_menu_no_tags "ccache management" "Compiler cache statistics and cleanup:" \
                stats "Show ccache statistics" \
                clear "Clear the ccache cache" \
                back  "Back") || return 0
            case "$c" in
                stats) run_cmd "ccache stats" ccache -s ;;
                clear) run_cmd "ccache clear" ccache -C ;;
            esac ;;
        sccache)
            c=$(tui_menu_no_tags "sccache management" "Shared compiler cache statistics and cleanup:" \
                stats "Show sccache statistics" \
                clear "Zero sccache statistics" \
                back  "Back") || return 0
            case "$c" in
                stats) run_cmd "sccache stats" sccache --show-stats ;;
                clear) run_cmd "sccache clear" sccache --zero-stats ;;
            esac ;;
        xcross)
            c=$(tui_menu_no_tags "xcross management" "iOS/macOS cross-build tool management:" \
                sdk     "Check the configured Darwin Swift SDK path" \
                upgrade "Upgrade xcross via python3 -m pip" \
                back    "Back") || return 0
            case "$c" in
                sdk)
                    local sdk; sdk=$(systui_bt_config_get XCROSS_SDK_PATH '')
                    if [ -z "$sdk" ]; then
                        tui_msg "Swift SDK" "Set XCROSS_SDK_PATH first; xcross needs a Darwin Swift SDK bundle."
                    elif [ -e "$sdk" ]; then
                        tui_msg "Swift SDK" "SDK path exists: $sdk"
                    else
                        tui_msg "Swift SDK" "SDK path does not exist: $sdk"
                    fi ;;
                upgrade) systui_bt_pip_install xcross latest ;;
            esac ;;
        xtool)
            c=$(tui_menu_no_tags "xtool management" "macOS-hosted iOS toolchain:" \
                check "Check host and Xcode availability" \
                paths "Configure xtool paths" \
                back  "Back") || return 0
            case "$c" in
                check)
                    if [ "$(uname -s)" = Darwin ] && command -v xcrun >/dev/null 2>&1; then
                        tui_msg "xtool host" "macOS host with Xcode command-line tools detected."
                    else
                        tui_msg "xtool host" "xtool requires macOS with Xcode; this is a Linux guest."
                    fi ;;
                paths) systui_bt_tool_config_menu xtool ;;
            esac ;;
        *) c=$(tui_menu_no_tags "Tool management" "Management actions for $tag:" \
                verify "Verify the installed binary" \
                back   "Back") || return 0
           [ "$c" = verify ] && systui_bt_verify "$tag" ;;
    esac
}

systui_bt_tool_deps_menu() { # <tag> -> dependency check without forced install
    local tag="$1" c
    c=$(tui_menu_no_tags "Dependencies for $tag" "Inspect or install required dependencies:" \
        show    "Show required and missing packages" \
        install "Install missing dependencies" \
        back    "Back") || return 0
    case "$c" in
        show) systui_bt_tool_report "$tag" ;;
        install) systui_bt_install_deps "$tag" ;;
    esac
}

systui_bt_tool_config_menu() {
    local tag="$1" row keys='' c key title def cur val
    row=$(systui_bt_row "$tag") || return 1
    local IFS='|'; local -a f=(); read -ra f <<< "$row"; keys=${f[11]}
    IFS=$' \t\n'
    local -a opts=()
    for key in $keys; do
        def=''; title=''
        while IFS='|' read -r k t d; do [ "$k" = "$key" ] && { def=$d; title=${t%% (*}; }; done <<EOF
$SYSTUI_BT_KEYS
EOF
        opts+=("$key" "$title (${SYSTUI_BT_CFG[$key]:-$def})")
    done
    ((${#opts[@]})) || { tui_msg "Configuration" "No configurable settings for $tag."; return 0; }
    opts+=(back "Back")
    c=$(tui_menu_no_tags "$tag settings" "Stored in $SYSTUI_BT_CONF:" "${opts[@]}") || return 0
    [ "$c" = back ] && return 0
    def=''; title=''
    while IFS='|' read -r k t d; do [ "$k" = "$c" ] && { def=$d; title=$t; }; done <<EOF
$SYSTUI_BT_KEYS
EOF
    cur=${SYSTUI_BT_CFG[$c]:-$def}
    val=$(tui_input "$c" "$title\n\nDefault: $def" "$cur") || return 0
    systui_bt_config_set "$c" "$val" && tui_msg "Saved" "$c='$val'\n\nSource $SYSTUI_BT_PROFILE or open a new shell." ||
        tui_msg "Invalid value" "Rejected value for $c."
}

systui_bt_tool_report() {
    local tag="$1" file="${SYSTUI_TMP:-/tmp}/systui-bt-tool.txt" pkgs='' missing_pkgs='' key def
    systui_bt_pkgs_of "$tag" && pkgs=$SYSTUI_BT_OUT || pkgs='(none for this family)'
    systui_bt_dependency_pkgs "$tag"
    local IFS=' '; local -a all=(); read -ra all <<< "$SYSTUI_BT_OUT"
    local p
    for p in "${all[@]}"; do
        [ -n "$p" ] || continue
        is_pkg_installed "$p" || missing_pkgs="$missing_pkgs $p"
    done
    {
        printf 'Tool         : %s\n' "$tag"
        printf 'Status       : %s\n' "$(systui_bt_status "$tag")"
        printf 'Native pkgs  : %s\n' "$pkgs"
        printf 'Dependencies : %s\n' "${all[*]}"
        printf 'Missing deps : %s\n' "${missing_pkgs:-none}"
        printf '\nSettings:\n'
        for key in $(systui_bt_row "$tag" | cut -d'|' -f12); do
            def=''
            while IFS='|' read -r k t d; do [ "$k" = "$key" ] && def=$d; done <<EOF
$SYSTUI_BT_KEYS
EOF
            printf '  %-24s %s\n' "$key" "${SYSTUI_BT_CFG[$key]:-$def}"
        done
        if [ "$tag" = xcross ] || [ "$tag" = xtool ]; then
            printf '\nNote: %s\n' "$([ "$tag" = xtool ] && echo 'xtool runs on a macOS host with Xcode; configure paths here for remote builds.' || echo 'xcross installs from PyPI with python3 -m pip and needs a Darwin Swift SDK.')"
        fi
    } > "$file"
    tui_text "$tag — details" "$file"
}

menu_build_utilities_deps() {
    local c tag title desc file="${SYSTUI_TMP:-/tmp}/systui-bt-deps.txt" done=''
    while true; do
        c=$(tui_menu_no_tags "Dependency management" "Check and install dependencies for each build tool:" \
            all "Check all tools and install missing dependencies" \
            show "Show missing dependencies per tool" \
            back "Back") || return 0
        case "$c" in
            show)
                {
                    while IFS='|' read -r tag title desc _rest; do
                        [ -n "$tag" ] || continue
                        systui_bt_dependency_pkgs "$tag"
                        local IFS=' '; local -a list=(); read -ra list <<< "$SYSTUI_BT_OUT"
                        local missing_deps='' p
                        for p in "${list[@]}"; do
                            [ -n "$p" ] || continue
                            is_pkg_installed "$p" || missing_deps="$missing_deps $p"
                        done
                        printf '%-14s %s\n' "$tag" "${missing_deps:-all present}"
                    done <<EOF
$SYSTUI_BT_CATALOG
EOF
                } > "$file"
                tui_text "Build dependencies" "$file" ;;
            all)
                while IFS='|' read -r tag title desc _rest; do
                    [ -n "$tag" ] || continue
                    case " $done " in *" $tag "*) continue ;; esac
                    done="$done $tag"
                    systui_bt_install_deps "$tag" || true
                done <<EOF
$SYSTUI_BT_CATALOG
EOF
                tui_msg "Dependencies" "Dependency check complete." ;;
            back|'') return 0 ;;
        esac
    done
}

menu_build_utilities_presets() {
    local c tag title desc tools defs missing_pkgs='' all_pkgs=''
    while true; do
        local -a opts=()
        while IFS='|' read -r tag title desc tools defs; do
            [ -n "$tag" ] || continue
            opts+=("$tag" "$title — $desc")
        done <<EOF
$SYSTUI_BT_PRESETS
EOF
        opts+=(back "Back")
        c=$(tui_menu_no_tags "Build toolchain presets" "One-click stacks with dependency and config setup:" "${opts[@]}") || return 0
        case "$c" in
            back|'') return 0 ;;
        esac
        local sel=$c
        # Show the preset and ask which mode to run.
        title=''; desc=''; tools=''; defs=''
        while IFS='|' read -r t a b d e; do
            [ "$t" = "$sel" ] && { title=$a; desc=$b; tools=$d; defs=$e; }
        done <<EOF
$SYSTUI_BT_PRESETS
EOF
        systui_bt_preset_pkgs "$sel" || continue
        all_pkgs=$SYSTUI_BT_OUT
        systui_bt_preset_missing "$sel" || continue
        missing_pkgs=$SYSTUI_BT_OUT
        local -a preset_opts=(
            only-missing "Install missing packages only"
            all-packages "Install / verify all packages"
        )
        if [ "$sel" = apple-ios ] && declare -F systui_bt_apple_bootstrap >/dev/null 2>&1; then
            preset_opts+=(bootstrap "One-command bootstrap: tools + Darwin Swift SDK")
        fi
        preset_opts+=(back "Back")
        c=$(tui_menu_no_tags "$title" "$desc\n\nTools: $tools\nPackages: $all_pkgs\nMissing: ${missing_pkgs:-none}\nConfig defaults: ${defs:-none}" \
            "${preset_opts[@]}") || continue
        case "$c" in
            only-missing) systui_bt_preset_install "$sel" missing ;;
            all-packages) systui_bt_preset_install "$sel" all ;;
            bootstrap)
                systui_bt_preset_install "$sel" missing && systui_bt_apple_bootstrap ;;
        esac
    done
}

return 0 2>/dev/null || true
