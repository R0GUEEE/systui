#!/bin/bash
# Unified platform/capability detection for systui.
# Safe to source from the interactive TUI, provisioning helpers, and tests.

systui_is_ish() {
    case "${SYSTUI_ISH_AOK:-}" in 1|yes|true) SYSTUI_IS_ISH_CACHE=1; return 0 ;; esac
    case "${SYSTUI_IS_ISH_CACHE:-}" in 1) return 0 ;; 0) return 1 ;; esac
    case "${container:-}" in *ish*|*iSH*) SYSTUI_IS_ISH_CACHE=1; return 0 ;; esac
    case "$(uname -a 2>/dev/null)" in
        *-ish*|*ish_aok*|*iSH-AOK*|*iSH*) SYSTUI_IS_ISH_CACHE=1; return 0 ;;
    esac
    SYSTUI_IS_ISH_CACHE=0
    return 1
}

systui_is_container() {
    [ -f /.dockerenv ] || [ -f /run/.containerenv ] ||
        grep -qaE '(docker|containerd|lxc|podman|kubepods)' /proc/1/cgroup 2>/dev/null
}

systui_pid1_name() {
    # Builtin read: this runs at startup and on every init refresh, and a fork
    # per probe is measurable on constrained hosts.
    local name=''
    if [ -r /proc/1/comm ]; then
        read -r name < /proc/1/comm 2>/dev/null || name=''
    fi
    printf '%s\n' "${name:-unknown}"
}

# Single classifier for every init name or path (PID 1 comm, exe, symlink
# target, package binary). Prints systemd|runit|openrc|sysvinit|busybox.
systui_init_kind_from_name() { # <name-or-path>
    case "$1" in
        *systemd*|*systui-ish-init*) printf 'systemd\n' ;;
        *runit*) printf 'runit\n' ;;
        *openrc*) printf 'openrc\n' ;;
        *sysv*) printf 'sysvinit\n' ;;
        *busybox*) printf 'busybox\n' ;;
        *) return 1 ;;
    esac
}

# Live PID 1 kind. comm "init" is ambiguous (sysvinit, OpenRC-on-sysvinit,
# BusyBox) and is resolved by the caller from /sbin/init and the tools present.
systui_pid1_kind() {
    local name exe
    name=$(systui_pid1_name)
    case "$name" in
        systemd) printf 'systemd\n'; return 0 ;;
        runit|runit-init) printf 'runit\n'; return 0 ;;
        openrc-init) printf 'openrc\n'; return 0 ;;
    esac
    exe=$(readlink /proc/1/exe 2>/dev/null || true)
    systui_init_kind_from_name "$exe" && return 0
    if [ "$name" = init ]; then
        # BusyBox init and SysV init both report "init"; BusyBox needs its
        # applet and /etc/inittab (same rule as the BusyBox feature).
        if command -v busybox >/dev/null 2>&1 && [ -r /etc/inittab ]; then printf 'busybox\n'
        else printf 'sysvinit\n'; fi
        return 0
    fi
    printf 'unknown\n'
}

# Does the live PID 1 agree with the requested init? OpenRC is a service
# manager: on a SysV PID 1 (Debian) it is valid when openrc is present.
systui_pid1_matches() { # <init>
    local kind
    kind=$(systui_pid1_kind)
    [ "$kind" = "$1" ] && return 0
    [ "$1" = openrc ] && [ "$kind" = sysvinit ] && command -v rc-service >/dev/null 2>&1 && return 0
    return 1
}

systui_detect_pm() {
    if command -v apt-get >/dev/null 2>&1; then PM=apt
    elif command -v apk >/dev/null 2>&1; then PM=apk
    elif command -v pacman >/dev/null 2>&1; then PM=pacman
    elif command -v dnf >/dev/null 2>&1; then PM=dnf
    elif command -v zypper >/dev/null 2>&1; then PM=zypper
    elif command -v yum >/dev/null 2>&1; then PM=yum
    elif command -v xbps-install >/dev/null 2>&1; then PM=xbps
    elif command -v emerge >/dev/null 2>&1; then PM=emerge
    else PM=''; fi
    export PM
}

