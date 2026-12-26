# shellcheck shell=bash
# Init installation, wiring and readiness for rootfs trees.
#
# The build pipeline runs this in one fixed order:
#   rootfs_init_prepare   install the chosen init if missing, verify its binary
#   rootfs_postconfig     users, services, locale, ... (needs the init's units)
#   rootfs_init_finalize  iSH launcher (systemd only), metadata, readiness
# There are no rootfs_postconfig wrappers: a launcher check must never run
# before the package it wraps has had a chance to be installed.

if ! declare -F systui_target_resolve >/dev/null 2>&1; then
    # shellcheck source=../core/platform.sh
    . "${BASH_SOURCE[0]%/*}/../core/platform.sh" || return 1
fi

if ! declare -F rootfs_apt_install_required >/dev/null 2>&1; then
    # shellcheck source=packages.sh
    . "${BASH_SOURCE[0]%/*}/packages.sh" || return 1
fi

# Read ID= from os-release in plain Bash.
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

rootfs_dpkg_installed() { # <target> <package>
    [ -r "$1/var/lib/dpkg/status" ] || return 1
    awk -v want="$2" '
        /^Package: / { name=$2 }
        /^Status: / && name == want && $0 ~ / installed$/ { found=1; exit }
        END { exit !found }' "$1/var/lib/dpkg/status"
}

# Ubuntu's Rust coreutils abort on iSH, which breaks package scripts. Switch to
# the GNU tools already in the image before configuring any init package.
rootfs_init_apt_required() { # <target> <packages>
    if declare -F rootfs_ish_activate_gnu_coreutils >/dev/null 2>&1; then
        rootfs_ish_activate_gnu_coreutils "$1" >>"${LOGFILE:-/dev/null}" 2>&1 || true
    fi
    rootfs_apt_install_required "$1" "$2"
}

# Print the guest path of an installed init, or return 1.
rootfs_init_binary() { # <target> <init>
    local t="${1%/}" p
    local -a paths=()
    case "$2" in
        systemd)  paths=(/lib/systemd/systemd /usr/lib/systemd/systemd) ;;
        runit)    paths=(/usr/sbin/runit /usr/bin/runit /sbin/runit /sbin/runit-init /usr/bin/runit-init) ;;
        openrc)   paths=(/sbin/openrc-init /usr/sbin/openrc-init /bin/openrc-init /sbin/openrc /usr/sbin/openrc /usr/bin/openrc) ;;
        sysvinit) paths=(/lib/sysvinit/init /usr/lib/sysvinit/init) ;;
        busybox)  paths=(/bin/busybox /usr/bin/busybox) ;;
        *) return 1 ;;
    esac
    for p in "${paths[@]}"; do
        if systui_target_executable "$t" "$p"; then printf '%s\n' "$p"; return 0; fi
    done
    # sysvinit-core ships its binary directly as /sbin/init.
    if [ "$2" = sysvinit ] && rootfs_dpkg_installed "$t" sysvinit-core &&
        systui_target_executable "$t" /sbin/init &&
        ! grep -q '^REAL_SYSTEMD=' "$t/sbin/init" 2>/dev/null; then
        printf '/sbin/init\n'; return 0
    fi
    return 1
}

# Install systemd into <target>. The index is always refreshed first: a bare
# bootstrap has none, and a stale one installs the wrong version.
rootfs_ensure_systemd_selected() { # <target> [distro]
    local t="$1" distro="${2:-}" rc=0
    rootfs_init_binary "$t" systemd >/dev/null && return 0
    [ -n "$distro" ] || distro=$(systui_rootfs_os_id "$t")

    log "rootfs: installing systemd into $t (${distro:-unknown distro})"
    case "$distro" in
        debian|ubuntu|kali|bedrock)
            rootfs_init_apt_required "$t" "systemd systemd-sysv dbus" || rc=$? ;;
        arch|archlinux|archarm)
            in_chroot "$t" pacman -Syu --noconfirm >>"${LOGFILE:-/dev/null}" 2>&1 &&
                in_chroot "$t" pacman -S --needed --noconfirm systemd dbus >>"${LOGFILE:-/dev/null}" 2>&1 || rc=$? ;;
        fedora|rhel|centos|rocky|almalinux)
            in_chroot "$t" dnf -y makecache >>"${LOGFILE:-/dev/null}" 2>&1 &&
                in_chroot "$t" dnf -y install systemd dbus >>"${LOGFILE:-/dev/null}" 2>&1 || rc=$? ;;
        opensuse*|tumbleweed|sles)
            in_chroot "$t" zypper --non-interactive refresh >>"${LOGFILE:-/dev/null}" 2>&1 &&
                in_chroot "$t" zypper --non-interactive install systemd dbus-1 >>"${LOGFILE:-/dev/null}" 2>&1 || rc=$? ;;
        *)
            warn "Systui cannot install systemd automatically on ${distro:-this distribution}."
            return 2 ;;
    esac
    if [ "$rc" -ne 0 ]; then
        warn "systemd could not be installed in $t (step code $rc). See ${LOGFILE:-the build log}."
        return "$rc"
    fi
    rootfs_init_binary "$t" systemd >/dev/null || {
        warn "systemd packages reported success but no systemd binary exists in $t."
        return 12
    }
}

