# shellcheck shell=bash
###############################################################################
# Apple iOS build tools — full xcross and xtool support on Linux/macOS
#
# Extends 137-build-utilities.sh with the current upstream capabilities of
# xcross (arxdeus/xcross 2.x) and xtool (xtool-org/xtool 2.x), including
# official Linux installers, prerequisites, Darwin SDK setup, Apple auth,
# device inspection/tunnels and Flutter / DartNative / Compose / SwiftPM
# workflows. All commands go through run_cmd so the smart auto-fix layer
# applies, and no Apple credentials or SDK binaries are stored by systui.
###############################################################################

SYSTUI_BT_KEYS+='
APPLE_XCODE_XIP|Shared Xcode.xip path for xcross and xtool SDK setup|
APPLE_DEPS_AUTO_FIX|Automatically repair missing xcross/xtool dependencies (0 or 1)|1
APPLE_SWIFT_AUTO_INSTALL|Attempt automatic Swift 6.4+ install on Linux (0 or 1)|1
APPLE_SWIFT_VERSION|Swift toolchain version to install|6.4.4
APPLE_SWIFT_DIR|Swift toolchain install directory|/opt/systui-swift
XCROSS_INSTALL_DIR|xcross binary install directory|/usr/local/bin
XCROSS_INSTALL_METHOD|xcross installer (installer or pip)|installer
XCROSS_XCODE_XIP|Path to Xcode.xip for xcross sdk install|
XCROSS_SWIFT_PATH|Swift toolchain bin directory for xcross|
XCROSS_LLVM_PATH|LLVM bin directory for xcross|
XCROSS_FLUTTER_SDK|Flutter SDK directory for xcross|
XCROSS_JAVA_HOME|JDK home for Compose builds|
XCROSS_CONFIG_FILE|xcross config.yaml path|
XCROSS_CACHE_DIR|xcross cache directory|
XCROSS_OFFLINE|Sign with cached credentials (1 or 0)|0
XCROSS_BUNDLE_ID|Override bundle ID for one run|
XCROSS_APP_GROUP|App Group for API-key signing|
XCROSS_ANISETTE_URL|Remote Anisette / Omnisette URL|
XCROSS_SESSION_BINDING|Session binding mode (machine or key-only)|
XCROSS_TUNNEL_MODE|Device tunnel mode|
XCROSS_DDI_DIR|Developer Disk Image directory|
XTOOL_VERSION|xtool release tag (latest or vX.Y.Z)|latest
XTOOL_INSTALL_DIR|xtool binary install directory|/usr/local/bin
XTOOL_AUTH_MODE|xtool login mode (api-key or password)|
XTOOL_XCODE_XIP|Path to Xcode.xip for xtool setup|
'

systui_bt_extend_apple_row() { # <tag> <config-keys>
    local tag="$1" keys="$2" row
    row=${SYSTUI_BT_ROWS[$tag]:-} || return 1
    SYSTUI_BT_ROWS[$tag]="${row%|*}|$keys"
}

systui_bt_extend_apple_row xcross \
    'XCROSS_VERSION XCROSS_INSTALL_DIR XCROSS_INSTALL_METHOD XCROSS_XCODE_XIP XCROSS_SDK_PATH XCROSS_TOOLSET XCROSS_BUILD_SYSTEM XCROSS_JOBS XCROSS_SWIFT_PATH XCROSS_LLVM_PATH XCROSS_FLUTTER_SDK XCROSS_JAVA_HOME XCROSS_CONFIG_FILE XCROSS_CACHE_DIR XCROSS_OFFLINE XCROSS_BUNDLE_ID XCROSS_APP_GROUP XCROSS_ANISETTE_URL XCROSS_SESSION_BINDING XCROSS_TUNNEL_MODE XCROSS_DDI_DIR'
systui_bt_extend_apple_row xtool \
    'XTOOL_VERSION XTOOL_INSTALL_DIR XTOOL_PATH XTOOL_SWIFT_PATH XTOOL_IOS_SDK XTOOL_AUTH_MODE XTOOL_XCODE_XIP'

# --- prerequisites -----------------------------------------------------------

systui_bt_apple_swift_version() {
    local line
    command -v swift >/dev/null 2>&1 || return 1
    line=$(swift --version 2>/dev/null | head -n1 || true)
    [[ "$line" =~ Swift\ version\ ([0-9]+\.[0-9]+) ]] && printf '%s\n' "${BASH_REMATCH[1]}"
}

