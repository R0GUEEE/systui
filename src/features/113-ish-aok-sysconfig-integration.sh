# shellcheck shell=bash
# Rootfs integration for iSH-AOK / iOS LinuxKit.
# Loaded after 112-ish-aok-optimization.sh so iOS-linuxkit has one authoritative
# home under Rootfs and does not compete with System Configuration.

# Standalone safety: this feature calls systui_alias_function below, so it must
# be able to pull in the helper when it is sourced without core/common.sh
# (tests, reduced builds). Every other feature that uses the helper does this.
if ! declare -F systui_alias_function >/dev/null 2>&1; then
    _systui_alias_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/core/alias.sh"
    # shellcheck disable=SC1090
    [ -r "$_systui_alias_mod" ] && . "$_systui_alias_mod"
    unset _systui_alias_mod
fi

systui_aok_environment_text() {
    printf 'iSH-AOK / iOS LinuxKit environment\n=================================\n\n'
    printf 'iSH-AOK runtime : %s\n' "$([ -e /proc/ish ] && printf detected || printf not-detected)"
    printf 'host arch       : %s\n' "$(uname -m 2>/dev/null || printf unknown)"
    printf 'iOSKit source   : %s\n' "${IOSKIT_SRC_DIR:-unset}"
    printf 'image directory : %s\n' "${IOSKIT_IMAGES_DIR:-unset}"
    printf 'default image   : %s\n' "${IOSKIT_DEFAULT_IMAGE:-none}"
    printf 'images          : %s\n' "$(systui_ioskit_image_count 2>/dev/null || printf 0)"
    printf 'AOT workspace   : %s\n' "$(systui_ioskit_aot_root 2>/dev/null || printf unavailable)"
    printf 'Bun             : %s\n' "$(systui_ioskit_aot_bun 2>/dev/null || printf missing)"
    printf '\nRuntime interfaces\n'
    [ -d /proc/ish ] && find /proc/ish -maxdepth 1 -type f -o -type d 2>/dev/null | sed 's/^/  /' || printf '  /proc/ish unavailable on this host\n'
}

systui_aok_profile_reset() {
    local i="$1" f
    f=$(systui_aok_file "$i")
    [ -e "$f" ] || { tui_msg "Reset profile" "No saved profile exists for $i."; return 0; }
    tui_yesno "Reset profile" "Delete the saved SystUI iSH-AOK profile for $i?\n\nThe guest image itself will not be deleted." || return 0
    rm -f -- "$f"
    tui_msg "Reset profile" "Saved profile reset. Image files were left intact."
}

systui_aok_profile_export() {
    local i="$1" f out
    f=$(systui_aok_file "$i")
    [ -r "$f" ] || { tui_msg "Export profile" "No saved profile exists for $i."; return 1; }
    out=$(tui_input "Export profile" "Destination file:" "${HOME:-/tmp}/systui-ish-aok-$i.conf") || return 0
    [ -n "$out" ] || return 0
    mkdir -p "$(dirname "$out")" 2>/dev/null || true
    cp -- "$f" "$out" && tui_msg "Export profile" "Exported to:\n$out"
}

systui_aok_profile_import() {
    local i="$1" src line k v
    src=$(tui_input "Import profile" "Profile file to import:" "") || return 0
    [ -r "$src" ] || { tui_msg "Import profile" "File is not readable."; return 1; }
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue ;; *=*) k=${line%%=*}; v=${line#*=}; systui_aok_set "$i" "$k" "$v" 2>/dev/null || true ;; esac
    done < "$src"
    tui_msg "Import profile" "Imported supported settings for $i."
}

