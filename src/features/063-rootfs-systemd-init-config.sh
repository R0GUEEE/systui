# shellcheck shell=bash
###############################################################################
# ROOTFS + SYSTEM CONFIG — systemd-by-default rootfs and comprehensive init UI
###############################################################################

# Install systemd into a freshly-built rootfs whenever its package manager
# supports systemd. Alpine, Void and Devuan intentionally keep their native
# init because replacing it with an unsupported foreign package set would make
# the image less usable. The iSH-AOK compatibility launcher is then installed
# by rootfs_install_ish_systemd_compat(), which remains transparent on normal
# Linux and becomes the PID 1 supervisor on iSH-AOK.

# standalone safety: pull in the alias helper when this feature is sourced
# without core/common.sh (tests, reduced builds).
if ! declare -F systui_alias_function >/dev/null 2>&1; then
    _systui_alias_mod="${SYSTUI_LIBDIR:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}/src/core/alias.sh"
    # shellcheck disable=SC1090
    [ -r "$_systui_alias_mod" ] && . "$_systui_alias_mod"
    unset _systui_alias_mod
fi
# Read ID= from an os-release file without a regex: the old sed pattern did not
# parse under every sed, which left the ID empty and sent every distro down the
# apt branch.
systui_rootfs_os_id() { # <target>
    local line value=""
    [ -r "$1/etc/os-release" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            ID=*) value=${line#ID=}; break ;;
        esac
    done < "$1/etc/os-release"
    value=${value#\"}; value=${value%\"}
    value=${value#\'}; value=${value%\'}
    printf '%s\n' "$value"
}

# Installs a systemd manager only when the requested init is systemd. Any other
# choice (openrc, runit, sysvinit, custom) returns 2 and leaves the image alone.
# Install systemd with apt inside a Debian-family rootfs. Used by the systemd
# manager and by the build path, so both behave the same on Debian, Ubuntu and
# Kali. Return codes name the failing step:
#   10  apt index refresh failed     (no network, bad mirror, ports unreachable)
#   11  policy guard could not be set (rootfs not writable)
#   12  systemd package install failed (apt output is in the build log)
rootfs_systemd_apt_install() { # <target>
    local t="$1" log_file="${LOGFILE:-/dev/null}" pol="$1/usr/sbin/policy-rc.d" created=0
    rootfs_apt_force_ipv4 "$t" >/dev/null 2>&1 || true

    # A guard only if none exists: never remove a policy the user set up.
    if [ ! -e "$pol" ]; then
        mkdir -p "$t/usr/sbin" 2>/dev/null || return 11
        printf '#!/bin/sh\n# systui: keep postinst from starting units in the build chroot\nexit 101\n' > "$pol" \
            || return 11
        chmod 0755 "$pol" || return 11
        created=1
    fi

    # apt exits 0 when some indexes fail to download ("W: ... ignored, or old
    # ones used instead"), so the exit status alone is not a refresh. Read the
    # output back and stop if any index was not fetched.
    # A rootfs built without ca-certificates cannot verify any HTTPS mirror.
    # Put the bundle in first, from the cache if present, so the refresh below
    # is checked against real certificates.
    if [ ! -d "$t/etc/ssl/certs" ] || [ -z "$(ls -A "$t/etc/ssl/certs" 2>/dev/null)" ]; then
        in_chroot "$t" sh -c 'export DEBIAN_FRONTEND=noninteractive; apt-get install -y --no-install-recommends ca-certificates' \
            >>"$log_file" 2>&1 || true
    fi
    local refresh_out="$t/tmp/systui-apt-update.log" refresh_rc=0
    mkdir -p "$t/tmp" 2>/dev/null || true
    in_chroot "$t" sh -c 'export DEBIAN_FRONTEND=noninteractive; apt-get update' >"$refresh_out" 2>&1 || refresh_rc=$?
    cat "$refresh_out" >>"$log_file" 2>/dev/null || true
    if [ "$refresh_rc" -ne 0 ] || grep -Eq '^(Err:|E: |W: Failed to fetch|W: Some index files failed)' "$refresh_out" 2>/dev/null; then
        warn "apt could not refresh the package index in $t (certificate, mirror or network). Stale lists would install an old systemd; stopping. See $log_file."
        rm -f -- "$refresh_out"
        [ "$created" = 1 ] && rm -f -- "$pol"
        return 10
    fi
    rm -f -- "$refresh_out"
    # Finish any half-configured packages first; a stale dpkg state is the most
    # common reason the install below fails on a reused rootfs.
    in_chroot "$t" sh -c 'export DEBIAN_FRONTEND=noninteractive; dpkg --configure -a' >>"$log_file" 2>&1 || true
    in_chroot "$t" sh -c 'export DEBIAN_FRONTEND=noninteractive; apt-get -y -f install' >>"$log_file" 2>&1 || true

    local rc=0
    in_chroot "$t" sh -c 'export DEBIAN_FRONTEND=noninteractive; apt-get install -y --no-install-recommends systemd systemd-sysv dbus' \
        >>"$log_file" 2>&1 || rc=12
    [ "$created" = 1 ] && rm -f -- "$pol"
    return "$rc"
}

rootfs_ensure_systemd_manager() { # <target> [init-choice; default systemd]
    local t="$1" want="${2:-systemd}" id="" rc=0
    [ -d "$t" ] || return 1
    [ "$want" = systemd ] || {
        log "rootfs: init '$want' requested; systemd is not installed"
        return 2
    }

    id=$(systui_rootfs_os_id "$t")

    if [ -x "$t/lib/systemd/systemd" ] || [ -x "$t/usr/lib/systemd/systemd" ]; then
        :
    else
        case "$id" in
            alpine|void|devuan)
                log "rootfs: $id uses a native non-systemd init; skipping forced systemd package installation"
                return 2
                ;;
            debian|ubuntu|kali|'')
                if [ -x "$t/usr/bin/apt-get" ]; then
                    # Same path as the Debian package installer: a policy guard
                    # keeps postinst from starting units, and apt's output goes
                    # to the build log instead of /dev/null, so a failure is
                    # visible. Ubuntu ships no /sbin/init until systemd is in.
                    rootfs_systemd_apt_install "$t" || rc=$?
                else rc=127; fi
                ;;
            fedora|rhel|centos|rocky|almalinux)
                if [ -x "$t/usr/bin/dnf" ]; then
                    in_chroot "$t" dnf install -y systemd systemd-libs dbus >/dev/null 2>&1 || rc=$?
                elif [ -x "$t/usr/bin/yum" ]; then
                    in_chroot "$t" yum install -y systemd systemd-libs dbus >/dev/null 2>&1 || rc=$?
                else rc=127; fi
                ;;
            arch|archlinux)
                [ -x "$t/usr/bin/pacman" ] && in_chroot "$t" pacman -S --noconfirm --needed systemd dbus >/dev/null 2>&1 || rc=$?
                ;;
            opensuse*|sles)
                [ -x "$t/usr/bin/zypper" ] && in_chroot "$t" zypper --non-interactive install systemd dbus-1 >/dev/null 2>&1 || rc=$?
                ;;
            gentoo)
                return 2
                ;;
            *)
                return 2
                ;;
        esac
    fi

    if [ "$rc" -ne 0 ]; then
        # A real install failure, named by its step. Ubuntu has no /sbin/init
        # before systemd, so "keep the native init" would leave no init at all.
        warn "systemd could not be installed in $t (apt step code $rc). The apt output is in ${LOGFILE:-the build log}."
        return "$rc"
    fi
    if [ ! -x "$t/lib/systemd/systemd" ] && [ ! -x "$t/usr/lib/systemd/systemd" ]; then
        warn "systemd packages reported success but no systemd binary exists in $t."
        return 12
    fi

    if declare -F rootfs_install_ish_systemd_compat >/dev/null 2>&1; then
        SYSTUI_ISH_COMPAT_SKIP_COREUTILS_MIGRATION=1 rootfs_install_ish_systemd_compat "$t" || return 1
    fi

    mkdir -p "$t/etc/systui"
    cat > "$t/etc/systui/systemd-manager.conf" <<'EOF'