systui_bt_apple_swift_ok() {
    local ver
    ver=$(systui_bt_apple_swift_version) || return 1
    [ -n "$ver" ] || return 1
    local major=${ver%%.*} minor=${ver#*.}
    [ "$major" -gt 6 ] 2>/dev/null && return 0
    [ "$major" -eq 6 ] 2>/dev/null && [ "$minor" -ge 4 ] 2>/dev/null && return 0
    return 1
}

systui_bt_apple_prereq_pkgs() {
    local fam; fam=$(systui_bt_family)
    case "$fam" in
        apt)
            printf 'usbmuxd libimobiledevice-utils libimobiledevice6 clang lld git curl libfuse2t64\n' ;;
        apk)
            printf 'usbmuxd libimobiledevice-tools clang lld git curl fuse3\n' ;;
        pacman)
            printf 'usbmuxd libimobiledevice clang lld git curl fuse3\n' ;;
        dnf)
            printf 'usbmuxd libimobiledevice-utils clang lld git curl fuse3-libs\n' ;;
        zypper)
            printf 'usbmuxd libimobiledevice-tools clang lld git curl fuse3\n' ;;
        xbps)
            printf 'usbmuxd libimobiledevice clang lld git curl fuse3\n' ;;
    esac
}

systui_bt_apple_prereq_report() { # <output-file>
    local bins='swift usbmuxd ideviceinfo clang ld64.lld git curl fusermount3' bin xip
    {
        printf 'APPLE iOS BUILD PREREQUISITES (%s)\n' "$(uname -s)"
        printf 'Swift toolchain: %s (6.4+ required for Xcode 27 SDK on Linux)\n' \
            "$(systui_bt_apple_swift_version || echo missing)"
        printf 'Linux Swift install: https://swift.org/install/linux\n'
        for bin in $bins; do
            case "$bin" in
                ld64.lld)
                    if command -v ld64.lld >/dev/null 2>&1 || command -v lld >/dev/null 2>&1; then
                        printf '  %-14s ok\n' "$bin"
                    else
                        printf '  %-14s missing\n' "$bin"
                    fi ;;
                fusermount3)
                    if command -v fusermount3 >/dev/null 2>&1 || command -v fusermount >/dev/null 2>&1 || \
                       { command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -q libfuse; }; then
                        printf '  %-14s ok\n' "$bin"
                    else
                        printf '  %-14s missing\n' "$bin"
                    fi ;;
                *)
                    if command -v "$bin" >/dev/null 2>&1; then
                        printf '  %-14s ok\n' "$bin"
                    else
                        printf '  %-14s missing\n' "$bin"
                    fi ;;
            esac
        done
        xip=$(systui_bt_config_get APPLE_XCODE_XIP '')
        [ -n "$xip" ] || xip=$(systui_bt_config_get XCROSS_XCODE_XIP '')
        [ -n "$xip" ] || xip=$(systui_bt_config_get XTOOL_XCODE_XIP '')
        printf 'Xcode.xip       : %s\n' "${xip:-not configured (Xcode 27.1 from developer.apple.com/download/all)}"
        printf '\nInstallable via systui: %s\n' "$(systui_bt_apple_prereq_pkgs)"
    } > "$1"
}

# Print structured missing dependencies: pkg:<name>, bin:<name>, swift:<version>
systui_bt_apple_missing_deps() { # [xcross|xtool]
    local tool="${1:-xcross}" p b fuse_ok=0
    for p in $(systui_bt_apple_prereq_pkgs "$tool"); do
        if declare -F is_pkg_installed >/dev/null 2>&1; then
            is_pkg_installed "$p" || printf 'pkg:%s\n' "$p"
        else
            printf 'pkg:%s\n' "$p"
        fi
    done
    for b in usbmuxd ideviceinfo clang git curl; do
        command -v "$b" >/dev/null 2>&1 || printf 'bin:%s\n' "$b"
    done
    command -v ld64.lld >/dev/null 2>&1 || command -v lld >/dev/null 2>&1 || printf 'bin:lld\n'
    if [ "$tool" = xtool ] && [ "$(uname -s)" != Darwin ]; then
        if command -v fusermount3 >/dev/null 2>&1 || command -v fusermount >/dev/null 2>&1 || \
           { command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -q libfuse; }; then
            fuse_ok=1
        fi
        [ "$fuse_ok" -eq 1 ] || printf 'bin:fuse\n'
    fi
    systui_bt_apple_swift_ok || printf 'swift:%s\n' "$(systui_bt_apple_swift_version || echo missing)"
    return 0
}

