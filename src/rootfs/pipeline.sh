# shellcheck shell=bash
# Build execution and failure recovery.
#
# The actual per-distro bootstrap runs inside rootfs_build_and_finish, which
# returns a staged status rather than just pass/fail:
#   0  everything (bootstrap + postconfig + validation + archive) succeeded
#   1  the bootstrap/first-stage step failed (nothing usable produced)
#   2  bootstrap succeeded but in-rootfs post-configuration failed
#   3  bootstrap+config succeeded but the final integrity check failed
#   4  archive/compression failed (rootfs itself is fine)
# rootfs_build_recovery loops on these codes, letting the user fix the cause
# (install a tool, adjust a mirror/backend configuration, re-seed keys) and
# resume the interrupted step instead of starting from scratch.
# ---------------------------------------------------------------------------

# One pass: check host deps (with chosen compression), bootstrap, configure,
# validate, archive. Emits the staged exit code described above.
for _build_mod in readiness archive checkpoints; do
    # shellcheck disable=SC1090
    . "${BASH_SOURCE[0]%/*}/$_build_mod.sh" || return 1
done
unset _build_mod

rootfs_build_and_finish() { # <target> <distro> <release> <arch> <alpine_arch> <fedora_arch> <void_arch> <mirror> <pkgs> <use_qemu> <backend> <init> <preset> <hostname> <rootpw> <mkuser> <userpw> <usersudo> <postcfg> <tz> <locale> <shellv> <editorv> <sshport> <comp>
    local target="$1" distro="$2" release="$3" arch="$4" alpine_arch="$5" fedora_arch="$6" void_arch="$7" mirror="$8" pkgs="$9"
    local use_qemu="${10}" backend="${11}" init_choice="${12}" preset="${13}" hostname_v="${14}"
    local rootpw="${15}" mkuser="${16}" userpw="${17}" usersudo="${18}"
    local postcfg="${19}" tz="${20}" locale_v="${21}" shell_v="${22}" editor_v="${23}" ssh_port="${24}" comp="${25}"

    case "$comp" in gz|xz|zst|none) ;; *) warn "Invalid archive format: $comp"; return 4 ;; esac
    # Everything this pass needs on the HOST (backends + chosen compression).
    if ! rootfs_check_host_deps "$distro" "$backend" "$arch" "$comp"; then
        rootfs_set_build_stage "$target" host-deps-missing
        return 1
    fi

    local rc=0
    local stage=${26:-1}
    rootfs_release_compatible "$distro" "$arch" "$release" || {
        warn "Unsupported build: $distro $release $arch"
        return 1
    }
    if [[ $stage == 5 ]]; then
        rootfs_deb_finish "$target" "$distro" "$release" "$arch" "$mirror" "$pkgs" || return 5
        stage=2
    fi
    if [ "$stage" = 1 ]; then
        rootfs_set_build_stage "$target" bootstrap-started || return 1
        case "$distro" in
            debian|devuan|ubuntu|kali) build_debfamily "$distro" "$release" "$arch" "$mirror" "$target" "$pkgs" "$use_qemu" "$backend" ;;
            alpine)
                if [ "$backend" = alpine-chroot-install ]; then
                    build_alpine_chroot_install "$release" "$alpine_arch" "$mirror" "$target" "$pkgs"
                else
                    build_alpine "$release" "$alpine_arch" "$mirror" "$target" "$pkgs"
                fi ;;
            arch)                 build_arch "$mirror" "$target" "$pkgs" "$backend" "$arch" ;;
            fedora)
                if [ "$backend" = rinse ]; then
                    build_rinse "$distro" "$release" "$arch" "$target" "$pkgs"
                else
                    build_fedora "$release" "$fedora_arch" "$mirror" "$target" "$pkgs"
                fi ;;
            opensuse|tumbleweed)
                if [ "$backend" = rinse ]; then
                    build_rinse "$distro" "$release" "$arch" "$target" "$pkgs"
                else
                    build_opensuse "$distro" "$release" "$arch" "$mirror" "$target" "$pkgs"
                fi ;;
            gentoo)               build_gentoo "$release" "$arch" "$mirror" "$target" "$pkgs" ;;
            void)                 build_void "$void_arch" "$mirror" "$target" "$pkgs" "$use_qemu" ;;
            bedrock)              build_bedrock "$release" "$arch" "$mirror" "$target" "$pkgs" "$use_qemu" "$backend" ;;
        esac || {
            local failure
            failure=$(rootfs_state_get "$target" STAGE || :)
            case $failure in
                packages-*|trust-*|sources-*|guest-*) return 5 ;;
                *-failed|unsupported-release) return 1 ;;
            esac
            rootfs_set_build_stage "$target" bootstrap-failed
            return 1
        }
        rootfs_set_build_stage "$target" bootstrap-complete

    fi
    rootfs_guest_probe "$target" "$distro" "$arch" "$release" || {
        rootfs_set_build_stage "$target" execution-failed
        [ "$stage" = 1 ] && return 2
        return "$stage"
    }
    if [ "$stage" -le 2 ]; then
        rootfs_set_build_stage "$target" init-installing
        pkgs=$(rootfs_filter_unsupported_kernel_packages "$pkgs")
        rootfs_init_prepare "$target" "$distro" "$arch" "$init_choice" "$use_qemu" || {
            rootfs_set_build_stage "$target" init-failed
            return 2
        }
        rootfs_set_build_stage "$target" configuring
        if ! rootfs_postconfig "$target" "$distro" "$release" "$arch" "$init_choice" "$preset" \
            "$hostname_v" "$rootpw" "$mkuser" "$userpw" "$usersudo" "$postcfg" "$tz" "$pkgs" "$use_qemu" \
            "$locale_v" "$shell_v" "$editor_v" "$ssh_port"; then
            rootfs_set_build_stage "$target" postconfig-failed
            return 2
        fi
        rootfs_init_finalize "$target" "$distro" "$init_choice" || {
            rootfs_set_build_stage "$target" init-failed
            return 2
        }
        rootfs_set_build_stage "$target" postconfig-complete

    fi
    # Validate again on archive retries in case the tree changed during repair.
    if ! rootfs_verify_tree_arch "$target" "$distro" "$arch"; then
        warn "Architecture validation: ${SYSVER_LAST_ERROR:-no target evidence}"
        rootfs_set_build_stage "$target" validation-failed
        return 3
    fi
    if ! rootfs_validate_integrity "$target" "$init_choice" "$postcfg"; then
        rootfs_set_build_stage "$target" validation-failed
        return 3
    fi

    # ---- archive ----
    if [ "$comp" != none ]; then
        local ext archive missing_tool
        case "$comp" in zst) ext="tar.zst" ;; gz) ext="tar.gz" ;; xz) ext="tar.xz" ;; esac
        archive="${target%/}.$ext"
        missing_tool=$(rootfs_archive_missing_tool "$comp")
        if [ -n "$missing_tool" ]; then
            warn "$missing_tool not installed — skipping compression."
            show_warnings
            return 4
        else
            rootfs_set_build_stage "$target" archiving
            rootfs_publish_archive "$target" "$comp" "$archive" || rc=4
            if [ "$rc" = 0 ]; then tui_msg "Done" "Archive written:\n$archive"; fi
        fi
    fi
    if [ "$rc" = 0 ]; then rootfs_set_build_stage "$target" complete; else rootfs_set_build_stage "$target" compression-failed; fi
    [ "$rc" = 0 ] && tui_msg "Rootfs complete" "Rootfs built at:\n$target\nInit: $init_choice\n\nEnter it via Rootfs -> Manage (mounts /proc,/sys,/dev),\nor manually: chroot $target /bin/sh"
    return "$rc"
}