systui_os_release_value() { # <KEY> [file]
    local wanted="$1" file="${2:-}" line key value
    if [ -z "$file" ]; then
        if [ -r /etc/os-release ]; then file=/etc/os-release
        elif [ -r /usr/lib/os-release ]; then file=/usr/lib/os-release
        else return 1; fi
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*) continue;; esac
        key=${line%%=*}
        [ "$key" = "$wanted" ] || continue
        value=${line#*=}
        case "$value" in
            \"*\") value=${value#\"}; value=${value%\"} ;;
            \'*\') value=${value#\'}; value=${value%\'} ;;
        esac
        printf '%s\n' "$value"
        return 0
    done < "$file"
    return 1
}

systui_detect_distro() {
    local file='' id='' id_like='' version_id='' pretty_name=''
    if [ -r /etc/os-release ]; then file=/etc/os-release
    elif [ -r /usr/lib/os-release ]; then file=/usr/lib/os-release
    fi

    if [ -n "$file" ]; then
        id=$(systui_os_release_value ID "$file" 2>/dev/null || true)
        id_like=$(systui_os_release_value ID_LIKE "$file" 2>/dev/null || true)
        version_id=$(systui_os_release_value VERSION_ID "$file" 2>/dev/null || true)
        pretty_name=$(systui_os_release_value PRETTY_NAME "$file" 2>/dev/null || true)
        id=${id,,}
        id_like=${id_like,,}
    fi

    if [ -z "$id" ]; then
        if [ -r /etc/devuan_version ]; then id=devuan
        elif [ -r /etc/debian_version ]; then id=debian
        elif [ -r /etc/alpine-release ]; then id=alpine
        elif [ -r /etc/arch-release ]; then id=archlinux
        elif [ -r /etc/fedora-release ]; then id=fedora
        elif [ -r /etc/gentoo-release ]; then id=gentoo
        elif command -v xbps-install >/dev/null 2>&1; then id=void
        else id=unknown; fi
    fi

    DISTRO="$id"
    DISTRO_ID_LIKE="$id_like"
    DISTRO_VERSION="${version_id:-unknown}"
    DISTRO_PRETTY_NAME="${pretty_name:-$id}"
    export DISTRO DISTRO_ID_LIKE DISTRO_VERSION DISTRO_PRETTY_NAME
}

# Live manager probe. This is bounded so a wedged D-Bus/systemd connection can
# never freeze the TUI. On platforms without timeout, use a short background
# watchdog instead of an unbounded systemctl call.
systui_systemd_state() {
    command -v systemctl >/dev/null 2>&1 || { printf 'absent\n'; return 1; }
    local s='' probe_timeout=${SYSTUI_SYSTEMD_PROBE_TIMEOUT:-2}
    case "$probe_timeout" in ''|*[!0-9]*) probe_timeout=2 ;; esac
    if command -v timeout >/dev/null 2>&1; then
        s=$(timeout "$probe_timeout" systemctl is-system-running 2>/dev/null || true)
    else
        local out="$SYSTUI_TMP/systemd-state.$$" pid i=0
        : > "$out" 2>/dev/null || out="/tmp/systui-systemd-state.$$"
        (systemctl is-system-running >"$out" 2>/dev/null || true) &
        pid=$!
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt "$probe_timeout" ]; do
            sleep 1
            i=$((i + 1))
        done
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        else
            wait "$pid" 2>/dev/null || true
            s=$(cat "$out" 2>/dev/null || true)
        fi
        rm -f -- "$out" 2>/dev/null || true
    fi
    [ -n "$s" ] || s=unknown
    printf '%s\n' "$s"
}

systui_systemd_online() {
    local s
    s=$(systui_systemd_state)
    case "$s" in running|degraded|starting|maintenance) return 0 ;; esac
    return 1
}