systui_bt_apple_install_swift() {
    local ver dir arch tag pkg url tmp dest profile
    [ "$(uname -s)" = Linux ] || return 1
    ver=$(systui_bt_config_get APPLE_SWIFT_VERSION 6.4.4)
    dir=$(systui_bt_config_get APPLE_SWIFT_DIR /opt/systui-swift)
    arch=$(uname -m)
    case "$arch" in
        x86_64|amd64) arch=x86_64 ;;
        aarch64|arm64) arch=aarch64 ;;
        *) return 1 ;;
    esac
    case "$(systui_os_release_value VERSION_ID 2>/dev/null || true)" in
        22.04) tag=ubuntu2204; pkg=ubuntu22.04 ;;
        *)     tag=ubuntu2404; pkg=ubuntu24.04 ;;
    esac
    url="https://download.swift.org/swift-$ver-release/$tag-$arch/swift-$ver-RELEASE/swift-$ver-RELEASE-$pkg-$arch.tar.gz"
    tmp="${SYSTUI_TMP:-/tmp}/swift-$ver-$arch.$$.tar.gz"
    run_cmd "Download Swift $ver" curl -fL "$url" -o "$tmp" || return 1
    mkdir -p "$dir" || return 1
    dest="$dir/swift-$ver-RELEASE-$pkg-$arch"
    run_cmd "Extract Swift $ver" sh -c 'tar -xzf "$1" -C "$2"' _ "$tmp" "$dir" || return 1
    [ -x "$dest/usr/bin/swift" ] || return 1
    ln -sfn "$dest" "$dir/current" 2>/dev/null || true
    profile=/etc/profile.d/systui-apple-swift.sh
    printf '# Generated by systui — Apple iOS Swift toolchain\nexport PATH="%s/current/usr/bin:$PATH"\n' "$dir" > "$profile" 2>/dev/null || true
    export PATH="$dest/usr/bin:$PATH"
    return 0
}

systui_bt_apple_deps_error() { # <tool> <missing-list>
    local tool="$1" missing="$2" file="${SYSTUI_TMP:-/tmp}/systui-apple-deps-error"
    {
        printf 'MISSING DEPENDENCIES FOR %s\n\n' "$tool"
        printf 'Unresolved: %s\n\n' "$missing"
        printf 'Installable distro packages: %s\n' "$(systui_bt_apple_prereq_pkgs "$tool")"
        printf 'Swift 6.4+ (Xcode 27 SDK): https://swift.org/install/linux\n'
        printf '  Systui can install it automatically (APPLE_SWIFT_AUTO_INSTALL=1).\n'
        printf 'Xcode 27.1 SDK archive: https://developer.apple.com/download/all/?q=Xcode\n'
        printf 'FUSE (for xtool AppImage): libfuse2 (apt) / fuse3 (apk, pacman, dnf, zypper, xbps)\n'
    } > "$file"
    tui_text "Missing $tool dependencies" "$file"
    if declare -F log >/dev/null 2>&1; then log "apple-deps: unresolved for $tool: $missing"; fi
    return 0
}

systui_bt_apple_install_prereqs() { # [xcross|xtool]
    local tool="${1:-xcross}" pkgs='' p='' missing='' unresolved='' swift_auto
    for p in $(systui_bt_apple_prereq_pkgs "$tool"); do
        if declare -F is_pkg_installed >/dev/null 2>&1; then
            is_pkg_installed "$p" || missing+="${missing:+ }$p"
        else
            missing+="${missing:+ }$p"
        fi
    done
    if [ -n "$missing" ]; then
        read -ra pkgs <<< "$missing"
        pm_install "${pkgs[@]}" || return 1
    fi
    if ! systui_bt_apple_swift_ok; then
        swift_auto=$(systui_bt_config_get APPLE_SWIFT_AUTO_INSTALL 1)
        if [ "$swift_auto" = 1 ] && [ "$(uname -s)" = Linux ]; then
            systui_bt_apple_install_swift || true
        fi
        if ! systui_bt_apple_swift_ok; then
            tui_msg "Swift toolchain" \
                "Swift 6.4+ is required for Xcode 27 SDK builds on Linux.\nInstall it from https://swift.org/install/linux or set APPLE_SWIFT_AUTO_INSTALL=1 and retry."
            unresolved='swift:6.4+'
        fi
    fi
    local line
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        case " $unresolved " in *" $line "*) ;; *) unresolved+="${unresolved:+ }$line" ;; esac
    done < <(systui_bt_apple_missing_deps "$tool")
    if [ -n "$unresolved" ]; then
        if [ "$(systui_bt_config_get APPLE_DEPS_AUTO_FIX 1)" = 1 ]; then
            systui_bt_apple_deps_error "$tool" "$unresolved"
            return 1
        fi
        if declare -F warn >/dev/null 2>&1; then warn "apple-deps: unresolved for $tool: $unresolved"; fi
    fi
    return 0
}

# --- install / remove --------------------------------------------------------

