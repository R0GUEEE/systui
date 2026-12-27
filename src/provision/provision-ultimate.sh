#!/usr/bin/env bash
# Ultimate Provision: a non-interactive entry point to the shared rootfs engine.

provision_usage() {
    cat <<'EOF'
Usage: systui-provision plan|apply --target /absolute/path [options]

  --mode auto|create|existing  Default: auto (bootstrap only an empty target)
  --distro ID                 Alpine, Debian, Ubuntu, Devuan or Kali (lowercase)
                              Default: alpine for new targets; detect existing
  --release SUITE             Default: first compatible catalogue release
  --profile minimal|standard  Default: standard (bash, curl, git, nano, CA bundle)
  --package NAME              Add a native package; repeat as needed
  --hostname HOST             Save the guest hostname; never set the host name
  --timezone ZONE             Save the guest timezone (installs tzdata if needed)
  --user NAME                 Create this account if it does not exist
  --admin                     Give --user sudo rights (installs sudo)
  --password-stdin            Read the --user password from standard input
  --ssh                       Install the SSH server and enable it at guest boot
  --yes                       Required for apply; never installs host dependencies

An interrupted build is resumed from its last checkpoint. Existing guests keep
their release, init, mirrors and accounts. Use only rootfs trees you trust.
Only native-architecture targets are supported.
EOF
}

provision_error() { printf 'Ultimate Provision: %s\n' "$*" >&2; return 1; }