systui_runtime_profile() {
    if [ -n "${SYSTUI_RUNTIME_PROFILE_CACHE:-}" ]; then
        printf '%s\n' "$SYSTUI_RUNTIME_PROFILE_CACHE"
        return 0
    fi
    if systui_is_ish; then SYSTUI_RUNTIME_PROFILE_CACHE=ish-aok
    elif [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null; then SYSTUI_RUNTIME_PROFILE_CACHE=wsl
    elif systui_is_container; then SYSTUI_RUNTIME_PROFILE_CACHE=container
    elif [ -n "${PROOT_TMP_DIR:-}" ] || [ -n "${PROOT_LOADER:-}" ]; then SYSTUI_RUNTIME_PROFILE_CACHE=proot
    else SYSTUI_RUNTIME_PROFILE_CACHE=native-linux
    fi
    printf '%s\n' "$SYSTUI_RUNTIME_PROFILE_CACHE"
}

systui_capability() { # <name>
    local cap="${1:-}" profile
    profile=$(systui_runtime_profile)
    case "$cap" in
        chroot) command -v chroot >/dev/null 2>&1 ;;
        mount) command -v mount >/dev/null 2>&1 && [ "$profile" != proot ] ;;
        namespaces) [ "$profile" != ish-aok ] && [ "$profile" != proot ] && command -v unshare >/dev/null 2>&1 ;;
        proc) [ -d /proc ] && [ -r /proc/1/stat ] ;;
        sysfs) [ -d /sys ] && { [ -r /sys/kernel/uevent_seqnum ] || [ -d /sys/devices ]; } ;;
        systemd-runtime) systui_systemd_online ;;
        fuse) grep -qw fuse /proc/filesystems 2>/dev/null || [ -c /dev/fuse ] ;;
        binfmt) [ -d /proc/sys/fs/binfmt_misc ] ;;
        qemu) command -v qemu-aarch64-static >/dev/null 2>&1 || command -v qemu-x86_64-static >/dev/null 2>&1 || command -v qemu-arm-static >/dev/null 2>&1 ;;
        netlink) [ "$profile" != ish-aok ] && command -v ip >/dev/null 2>&1 ;;
        argmax-constrained) [ "$profile" = ish-aok ] ;;
        *) return 2 ;;
    esac
}

systui_capability_summary() {
    local cap
    for cap in chroot mount namespaces proc sysfs systemd-runtime fuse binfmt qemu netlink argmax-constrained; do
        if systui_capability "$cap"; then printf '%-20s yes\n' "$cap"; else printf '%-20s no\n' "$cap"; fi
    done
}

systui_detect_init() {
    local pid1 init_target sd_state='unknown'
    pid1=$(systui_pid1_name)
    init_target=$(readlink -f /sbin/init 2>/dev/null || true)

    SYSTUI_ENVIRONMENT=$(systui_runtime_profile)
    SYSTUI_INIT_PROVIDER=''
    SYSTUI_SERVICE_RUNTIME=''

    if [ "$pid1" = systemd ] || [ -d /run/systemd/system ] || [ "$(systui_init_kind_from_name "$init_target" 2>/dev/null)" = systemd ]; then
        SYSTUI_INIT_PROVIDER=systemd
        # iSH startup must never block on systemctl/D-Bus. The live manager is
        # probed on demand when Systemd Manager is opened.
        if systui_is_ish; then
            INIT=ish-systemd-compat
            SYSTUI_SERVICE_RUNTIME=init-script
            sd_state=offline
        else
            sd_state=$(systui_systemd_state 2>/dev/null || true)
            case "$sd_state" in
                running|degraded|starting|maintenance) INIT=systemd; SYSTUI_SERVICE_RUNTIME=systemd ;;
                *) INIT=systemd-offline; SYSTUI_SERVICE_RUNTIME=offline ;;
            esac
        fi
    elif [ "$pid1" = runit ] || [[ "$init_target" == *runit* ]] || { command -v sv >/dev/null 2>&1 && { [ -d /etc/sv ] || [ -d /var/service ] || [ -d /service ]; }; }; then
        INIT=runit; SYSTUI_INIT_PROVIDER=runit; SYSTUI_SERVICE_RUNTIME=runit
    elif [[ "$pid1" == *openrc* ]] || [[ "$init_target" == *openrc* ]] || command -v rc-service >/dev/null 2>&1; then
        INIT=openrc; SYSTUI_INIT_PROVIDER=openrc; SYSTUI_SERVICE_RUNTIME=openrc
    elif [[ "$init_target" == *sysv* ]] || { command -v service >/dev/null 2>&1 && [ -d /etc/init.d ]; }; then
        INIT=sysvinit; SYSTUI_INIT_PROVIDER=sysvinit; SYSTUI_SERVICE_RUNTIME=sysvinit
    else
        INIT=''; SYSTUI_INIT_PROVIDER=unknown; SYSTUI_SERVICE_RUNTIME=none
        sd_state=absent
    fi

    SYSTUI_SYSTEMD_STATE=${sd_state:-unknown}
    export INIT SYSTUI_ENVIRONMENT SYSTUI_SYSTEMD_STATE SYSTUI_INIT_PROVIDER SYSTUI_SERVICE_RUNTIME
}