systui_bt_xcross_install() {
    local ver dir method install_dir profile xc_bin
    ver=$(systui_bt_config_get XCROSS_VERSION latest)
    dir=$(systui_bt_config_get XCROSS_INSTALL_DIR /usr/local/bin)
    method=$(systui_bt_config_get XCROSS_INSTALL_METHOD installer)
    install_dir="${XCROSS_INSTALL_DIR:-$dir}"
    systui_bt_apple_install_prereqs xcross || return 1
    case "$method" in
        pip)
            systui_bt_pip_install xcross "$([ "$ver" = latest ] && printf latest || printf '%s' "$ver")" || return 1 ;;
        *)
            run_cmd "Install xcross" \
                env INSTALL_DIR="$install_dir" XCROSS_VERSION="$ver" \
                sh -c 'curl -fsSL https://raw.githubusercontent.com/arxdeus/xcross/main/install.sh | sh' || return 1 ;;
    esac
    # The installer may place xcross in a directory not yet on PATH; record it
    # and export it for the rest of this session before running setup.
    xc_bin="$install_dir/xcross"
    [ -x "$xc_bin" ] || xc_bin=$(command -v xcross 2>/dev/null || true)
    if [ -n "$xc_bin" ] && [ -x "$xc_bin" ]; then
        profile=/etc/profile.d/systui-xcross-path.sh
        printf '# Generated by systui — xcross PATH\nexport PATH="%s:$PATH"\n' "$install_dir" > "$profile" 2>/dev/null || true
        export PATH="$install_dir:$PATH"
    else
        systui_bt_apple_deps_error xcross "bin:xcross (expected at $install_dir/xcross)"
        return 1
    fi
    # xcross setup verifies and installs host requirements; a failure here is a
    # dependency failure, never silently ignored.
    if ! run_cmd "xcross setup" xcross setup; then
        systui_bt_apple_deps_error xcross "xcross setup failed (see $LOGFILE)"
        return 1
    fi
    return 0
}

systui_bt_xtool_install() {
    local ver dir arch dest appimage report
    ver=$(systui_bt_config_get XTOOL_VERSION latest)
    dir=$(systui_bt_config_get XTOOL_INSTALL_DIR /usr/local/bin)
    dest="${XTOOL_INSTALL_DIR:-$dir}/xtool"
    systui_bt_apple_install_prereqs xtool || return 1
    if [ "$(uname -s)" = Darwin ]; then
        run_cmd "Install xtool" sh -c 'curl -fsSL https://xtool.dev/install.sh | sh'
        return $?
    fi
    arch=$(uname -m)
    case "$arch" in
        x86_64|amd64) arch=x86_64 ;;
        aarch64|arm64) arch=arm64 ;;
        *) tui_msg "xtool" "Unsupported Linux architecture: $arch"; return 1 ;;
    esac
    appimage="${SYSTUI_TMP:-/tmp}/xtool-$arch.AppImage.$$"
    if [ "$ver" = latest ]; then
        run_cmd "Download xtool AppImage" \
            curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-$arch.AppImage" -o "$appimage" || return 1
    else
        run_cmd "Download xtool AppImage ($ver)" \
            curl -fL "https://github.com/xtool-org/xtool/releases/download/$ver/xtool-$arch.AppImage" -o "$appimage" || return 1
    fi
    mkdir -p "$(dirname "$dest")" || return 1
    run_cmd "Install xtool binary" sh -c 'chmod 0755 "$1" && mv -fT -- "$1" "$2"' _ "$appimage" "$dest" || return 1
    if ! "$dest" --help >/dev/null 2>&1; then
        # AppImage can still run without FUSE via extract-and-run; try that
        # before reporting a hard dependency failure.
        if "$dest" --appimage-extract-and-run --help >/dev/null 2>&1; then
            report="${SYSTUI_TMP:-/tmp}/systui-xtool-nofuse"
            printf 'xtool AppImage runs via --appimage-extract-and-run (FUSE unavailable).\n' > "$report"
            tui_text "xtool FUSE fallback" "$report"
        else
            systui_bt_apple_install_prereqs xtool || return 1
            if ! "$dest" --help >/dev/null 2>&1; then
                systui_bt_apple_deps_error xtool "$(systui_bt_apple_missing_deps xtool | tr '\n' ' ') bin:xtool-startup"
                return 1
            fi
        fi
    fi
    systui_bt_config_set XTOOL_PATH "$dest" || true
    tui_msg "xtool" "xtool installed at $dest.\nRun 'xtool setup' from its management menu to log in and install the Darwin SDK."
    return 0
}

systui_bt_xcross_remove() {
    local dir libdir
    if python3 -m pip show xcross >/dev/null 2>&1; then
        run_cmd "Remove xcross (pip)" python3 -m pip uninstall -y xcross
        return $?
    fi
    dir=$(systui_bt_config_get XCROSS_INSTALL_DIR /usr/local/bin)
    libdir="$(dirname "${XCROSS_INSTALL_DIR:-$dir}")/lib"
    rm -f -- "${XCROSS_INSTALL_DIR:-$dir}/xcross" "${XCROSS_INSTALL_DIR:-$dir}/xcrun" \
        "$libdir"/libdartaot* "$libdir"/OpenAppleMacrosServer 2>/dev/null || true
    tui_msg "xcross" "Removed xcross launcher and runtime libraries from ${XCROSS_INSTALL_DIR:-$dir}.\nDarwin SDK and Apple credentials in ~/.config/xcross were kept."
    return 0
}