provision_target_path() {
    local p=$1 part=$1
    [[ $p == /*/* && $p != */ && $p != *//* && $p != *[[:cntrl:]]* ]] || return 1
    while [[ -n $part ]]; do
        case ${part##*/} in .|..) return 1 ;; esac
        [[ ! -L $part ]] || return 1
        [[ ! -e $part || -d $part ]] || return 1
        part=${part%/*}
    done
    [[ ! $p -ef / ]]
}

provision_distro_supported() {
    case "$1" in alpine|debian|ubuntu|devuan|kali) return 0 ;; *) return 1 ;; esac
}

provision_guest_release() {
    local id=$1 code=$2 version=$3
    case "$id" in
        alpine) case "$version" in *.*.*) version=${version%.*} ;; esac; printf 'v%s\n' "$version" ;;
        *) printf '%s\n' "${code:-$version}" ;;
    esac
}

# Map a recorded checkpoint to the engine step that has to run again. A tree
# whose bootstrap never finished has no safe starting point.
provision_resume_step() { # <recorded stage>
    case "$1" in
        packages-*|sources-*|trust-*|guest-*) printf '5\n' ;;
        bootstrap-complete|execution-failed|init-*|configuring|postconfig-failed) printf '2\n' ;;
        postconfig-complete|validation-failed|archiving|compression-failed) printf '3\n' ;;
        *) return 1 ;;
    esac
}

provision_build() { # [resume step]
    local step=${1:-1} init=systemd aa rc=0 pkgs='' default_host=${hostname_v:-$distro}
    local postcfg='manifest dns hosts'
    case "$distro" in alpine) init=openrc ;; devuan) init=sysvinit ;; esac
    aa=$(sysver_native_arch alpine "$arch") || aa=''
    if ((step == 1)); then
        rootfs_new_target_available "$target" || { provision_error 'Target changed since planning.'; return 1; }
        mkdir -p -- "${target%/*}" || return 1
        # mkdir without -p on the target itself avoids claiming a path someone
        # else created between the availability check and this operation.
        if [[ ! -d $target ]]; then mkdir -- "$target" || return 1; fi
        rootfs_new_target_available "$target" || return 1
        rootfs_write_build_state "$target" "$distro" "$release" "$arch" "$mirror" '' 0 \
            "$init" minimal "$default_host" "$postcfg" '' "$backend" '' '' '' none || return 1
    else
        init=$(rootfs_state_get "$target" INIT) && [[ -n $init ]] || { provision_error 'The build record has no init selection.'; return 1; }
        pkgs=$(rootfs_state_get "$target" PACKAGES || :)
        [[ -n $hostname_v ]] || default_host=$(rootfs_state_get "$target" HOSTNAME || :)
        default_host=${default_host:-$distro}
    fi
    rootfs_engine_build "$target" "$distro" "$release" "$arch" "$aa" '' '' "$mirror" \
        "$pkgs" 0 "$backend" "$init" minimal "$default_host" '' '' '' 0 "$postcfg" '' C.UTF-8 bash nano 22 none "$step" || rc=$?
    if ((rc)); then
        if provision_resume_step "$(rootfs_state_get "$target" STAGE 2>/dev/null || :)" >/dev/null; then
            provision_error "Build stopped (engine status $rc). The base system was kept; run the same command again to resume."
        else
            provision_error "Bootstrap did not complete (engine status $rc). See $LOGFILE. Delete $target before retrying."
        fi
        return "$rc"
    fi
}

# Guest programs need /proc, /dev and working DNS. Hold them only while the
# guest is being configured; the EXIT trap covers interruption.
provision_mounts_release() {
    [[ ${_SYSTUI_PKG_ACQUIRED:-0} == 1 ]] || return 0
    _systui_pkg_mounts_release "$target" "${_SYSTUI_PKG_ACQUIRED:-0}" "${_SYSTUI_PKG_MOUNTS:-}" "${_SYSTUI_PKG_DNS:-}"
    _SYSTUI_PKG_ACQUIRED=0
}

provision_enable_ssh() {
    local init
    init=$(systui_rootfs_init_detect "$target" 2>/dev/null || :)
    case "$init" in
        systemd) rootfs_systemd_enable "$target" ssh sshd ;;
        openrc|busybox) rootfs_exec_raw "$target" /bin/sh -c '[ -L /etc/runlevels/default/sshd ] || rc-update add sshd default' ;;
        sysvinit) rootfs_exec_raw "$target" /bin/sh -c 'update-rc.d ssh defaults' ;;
        *) return 1 ;;
    esac
}

provision_account() {
    rootfs_exec_raw "$target" /bin/sh -c '
        set -eu
        u=$1; admin=$2; shell=/bin/sh
        [ ! -x /bin/bash ] || shell=/bin/bash
        if ! id "$u" >/dev/null 2>&1; then
            if command -v useradd >/dev/null; then useradd -m -s "$shell" "$u"
            else adduser -D -s "$shell" "$u"; fi
        fi
        if [ "$admin" = 1 ]; then
            g=wheel
            ! grep -q "^sudo:" /etc/group || g=sudo
            if command -v usermod >/dev/null; then usermod -aG "$g" "$u"; else addgroup "$u" "$g"; fi
            mkdir -p /etc/sudoers.d
            f=/etc/sudoers.d/systui-provision
            umask 0337
            rm -f "$f.new"
            printf "%%%s ALL=(ALL:ALL) ALL\n" "$g" > "$f.new"
            visudo -cf "$f.new" >/dev/null || { rm -f "$f.new"; exit 1; }
            mv -f "$f.new" "$f"
        fi
    ' sh "$user_v" "$admin" || return 1
    [[ -z $password ]] || printf '%s:%s\n' "$user_v" "$password" | rootfs_exec_raw "$target" /bin/sh -c chpasswd
}

provision_guest_apply() {
    local actual p rc=0
    _systui_pkg_mounts_acquire "$target"
    actual=$(rootfs_guest_field "$target" ID) || return 1
    [[ $actual == "$distro" ]] || { provision_error "Target distribution changed to $actual."; return 1; }
    [[ $(sysver_tree_arch "$target") == "$arch" ]] || { provision_error 'Guest architecture must match the host.'; return 1; }
    rootfs_exec_raw "$target" /bin/sh -c ':' || { provision_error 'The guest shell could not run.'; return 1; }
    if ((${#packages[@]})); then
        printf 'Installing guest packages: %s\n' "${packages[*]}"
        case "$distro" in
            alpine) rootfs_exec_raw "$target" /sbin/apk add --no-cache "${packages[@]}" || rc=$? ;;
            *) rootfs_install_deb_packages "$target" "${packages[*]}" || rc=$? ;;
        esac
        if ((rc)); then provision_error "Guest package installation failed (status $rc). No guest preferences were applied."; return "$rc"; fi
    fi
    # The chroot resolves guest paths. Do not open guest /etc/hostname or
    # /etc/localtime by traversing symlinks from the host.
    if [[ -n $hostname_v || -n $tz ]]; then
        rootfs_exec_raw "$target" /bin/sh -c '
            set -eu
            h=$1; tz=$2
            if [ -n "$tz" ] && [ ! -f "/usr/share/zoneinfo/$tz" ]; then
                printf "Guest timezone is unavailable: %s\n" "$tz" >&2; exit 1
            fi
            tmp=$(mktemp -d /etc/.systui-provision.XXXXXX)
            trap '\''rm -rf -- "$tmp"'\'' EXIT
            if [ -n "$h" ]; then
                printf "%s\n" "$h" > "$tmp/hostname"
                chmod 0644 "$tmp/hostname"
                mv -fT -- "$tmp/hostname" /etc/hostname
                if [ -f /etc/hosts ] && [ ! -L /etc/hosts ]; then
                    grep -v "^127\.0\.1\.1[[:space:]]" /etc/hosts > "$tmp/hosts" || :
                    printf "127.0.1.1\t%s\n" "$h" >> "$tmp/hosts"
                    chmod 0644 "$tmp/hosts"
                    mv -fT -- "$tmp/hosts" /etc/hosts
                fi
            fi
            if [ -n "$tz" ]; then
                ln -s "/usr/share/zoneinfo/$tz" "$tmp/localtime"
                mv -fT -- "$tmp/localtime" /etc/localtime
                if [ -f /etc/timezone ]; then
                    printf "%s\n" "$tz" > "$tmp/timezone"
                    chmod 0644 "$tmp/timezone"
                    mv -fT -- "$tmp/timezone" /etc/timezone
                fi
            fi
        ' sh "$hostname_v" "$tz" || {
            provision_error 'Guest preference update failed. Some settings may already have been saved.'; return 1;
        }
    fi
    if [[ -n $user_v ]]; then
        provision_account || { provision_error "Account setup for $user_v failed."; return 1; }
        if ((admin)) && [[ -z $password ]]; then
            printf 'Note: %s cannot use sudo until a password is set (passwd %s inside the guest).\n' "$user_v" "$user_v"
        fi
    fi
    if ((ssh_on)); then
        provision_enable_ssh || { provision_error 'The SSH server is installed but could not be enabled for this guest init.'; return 1; }
    fi
    for p in "${packages[@]}"; do
        case "$distro" in
            alpine) rootfs_exec_raw "$target" /sbin/apk info -e "$p" >/dev/null || rc=1 ;;
            *) [[ $(rootfs_exec_raw "$target" /usr/bin/dpkg-query -W '-f=${Status}' "$p") == 'install ok installed' ]] || rc=1 ;;
        esac
        if ((rc)); then provision_error "The guest did not report $p as installed."; return 1; fi
    done
    provision_mounts_release
    rootfs_validate_integrity "$target" || { provision_error 'Guest integrity checks failed.'; return 1; }
    printf 'Provisioned %s (%s). Host settings were not changed.\n' "$target" "$distro"
}

provision_main() {
    local action=${1:-} target='' mode=auto distro='' release='' profile=standard hostname_v='' tz='' yes=0
    local user_v='' admin=0 ssh_on=0 read_password=0 password='' resume=1
    local mirror='' backend='' arch='' stage='' guest_id='' requested_release='' state='' p candidate
    local -a packages=() extras=()
    case "$action" in --help|-h) provision_usage; return 0 ;; plan|apply) shift ;; *) provision_usage >&2; return 2 ;; esac
    while (($#)); do
        case "$1" in
            --yes) yes=1; shift; continue ;;
            --admin) admin=1; shift; continue ;;
            --ssh) ssh_on=1; shift; continue ;;
            --password-stdin) read_password=1; shift; continue ;;
            --target|--mode|--distro|--release|--profile|--package|--hostname|--timezone|--user)
                (($# > 1)) && [[ -n $2 && $2 != --* ]] || { provision_error "Missing value for $1."; return 2; } ;;
            *) provision_error "Unknown argument: $1"; return 2 ;;
        esac
        case "$1" in
            --target) target=$2 ;; --mode) mode=$2 ;; --distro) distro=$2 ;; --release) release=$2 ;;
            --profile) profile=$2 ;; --package) extras+=("$2") ;; --hostname) hostname_v=$2 ;; --timezone) tz=$2 ;; --user) user_v=$2 ;;
        esac
        shift 2
    done
    if [[ -n $user_v ]]; then
        [[ $user_v =~ ^[a-z_][a-z0-9_-]{0,31}$ && $user_v != root ]] || { provision_error 'Invalid user name.'; return 2; }
    elif ((admin || read_password)); then
        provision_error '--admin and --password-stdin need --user.'; return 2
    fi
    if ((read_password)) && [[ $action == apply ]]; then
        IFS= read -r password || :
        [[ -n $password && $password != *[[:cntrl:]]* ]] || { provision_error 'Empty or invalid password on standard input.'; return 2; }
    fi
    case "$profile" in minimal|standard) ;; *) provision_error 'Unknown profile.'; return 2 ;; esac
    case "$mode" in auto|create|existing) ;; *) provision_error 'Unknown target mode.'; return 2 ;; esac
    provision_target_path "$target" || { provision_error 'Use an explicit absolute target path below the top level, without symlink ancestors.'; return 2; }
    if [[ $action == apply ]]; then
        ((yes)) || { provision_error 'Review with plan first, then use apply --yes.'; return 2; }
        ((EUID == 0)) || { provision_error 'Apply requires root.'; return 1; }
    fi
    for p in "${extras[@]}"; do
        [[ $p =~ ^[a-zA-Z0-9][a-zA-Z0-9.+_-]*$ ]] || { provision_error "Invalid package name: $p"; return 2; }
    done

    local base=${SYSTUI_LIBDIR:-} plan_tmp=''
    [[ -r $base/src/core/config.sh ]] || base=$(cd -- "${BASH_SOURCE[0]%/*}/../.." && pwd -P) || return 1
    export SYSTUI_LIBDIR=$base
    if [[ $action == plan ]]; then
        # Keep planning out of the persistent host logfile as well as the guest.
        plan_tmp=$(mktemp -d) || return 1
        export SYSTUI_TMP_ROOT=$plan_tmp SYSTUI_LOGFILE=$plan_tmp/plan.log SYSTUI_STRICT_CHILD=0
    fi
    local mod
    # shellcheck disable=SC1090
    for mod in config tui-widgets common loader; do
        . "$base/src/core/$mod.sh" || return 1
    done
    if [[ $action == plan ]]; then
        local cleanup
        printf -v cleanup 'cleanup_systui_tmp; rm -f -- %q; rmdir -- %q 2>/dev/null || :' "$plan_tmp/plan.log" "$plan_tmp"
        # shellcheck disable=SC2064 # the paths are local and must expand now
        trap "$cleanup" EXIT
    else
        trap 'provision_mounts_release; cleanup_systui_tmp' EXIT
        trap 'exit 130' INT
        trap 'exit 143' TERM
    fi
    systui_load_features || return 1
    # Report engine messages on the terminal; don't present nested prompts or
    # install host packages as a side effect of running the guest provisioner.
    tui_msg() { printf '\n%s: %s\n' "$1" "$2" >&2; }
    tui_yesno() { return 1; }
    detect_pm || true
    detect_init || true
    detect_distro || true

    if [[ -n $hostname_v ]] && ! [[ $hostname_v =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ && ${#hostname_v} -le 253 ]]; then provision_error 'Invalid hostname.'; return 2; fi
    if [[ -n $tz ]] && ! rootfs_valid_timezone "$tz"; then provision_error 'Invalid timezone.'; return 2; fi
    arch=$(host_debarch) || return 1
    if rootfs_new_target_available "$target"; then
        [[ $mode != existing ]] || { provision_error 'Existing mode requires a bootstrapped rootfs.'; return 2; }
        stage=create
        distro=${distro:-alpine}
        provision_distro_supported "$distro" || { provision_error "Unsupported distribution: $distro"; return 2; }
        if [[ -z $release ]]; then
            for candidate in ${ROOTFS_RELEASES[$distro]:-}; do
                if rootfs_release_compatible "$distro" "$arch" "$candidate"; then release=$candidate; break; fi
            done
        fi
        [[ $release =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]] && rootfs_release_compatible "$distro" "$arch" "$release" || {
            provision_error "No supported release for $distro / $arch: ${release:-none}."; return 2;
        }
        if [[ $distro == alpine ]]; then
            mirror=https://dl-cdn.alpinelinux.org/alpine
            backend=apk-static
        else
            mirror=$(rootfs_deb_default_mirror "$distro" "$arch") || return 1
            backend=$(rootfs_resolve_backend "$distro" auto "$arch" "$release") || {
                provision_error "No bootstrap backend for $distro $release ($arch)."; return 1;
            }
        fi
    else
        state=$(rootfs_state_get "$target" STAGE 2>/dev/null || :)
        if [[ -n $state && $state != complete ]]; then
            resume=$(provision_resume_step "$state") || {
                provision_error "The bootstrap in $target never finished ($state). Delete it and start again."; return 1;
            }
            stage=resume
        else
            [[ $mode != create ]] || { provision_error 'Create mode refuses nonempty targets.'; return 2; }
            stage=existing
        fi
        guest_id=$(rootfs_guest_field "$target" ID 2>/dev/null) || { provision_error 'Nonempty target does not identify a Linux guest.'; return 2; }
        provision_distro_supported "$guest_id" || { provision_error "Unsupported guest distribution: $guest_id"; return 2; }
        [[ -z $distro || $distro == "$guest_id" ]] || { provision_error "Target is $guest_id, not $distro."; return 2; }
        distro=$guest_id
        [[ $(sysver_tree_arch "$target") == "$arch" ]] || { provision_error 'Guest architecture does not match the host (or cannot be detected).'; return 2; }
        requested_release=$release
        release=$(provision_guest_release "$distro" "$(rootfs_guest_field "$target" VERSION_CODENAME || :)" "$(rootfs_guest_field "$target" VERSION_ID || :)")
        if [[ -n $requested_release ]]; then
            [[ $requested_release == "$release" || $requested_release == "$(rootfs_state_get "$target" RELEASE 2>/dev/null || :)" ]] || { provision_error "Guest release is ${release:-unknown}, not $requested_release."; return 2; }
        fi
        if [[ $stage == resume ]]; then
            release=$(rootfs_state_get "$target" RELEASE) && mirror=$(rootfs_state_get "$target" MIRROR) \
                && backend=$(rootfs_state_get "$target" BACKEND) && [[ -n $release && -n $mirror && -n $backend ]] || {
                provision_error 'The build record is incomplete; it cannot be resumed.'; return 1;
            }
        fi
    fi
    local -A seen=()
    if [[ $profile == standard ]]; then packages=(bash ca-certificates curl git nano); fi
    if [[ -n $tz ]]; then extras+=(tzdata); fi
    if ((admin)); then extras+=(sudo); fi
    if ((ssh_on)); then case "$distro" in alpine) extras+=(openssh) ;; *) extras+=(openssh-server) ;; esac; fi
    for p in "${packages[@]}"; do seen[$p]=1; done
    for p in "${extras[@]}"; do
        if [[ ! ${seen[$p]:-} ]]; then packages+=("$p"); seen[$p]=1; fi
    done
    printf 'Mode: %s\nTarget: %s\nDistribution: %s %s (%s)\nProfile: %s\n' "$stage" "$target" "$distro" "${release:-unknown}" "$arch" "$profile"
    if [[ $stage == resume ]]; then printf 'Resuming after: %s\n' "$state"; fi
    if [[ $stage != existing ]]; then
        printf 'Bootstrap: %s\nMirror: %s\n' "$backend" "$mirror"
        local missing
        missing=$(rootfs_backend_missing_cmds "$distro" "$backend" "$arch" none)
        if [[ -n $missing ]]; then printf 'Missing host tools:\n%s\n' "$missing"; fi
    fi
    printf 'Guest packages: %s\nHostname: %s\nTimezone: %s\n' "${packages[*]:-none}" \
        "${hostname_v:-$( [[ $stage == create ]] && printf '%s' "$distro" || printf unchanged )}" "${tz:-unchanged}"
    if [[ -n $user_v ]]; then printf 'Account: %s%s\n' "$user_v" "$( ((admin)) && printf ' (sudo)' )"; fi
    if ((ssh_on)); then printf 'SSH server: enabled at guest boot\n'; fi
    [[ $action != plan ]] || return 0
    # Refuse mount trees that are in active use. The build and APT helpers
    # acquire and release their own mounts during provisioning.
    local device mp _rest
    if [[ -r /proc/mounts ]]; then
        while IFS=' ' read -r device mp _rest; do
            [[ -n $device ]] || continue
            printf -v mp '%b' "$mp"
            case "$mp" in "$target"|"$target"/*) provision_error "Unmount $mp before provisioning."; return 1 ;; esac
        done < /proc/mounts
    fi
    provision_target_path "$target" || { provision_error 'Target changed since planning.'; return 1; }
    printf 'Build log: %s\n' "$LOGFILE"
    if [[ $stage != existing ]]; then
        [[ -z $missing ]] || { provision_error 'Install the listed host prerequisites before applying.'; return 1; }
        provision_build "$resume" </dev/null || return $?
    fi
    # Release here as well: the EXIT trap cannot see this function's locals
    # once it has returned.
    local rc=0
    provision_guest_apply </dev/null || rc=$?
    provision_mounts_release
    return "$rc"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    provision_main "$@"
fi