SYSTEMD_MANAGER=installed
ISH_AOK_COMPAT=enabled
MODE=automatic
NORMAL_LINUX=real-systemd
ISH_AOK=systui-compat-supervisor
EOF
    return 0
}

if declare -F rootfs_postconfig >/dev/null 2>&1 && ! declare -F _systui_systemd_default_rootfs_postconfig >/dev/null 2>&1; then
    systui_alias_function rootfs_postconfig _systui_systemd_default_rootfs_postconfig
fi
rootfs_postconfig() {
    local target="$1" rc=0 ensure_rc=0 init_choice="${5:-systemd}"
    _systui_systemd_default_rootfs_postconfig "$@" || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"

    rootfs_ensure_systemd_manager "$target" "$init_choice" || ensure_rc=$?
    case "$ensure_rc" in
        0) log "rootfs: systemd manager + iSH-AOK compatibility layer verified in $target" ;;
        2) log "rootfs: init '$init_choice' kept; no systemd manager installed in $target" ;;
        *) return "$ensure_rc" ;;
    esac
}

sysconfig_init_detect_all() {
    {
        printf 'Detected INIT variable: %s\n\n' "${INIT:-unknown}"
        printf '%-12s %-10s %s\n' "Manager" "Available" "Evidence"
        printf '%-12s %-10s %s\n' "systemd"  "$(command -v systemctl >/dev/null 2>&1 && echo yes || echo no)" "$(command -v systemctl 2>/dev/null || true)"
        printf '%-12s %-10s %s\n' "OpenRC"   "$(command -v rc-service >/dev/null 2>&1 && echo yes || echo no)" "$(command -v rc-service 2>/dev/null || true)"
        printf '%-12s %-10s %s\n' "runit"    "$(command -v sv >/dev/null 2>&1 && echo yes || echo no)" "$(command -v sv 2>/dev/null || true)"
        printf '%-12s %-10s %s\n' "SysV"     "$(command -v service >/dev/null 2>&1 && echo yes || echo no)" "$(command -v service 2>/dev/null || true)"
        printf '\nPID 1: '; ps -p 1 -o comm= 2>/dev/null || true
        printf 'Kernel: '; uname -sr 2>/dev/null || true
        printf '/sbin/init: '; readlink -f /sbin/init 2>/dev/null || ls -l /sbin/init 2>/dev/null || true
        [ -r /etc/systui/ish-systemd-compat.conf ] && { printf '\n--- iSH-AOK systemd compatibility ---\n'; cat /etc/systui/ish-systemd-compat.conf; }
    } > "$SYSTUI_TMP/init-report"
    tui_text "Init manager inventory" "$SYSTUI_TMP/init-report"
}