systui_bt_xtool_remove() {
    local path
    path=$(systui_bt_config_get XTOOL_PATH '')
    [ -n "$path" ] || path="$(systui_bt_config_get XTOOL_INSTALL_DIR /usr/local/bin)/xtool"
    [ -f "$path" ] || { tui_msg "xtool" "No xtool binary found at $path."; return 0; }
    rm -f -- "$path" || return 1
    tui_msg "xtool" "Removed $path.\nApple credentials and SDK state were kept."
    return 0
}

# --- one-command Apple iOS bootstrap -----------------------------------------

systui_bt_apple_xcode_xip() {
    local xip
    xip=$(systui_bt_config_get APPLE_XCODE_XIP '')
    [ -n "$xip" ] || xip=$(systui_bt_config_get XCROSS_XCODE_XIP '')
    [ -n "$xip" ] || xip=$(systui_bt_config_get XTOOL_XCODE_XIP '')
    printf '%s\n' "$xip"
}

systui_bt_apple_xcode_guidance() { # <output-file>
    cat > "$1" <<'EOF'
Xcode.xip is required to extract the Apple iOS SDK (headers, frameworks and
Swift module interfaces). Apple requires an authenticated browser download:

  1. Open https://developer.apple.com/download/all/?q=Xcode in a browser
  2. Sign in with your Apple ID and download Xcode 27.1 (Xcode_27.1.xip)
  3. Save it locally and enter the path when prompted, or set APPLE_XCODE_XIP
  4. Run: xcross sdk install /path/to/Xcode_27.1.xip

The archive is private Apple-licensed; systui never uploads or copies it.
EOF
}

systui_bt_apple_bootstrap() {
    local xip report guidance
    report="${SYSTUI_TMP:-/tmp}/systui-apple-ios-bootstrap"
    guidance="${SYSTUI_TMP:-/tmp}/systui-apple-xcode-guide"
    systui_bt_apple_xcode_guidance "$guidance"
    {
        printf 'APPLE iOS ONE-COMMAND BOOTSTRAP\n'
        printf 'Generated: %s\n\n' "$(date '+%F %T')"
        printf 'Runtime: %s\n' "$(uname -s)"
        printf 'Swift: %s (6.4+ required on Linux for Xcode 27 SDK)\n' \
            "$(systui_bt_apple_swift_version || echo missing)"
        printf 'Distro prerequisites: %s\n\n' "$(systui_bt_apple_prereq_pkgs)"
    } > "$report"

    # 1. Prerequisites (packages + Swift check).
    systui_bt_apple_install_prereqs || { tui_msg "Apple iOS bootstrap" "Prerequisite installation failed."; return 1; }
    printf '1. Prerequisites: checked\n' >> "$report"

    # 2. Install tools only when missing.
    if ! systui_bt_installed xcross; then
        systui_bt_install_one xcross || { tui_msg "Apple iOS bootstrap" "xcross installation failed."; return 1; }
    fi
    if ! systui_bt_installed xtool; then
        systui_bt_install_one xtool || { tui_msg "Apple iOS bootstrap" "xtool installation failed."; return 1; }
    fi
    printf '2. xcross: %s\n2. xtool: %s\n' \
        "$(systui_bt_status xcross)" "$(systui_bt_status xtool)" >> "$report"

    # 3. Xcode.xip and Darwin Swift SDK extraction.
    xip=$(systui_bt_apple_xcode_xip)
    if [ -z "$xip" ] || [ ! -e "$xip" ]; then
        tui_text "Xcode.xip required" "$guidance"
        xip=$(tui_input "Darwin Swift SDK" \
            "Full path to Xcode_27.1.xip (blank = skip SDK extraction):" "$xip") || xip=''
        if [ -n "$xip" ]; then
            if [ ! -e "$xip" ]; then
                tui_msg "Xcode.xip" "Path does not exist: $xip\nSee the download guidance."
                xip=''
            else
                systui_bt_config_set APPLE_XCODE_XIP "$xip" || true
                systui_bt_config_set XCROSS_XCODE_XIP "$xip" || true
                systui_bt_config_set XTOOL_XCODE_XIP "$xip" || true
            fi
        fi
    fi
    if [ -n "$xip" ] && [ -e "$xip" ]; then
        if tui_yesno "Darwin Swift SDK" "Extract the Darwin Swift SDK from:\n$xip\n\nThis runs 'xcross sdk install' and can take several minutes."; then
            systui_bt_xcross_cmd sdk install "$xip" || { tui_msg "Apple iOS bootstrap" "xcross sdk install failed."; return 1; }
            printf '3. Darwin Swift SDK: extracted from %s\n' "$xip" >> "$report"
        else
            printf '3. Darwin Swift SDK: deferred (Xcode.xip at %s)\n' "$xip" >> "$report"
        fi
    else
        printf '3. Darwin Swift SDK: pending Xcode.xip\n' >> "$report"
    fi

    # 4. Apple Developer Services authentication cannot be automated without
    #    credentials; give exact next commands and optionally launch xtool setup.
    {
        printf '\nNEXT STEPS (Apple authentication is interactive)\n'
        printf '  xcross auth       # Apple ID or App Store Connect API key\n'
        printf '  xtool setup       # Apple login and SDK path\n'
        printf '  xcross flutter doctor   # or: xcross compose doctor / swift doctor\n'
        printf '\nXcode.xip guidance:\n'
        cat "$guidance"
    } >> "$report"
    tui_text "Apple iOS bootstrap" "$report"
    if tui_yesno "Apple authentication" "Launch 'xtool setup' now to log in and finish SDK configuration?"; then
        systui_bt_xtool_cmd setup
    fi
    return 0
}