# Resolve a guest path inside <root>. Absolute symlinks belong to the guest, so
# readlink -f (which follows them on the host) must not be used here.
systui_target_resolve() { # <root> <guest-path>
    local root="${1%/}" rest="${2#/}" cur="" part link hops=0
    while [ -n "$rest" ]; do
        part=${rest%%/*}
        case "$rest" in */*) rest=${rest#*/} ;; *) rest="" ;; esac
        case "$part" in ''|.) continue ;; ..) cur=${cur%/*}; continue ;; esac
        if [ -L "$root$cur/$part" ]; then
            hops=$((hops + 1)); [ "$hops" -le 40 ] || return 1
            link=$(readlink "$root$cur/$part") || return 1
            case "$link" in /*) cur="" ;; esac
            rest="${link#/}${rest:+/$rest}"
        else
            cur="$cur/$part"
        fi
    done
    printf '%s\n' "${cur:-/}"
}

systui_target_executable() { # <root> <guest-path>
    local resolved
    resolved=$(systui_target_resolve "$1" "$2") || return 1
    [ -f "${1%/}$resolved" ] && [ -x "${1%/}$resolved" ]
}

systui_rootfs_init_detect() {
    local t="$1" base selected="" line
    [ -d "$t" ] || { printf 'unknown\n'; return 1; }

    if systui_target_executable "$t" /sbin/init; then
        base=$(systui_target_resolve "$t" /sbin/init)
        # The iSH launcher is a script installed directly as /sbin/init.
        if grep -q '^REAL_SYSTEMD=' "${t%/}$base" 2>/dev/null; then printf 'systemd\n'; return 0; fi
        # A plain /sbin/init says nothing; sysv/runit/openrc/busybox targets do.
        if selected=$(systui_init_kind_from_name "$base" 2>/dev/null); then printf '%s\n' "$selected"; return 0; fi
    fi

    if [ -r "$t/etc/systui/rootfs.conf" ]; then
        while IFS='=' read -r _k _v; do
            [ "$_k" = init ] || continue
            case "$_v" in systemd|runit|openrc|sysvinit) printf '%s\n' "$_v"; return 0;; esac
        done < "$t/etc/systui/rootfs.conf"
    fi
    if [ -r "$t/etc/systui/init-selection.conf" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in init=*) selected=${line#init=}; break;; esac
        done < "$t/etc/systui/init-selection.conf"
        case "$selected" in systemd|runit|openrc|sysvinit) printf '%s\n' "$selected"; return 0;; esac
    fi
    if [ -x "$t/usr/local/sbin/systui-ish-init" ]; then printf 'systemd\n'; return 0; fi
    if [ -x "$t/usr/sbin/runit" ]; then printf 'runit\n'; return 0; fi
    if [ -x "$t/sbin/openrc-init" ] || [ -x "$t/bin/openrc-init" ]; then printf 'openrc\n'; return 0; fi
    if [ -x "$t/lib/sysvinit/init" ] || [ -x "$t/usr/lib/sysvinit/init" ]; then printf 'sysvinit\n'; return 0; fi
    if [ -x "$t/lib/systemd/systemd" ] || [ -x "$t/usr/lib/systemd/systemd" ]; then printf 'systemd\n'; return 0; fi
    printf 'unknown\n'
}