systui_aok_profiles_menu() {
    local i c
    i=$(systui_ioskit_choose_image) || return 0
    [ -n "$i" ] || return 0
    while true; do
        tui_capture_menu c tui_menu_no_tags "iSH-AOK profile management — $i" \
            "Manage SystUI's saved per-image tuning profile:$(tui_hint_line Open)" \
            edit   "Open the full optimizer for this image" \
            export "Export profile" \
            import "Import supported profile values" \
            reset  "Reset saved profile (does not delete image)" \
            back   "Back" || return $?
        case "$c" in
            edit) systui_aok_image_menu "$i" ;;
            export) systui_aok_profile_export "$i" ;;
            import) systui_aok_profile_import "$i" ;;
            reset) systui_aok_profile_reset "$i" ;;
            back|'') return 0 ;;
        esac
    done
}

systui_aok_diagnostics_menu() {
    local c i
    while true; do
        tui_capture_menu c tui_menu_no_tags "iSH-AOK diagnostics" \
            "Inspect runtime capabilities and image-specific configuration:$(tui_hint_line Open)" \
            env    "Environment and detected runtime interfaces" \
            image  "Inspect an image profile" \
            ioskit "iOS LinuxKit diagnostics" \
            aot    "AOT/native recorder status" \
            back   "Back" || return $?
        case "$c" in
            env) systui_ioskit_show_text "iSH-AOK environment" systui_aok_environment_text ;;
            image) i=$(systui_ioskit_choose_image) || continue; [ -n "$i" ] && systui_ioskit_show_text "iSH-AOK profile" systui_aok_status "$i" ;;
            ioskit) systui_ioskit_diagnostics_menu ;;
            aot) systui_ioskit_show_text "AOT status" systui_ioskit_aot_status_text ;;
            back|'') return 0 ;;
        esac
    done
}

systui_aok_ioskit_menu() {
    local c
    while true; do
        tui_capture_menu c tui_menu_no_tags "iSH-AOK image tuning" \
            "Tune iOS-linuxkit guest images specifically for the iSH-AOK runtime:$(tui_hint_line Open)" \
            optimize "Image optimizer — presets, accelerators, JIT, memory and advanced features" \
            profiles "Profile management — edit, import, export and reset" \
            diag     "iSH-AOK diagnostics and capability detection" \
            back     "Back to iOS-linuxkit" || return $?
        case "$c" in
            optimize) systui_aok_menu ;;
            profiles) systui_aok_profiles_menu ;;
            diag) systui_aok_diagnostics_menu ;;
            back|'') return 0 ;;
        esac
    done
}

# Rootfs is the single authoritative location for iOS-linuxkit.  This late
# definition intentionally follows the rootfs download/workbench integrations
# so it extends the final Rootfs menu instead of creating another competing
# System Configuration override.
menu_rootfs() {
    local c
    while true; do
        tui_capture_menu c tui_menu_no_tags "Rootfs" \
"Build, acquire, run and inspect Linux root filesystems.
iSH-AOK features and container resources are their own groups.$(tui_hint_line Open)" \
            acquire   "Build or download a rootfs — local build, prebuilt images, bootstrap tools" \
            manage    "Use an existing rootfs — chroot workbench" \
            distros   "Distro managers — tools that install and own distributions" \
            containers "Containers & virtualization — runtimes and machines" \
            ish       "iSH-AOK — AOT, Bedrock-AOK, app roots and iOS-linuxkit" \
            back      "Back to main menu" || return $?
        case "$c" in
            acquire)  menu_rootfs_acquire ;;
            manage)   menu_rootfs_manage ;;
            distros)  tui_call_menu menu_rootfs_distro_managers "Distro managers" ;;
            containers) tui_call_menu menu_rootfs_containers "Containers & virtualization" ;;
            ish)      menu_rootfs_ish_aok ;;
            back|'') return 0 ;;
            *)        tui_msg "Error" "Unknown option: $c" ;;
        esac
    done
}