# --- wrappers over 137-build-utilities.sh ------------------------------------

_systui_bt_wrap_apple_fn() { # <name> <saved-name>
    local name="$1" saved="$2" def
    declare -F "$name" >/dev/null 2>&1 || return 1
    declare -F "$saved" >/dev/null 2>&1 && return 0
    def=$(declare -f "$name")
    def=${def/#$name ()/$saved ()}
    def=${def/#$name()/$saved()}
    eval "$def"
}

_systui_bt_wrap_apple_fn systui_bt_install_one _systui_bt_base_install_one_apple
_systui_bt_wrap_apple_fn systui_bt_remove_one _systui_bt_base_remove_one_apple
_systui_bt_wrap_apple_fn systui_bt_verify _systui_bt_base_verify_apple
_systui_bt_wrap_apple_fn systui_bt_requirement_pkgs _systui_bt_base_requirement_pkgs_apple
_systui_bt_wrap_apple_fn systui_bt_tool_extras_menu _systui_bt_base_extras_menu_apple
unset -f _systui_bt_wrap_apple_fn

systui_bt_install_one() {
    case "$1" in
        xcross) systui_bt_xcross_install ;;
        xtool)  systui_bt_xtool_install ;;
        *)      _systui_bt_base_install_one_apple "$@" ;;
    esac
}

systui_bt_remove_one() {
    case "$1" in
        xcross) systui_bt_xcross_remove ;;
        xtool)  systui_bt_xtool_remove ;;
        *)      _systui_bt_base_remove_one_apple "$@" ;;
    esac
}

systui_bt_verify() {
    case "$1" in
        xtool)
            systui_bt_bin_of xtool; local bin=${SYSTUI_BT_OUT:-xtool}
            if ! systui_bt_installed xtool; then
                tui_msg "Verify xtool" "xtool is not installed."
                return 1
            fi
            local out
            out=$(run_cmd "Verify xtool" "$bin" --help 2>&1) && \
                tui_msg "Verify xtool" "${out:0:400}"
            ;;
        *) _systui_bt_base_verify_apple "$@" ;;
    esac
}

systui_bt_requirement_pkgs() { # <requirement> -> native packages
    local req="$1" fam; fam=$(systui_bt_family)
    case "$req:$fam" in
        usbmuxd:*) printf 'usbmuxd\n' ;;
        libimobiledevice:apt) printf 'libimobiledevice-utils libimobiledevice6\n' ;;
        libimobiledevice:apk|libimobiledevice:pacman|libimobiledevice:xbps) printf 'libimobiledevice\n' ;;
        libimobiledevice:dnf) printf 'libimobiledevice-utils\n' ;;
        libimobiledevice:zypper) printf 'libimobiledevice-tools\n' ;;
        fuse:apt) printf 'libfuse2t64\n' ;;
        fuse:apk|fuse:pacman|fuse:zypper|fuse:xbps) printf 'fuse3\n' ;;
        fuse:dnf) printf 'fuse3-libs\n' ;;
        swift:*) return 1 ;;  # Swift 6.4+ comes from swift.org, not distro packages
        *) _systui_bt_base_requirement_pkgs_apple "$@" ;;
    esac
}

# --- xcross / xtool command helpers ------------------------------------------

systui_bt_xcross_cmd() { # <args...>
    local bin
    systui_bt_bin_of xcross; bin=${SYSTUI_BT_OUT:-xcross}
    run_cmd "xcross $*" "$bin" "$@"
}

systui_bt_xtool_cmd() { # <args...>
    local bin
    systui_bt_bin_of xtool; bin=${SYSTUI_BT_OUT:-$(systui_bt_config_get XTOOL_PATH xtool)}
    [ -n "$bin" ] || bin=xtool
    run_cmd "xtool $*" "$bin" "$@"
}

