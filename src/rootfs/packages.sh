#!/bin/bash
# Debian-family package installation: the common post-bootstrap install path
# shared by every debfamily backend (debootstrap, qemu-debootstrap, mmdebstrap,
# bdebstrap, cdebootstrap, multistrap) and the systemd installer.
#
# Extracted from features 003/053/077, which used to carry three competing
# implementations (the 003 legacy one, the 053 iSH wrapper and the 077
# "final" one). All three now route here through thin forwarding stubs in the
# feature files, so there is one behaviour regardless of load order:
#
#   * policy-rc.d is created only when the tree has none, and only a guard
#     this code created is removed again — a policy the user set up stays;
#   * the apt refresh is strict (APT::Update::Error-Mode=any plus a read of
#     the output): apt exits 0 when indexes failed, and installing from stale
#     lists produces an old or broken system without any error;
#   * CA trust is arranged first with rootfs_apt_prepare_trust, never by
#     disabling TLS verification;
#   * packages that do not exist for the release/architecture are skipped and
#     reported instead of failing the whole stage;
#   * the original apt status is preserved. A failure triggers one bounded
#     repair pass (dpkg --configure -a, apt-get -f install) and is then
#     returned unchanged.
#
# Standalone contract: this file may be sourced on its own. It never calls
# `exit`, never exports functions, and only invokes the builder's helpers when
# they exist (with plain-chroot fallbacks when they do not).

# Locate the shared modules when sourced alone (tests, reduced builds).
_systui_pkg_dir="${BASH_SOURCE[0]%/*}"
if ! declare -F rootfs_apt_prepare_trust >/dev/null 2>&1; then
    # shellcheck disable=SC1091
    [ -r "$_systui_pkg_dir/repositories.sh" ] && . "$_systui_pkg_dir/repositories.sh"
fi
unset _systui_pkg_dir

systui_pkg_log() {
    if declare -F log >/dev/null 2>&1; then log "$1"; else printf '%s\n' "$1" >&2; fi
}

systui_pkg_warn() {
    if declare -F warn >/dev/null 2>&1; then warn "$1"; else printf 'systui: %s\n' "$1" >&2; fi
}

# System directories that Debian maintainer scripts (systemd, dbus, openssh)
# expect to exist; iSH-AOK cannot run the service starts they attempt.
rootfs_deb_runtime_prepare() { # <target>
    local t="${1%/}" mid
    mkdir -p "$t/run" "$t/run/dbus" "$t/run/systemd" "$t/run/sshd" \
             "$t/var/lib/dbus" "$t/etc" "$t/tmp" "$t/var/log" || return 1
    if [ ! -s "$t/etc/machine-id" ]; then
        if command -v od >/dev/null 2>&1 && [ -r /dev/urandom ]; then
            mid=$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
        else
            mid=""
        fi
        case "$mid" in
            ????????????????????????????????) printf '%s\n' "$mid" > "$t/etc/machine-id" ;;
            *) printf '00000000000000000000000000000001\n' > "$t/etc/machine-id" ;;
        esac
        chmod 0444 "$t/etc/machine-id" 2>/dev/null || true
    fi
    if [ ! -e "$t/var/lib/dbus/machine-id" ] && [ ! -L "$t/var/lib/dbus/machine-id" ]; then
        ln -s /etc/machine-id "$t/var/lib/dbus/machine-id" 2>/dev/null || \
            cp -f "$t/etc/machine-id" "$t/var/lib/dbus/machine-id" 2>/dev/null || true
    fi
    if [ ! -e "$t/var/run" ] && [ ! -L "$t/var/run" ]; then
        ln -s /run "$t/var/run" 2>/dev/null || mkdir -p "$t/var/run"
    fi
    return 0
}

