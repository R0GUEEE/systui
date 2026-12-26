# shellcheck shell=bash
# Re-enter only the non-bootstrap phase. Never evaluate recorded shell text.
rootfs_deb_finish() {
    local t=$1 family=$2 suite=$3 cpu=$4 url=$5 packages=$6
    rootfs_set_build_stage "$t" guest-probe || return 1
    rootfs_guest_probe "$t" "$family" "$cpu" "$suite" || return 1
    rootfs_set_build_stage "$t" sources-configuring || return 1
    if [[ $family == ubuntu ]]; then
        rootfs_prepare_ubuntu_apt "$t" "$suite" "$cpu" "$url" || { rootfs_set_build_stage "$t" sources-failed; return 1; }
    fi
    rootfs_set_build_stage "$t" trust-installing || return 1
    if ! rootfs_apt_prepare_trust "$t"; then
        rootfs_apt_release_trust "$t"
        rootfs_set_build_stage "$t" trust-failed
        warn "Native certificate installation failed. See $LOGFILE"
        return 1
    fi
    rootfs_apt_release_trust "$t"
    rootfs_set_build_stage "$t" packages-running || return 1
    if [[ -n ${packages// /} ]]; then
        rootfs_install_deb_packages "$t" "$packages" || { rootfs_set_build_stage "$t" packages-failed; return 1; }
    fi
    rootfs_set_build_stage "$t" packages-complete
}

rootfs_build_report() {
    local t=$1 report k v
    report=$(mktemp "$SYSTUI_TMP/build-status.XXXXXX") || return 1
    {
        printf 'Root: %s\n' "$t"
        for k in DISTRO RELEASE ARCH BACKEND STAGE INIT COMPRESSION; do
            v=$(rootfs_state_get "$t" "$k" || :); printf '%-18s %s\n' "$k" "${v:-not recorded}"
        done
        printf 'Guest ID           %s\n' "$(rootfs_guest_field "$t" ID || echo unavailable)"
        printf 'Guest CPU          %s\n' "$(sysver_tree_arch "$t" || echo unavailable)"
        printf 'Detected init      %s\n' "$(systui_rootfs_init_detect "$t" || :)"
        printf 'Package family     %s\n' "$(rootfs_detect_pm "$t")"
        if systui_apt_has_bundle "$t"; then echo 'CA bundle          present'; else echo 'CA bundle          not found'; fi
        if [[ -s $t/etc/resolv.conf ]]; then echo 'DNS config         present'; else echo 'DNS config         missing or generated at boot'; fi
        printf '\nBuild log: %s\n' "$LOGFILE"
    } > "$report"
    tui_text 'Build diagnostics' "$report" || :
    rm -f -- "$report"
}

rootfs_checkpoint_menu() {
    local t=$1 choice stage family suite cpu init comp url packages
    stage=$(rootfs_state_get "$t" STAGE || :)
    choice=$(tui_menu 'Build checkpoints' "Last stage: ${stage:-unknown}" report 'Inspect build and guest' resume 'Resume or repair' verify 'Check boot and package readiness' back Back) || return 0
    case $choice in
        report) rootfs_build_report "$t"; return ;;
        resume|verify) ;;
        *) return 0 ;;
    esac
    family=$(rootfs_state_get "$t" DISTRO || :); suite=$(rootfs_state_get "$t" RELEASE || :)
    cpu=$(rootfs_state_get "$t" ARCH || :); init=$(rootfs_state_get "$t" INIT || :)
    comp=$(rootfs_state_get "$t" COMPRESSION || :)
    if ! rootfs_valid_release "$suite" || ! [[ $family =~ ^[a-z]+$ && $cpu =~ ^[a-z0-9]+$ ]] || ! rootfs_release_compatible "$family" "$cpu" "$suite"; then
        tui_msg 'No compatible build record' 'Use Workbench repair for imported images.'; return 1
    fi
    tui_yesno 'Guest checks' "Execute commands in the trusted rootfs $t?" || return 0
    if [[ $choice == resume ]]; then
        case $stage in
            packages-*|sources-*|guest-*|trust-*)
                case $family in debian|ubuntu|devuan|kali) ;; *) return 1 ;; esac
                url=$(rootfs_state_get "$t" MIRROR); packages=$(rootfs_state_get "$t" PACKAGES)
                rootfs_valid_mirror "$url" && rootfs_deb_finish "$t" "$family" "$suite" "$cpu" "$url" "$packages" || return 1
                local qemu=0
                if needs_qemu "$cpu"; then qemu=1; fi
                rootfs_init_prepare "$t" "$family" "$cpu" "$init" "$qemu" || {
                    rootfs_set_build_stage "$t" init-failed; return 1; }
                rootfs_cfg_menu "$t"
                rootfs_init_finalize "$t" "$family" "$init" || {
                    rootfs_set_build_stage "$t" init-failed; return 1; }
                rootfs_set_build_stage "$t" postconfig-complete ;;
            postconfig-complete|validation-failed|compression-failed|archiving) ;;
            *) rootfs_continue_generation "$t"; return ;;
        esac
    fi
    if ! rootfs_guest_probe "$t" "$family" "$cpu" "$suite" || ! rootfs_validate_integrity "$t" "$init"; then
        tui_msg 'Readiness failed' "Inspect $LOGFILE before packing."; return 1
    fi
    if [[ $choice == resume ]]; then
        case $comp in
            gz|xz|zst) tui_yesno 'Publish verified archive' "Replace $t.tar.$comp if present?" || return 0
                rootfs_publish_archive "$t" "$comp" "$t.tar.$comp" || return 1 ;;
            none) ;; *) return 1 ;;
        esac
        rootfs_set_build_stage "$t" complete
    fi
    tui_msg 'Readiness' 'Guest execution and package checks passed.'
}