systui_bt_xcross_framework_menu() { # <framework>
    local fw="$1" c
    local -a opts=()
    case "$fw" in
        flutter) opts=(doctor "Readiness check" run "Build, install, launch and hot reload" build "Build .app or .ipa" install "Build and install release" precache "Fetch engine artifacts" clean "Clear project caches" ide "Generate IDE config") ;;
        dn)      opts=(doctor "Readiness check" build "Build .app or .ipa" install "Build and install" run "Build, install and hot reload") ;;
        compose) opts=(setup "Set up Compose iOS project" doctor "Readiness check" build "Build Compose app" run "Build and run" install "Build and install" clean "Clear project caches") ;;
        swift)   opts=(new "Create a SwiftPM iOS project" doctor "Readiness check" build "Build SwiftPM app" run "Build and run" install "Build and install" clean "Clear project caches") ;;
        *) return 1 ;;
    esac
    c=$(tui_menu_no_tags "xcross $fw" "xcross $fw <command>:" "${opts[@]}" back "Back") || return 0
    [ "$c" = back ] && return 0
    if [ "$c" = new ] && [ "$fw" = swift ]; then
        local path
        path=$(tui_input "New SwiftPM project" "Project directory:" "$HOME/ios-app") || return 0
        [ -n "$path" ] || return 0
        systui_bt_xcross_cmd swift new "$path"
    else
        systui_bt_xcross_cmd "$fw" "$c"
    fi
}

systui_bt_xcross_menu() {
    local c xip path ipa bundle
    while true; do
        c=$(tui_menu_no_tags "xcross management" \
            "xcross 2.x — build, sign, install and debug iOS apps on Linux:" \
            prereqs    "Check and install Linux prerequisites" \
            setup      "Run xcross setup (host requirements)" \
            sdk        "Darwin Swift SDK — install from Xcode.xip or clean" \
            auth       "Apple Developer credentials (auth / auth clean)" \
            config     "Show or validate config.yaml" \
            cache      "Prune xcross caches" \
            update     "Update xcross" \
            completion "Print shell completion script" \
            devices    "List devices and manage the RSD tunnel" \
            inspect    "Inspect bundles, projects, logs and crashes" \
            install    "Sign and install an .ipa or .app" \
            flutter    "Flutter — run, build, doctor, precache, clean" \
            dn         "DartNative — doctor, build, install, run" \
            compose    "Compose Multiplatform — setup, build, run, install" \
            swift      "Swift / Xcode — new, build, run, install" \
            back       "Back") || return 0
        case "$c" in
            prereqs)
                local report="${SYSTUI_TMP:-/tmp}/systui-xcross-prereqs"
                systui_bt_apple_prereq_report "$report"
                printf '\nMissing dependencies:\n%s\n' \
                    "$(systui_bt_apple_missing_deps xcross | tr '\n' ' ')" >> "$report"
                tui_text "xcross prerequisites" "$report"
                tui_yesno "Install prerequisites" "Install available distro prerequisites and Swift 6.4+?" && \
                    systui_bt_apple_install_prereqs xcross ;;
            setup) systui_bt_xcross_cmd setup ;;
            sdk)
                c=$(tui_menu_no_tags "Darwin Swift SDK" "Extract the iOS SDK once from Xcode.xip:" \
                    install "xcross sdk install <Xcode.xip|Xcode.app>" \
                    clean   "xcross sdk clean" \
                    back    "Back") || continue
                case "$c" in
                    install)
                        xip=$(tui_input "Darwin SDK" "Path to Xcode.xip or Xcode.app:" \
                            "$(systui_bt_config_get XCROSS_XCODE_XIP '')") || continue
                        [ -n "$xip" ] && [ -e "$xip" ] || { tui_msg "Darwin SDK" "Path does not exist: $xip"; continue; }
                        systui_bt_config_set XCROSS_XCODE_XIP "$xip" || true
                        systui_bt_xcross_cmd sdk install "$xip" ;;
                    clean) systui_bt_xcross_cmd sdk clean ;;
                esac ;;
            auth)
                c=$(tui_menu_no_tags "Apple credentials" "xcross auth:" \
                    login "Save or update Apple credentials" \
                    clean "Remove saved Apple credentials" \
                    back  "Back") || continue
                case "$c" in
                    login) systui_bt_xcross_cmd auth ;;
                    clean) systui_bt_xcross_cmd auth clean ;;
                esac ;;
            config)
                c=$(tui_menu_no_tags "xcross config" "Configuration and path validation:" \
                    show     "Print config.yaml" \
                    validate "Validate every configured path" \
                    edit     "Open the interactive TUI config editor" \
                    back     "Back") || continue
                [ "$c" = back ] || systui_bt_xcross_cmd config "$c" ;;
            cache) systui_bt_xcross_cmd cache prune ;;
            update) systui_bt_xcross_cmd update ;;
            completion) systui_bt_xcross_cmd completion ;;
            devices)
                c=$(tui_menu_no_tags "iOS devices" "Connected devices and tunnel:" \
                    list        "xcross inspect devices" \
                    watch       "Watch for device connections" \
                    tunnel      "Mount DDI and start RSD tunnel" \
                    tunnel-wifi "Start tunnel over Wi-Fi" \
                    back        "Back") || continue
                case "$c" in
                    list) systui_bt_xcross_cmd inspect devices ;;
                    watch) systui_bt_xcross_cmd inspect devices --watch ;;
                    tunnel) systui_bt_xcross_cmd tunnel ;;
                    tunnel-wifi) systui_bt_xcross_cmd tunnel --wifi ;;
                esac ;;
            inspect)
                c=$(tui_menu_no_tags "xcross inspect" "Inspect bundles, projects and device logs:" \
                    bundle  "Inspect an .ipa or .app (signing, entitlements, Info.plist)" \
                    project "Inspect iOS project settings" \
                    logs    "Stream live iPhone logs over USB" \
                    crash   "List iPhone crash reports" \
                    back    "Back") || continue
                case "$c" in
                    bundle)
                        path=$(tui_input "Inspect bundle" "Path to .ipa or .app:" "") || continue
                        [ -n "$path" ] && systui_bt_xcross_cmd inspect "$path" ;;
                    project) systui_bt_xcross_cmd inspect project ;;
                    logs)    systui_bt_xcross_cmd inspect logs ;;
                    crash)   systui_bt_xcross_cmd inspect crash list ;;
                esac ;;
            install)
                ipa=$(tui_input "Install IPA" "Path to .ipa or .app:" "") || continue
                [ -n "$ipa" ] && systui_bt_xcross_cmd install "$ipa" ;;
            flutter|dn|compose|swift) systui_bt_xcross_framework_menu "$c" ;;
            back|'') return 0 ;;
        esac
    done
}