sysconfig_init_service_list() {
    case "${INIT:-unknown}" in
        systemd) systemctl list-unit-files --type=service --no-pager > "$SYSTUI_TMP/init-list" 2>&1 ;;
        openrc)  rc-status -a > "$SYSTUI_TMP/init-list" 2>&1 ;;
        runit)   { echo "Enabled services:"; find /var/service /run/runit/service -mindepth 1 -maxdepth 1 \( -type l -o -type d \) 2>/dev/null; echo; echo "Definitions:"; find /etc/sv /etc/runit/sv -mindepth 1 -maxdepth 1 -type d 2>/dev/null; } > "$SYSTUI_TMP/init-list" ;;
        sysvinit) { service --status-all 2>&1; echo; ls -1 /etc/init.d 2>/dev/null; } > "$SYSTUI_TMP/init-list" ;;
        *) printf 'No supported active init manager detected.\n' > "$SYSTUI_TMP/init-list" ;;
    esac
    tui_text "Services — ${INIT:-unknown}" "$SYSTUI_TMP/init-list"
}

sysconfig_init_service_action() {
    local action="$1" s
    s=$(tui_input "Service $action" "Service/unit name:" "") || return 0
    [ -n "$s" ] || return 0
    if declare -F valid_safe_name >/dev/null 2>&1; then
        valid_safe_name "${s%.service}" || { tui_msg "Invalid service" "Use letters, digits, dots, dashes and underscores only."; return 0; }
    fi
    run_cmd "$action $s" svc "$action" "$s"
}

