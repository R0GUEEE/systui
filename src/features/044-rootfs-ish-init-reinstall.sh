# shellcheck shell=bash
###############################################################################
# ROOTFS WORKBENCH — readiness-driven init repairs
###############################################################################

# systemd package maintainer scripts require a functioning /proc and usually
# /sys + /dev while dpkg configures the package. The generic Workbench mount
# helper is deliberately best-effort for restricted kernels, and a non-zero
# mount count does not prove that /proc itself is mounted. Verify each required
# tree here and fall back to bind-mounting the host virtual filesystem, which is
# more reliable on iSH-AOK than creating a fresh proc/sysfs instance.

# standalone safety: pull in the alias helper when this feature is sourced
# without core/common.sh (tests, reduced builds).
if ! declare -F systui_alias_function >/dev/null 2>&1; then
    _systui_alias_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/core/alias.sh"
    # shellcheck disable=SC1090
    [ -r "$_systui_alias_mod" ] && . "$_systui_alias_mod"
    unset _systui_alias_mod
fi
rootfs_wb_init_mount_required() { # <target>
    local t="$1" mp src
    ROOTFS_INIT_TEMP_MOUNTS=""
    mkdir -p "$t/proc" "$t/sys" "$t/dev" "$t/dev/pts" "$t/run" "$t/tmp" || return 1

    for mp in proc sys dev dev/pts; do
        mountpoint -q "$t/$mp" 2>/dev/null && continue
        src="/$mp"
        case "$mp" in
            proc)
                mount -t proc proc "$t/proc" 2>>"$LOGFILE" || \
                    mount --bind /proc "$t/proc" 2>>"$LOGFILE" || break
                ;;
            sys)
                mount -t sysfs sysfs "$t/sys" 2>>"$LOGFILE" || \
                    mount --bind /sys "$t/sys" 2>>"$LOGFILE" || {
                        # Package scripts do not need sysfs, and some iSH
                        # builds cannot mount it.
                        log "rootfs: /sys is not mountable here; continuing without it"
                        continue
                    }
                ;;
            dev|dev/pts)
                if ! { [ -e "$src" ] && mount --bind "$src" "$t/$mp" 2>>"$LOGFILE"; }; then
                    log "rootfs: $src could not be bound; using the image's own /$mp"
                    continue
                fi
                ;;
        esac
        ROOTFS_INIT_TEMP_MOUNTS="$t/$mp $ROOTFS_INIT_TEMP_MOUNTS"
    done

    if ! { [ -c "$t/dev/null" ] && : > "$t/dev/null"; } 2>/dev/null; then
        warn "Init repair requires a working /dev/null inside $t"
        rootfs_wb_init_unmount_required
        return 1
    fi

    # Do not trust mount(8)'s exit status alone. systemd checks procfs semantics,
    # so verify a proc-only path that must exist when /proc is usable.
    [ -r "$t/proc/self/stat" ] || {   # plain iSH has no /proc/self/status
        warn "Init repair requires a mounted procfs, but $t/proc is not usable"
        rootfs_wb_init_unmount_required
        return 1
    }
    return 0
}

rootfs_wb_init_unmount_required() {
    local mp
    for mp in ${ROOTFS_INIT_TEMP_MOUNTS:-}; do
        umount "$mp" 2>>"$LOGFILE" || umount -l "$mp" 2>>"$LOGFILE" || true
    done
    ROOTFS_INIT_TEMP_MOUNTS=""
}

rootfs_wb_ish_systemd_target() { # <target>
    local t="$1"
    { [ -x "$t/lib/systemd/systemd" ] || [ -x "$t/usr/lib/systemd/systemd" ]; } && return 0
    if [ -r "$t/var/lib/dpkg/status" ]; then
        awk 'BEGIN{RS=""} $0 ~ /(^|\n)Package: systemd(\n|$)/ {found=1} END{exit found?0:1}' \
            "$t/var/lib/dpkg/status" 2>/dev/null && return 0
    fi
    grep -RqsE '(^|[[:space:]])(INIT|init_choice)=?systemd([[:space:]]|$)' \
        "$t/etc/systui-build.conf" "$t/etc/systui" 2>/dev/null
}