systui_bt_xtool_menu() {
    local c path bundle ipa report
    while true; do
        c=$(tui_menu_no_tags "xtool management" \
            "xtool 2.x — SwiftPM and Xcode iOS builds on Linux, Windows and macOS:" \
            host      "Check host, Swift 6.4+, usbmuxd and Xcode.xip" \
            setup     "Run xtool setup (Apple login and SDK)" \
            auth      "Manage Apple Developer Services authentication" \
            sdk       "Manage the Darwin Swift SDK" \
            new       "Create a new xtool SwiftPM project" \
            dev       "Build and run an xtool project" \
            devices   "List connected iOS devices" \
            install   "Install an .ipa on a device" \
            uninstall "Uninstall an app by bundle ID" \
            launch    "Launch an installed app by bundle ID" \
            ds        "Interact with Apple Developer Services" \
            paths     "Configure xtool paths" \
            back      "Back") || return 0
        case "$c" in
            host)
                report="${SYSTUI_TMP:-/tmp}/systui-xtool-host"
                systui_bt_apple_prereq_report "$report"
                printf '\nMissing dependencies:\n%s\n' \
                    "$(systui_bt_apple_missing_deps xtool | tr '\n' ' ')" >> "$report"
                tui_text "xtool host" "$report"
                tui_yesno "Install prerequisites" "Install available distro prerequisites and Swift 6.4+?" && \
                    systui_bt_apple_install_prereqs xtool ;;
            setup) systui_bt_xtool_cmd setup ;;
            auth)  systui_bt_xtool_cmd auth ;;
            sdk)   systui_bt_xtool_cmd sdk ;;
            new)
                path=$(tui_input "New xtool project" "Project directory:" "$HOME/ios-app") || continue
                [ -n "$path" ] && systui_bt_xtool_cmd new "$path" ;;
            dev)   systui_bt_xtool_cmd dev ;;
            devices) systui_bt_xtool_cmd devices ;;
            install)
                ipa=$(tui_input "xtool install" "Path to .ipa:" "") || continue
                [ -n "$ipa" ] && systui_bt_xtool_cmd install "$ipa" ;;
            uninstall|launch)
                bundle=$(tui_input "xtool $c" "App bundle identifier:" "") || continue
                [ -n "$bundle" ] && systui_bt_xtool_cmd "$c" "$bundle" ;;
            ds)    systui_bt_xtool_cmd ds ;;
            paths) systui_bt_tool_config_menu xtool ;;
            back|'') return 0 ;;
        esac
    done
}

systui_bt_tool_extras_menu() {
    case "$1" in
        xcross) systui_bt_xcross_menu ;;
        xtool)  systui_bt_xtool_menu ;;
        *)      _systui_bt_base_extras_menu_apple "$@" ;;
    esac
}

SYSTUI_BT_PRESETS+='
apple-ios|Apple iOS build tools|xcross, xtool, LLVM, source tools and Linux device prerequisites|xcross xtool source-tools clang|XCROSS_INSTALL_METHOD=installer
'