sysconfig_init_logs() {
    local s
    s=$(tui_input "Service logs" "Service/unit name (blank for manager logs):" "") || return 0
    case "${INIT:-unknown}" in
        systemd)
            if [ -n "$s" ]; then journalctl -u "$s" -n 250 --no-pager > "$SYSTUI_TMP/init-log" 2>&1
            else journalctl -b -n 400 --no-pager > "$SYSTUI_TMP/init-log" 2>&1; fi ;;
        openrc)
            { rc-status -a; echo; [ -n "$s" ] && rc-service "$s" status; echo; tail -n 250 /var/log/messages /var/log/syslog 2>/dev/null; } > "$SYSTUI_TMP/init-log" 2>&1 ;;
        runit)
            { [ -n "$s" ] && sv status "$s"; echo; find "/var/log/$s" -type f -maxdepth 2 -exec tail -n 100 {} \; 2>/dev/null; } > "$SYSTUI_TMP/init-log" 2>&1 ;;
        sysvinit)
            { [ -n "$s" ] && service "$s" status; echo; tail -n 250 /var/log/messages /var/log/syslog 2>/dev/null; } > "$SYSTUI_TMP/init-log" 2>&1 ;;
        *) printf 'No supported init manager detected.\n' > "$SYSTUI_TMP/init-log" ;;
    esac
    tui_text "Init/service logs" "$SYSTUI_TMP/init-log"
}

sysconfig_init_edit_config() {
    local c f=""
    c=$(tui_menu "Init configuration" "Choose configuration to edit:" \
        manager "Manager configuration" \
        boot "Boot/default target or runlevel configuration" \
        local "Local startup (/etc/rc.local)" \
        back "Back") || return 0
    case "${INIT:-unknown}:$c" in
        systemd:manager) f=/etc/systemd/system.conf ;;
        systemd:boot)    f=/etc/systemd/system/default.target ;;
        openrc:manager)  f=/etc/rc.conf ;;
        openrc:boot)     f=/etc/inittab ;;
        runit:manager)   f=/etc/runit/1 ;;
        runit:boot)      f=/etc/runit/2 ;;
        sysvinit:manager|sysvinit:boot) f=/etc/inittab ;;
        *:local) f=/etc/rc.local ;;
        *:back|*:"") return 0 ;;
        *) tui_msg "Unavailable" "No known configuration path for this init manager/action."; return 0 ;;
    esac
    [ -e "$f" ] || { mkdir -p "$(dirname "$f")"; : > "$f"; }
    safe_edit "$f"
    [ "${INIT:-}" = systemd ] && command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload 2>/dev/null || true
}

sysconfig_systemd_controls() {
    local c unit target
    command -v systemctl >/dev/null 2>&1 || { tui_msg "systemd" "systemctl is not installed."; return 0; }
    while true; do
        c=$(tui_menu "systemd advanced" "Units, targets and manager controls:" \
            failed "Show failed units" \
            deps "Show unit dependencies" \
            cat "Show unit file + drop-ins" \
            edit "Edit unit override (systemctl edit)" \
            mask "Mask a unit" \
            unmask "Unmask a unit" \
            target "Set default target" \
            reload "Daemon reload" \
            analyze "Boot/service timing analysis" \
            compat "Show iSH-AOK compatibility configuration" \
            back "Back") || return 0
        case "$c" in
            failed) systemctl --failed --no-pager > "$SYSTUI_TMP/systemd" 2>&1; tui_text "Failed units" "$SYSTUI_TMP/systemd" ;;
            deps) unit=$(tui_input "Dependencies" "Unit:" "") || continue; systemctl list-dependencies "$unit" --no-pager > "$SYSTUI_TMP/systemd" 2>&1; tui_text "Dependencies: $unit" "$SYSTUI_TMP/systemd" ;;
            cat) unit=$(tui_input "Show unit" "Unit:" "") || continue; systemctl cat "$unit" > "$SYSTUI_TMP/systemd" 2>&1; tui_text "Unit: $unit" "$SYSTUI_TMP/systemd" ;;
            edit) unit=$(tui_input "Edit override" "Unit:" "") || continue; SYSTEMD_EDITOR="${EDITOR:-nano}" systemctl edit "$unit" ;;
            mask) sysconfig_init_service_action mask ;;
            unmask) sysconfig_init_service_action unmask ;;
            target) target=$(tui_input "Default target" "Target:" "multi-user.target") || continue; run_cmd "Set default target" systemctl set-default "$target" ;;
            reload) run_cmd "systemd daemon-reload" systemctl daemon-reload ;;
            analyze) { systemd-analyze 2>&1; echo; systemd-analyze blame 2>&1 | head -100; } > "$SYSTUI_TMP/systemd"; tui_text "systemd analyze" "$SYSTUI_TMP/systemd" ;;
            compat) if [ -r /etc/systui/ish-systemd-compat.conf ]; then cp /etc/systui/ish-systemd-compat.conf "$SYSTUI_TMP/systemd"; else echo "iSH-AOK compatibility layer is not installed on this root." > "$SYSTUI_TMP/systemd"; fi; tui_text "iSH-AOK compatibility" "$SYSTUI_TMP/systemd" ;;
            back|"") return 0 ;;
        esac
    done
}