# Install systemd and its iSH launcher. Returns 2 when another init is wanted.
rootfs_ensure_systemd_manager() { # <target> [init-choice] [distro]
    local t="$1" want="${2:-systemd}"
    [ -d "$t" ] || return 1
    [ "$want" = systemd ] || return 2
    rootfs_ensure_systemd_selected "$t" "${3:-}" || return $?
    rootfs_init_install_launcher "$t"
}

rootfs_init_install_launcher() { # <target>
    local t="$1"
    SYSTUI_ISH_COMPAT_SKIP_COREUTILS_MIGRATION=1 rootfs_install_ish_systemd_compat "$t" || {
        warn "Could not install the iSH-AOK systemd launcher in $t."
        return 1
    }
    mkdir -p "$t/etc/systui" || return 1
    printf '%s\n' SYSTEMD_MANAGER=installed ISH_AOK_COMPAT=enabled MODE=automatic \
        NORMAL_LINUX=real-systemd ISH_AOK=systui-compat-supervisor \
        > "$t/etc/systui/systemd-manager.conf"
}

# Workbench install/repair. dpkg can record a package whose files are gone, and
# a plain install then does nothing, so reinstall what is already recorded.
rootfs_init_apt_install() { # <target> <init>
    local packages
    case "$2" in
        systemd)  packages="systemd systemd-sysv dbus" ;;
        runit)    packages="runit runit-services" ;;
        openrc)   packages="openrc" ;;
        sysvinit) packages="sysvinit-core sysvinit-utils" ;;
        *) return 2 ;;
    esac
    if rootfs_dpkg_installed "$1" "${packages%% *}"; then packages="--reinstall $packages"; fi
    rootfs_init_apt_required "$1" "$packages" || return $?
    rootfs_init_binary "$1" "$2" >/dev/null || {
        warn "$2 packages installed, but no $2 binary exists in $1."
        return 12
    }
}

# Final check: does the rootfs at <target> really boot as <init>? This is the
# only acceptance test; callers must not infer success from a package step.
# OpenRC may run as its own PID 1 or as a service manager on sysvinit's PID 1,
# so an openrc binary plus a SysV /sbin/init counts as openrc.
rootfs_init_matches() { # <target> <init>
    local t="${1%/}" want="$2" path kind
    case "$want" in systemd|runit|openrc|sysvinit|busybox) ;; *) return 1 ;; esac
    systui_target_executable "$t" /sbin/init || return 1
    # Evidence only: recorded metadata may describe an init that was replaced.
    path=$(systui_target_resolve "$t" /sbin/init) || return 1
    if grep -q '^REAL_SYSTEMD=' "$t$path" 2>/dev/null; then
        kind=systemd
    else
        # SysV init is the one that ships as a plain /sbin/init.
        kind=$(systui_init_kind_from_name "$path") || kind=sysvinit
    fi
    case "$want:$kind" in
        sysvinit:sysvinit) return 0 ;;
        openrc:openrc|openrc:sysvinit) rootfs_init_binary "$t" openrc >/dev/null ;;
        openrc:busybox)
            # Alpine: BusyBox is PID 1 and inittab hands over to OpenRC.
            rootfs_init_binary "$t" openrc >/dev/null &&
                grep -Eq '^[^#]*openrc' "$t/etc/inittab" 2>/dev/null ;;
        "$want:$want") rootfs_init_binary "$t" "$want" >/dev/null ;;
        *) return 1 ;;
    esac
}