# Anything that produces a rootfs tree: a guided build, a prebuilt image, or
# the low-level backend the build wizard uses.
menu_rootfs_acquire() {
    local c
    while true; do
        tui_capture_menu c tui_menu_no_tags "Rootfs — build or acquire" \
"Every route here ends with a rootfs tree you can open in the Workbench.$(tui_hint_line Open)" \
            build     "Build a new local rootfs (guided; not an app install)" \
            download  "Download a prebuilt rootfs (always tar.gz)" \
            bootstrap "Bootstrap tools — debootstrap, mmdebstrap, pacstrap and friends" \
            back      "Back" || return $?
        case "$c" in
            build)     rootfs_builder || true ;;
            download)  rootfs_download || true ;;
            bootstrap) menu_rootfs_bootstrap_tools || true ;;
            back|'')   return 0 ;;
        esac
    done
}

# Operating a tree that already exists.
menu_rootfs_manage() {
    local c
    while true; do
        tui_capture_menu c tui_menu_no_tags "Rootfs — use an existing tree" \
"Enter, mount, modify, package or delete a rootfs that is already on disk.$(tui_hint_line Open)" \
            workbench "Chroot workbench — enter, mount, pack, configure and delete" \
            back      "Back" || return $?
        case "$c" in
            workbench) menu_rootfs_workbench || true ;;
            back|'')   return 0 ;;
        esac
    done
}

# iSH-AOK specific features. These operate on app images and the AOT toolchain
# rather than on trees the Rootfs builder produced.
menu_rootfs_ish_aok() {
    local c
    while true; do
        tui_capture_menu c tui_menu_no_tags "Rootfs — iSH-AOK" \
"iOS-linuxkit and its AOT JIT pipeline, Bedrock-AOK and app roots.$(tui_hint_line Open)" \
            ioskit     "iOS-linuxkit — runtime, guest images, AOT and tuning" \
            bedrock    "Bedrock-AOK — install and manage a multi-distro environment" \
            guestroots "AOK app roots — catalog, install, mount or enter" \
            back       "Back" || return $?
        case "$c" in
            ioskit)     tui_call_menu menu_ios_linuxkit "iOS-linuxkit / AOT JIT" ;;
            bedrock)    tui_call_menu menu_bedrock_aok "Bedrock-AOK" ;;
            guestroots) tui_call_menu systui_aok_roots_menu "AOK app roots" ;;
            back|'')    return 0 ;;
        esac
    done
}

# The iOS-linuxkit front door lives here: the definition below adds iSH-AOK
# image tuning (optimize) to the manager's menu and keeps setup, diagnostics,
# guest filesystem, validation and settings in the same Rootfs-owned tree.
menu_ios_linuxkit() {
    local c
    systui_ioskit_load
    systui_ioskit_cache_warm
    while true; do
        tui_capture_menu c tui_menu_no_tags "iOS-linuxkit for iSH-AOK" \
            "Install, configure and operate iOS-linuxkit guest root filesystems.\n\n$(systui_ioskit_state_summary)\n\n$(systui_ioskit_recommendation)$(tui_hint_line Open)" \
            setup    "Install / configure — guided setup, profile and paths" \
            guestfs  "Guest root filesystems — import, export, run and host access" \
            optimize "iSH-AOK image tuning — performance profiles and runtime features" \
            aot      "AOT JIT — guided pipeline, stages, workspace and status" \
            status   "Status and diagnostics — host, source, tools, limits and AOT" \
            verify   "Validate and release — gates and packaging" \
            settings "Settings — paths, branch, pin and session switches" \
            about    "About iOS LinuxKit" \
            back     "Back to Rootfs" || return $?
        case "$c" in
            setup)    systui_ioskit_setup_menu; systui_ioskit_cache_warm ;;
            guestfs)  systui_ioskit_guestfs_menu; systui_ioskit_cache_warm ;;
            optimize) systui_aok_ioskit_menu ;;
            aot)      menu_ios_linuxkit_aot ;;
            status)   systui_ioskit_status_menu ;;
            verify)   systui_ioskit_verify_menu ;;
            settings) systui_ioskit_settings_menu ;;
            about)    systui_ioskit_about ;;
            back|'')  return 0 ;;
        esac
    done
}

return 0 2>/dev/null || true