# Write the service-start guard. Prints 1 when this call created the file (so
# the caller knows it may remove it again), 0 when a policy already existed,
# and 1 as well when it created one with the iSH body — the return value is
# only ever consumed via the printed marker, never the status.
_systui_pkg_policy_prepare() { # <target> -> prints created (1) or pre-existing (0)
    local t="${1%/}" p="${1%/}/usr/sbin/policy-rc.d"
    mkdir -p "$t/usr/sbin" 2>/dev/null || { printf '0\n'; return 1; }
    if [ -e "$p" ] || [ -L "$p" ]; then
        printf '0\n'
        return 0
    fi
    cat > "$p" <<'EOF'
#!/bin/sh
# systui: packages register services but must not start them inside a chroot.
exit 101
EOF
    chmod 0755 "$p" 2>/dev/null || true
    printf '1\n'
    return 0
}

_systui_pkg_policy_remove() { # <target> <created>
    [ "${2:-0}" = 1 ] || return 0
    rm -f -- "${1%/}/usr/sbin/policy-rc.d" 2>/dev/null || true
}

# Prepare the virtual filesystems needed by maintainer scripts. Must be called
# directly, never in $(...): the mount list and DNS backup are shell variables,
# and losing them leaves /proc, /sys and /dev mounted inside the target.
_systui_pkg_mounts_acquire() { # <target> -> sets _SYSTUI_PKG_{ACQUIRED,MOUNTS,DNS}
    local t="${1%/}" before=0
    _SYSTUI_PKG_ACQUIRED=0; _SYSTUI_PKG_MOUNTS=""; _SYSTUI_PKG_DNS=""
    if declare -F rootfs_wb_mount_count >/dev/null 2>&1; then
        before=$(rootfs_wb_mount_count "$t" 2>/dev/null || echo 0)
    fi
    if [ "${before:-0}" -eq 0 ] && declare -F rootfs_mount_chroot_fs >/dev/null 2>&1; then
        if rootfs_mount_chroot_fs "$t" >/dev/null 2>&1; then
            _SYSTUI_PKG_ACQUIRED=1
            _SYSTUI_PKG_MOUNTS="${ROOTFS_ACTIVE_MOUNTS:-}"
            _SYSTUI_PKG_DNS="${ROOTFS_DNS_BACKUP:-}"
        fi
    fi
}

_systui_pkg_mounts_release() { # <target> <acquired> <mount-list> <dns-backup>
    [ "${2:-0}" = 1 ] || return 0
    if declare -F rootfs_unmount_chroot_fs >/dev/null 2>&1; then
        # A nested chroot run replaces the globals, so restore ours first.
        ROOTFS_ACTIVE_MOUNTS="${3:-}"; ROOTFS_DNS_BACKUP="${4:-}"
        rootfs_unmount_chroot_fs "$1" "${3:-}" >/dev/null 2>&1 || true
    fi
}

# Run a script that was written into the target with the builder's entry
# point (mounts, qemu binfmt, guarded chroot), or a plain chroot when the
# builder is not loaded.
# Which chroot entry point to use. The builder offers several: the guarded
# `in_chroot` (078 wraps it with a timeout), `rootfs_chroot_exec_args`
# (mounts + qemu binfmt + run_cmd) and the raw `rootfs_exec_raw`. Tests and
# reduced builds replace one of them with a stub; use a stub when it was
# replaced, else the documented entry point (rootfs_chroot_exec_args), else
# in_chroot, else rootfs_exec_raw, else a plain chroot.
systui_pkg_chroot_entry() {
    local body
    if declare -F rootfs_chroot_exec_args >/dev/null 2>&1; then
        body=$(declare -f rootfs_chroot_exec_args 2>/dev/null)
        # the real 003 implementation calls run_cmd and the mount helpers
        case "$body" in
            *run_cmd*) ;;
            *) printf 'rootfs_chroot_exec_args\n'; return 0 ;;
        esac
    fi
    if declare -F in_chroot >/dev/null 2>&1; then
        body=$(declare -f in_chroot 2>/dev/null)
        case "$body" in
            *rootfs_exec_raw*) ;;
            *) printf 'in_chroot\n'; return 0 ;;
        esac
    fi
    if declare -F rootfs_chroot_exec_args >/dev/null 2>&1; then
        printf 'rootfs_chroot_exec_args\n'; return 0
    fi
    if declare -F in_chroot >/dev/null 2>&1; then
        printf 'in_chroot\n'; return 0
    fi
    if declare -F rootfs_exec_raw >/dev/null 2>&1; then
        printf 'rootfs_exec_raw\n'; return 0
    fi
    printf 'chroot\n'
}