# Step 1: make sure the chosen init is really installed.
rootfs_init_prepare() { # <target> <distro> <arch> <init> <use-qemu>
    local t="$1" distro="$2" arch="$3" init="$4" packages=""
    if [ "${5:-0}" = 1 ]; then
        setup_qemu_chroot "$t" "$arch" || {
            warn "qemu-user static setup failed for $arch in $t; foreign chroot steps cannot run."
            return 1
        }
    fi

    case "$init" in
        systemd) rootfs_ensure_systemd_selected "$t" "$distro"; return $? ;;
        runit)    packages="runit-init" ;;
        openrc)
            # Only the openrc binary decides; a SysV /sbin/init is not enough.
            rootfs_init_binary "$t" openrc >/dev/null && return 0
            packages="openrc sysvinit-core" ;;
        sysvinit) packages="sysvinit-core sysvinit-utils" ;;
        *) return 0 ;;   # custom inits are the user's own package list
    esac
    rootfs_init_binary "$t" "$init" >/dev/null && return 0
    case "$distro" in
        debian|devuan|ubuntu|kali) ;;
        *) return 0 ;;   # native init; finalize reports a missing /sbin/init
    esac
    log "rootfs: installing $init into $t"
    rootfs_init_apt_required "$t" "$packages" || {
        warn "Could not install $init in $t. See ${LOGFILE:-the build log}."
        return 1
    }
    { rootfs_init_binary "$t" "$init" >/dev/null || systui_target_executable "$t" /sbin/init; } || {
        warn "$init packages reported success but no $init binary exists in $t."
        return 1
    }
}

# Step 3: launcher, metadata, readiness.
rootfs_init_finalize() { # <target> <distro> <init>
    local t="$1" distro="$2" init="$3"
    if [ "$init" = systemd ]; then
        rootfs_init_install_launcher "$t" || return 1
    elif ! systui_target_executable "$t" /sbin/init; then
        # Debian's OpenRC normally runs under sysvinit's PID 1.
        rootfs_wb_init_wire "$t" "$init" 2>/dev/null ||
            { [ "$init" = openrc ] && rootfs_wb_init_wire "$t" sysvinit 2>/dev/null; } || true
    fi
    if ! systui_target_executable "$t" /sbin/init; then
        warn "The rootfs has no working /sbin/init for '$init'."
        [ "$init" = custom ] && return 0
        return 1
    fi
    case "$init" in
        systemd|runit|openrc|sysvinit|busybox)
            rootfs_init_matches "$t" "$init" || {
                warn "/sbin/init in $t does not boot as '$init' (detected: $(systui_rootfs_init_detect "$t" 2>/dev/null || echo unknown))."
                return 1
            }
            rootfs_wb_init_commit_metadata "$t" "$init" none ||
                warn "Could not record the init selection in $t." ;;
    esac
}

# Enable the first of the named units that exists. systemctl --root needs no
# running manager; hosts without systemctl (Alpine, iSH) get the same links
# made directly from the unit's [Install] section.
rootfs_systemd_enable() { # <target> <unit-name>...
    local t="${1%/}" unit d file; shift
    [ -d "$t" ] || return 1
    for unit in "$@"; do
        file=""
        for d in /etc/systemd/system /usr/lib/systemd/system /lib/systemd/system; do
            if [ -f "$t$d/$unit.service" ]; then file="$d/$unit.service"; break; fi
        done
        [ -n "$file" ] || continue
        if command -v systemctl >/dev/null 2>&1; then
            systemctl --root="$t" enable "$unit.service" >>"${LOGFILE:-/dev/null}" 2>&1
        else
            rootfs_systemd_link_unit "$t" "$file"
        fi
        return $?
    done
    return 1
}

rootfs_systemd_link_unit() { # <target> <guest-unit-path>
    local t="$1" file="$2" line section="" key value name made=0
    local -a names=()
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            '['*) section=$line; continue ;;
            WantedBy=*|RequiredBy=*|Alias=*) ;;
            *) continue ;;
        esac
        [ "$section" = '[Install]' ] || continue
        key=${line%%=*}; value=${line#*=}
        read -r -a names <<< "$value"
        for name in "${names[@]}"; do
            case "$name" in */*|'') continue ;; esac
            case "$key" in
                WantedBy)   name="$name.wants/${file##*/}" ;;
                RequiredBy) name="$name.requires/${file##*/}" ;;
            esac
            mkdir -p "$t/etc/systemd/system" || return 1
            case "$name" in */*) mkdir -p "$t/etc/systemd/system/${name%/*}" || return 1 ;; esac
            ln -sfn "$file" "$t/etc/systemd/system/$name" || return 1
            made=1
        done
    done < "$t$file"
    [ "$made" = 1 ]
}