sysconfig_init_install_manager() {
    local mgr pkgs=""
    mgr=$(tui_radio "Install init manager" "Choose an init/service manager:" \
        systemd "systemd + D-Bus" on \
        openrc "OpenRC" off \
        runit "runit" off \
        sysvinit "SysV init" off) || return 0
    case "$mgr" in
        systemd) case "$PM" in apt) pkgs="systemd systemd-sysv dbus" ;; apk) tui_msg "Unsupported" "Alpine does not natively support systemd; use OpenRC."; return 0 ;; *) pkgs="systemd dbus" ;; esac ;;
        openrc) pkgs="openrc" ;;
        runit) case "$PM" in apt) pkgs="runit runit-init" ;; *) pkgs="runit" ;; esac ;;
        sysvinit) case "$PM" in apt) pkgs="sysvinit-core sysvinit-utils" ;; *) pkgs="sysvinit" ;; esac ;;
    esac
    # shellcheck disable=SC2086
    pm_install $pkgs || return 0
    detect_init 2>/dev/null || true
    tui_msg "Init manager" "$mgr packages installed. A reboot/rootfs restart may be required before PID 1 changes."
}

sysconfig_init_manager_menu() {
    local c
    detect_init 2>/dev/null || true
    while true; do
        c=$(tui_menu "Init configuration  [active: ${INIT:-unknown}]" "Configure init, boot and services:" \
            inventory "Detect installed init managers and PID 1" \
            list "List services/units" \
            status "Service status" \
            start "Start service" \
            stop "Stop service" \
            restart "Restart service" \
            enable "Enable service at boot" \
            disable "Disable service at boot" \
            logs "Service / manager logs" \
            config "Edit init boot/manager configuration" \
            systemd "systemd advanced units, targets, masks and analysis" \
            install "Install/switch init manager packages" \
            create "Create a validated systemd service" \
            refresh "Re-detect active init manager" \
            back "Back") || return 0
        case "$c" in
            inventory) sysconfig_init_detect_all ;;
            list) sysconfig_init_service_list ;;
            status|start|stop|restart|enable|disable) sysconfig_init_service_action "$c" ;;
            logs) sysconfig_init_logs ;;
            config) sysconfig_init_edit_config ;;
            systemd) sysconfig_systemd_controls ;;
            install) sysconfig_init_install_manager ;;
            create) declare -F sysconfig_create_systemd_service >/dev/null 2>&1 && sysconfig_create_systemd_service ;;
            refresh) detect_init; tui_msg "Init manager" "Detected: ${INIT:-unknown}" ;;
            back|"") return 0 ;;
        esac
    done
}

# Systui sources feature files into one shell. These functions are intentionally
# not exported: serialized Bash function bodies can exhaust iSH-AOK's small
# execve ARG_MAX and make ordinary commands fail with "Argument list too long".
for _systui_local_fn in \
    rootfs_ensure_systemd_manager rootfs_postconfig \
    sysconfig_init_detect_all sysconfig_init_service_list sysconfig_init_service_action \
    sysconfig_init_logs sysconfig_init_edit_config sysconfig_systemd_controls \
    sysconfig_init_install_manager sysconfig_init_manager_menu
 do
    export -n -f "${_systui_local_fn?}" 2>/dev/null || true
done
unset _systui_local_fn