rootfs_deb_run_in_target() { # <target> <description> <command> [args...]
    local t="$1" desc="$2" entry; shift 2
    entry=$(systui_pkg_chroot_entry)
    case "$entry" in
        rootfs_chroot_exec_args) rootfs_chroot_exec_args "$t" "$desc" "$@"; return $? ;;
        in_chroot)               in_chroot "$t" "$@"; return $? ;;
        rootfs_exec_raw)         rootfs_exec_raw "$t" "$@"; return $? ;;
        *)                       chroot "$t" "$@"; return $? ;;
    esac
}

# Build the command string for the final apt install. Kept separate so it can
# be inspected and tested without running anything.
rootfs_deb_install_command() { # <cainfo-opts> <packages>
    local cainfo="${1:-}" packages="$2" opt=""
    # apt accepts options after the subcommand. Keeping
    # `apt-get install -y --no-install-recommends systemd ...` adjacent is the
    # documented, tested interface; the CaInfo option (only when a temporary
    # bundle is active) is added at the end of the apt option list.
    case "$cainfo" in
        *'-o Acquire::https::CaInfo='*)
            opt=$(printf '%s' "$cainfo" | sed 's/^ *//') ;;
        *) opt="" ;;
    esac
    printf '%s\n' "export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a SYSTEMD_OFFLINE=1; apt-get install -y --no-install-recommends $packages -o Acquire::Retries=3 -o Dpkg::Use-Pty=0 -o Dpkg::Options::=--force-confold -o APT::Update::Error-Mode=any${opt:+ $opt}"
}