rootfs_wb_ish_reinstall_systemd_init() { # <target>
    rootfs_wb_init_install_apt "$1" systemd && rootfs_wb_init_wire "$1" systemd
}

rootfs_wb_ish_reinstall_runit_init() { # <target>
    rootfs_wb_init_install_apt "$1" runit && rootfs_wb_init_wire "$1" runit
}

rootfs_wb_ish_reinstall_openrc_init() { # <target>
    rootfs_wb_init_install_apt "$1" openrc && rootfs_wb_init_wire "$1" openrc
}

if declare -F rootfs_wb_ish_repair_choices >/dev/null 2>&1 && \
   ! declare -F _systui_base_rootfs_wb_ish_repair_choices_init >/dev/null 2>&1; then
    systui_alias_function rootfs_wb_ish_repair_choices _systui_base_rootfs_wb_ish_repair_choices_init
fi

# Build the repair selector from the same conditions represented by the
# readiness report. A failed check should expose its concrete repair instead of
# collapsing everything into Continue/recover generation.
rootfs_wb_ish_repair_choices() { # <target>
    local t="$1" line init_failed=0 has_runit=0 has_openrc=0
    [ -x "$t/usr/sbin/runit" ] && has_runit=1
    [ -x "$t/sbin/openrc-init" ] && has_openrc=1

    if [ ! -x "$t/sbin/init" ]; then
        init_failed=1
        if [ -r "$t/var/lib/dpkg/status" ] && rootfs_wb_ish_systemd_target "$t"; then
            printf '%s\n' 'systemd-reinstall|[FAIL] /sbin/init — reinstall systemd + init and rebuild PID 1|on'
        elif [ "$has_runit" -eq 1 ]; then
            if [ -r "$t/var/lib/dpkg/status" ]; then
                printf '%s\n' 'runit-reinstall|[FAIL] /sbin/init — reinstall runit and rebuild PID 1|on'
            else
                printf '%s\n' 'runit-init|[FAIL] /sbin/init — wire installed runit as PID 1|on'
            fi
        elif [ "$has_openrc" -eq 1 ]; then
            if [ -r "$t/var/lib/dpkg/status" ]; then
                printf '%s\n' 'openrc-reinstall|[FAIL] /sbin/init — reinstall OpenRC and rebuild PID 1|on'
            else
                printf '%s\n' 'openrc-init|[FAIL] /sbin/init — wire installed OpenRC as PID 1|on'
            fi
        else
            printf '%s\n' 'continue|[FAIL] /sbin/init — resume build to install the selected init system|on'
        fi
    fi

    while IFS= read -r line; do
        [ -n "$line" ] || continue
        if [ "$init_failed" -eq 1 ]; then
            case "$line" in
                systemd\|*|runit-init\|*|openrc-init\|*|continue\|*usable\ init*) continue ;;
            esac
        fi
        printf '%s\n' "$line"
    done <<< "$(_systui_base_rootfs_wb_ish_repair_choices_init "$t")"
}

if declare -F rootfs_wb_ish_apply_repair >/dev/null 2>&1 && \
   ! declare -F _systui_base_rootfs_wb_ish_apply_repair_init >/dev/null 2>&1; then
    systui_alias_function rootfs_wb_ish_apply_repair _systui_base_rootfs_wb_ish_apply_repair_init
fi

rootfs_wb_ish_apply_repair() { # <target> <tag>
    case "$2" in
        systemd-reinstall) rootfs_wb_ish_reinstall_systemd_init "$1" ;;
        runit-reinstall) rootfs_wb_ish_reinstall_runit_init "$1" ;;
        openrc-reinstall) rootfs_wb_ish_reinstall_openrc_init "$1" ;;
        *) _systui_base_rootfs_wb_ish_apply_repair_init "$@" ;;
    esac
}

export -f rootfs_wb_init_mount_required rootfs_wb_init_unmount_required \
    rootfs_wb_ish_systemd_target rootfs_wb_ish_reinstall_systemd_init \
    rootfs_wb_ish_reinstall_runit_init rootfs_wb_ish_reinstall_openrc_init \
    rootfs_wb_ish_repair_choices rootfs_wb_ish_apply_repair