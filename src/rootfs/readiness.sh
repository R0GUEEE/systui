# shellcheck shell=bash
# The guest is not trusted to supply shell code. Read individual fields only.
rootfs_guest_field() {
    local f line v
    f=$(systui_target_resolve "$1" /etc/os-release) || return 1
    [ -r "$1$f" ] || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        if [[ $line == "$2="* ]]; then
            v=${line#*=}; v=${v%$'\r'}; v=${v#\"}; v=${v%\"}; v=${v#\'}; v=${v%\'}
            printf '%s\n' "$v"; return 0
        fi
    done < "$1$f"
    return 1
}

rootfs_identity_check() { # target distro release
    local id code ver
    id=$(rootfs_guest_field "$1" ID) || { warn "Missing guest OS identity in $1"; return 1; }
    code=$(rootfs_guest_field "$1" VERSION_CODENAME || :)
    ver=$(rootfs_guest_field "$1" VERSION_ID || :)
    case "$2:$id" in
        arch:archarm|arch:archlinuxarm|opensuse:opensuse-leap|tumbleweed:opensuse-tumbleweed|bedrock:bedrock) ;;
        *) [[ $2 == "$id" ]] || { warn "Expected $2, found $id"; return 1; } ;;
    esac
    case "$2:$3" in
        debian:sid|debian:testing|debian:stable|debian:unstable|debian:oldstable|devuan:ceres|alpine:edge|*:rolling|*:current|*:rawhide) return 0 ;;
        ubuntu:*|debian:*|devuan:*) [[ $3 == "$code" || ( -n $ver && $3 == "$ver" ) ]] && return 0 ;;
        fedora:*|opensuse:*) [[ $3 == "$ver" ]] && return 0 ;;
        alpine:*) [[ $ver == "${3#v}" || $ver == "${3#v}."* ]] && return 0 ;;
        *) return 0 ;;
    esac
    warn "Release mismatch: requested $3; image reports ${code:-${ver:-unknown}}"
    return 1
}

rootfs_guest_probe() { # target distro arch release
    local t=$1
    rootfs_verify_tree_arch "$t" "$2" "$3" || { warn "Architecture: ${SYSVER_LAST_ERROR:-verification failed}"; return 1; }
    rootfs_identity_check "$t" "$2" "$4" || return 1
    if needs_qemu "$3"; then
        setup_qemu_chroot "$t" "$3" || { warn "QEMU unavailable for $3"; return 1; }
    fi
    systui_target_executable "$t" /bin/sh && rootfs_exec_raw "$t" /bin/sh -c ':' >>"$LOGFILE" 2>&1 || {
        warn "Cannot execute /bin/sh in $t ($3). Check the loader and emulator."; return 1; }
}

rootfs_validate_integrity() { # target [init] [postcfg]
    local t=$1 pm tool audit rc=0
    pm=$(rootfs_detect_pm "$t") || return 1
    case $pm in
        apt) tool=/usr/bin/apt-get ;; apk) tool=/sbin/apk ;; pacman) tool=/usr/bin/pacman ;;
        dnf) tool=/usr/bin/dnf ;; zypper) tool=/usr/bin/zypper ;; xbps) tool=/usr/bin/xbps-install ;;
        emerge) tool=/usr/bin/emerge ;; *) warn "Unknown guest package manager"; return 1 ;;
    esac
    systui_target_executable "$t" "$tool" && rootfs_exec_raw "$t" "$tool" --version >>"$LOGFILE" 2>&1 || {
        warn "Cannot run $tool in $t"; return 1; }
    if [[ $pm == apt ]]; then
        [[ -s $t/var/lib/dpkg/status ]] || { warn 'Missing dpkg database'; return 1; }
        rootfs_active_apt_sources "$t" || { warn 'No active APT repositories'; return 1; }
        systui_apt_has_bundle "$t" || { warn 'No usable native CA bundle'; return 1; }
        audit=$(rootfs_exec_raw "$t" /usr/bin/dpkg --audit 2>>"$LOGFILE") || rc=$?
        if [[ $rc != 0 || -n $audit ]]; then
            printf '%s\n' "$audit" >>"$LOGFILE"; warn "Incomplete dpkg configuration; see $LOGFILE"; return 1
        fi
        rootfs_exec_raw "$t" "$tool" check >>"$LOGFILE" 2>&1 || { warn 'APT dependency check failed'; return 1; }
        if compgen -G "$t/tmp/systui-ca-*.crt" >/dev/null || [[ -e $t/tmp/systui-install-packages.sh ]]; then
            warn 'Temporary package files remain in image'; return 1
        fi
    fi
    if [[ -n ${2:-} ]]; then
        case "$2" in
            systemd|runit|openrc|busybox|sysvinit) rootfs_init_matches "$t" "$2" ;;
            # A custom init is the user's own; init finalize already warned.
            *) : ;;
        esac || { warn "PID 1 does not match $2"; return 1; }
    fi
    if [[ " ${3:-} " == *' sshdon '* ]]; then
        systui_target_executable "$t" /usr/sbin/sshd || systui_target_executable "$t" /usr/bin/sshd || {
            warn 'SSH requested but sshd missing'; return 1; }
    fi
    return 0
}