# Recovery loop. Builds, and on any non-zero staged status presents corrective
# actions and retries until the user quits or the build succeeds.
rootfs_build_recovery() {
    local target="$1" distro="$2" release="$3" arch="$4" alpine_arch="$5" fedora_arch="$6" void_arch="$7"
    local mirror="$8" pkgs="$9" use_qemu="${10}" backend="${11}"
    local init_choice="${12}" preset="${13}" hostname_v="${14}" rootpw="${15}"
    local mkuser="${16}" userpw="${17}" usersudo="${18}"
    local postcfg="${19}" tz="${20}" locale_v="${21}" shell_v="${22}" editor_v="${23}"
    local ssh_port="${24}" comp="${25}"
    local rc action attempts=0 stage=1
    while true; do
        attempts=$((attempts + 1))
        rc=0
        rootfs_build_and_finish "$target" "$distro" "$release" "$arch" "$alpine_arch" "$fedora_arch" "$void_arch" \
            "$mirror" "$pkgs" "$use_qemu" "$backend" "$init_choice" "$preset" "$hostname_v" "$rootpw" "$mkuser" "$userpw" "$usersudo" \
            "$postcfg" "$tz" "$locale_v" "$shell_v" "$editor_v" "$ssh_port" "$comp" "$stage" || rc=$?
        [ "$rc" = 0 ] && return 0

        [[ $rc == 1 && $stage != 1 ]] || stage=$rc
        # Map the staged failure to a prompt.
        local heading detail
        case "$rc" in
            5) heading="Guest setup failed"; detail="Bootstrap preserved. Retry repository and package configuration. See $LOGFILE." ;;
            1) heading="Build step failed"; detail="The bootstrap step did not complete.\nReview $LOGFILE for the exact error." ;;
            2) heading="Post-configuration failed"; detail="The base rootfs was created, but in-rootfs configuration failed.\nReview $LOGFILE." ;;
            3) heading="Validation failed"; detail="The rootfs did not pass final integrity checks.\nReview $LOGFILE." ;;
            4) heading="Compression failed"; detail="The rootfs is fine, but writing the archive failed.\nReview $LOGFILE." ;;
        esac
        action=$(tui_menu "$heading  (attempt $attempts)" "$detail" \
            report "Inspect build state and compatibility" \
            retry "Retry the failed step" \
            deps "Run dependency installer again" \
            config "Fix build configuration" \
            resume "Continue an existing/partial build" \
            abort "Abort this build") || return 1
        while [[ $action == report ]]; do
            rootfs_build_report "$target"
            action=$(tui_menu "$heading" "$detail" retry Retry resume Repair abort Abort) || return 1
        done
        case "$action" in
            abort|'') return 1 ;;
            retry) continue ;;
            deps)  rootfs_check_host_deps "$distro" "$backend" "$arch" "$comp" || return 1; continue ;;
            config)
                # Re-run backend config for Debian-family; others just recurse deps.
                if [ "$distro" = debian ] || [ "$distro" = devuan ] || [ "$distro" = ubuntu ] || [ "$distro" = kali ]; then
                    rootfs_backend_auto_optimize "$distro" "$backend"
                    rootfs_backend_config_menu "$distro" "$backend" preserve || return 1
                    rootfs_backend_config_write "$target" || return 1
                fi
                continue ;;
            resume) rootfs_continue_generation "$target" || return 1; tui_yesno "Retry" "Retry the failed step now?" || return 1 ;;
        esac
    done
}