# Single authoritative Debian-family package installer.
#
#   rootfs_install_deb_packages <target> "<space separated packages>"
#   rootfs_install_deb_packages_split <target> "<required>" "<optional>"
#
# Required packages are strict: if one does not exist for this release and
# architecture, nothing is installed and the call returns 13. Optional
# packages that do not exist are skipped and listed in the warning.
# Return codes:
#   0    success (including "nothing to install")
#   10   apt index refresh failed, or CA trust could not be established
#   13   a required package is not available in the configured repositories
#   1    invalid arguments / target
#   other the original apt/dpkg status of the install (kept unchanged after
#         one bounded repair pass)
rootfs_install_deb_packages_split() { # <target> <required> [optional]
    local target="${1%/}" req="${2:-}" opt="${3:-}" script rc=0
    local mounts=0 mount_list="" dns_backup="" created=0 skipped_log="" temp_bundle="" cainfo="" trust_rc=0

    [ -n "${req//[[:space:]]/}${opt//[[:space:]]/}" ] || return 0
    [ -d "$target" ] || return 1

    # Validate each group on its own so the required/optional boundary holds.
    local sreq="" sopt="" w
    _systui_pkg_clean() { # <list> -> cleaned list on stdout, 1 when invalid
        local out="" x
        if declare -F rootfs_sanitize_packages >/dev/null 2>&1; then
            rootfs_sanitize_packages "$1"
            return $?
        fi
        for x in $1; do
            case "$x" in
                -*) return 1 ;;
                *[!A-Za-z0-9+_.:@%~^=!-]*) return 1 ;;
            esac
            out="${out:+$out }$x"
        done
        printf '%s\n' "$out"
    }
    sreq=$(_systui_pkg_clean "$req") || return 1
    sopt=$(_systui_pkg_clean "$opt") || return 1
    local -a reqs=() opts=()
    for w in $sreq; do reqs+=("$w"); done
    for w in $sopt; do opts+=("$w"); done
    [ "${#reqs[@]}" -gt 0 ] || [ "${#opts[@]}" -gt 0 ] || return 1

    # Shared cleanup for every outcome (guard, mounts, temporary bundle).
    _systui_pkg_cleanup() {
        _systui_pkg_policy_remove "$target" "$created"
        _systui_pkg_mounts_release "$target" "$mounts" "$mount_list" "$dns_backup"
        if declare -F rootfs_apt_release_trust >/dev/null 2>&1; then
            rootfs_apt_release_trust "$target"
        elif [ -n "$temp_bundle" ]; then
            rm -f -- "$target$temp_bundle" 2>/dev/null || true
        fi
    }

    # 1) Virtual filesystems for maintainer scripts.
    _systui_pkg_mounts_acquire "$target"
    mounts=$_SYSTUI_PKG_ACQUIRED mount_list=$_SYSTUI_PKG_MOUNTS dns_backup=$_SYSTUI_PKG_DNS
    rootfs_deb_runtime_prepare "$target" || true

    # 2) Service-start guard; never replace one the tree already has.
    created=$(_systui_pkg_policy_prepare "$target" 2>/dev/null) || created=0

    # 3) Mandatory trust before any remote request. Fail closed: when the
    #    tree cannot get a native bundle, nothing is installed.
    if declare -F rootfs_apt_prepare_trust >/dev/null 2>&1; then
        rootfs_apt_prepare_trust "$target" || trust_rc=$?
        if [ "$trust_rc" -ne 0 ]; then
            systui_pkg_warn "rootfs: CA trust could not be established in $target; no packages installed"
            _systui_pkg_cleanup
            return 10
        fi
        temp_bundle="${SYSTUI_APT_TEMP_BUNDLE:-}"
        case "$temp_bundle" in
            /*) cainfo=" -o Acquire::https::CaInfo=$temp_bundle" ;;
        esac
    fi
    if declare -F rootfs_apt_force_ipv4 >/dev/null 2>&1; then
        rootfs_apt_force_ipv4 "$target" >/dev/null 2>&1 || true
    fi

    # 4) The in-target installer. Written inside the target so the host's /tmp
    #    is never touched, run with arguments (no shell interpolation).
    if ! mkdir -p "$target/tmp" "$target/usr/sbin" "$target/var/log"; then
        _systui_pkg_cleanup
        return 1
    fi
    script="$target/tmp/systui-install-packages.sh"
    {
        cat <<'EOF'
#!/bin/sh
set -u
export DEBIAN_FRONTEND=noninteractive
export DEBCONF_NONINTERACTIVE_SEEN=true
export NEEDRESTART_MODE=a
export UCF_FORCE_CONFFOLD=1
export SYSTEMD_OFFLINE=1 SYSTEMD_IN_CHROOT=1 SYSTEMD_IGNORE_CHROOT=1

apt_opts='-o Acquire::Retries=3 -o Dpkg::Use-Pty=0 -o Dpkg::Options::=--force-confold -o DPkg::Lock::Timeout=30'
EOF
        if [ -n "$cainfo" ]; then
            printf '%s\n' "apt_opts=\"\$apt_opts$cainfo\""
        fi
        cat <<'EOF'

# Arguments: required packages, then --optional, then optional packages.
req=""; opt=""; mode=r
for a in "$@"; do
    if [ "$a" = "--optional" ] && [ "$mode" = r ]; then mode=o; continue; fi
    if [ "$mode" = r ]; then req="$req $a"; else opt="$opt $a"; fi
done

printf '%s\n' '>>> rootfs packages: updating apt metadata'
# Strict refresh: apt exits 0 when some indexes failed (old lists reused), so
# the error mode plus a read of the output is what makes this a refresh.
# shellcheck disable=SC2086
if ! out=$(apt-get $apt_opts -o APT::Update::Error-Mode=any update 2>&1); then
    printf '%s\n' "$out" >&2
    printf '%s\n' '>>> rootfs packages: apt index refresh failed; stopping' >&2
    exit 10
fi
case "$out" in
    *"Failed to fetch"*|*"Some index files failed"*|*"Err:"*)
        printf '%s\n' "$out" >&2
        printf '%s\n' '>>> rootfs packages: apt could not refresh every index; stopping' >&2
        exit 10 ;;
esac

# Required packages must all exist: a missing one stops before any install.
missing=""
for pkg in $req; do
    apt-cache show "$pkg" >/dev/null 2>&1 || missing="$missing $pkg"
done
if [ -n "$missing" ]; then
    printf '%s\n' ">>> rootfs packages: required packages unavailable for this release/architecture:$missing" >&2
    exit 13
fi

# Optional packages are skipped and reported when they do not exist.
avail="$req"
skipped=""
for pkg in $opt; do
    if apt-cache show "$pkg" >/dev/null 2>&1; then
        avail="$avail $pkg"
    else
        skipped="$skipped $pkg"
    fi
done
if [ -n "$skipped" ]; then
    printf '%s\n' "$skipped" > /var/log/systui-skipped-packages.log
fi

if [ -z "$avail" ]; then
    printf '%s\n' '>>> rootfs packages: nothing to install' >&2
    exit 0
fi

printf '%s\n' ">>> rootfs packages: installing:$avail"
# shellcheck disable=SC2086
if apt-get $apt_opts -o APT::Update::Error-Mode=any --no-install-recommends install -y $avail </dev/null; then
    printf '%s\n' '>>> rootfs packages: install complete'
    exit 0
else
    rc=$?
fi

# One bounded repair pass; the original apt status is returned unchanged.
printf '%s\n' ">>> rootfs packages: apt install failed ($rc); attempting one bounded repair pass" >&2
dpkg --configure -a </dev/null || true
# shellcheck disable=SC2086
apt-get $apt_opts -f install -y </dev/null || true
printf '%s\n' '>>> rootfs packages: repair pass complete; returning original install failure' >&2
exit "$rc"
EOF
    } > "$script"
    chmod 0755 "$script" 2>/dev/null || true

    if declare -F rootfs_set_build_stage >/dev/null 2>&1; then
        rootfs_set_build_stage "$target" packages-running 2>/dev/null || true
    fi

    local -a run_args=("${reqs[@]}")
    if [ "${#opts[@]}" -gt 0 ]; then
        run_args+=("--optional" "${opts[@]}")
    fi
    rootfs_deb_run_in_target "$target" "Install selected Debian-family packages" \
        /tmp/systui-install-packages.sh "${run_args[@]}"
    rc=$?

    rm -f -- "$script" 2>/dev/null || true

    skipped_log="$target/var/log/systui-skipped-packages.log"
    if [ -s "$skipped_log" ]; then
        local skipped
        skipped=$(tr '\n' ' ' < "$skipped_log" 2>/dev/null)
        skipped="${skipped% }"
        [ -n "$skipped" ] && systui_pkg_warn "Optional packages unavailable for this release/architecture (skipped): $skipped"
        rm -f -- "$skipped_log" 2>/dev/null || true
    fi

    _systui_pkg_cleanup

    case "$rc" in
        0)
            declare -F rootfs_set_build_stage >/dev/null 2>&1 && rootfs_set_build_stage "$target" packages-complete 2>/dev/null || true
            systui_pkg_log "rootfs: Debian-family package installation completed cleanly" ;;
        *)
            declare -F rootfs_set_build_stage >/dev/null 2>&1 && rootfs_set_build_stage "$target" packages-failed 2>/dev/null || true
            systui_pkg_log "rootfs: Debian-family package installation failed rc=$rc" ;;
    esac
    return "$rc"
}

rootfs_install_deb_packages() { # <target> "<packages>" (all required)
    rootfs_install_deb_packages_split "$1" "${2:-}" ""
}

# ---------------------------------------------------------------------------
# Single package install (the systemd path in feature 063)
# ---------------------------------------------------------------------------
# Install the required Debian-family packages for a rootfs with the same
# guarantees as the full installer: strict refresh, trust first, a service
# guard that is only removed when it was created here, and a named step code
# on failure. Return codes:
#   10  apt index refresh failed     (no network, bad mirror, certificate)
#   11  policy guard could not be set (rootfs not writable)
#   12  package install failed (apt output is in the build log)
rootfs_apt_install_required() { # <target> "<packages>"
    local t="${1%/}" packages="$2" rc=0 log_file="${LOGFILE:-/dev/null}" created=0
    local temp_bundle="" cainfo=""
    [ -d "$t" ] || return 12
    if declare -F rootfs_apt_force_ipv4 >/dev/null 2>&1; then
        rootfs_apt_force_ipv4 "$t" >/dev/null 2>&1 || true
    fi

    if [ ! -e "$t/usr/sbin/policy-rc.d" ] && [ ! -L "$t/usr/sbin/policy-rc.d" ]; then
        mkdir -p "$t/usr/sbin" 2>/dev/null || return 11
        printf '#!/bin/sh\n# systui: keep postinst from starting units in the build chroot\nexit 101\n' \
            > "$t/usr/sbin/policy-rc.d" || return 11
        chmod 0755 "$t/usr/sbin/policy-rc.d" || return 11
        created=1
    fi

    # A tree built without ca-certificates cannot verify any HTTPS mirror.
    # Arrange trust first: a dedicated temporary bundle inside the tree and
    # Acquire::https::CaInfo for these commands only. Verification is never
    # disabled. The temporary file is removed on every outcome below.
    if declare -F rootfs_apt_prepare_trust >/dev/null 2>&1; then
        if ! rootfs_apt_prepare_trust "$t"; then
            systui_pkg_warn "rootfs: CA trust could not be established in $t; stopping before any apt request"
            [ "$created" = 1 ] && rm -f -- "$t/usr/sbin/policy-rc.d"
            return 10
        fi
        temp_bundle="${SYSTUI_APT_TEMP_BUNDLE:-}"
        case "$temp_bundle" in
            /*) cainfo=" -o Acquire::https::CaInfo=$temp_bundle" ;;
        esac
    fi

    # rootfs_apt_update_strict reads SYSTUI_APT_TEMP_BUNDLE (set above) and
    # adds the Acquire::https::CaInfo option to its own refresh. Its output
    # goes to $LOGFILE, which is where the failure warning points.
    if ! rootfs_apt_update_strict "$t" >>"$log_file" 2>&1; then
        systui_pkg_warn "apt could not refresh the package index in $t (certificate, mirror or network). Stale lists would install an old systemd; stopping. See $log_file."
        [ "$created" = 1 ] && rm -f -- "$t/usr/sbin/policy-rc.d"
        declare -F rootfs_apt_release_trust >/dev/null 2>&1 && rootfs_apt_release_trust "$t"
        [ -n "$temp_bundle" ] && rm -f -- "$t$temp_bundle" 2>/dev/null
        return 10
    fi

    # Finish any half-configured packages first; a stale dpkg state is the
    # most common reason the install below fails on a reused rootfs.
    rootfs_deb_run_in_target "$t" "Finish pending dpkg configuration" \
        /bin/sh -c "export DEBIAN_FRONTEND=noninteractive; dpkg --configure -a >/dev/null 2>&1 || true; apt-get$cainfo -o Dpkg::Options::=--force-confold -y -f install >/dev/null 2>&1 || true"

    # The systemd install itself. Stock packages (systemd, systemd-sysv, dbus)
    # are the same across Debian, Ubuntu and Kali.
    rootfs_deb_run_in_target "$t" "Install required Debian-family packages" \
        /bin/sh -c "$(rootfs_deb_install_command "$cainfo" "$packages")" \
        || rc=12

    [ "$created" = 1 ] && rm -f -- "$t/usr/sbin/policy-rc.d"
    if declare -F rootfs_apt_release_trust >/dev/null 2>&1; then
        rootfs_apt_release_trust "$t"
    elif [ -n "$temp_bundle" ]; then
        rm -f -- "$t$temp_bundle" 2>/dev/null || true
    fi
    return "$rc"
}
