# shellcheck shell=bash
###############################################################################
# SMART ADJUSTABLE TOOLS — automatic failure classification and repair
#
# Every tool in systui runs its commands through run_cmd. This layer wraps the
# final run_cmd definition so a failed command is classified against a rule
# table, a conservative fix is issued automatically, and the command is retried.
# Every tool can be tuned individually through its description slug (or an
# explicit SYSTUI_SMART_TAG set before calling run_cmd).
#
# Settings (in $(systui_config_dir)/config; env overrides in uppercase):
#   smart_mode=auto|ask|off                    SYSTUI_SMART_MODE
#   smart_retries=0..5                         SYSTUI_SMART_RETRIES
#   smart_scope=all|install|network|rootfs     SYSTUI_SMART_SCOPE
#   smart_rules=rule1,rule2,...                SYSTUI_SMART_RULES
#   smart_notify=0|1                           SYSTUI_SMART_NOTIFY
#   smart_log=0|1                              SYSTUI_SMART_LOG
#   smart_backoff=seconds                      SYSTUI_SMART_BACKOFF
#   smart_full_run=0|1                         SYSTUI_SMART_FULL_RUN
#   smart_mirrors=bad=https://good,...         SYSTUI_SMART_MIRRORS
#   smart_key_import=0|1                      SYSTUI_SMART_KEY_IMPORT
#   smart_tool.<slug>=auto|ask|off             SYSTUI_SMART_MODE / SYSTUI_SMART_TAG
#   smart_tool_retries.<slug>=0..5             SYSTUI_SMART_RETRIES
#
# All fixes are idempotent and guarded; no rule touches a resource held by a
# live process, and the original failing command's status is always preserved
# when a fix cannot be applied or does not resolve the problem.
###############################################################################

if ! declare -F systui_config_dir >/dev/null 2>&1; then
    systui_config_dir() {
        if [ -n "${SYSTUI_CONFIG_DIR:-}" ]; then
            printf '%s\n' "$SYSTUI_CONFIG_DIR"
        elif [ "$(id -u)" -eq 0 ]; then
            printf '%s\n' /etc/systui
        else
            printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/systui"
        fi
    }
fi

# Builtin-only config lookup: no awk/sed fork on the failure path.
systui_smart_cfg() { # <key> [default]
    local file line
    file="$(systui_config_dir)/config"
    [ -f "$file" ] || { printf '%s\n' "${2:-}"; return 0; }
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            "$1="*) printf '%s\n' "${line#*=}"; return 0 ;;
        esac
    done < "$file"
    printf '%s\n' "${2:-}"
}

systui_smart_slug() { # <description>
    local slug="${1,,}"
    slug=${slug//[^a-z0-9]/-}
    while [[ "$slug" == *--* ]]; do slug=${slug//--/-}; done
    slug=${slug#-}; slug=${slug%-}
    printf '%s\n' "${slug:-tool}"
}

systui_smart_rule_ids() {
    printf '%s\n' 'lock,index,repo,missing_cmd,network,perms,timeout,disk,dpkg,broken_pkg,unsafe_pkg,service,tls,git,mirror,archive,devnodes,locale,pkgkey,pmdb,ishmount,transient'
}

systui_smart_full_run_enabled() {
    case "${SYSTUI_SMART_FULL_RUN:-$(systui_smart_cfg smart_full_run 1)}" in
        0|no|false|off) return 1 ;;
        *) return 0 ;;
    esac
}

systui_smart_key_import() {
    case "${SYSTUI_SMART_KEY_IMPORT:-$(systui_smart_cfg smart_key_import 1)}" in
        0|no|false|off) return 1 ;;
        *) return 0 ;;
    esac
}

systui_smart_whole_number() { # <value> <min> <max> <default>
    local v="$1" lo="$2" hi="$3" def="$4"
    case "$v" in ''|*[!0-9]*) printf '%s\n' "$def"; return 0 ;; esac
    [ "$v" -ge "$lo" ] 2>/dev/null || v="$lo"
    [ "$v" -le "$hi" ] 2>/dev/null || v="$hi"
    printf '%s\n' "$v"
}

systui_smart_mode_for() { # <slug>
    local mode
    mode="${SYSTUI_SMART_MODE:-}"
    [ -n "$mode" ] || mode=$(systui_smart_cfg "smart_tool.$1")
    [ -n "$mode" ] || mode="${SYSTUI_SMART_MODE_GLOBAL:-$(systui_smart_cfg smart_mode auto)}"
    case "$mode" in auto|ask|off) printf '%s\n' "$mode" ;; *) printf 'auto\n' ;; esac
}

systui_smart_retries_for() { # <slug>
    local n="${SYSTUI_SMART_RETRIES:-}"
    [ -n "$n" ] || n=$(systui_smart_cfg "smart_tool_retries.$1")
    [ -n "$n" ] || n=$(systui_smart_cfg smart_retries 2)
    systui_smart_whole_number "$n" 0 5 2
}

systui_smart_scope_for() {
    local scope="${SYSTUI_SMART_SCOPE:-$(systui_smart_cfg smart_scope all)}"
    case "$scope" in all|install|network|rootfs) printf '%s\n' "$scope" ;; *) printf 'all\n' ;; esac
}

systui_smart_backoff() {
    systui_smart_whole_number "${SYSTUI_SMART_BACKOFF:-$(systui_smart_cfg smart_backoff 2)}" 0 30 2
}

systui_smart_enabled() { # <rule-id>
    local list="${SYSTUI_SMART_RULES:-$(systui_smart_cfg smart_rules "$(systui_smart_rule_ids)")}" item
    local -a items=()
    case ",${list}," in
        *,all,*) return 0 ;;
    esac
    IFS=, read -r -a items <<< "$list"
    for item in "${items[@]}"; do
        [ "${item//[[:space:]]/}" = "$1" ] && return 0
    done
    return 1
}

systui_smart_scope_match() { # <scope> <desc> [argv...]
    local scope="$1" text
    shift
    [ "$scope" = all ] && return 0
    text="${*,}"
    text="${text,,}"
    case "$scope" in
        install)
            case "$text" in
                *install*|*add*|*update*|*upgrade*|*refresh*|*package*|*apt*|*apk*|*pacman*|*dnf*|*yum*|*zypper*|*xbps*|*emerge*|*pip*|*npm*|*cargo*|*brew*|*dep*|*catalogue*) return 0 ;;
            esac ;;
        network)
            case "$text" in
                *curl*|*wget*|*git*|*download*|*fetch*|*clone*|*network*|*dns*|*ssh*|*sync*|*mirror*|*http*|*url*) return 0 ;;
            esac ;;
        rootfs)
            case "$text" in
                *rootfs*|*chroot*|*bootstrap*|*mount*|*image*|*archive*|*guest*) return 0 ;;
            esac ;;
    esac
    return 1
}

systui_smart_log() {
    [ "${SYSTUI_SMART_LOG:-$(systui_smart_cfg smart_log 1)}" != 0 ] || return 0
    if declare -F log >/dev/null 2>&1; then
        log "[smart-fix] $*"
    else
        printf '[smart-fix] %s\n' "$*" >&2
    fi
}

# Classify a failure using only the command's exit status and its recent log
# output (lowercased). Prints one rule id, or nothing when no rule matches.
systui_smart_classify() { # <rc> <desc> <excerpt>
    local rc="$1" text="${2,,} ${3,,}"
    case "$rc" in
        124|137|143) printf 'timeout\n'; return 0 ;;
    esac
    case "$text" in
        *'no space left'*|*'disk quota exceeded'*|*'out of space'*|*enospc*) printf 'disk\n'; return 0 ;;
        *'locale: cannot set'*|*'setting locale failed'*|*'cannot change locale'*|*'unsupported locale'*) printf 'locale\n'; return 0 ;;
        *'unable to correct problems'*|*'held broken'*|*'invalid package'*|*'unsafe package'*|*'not installable'*|*'broken count'*|*'signature is invalid'*|*'bad signature'*|*'invalid or corrupted package'*|*'release file expired'*) printf 'unsafe_pkg\n'; return 0 ;;
        *'no_pubkey'*|*'expkeysig'*|*'keyexpired'*|*'badsig'*|*'untrusted signature'*|*'signature is not trusted'*|*'required key '*' missing from keyring'*|*'pgp signature'*|*'public key '*' is not available'*|*'key '*' is not trusted'*|*'not signed'*|*'no public key'*) printf 'pkgkey\n'; return 0 ;;
        *'database is corrupt'*|*'could not open package database'*|*'rpmdb'*|*'failed to initialize transaction'*|*'unable to select packages'*|*'world file'*|*'invalid database'*) printf 'pmdb\n'; return 0 ;;
        *'mount: permission denied'*|*'unshare: operation not permitted'*|*'mount: '*'invalid argument'*|*'cannot change root directory'*|*'chroot: failed to run command'*|*'mount: '*'no such file or directory'*) printf 'ishmount\n'; return 0 ;;
        *'rpc failed'*|*'early eof'*|*'remote end hung up'*|*'curl 56'*|*'http/2 stream'*|*'git: '*'failed to'*) printf 'git\n'; return 0 ;;
        *'bad gateway'*|*'service unavailable'*|*'too many requests'*|*'curl: (22)'*|*'http 502'*|*'http 503'*|*'http 429'*|*'error 502'*|*'error 503'*) printf 'mirror\n'; return 0 ;;
        *'unexpected end of archive'*|*'unexpected eof in archive'*|*'unexpected end of file'*|*'file truncated'*|*'bad crc'*|*'corrupt archive'*|*'gzip: stdin'*|*'xz: '*'unexpected end'*) printf 'archive\n'; return 0 ;;
        *'dpkg: error'*|*'dpkg was interrupted'*|*'sub-process /usr/bin/dpkg returned an error'*|*'half-installed'*|*'half-configured'*|*'files list file for package'*) printf 'dpkg\n'; return 0 ;;
        *'could not get lock'*|*'unable to lock'*|*'database is locked'*|*'another instance'*|*'lock-frontend'*|*'db.lck'*|*'waiting for lock'*|*'lock file'*) printf 'lock\n'; return 0 ;;
        *'broken packages'*|*'unmet dependencies'*|*'dependency problems'*|*'unsatisfiable'*|*'conflicting packages'*|*'could not satisfy dependencies'*) printf 'broken_pkg\n'; return 0 ;;
        *'has no installation candidate'*|*'no installation candidate'*|*'unable to locate package'*|*'no such package'*|*'package '*' is not available'*) printf 'repo\n'; return 0 ;;
        *'failed to fetch'*|*'hash sum mismatch'*|*'checksum mismatch'*|*'not valid yet'*|*'404 not found'*|*'no release file'*|*'release file'*|*'not found in'*) printf 'index\n'; return 0 ;;
        *'dev/null'*'no such file'*|*'dev/zero'*'no such file'*|*'mknod: '*'dev/'*|*'cannot create regular file'*'/dev/'*) printf 'devnodes\n'; return 0 ;;
    esac
    case "$rc" in
        127) printf 'missing_cmd\n'; return 0 ;;
    esac
    case "$text" in
        *'command not found'*) printf 'missing_cmd\n'; return 0 ;;
        *'ssl certificate problem'*|*'certificate verify failed'*|*'tls handshake'*|*'unable to get local issuer certificate'*) printf 'tls\n'; return 0 ;;
        *'could not resolve host'*|*'temporary failure in name resolution'*|*'connection timed out'*|*'connection refused'*|*'network is unreachable'*|*'failed to connect'*|*'unable to resolve host'*|*'getaddrinfo'*|*'curl: (6)'*|*'curl: (7)'*|*'curl: (28)'*) printf 'network\n'; return 0 ;;
    esac
    case "$rc" in
        126) printf 'perms\n'; return 0 ;;
    esac
    case "$text" in
        *'permission denied'*|*'not executable'*|*'operation not permitted'*) printf 'perms\n'; return 0 ;;
        *'failed to start'*|*'job for '*' failed'*|*'failed with result'*|*'unit '*) printf 'service\n'; return 0 ;;
    esac
    printf 'transient\n'
}

systui_smart_fix_description() { # <rule-id>
    case "$1" in
        lock)        printf 'Clear a stale package-manager lock and retry' ;;
        index)       printf 'Refresh package indexes and retry' ;;
        repo)        printf 'Parse additional distro repositories and refresh indexes' ;;
        missing_cmd) printf 'Install the package that provides the missing command' ;;
        network)     printf 'Restore DNS/TLS trust defaults and retry with backoff' ;;
        perms)       printf 'Restore the executable bit on the local script and retry' ;;
        timeout)     printf 'Retry with a longer execution timeout' ;;
        disk)        printf 'Clean Systui-owned temporary files and package caches' ;;
        dpkg)        printf 'Finish interrupted dpkg configuration and repair dependencies' ;;
        broken_pkg)  printf 'Repair broken package dependencies' ;;
        unsafe_pkg)  printf 'Fulfill dependencies and verify package trust or alternate repositories' ;;
        service)     printf 'Reload service manager configuration and retry' ;;
        tls)         printf 'Refresh CA trust bundle and retry the TLS request' ;;
        git)         printf 'Retry Git transport over HTTP/1.1 with low-speed guards' ;;
        mirror)      printf 'Switch the failing URL to a configured or canonical mirror' ;;
        archive)     printf 'Remove a truncated local download so it is fetched again' ;;
        devnodes)    printf 'Recreate missing minimal device nodes in the target rootfs' ;;
        locale)      printf 'Generate missing locale or retry with the C locale' ;;
        pkgkey)      printf 'Restore distro repository signing keys and refresh indexes' ;;
        pmdb)        printf 'Rebuild the package manager database' ;;
        ishmount)    printf 'Repair mountpoints or use proot on iSH-AOK' ;;
        transient)   printf 'Wait briefly and retry the command once' ;;
        *)           printf 'Apply automatic recovery' ;;
    esac
}

systui_smart_history_file() {
    printf '%s/smart-fix.log\n' "$(systui_config_dir)"
}

systui_smart_history_append() { # <desc> <rule> <status:fixed|failed|skipped> [detail]
    local file detail="${4:-}"
    file=$(systui_smart_history_file)
    mkdir -p "$(dirname "$file")" 2>/dev/null || return 0
    case "$detail" in *'|'*|$'\n'*|*$'\r'*) detail='' ;; esac
    printf '%s|%s|%s|%s|%s\n' "$(date '+%F %T')" "$1" "$2" "$3" "$detail" >> "$file" 2>/dev/null || return 0
    # Keep the history bounded with a builtin-only rewrite (no external tail).
    local -a lines=()
    local line
    while IFS= read -r line || [ -n "$line" ]; do
        lines+=("$line")
    done < "$file"
    if [ "${#lines[@]}" -gt 200 ]; then
        : > "$file" 2>/dev/null || return 0
        local start=$(( ${#lines[@]} - 200 ))
        printf '%s\n' "${lines[@]:start}" >> "$file" 2>/dev/null || true
    fi
}

systui_smart_notify() { # <message>
    [ "${SYSTUI_SMART_NOTIFY:-$(systui_smart_cfg smart_notify 1)}" != 0 ] || return 0
    if [ -t 0 ] && [ -t 1 ] && [ -n "${TERM:-}" ] && \
       declare -F tui_msg >/dev/null 2>&1 && command -v "${DIALOG:-dialog}" >/dev/null 2>&1; then
        tui_msg "Smart Auto-Fix" "$1" || true
    else
        printf 'smart-fix: %s\n' "$1" >&2
    fi
}

# Run a repair command through the underlying runner: logged, quiet on failure,
# and never re-entering the smart-fix wrapper.
systui_smart_run_fix() { # <desc> <argv...>
    SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 \
        _systui_base_run_cmd_smart_autofix "$@"
}

_systui_smart_pm_running() {
    local f name
    for f in /proc/[0-9]*/comm; do
        [ -r "$f" ] || continue
        IFS= read -r name < "$f" 2>/dev/null || continue
        case "$name" in
            apt|apt-get|aptitude|dpkg|apk|pacman|dnf|yum|rpm|zypper|xbps-install|emerge) return 0 ;;
        esac
    done
    return 1
}

_systui_smart_lock_paths() {
    case "${PM:-}" in
        apt)  printf '%s\n' /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock /var/lib/apt/lists/lock ;;
        apk)  printf '%s\n' /var/lib/apk/lock /lib/apk/db/lock ;;
        pacman) printf '%s\n' /var/lib/pacman/db.lck ;;
        dnf|yum) printf '%s\n' /var/lib/rpm/.rpm.lock /var/cache/dnf/*/lock ;;
        zypper) printf '%s\n' /var/run/zypp.pid ;;
        xbps) printf '%s\n' /var/db/xbps/.xbps-install.flock ;;
        *) return 1 ;;
    esac
}

systui_smart_fix_lock() { # <rc> <desc> <excerpt> <argv...>
    local path age now max_age=${SYSTUI_SMART_LOCK_AGE:-600}
    if _systui_smart_pm_running; then
        systui_smart_log 'lock: package manager is active; waiting before retry'
        sleep 3
        return 0
    fi
    now=$(date +%s)
    while IFS= read -r path; do
        [ -e "$path" ] || continue
        age=$(( now - $(stat -c %Y "$path" 2>/dev/null || printf '%s' "$now") ))
        if [ "$age" -ge "$max_age" ]; then
            rm -f -- "$path" 2>/dev/null && systui_smart_log "lock: removed stale lock $path (age ${age}s)"
        else
            systui_smart_log "lock: $path is recent (${age}s); waiting before retry"
            sleep 3
        fi
    done < <(_systui_smart_lock_paths)
    return 0
}

systui_smart_package_from_error() { # <excerpt> <argv...>
    local text="${1,,}" arg pkg=''
    shift
    if [[ "$text" =~ unable\ to\ locate\ package\ ([a-z0-9][a-z0-9+._-]*) ]]; then
        pkg=${BASH_REMATCH[1]}
    elif [[ "$text" =~ package\ \'?([a-z0-9][a-z0-9+._-]*)\'?\ (has\ no\ installation\ candidate|is\ not\ installable) ]]; then
        pkg=${BASH_REMATCH[1]}
    elif [[ "$text" =~ invalid\ package\ \'?([a-z0-9][a-z0-9+._-]*) ]]; then
        pkg=${BASH_REMATCH[1]}
    elif [[ "$text" =~ no\ such\ package:\ ([a-z0-9][a-z0-9+._-]*) ]]; then
        pkg=${BASH_REMATCH[1]}
    fi
    if [ -z "$pkg" ]; then
        local skip=1
        for arg in "$@"; do
            case "$arg" in
                apt-get|apt|apk|pacman|dnf|yum|zypper|xbps-install|emerge|pip3|pip|npm|curl|wget|git)
                    [ "$skip" -eq 0 ] && { pkg="$arg"; break; }
                    skip=0 ;;
                -*|*/*|*=*|[A-Z]*) continue ;;
                *) pkg="$arg"; break ;;
            esac
        done
    fi
    printf '%s\n' "$pkg"
}

systui_smart_fix_repo() { # <rc> <desc> <excerpt> <argv...>
    local excerpt="$3" pkg
    shift
    pkg=$(systui_smart_package_from_error "$excerpt" "$@")
    [ -n "$pkg" ] || return 1
    if declare -F systui_repo_parse_additional >/dev/null 2>&1; then
        systui_repo_parse_additional "$pkg"
    else
        return 1
    fi
}

systui_smart_fix_index() { # <rc> <desc> <excerpt> <argv...>
    if declare -F systui_pm_refresh_indexes >/dev/null 2>&1; then
        systui_smart_log 'index: refreshing package indexes'
        SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 systui_pm_refresh_indexes
        return $?
    fi
    case "${PM:-}" in
        apt)  systui_smart_run_fix "Refresh APT indexes" apt-get update ;;
        apk)  systui_smart_run_fix "Refresh APK indexes" apk update ;;
        pacman) systui_smart_run_fix "Refresh Pacman databases" pacman -Syu --noconfirm ;;
        dnf)  systui_smart_run_fix "Refresh DNF metadata" dnf makecache --refresh -y ;;
        yum)  systui_smart_run_fix "Refresh YUM metadata" yum makecache -y ;;
        zypper) systui_smart_run_fix "Refresh Zypper repositories" zypper --non-interactive refresh --force ;;
        xbps) systui_smart_run_fix "Refresh XBPS repositories" xbps-install -S ;;
        emerge) systui_smart_run_fix "Sync Portage repositories" emerge --sync ;;
        *) return 1 ;;
    esac
}

_systui_smart_package_for_command() { # <cmd>
    local cmd="$1" entry deb alpine arch fedora
    case "$cmd" in
        sshd) printf 'openssh-server\n'; return 0 ;;
        ss|ip) printf 'iproute2\n'; return 0 ;;
        systemctl|journalctl) printf 'systemd\n'; return 0 ;;
        ssh-keygen|ssh) printf 'openssh-client\n'; return 0 ;;
        unzip) printf 'unzip\n'; return 0 ;;
        tar|gzip|bzip2|xz|curl|wget|git|jq|make|python3|perl|rsync|tmux|vim|nano|dialog|openssl) printf '%s\n' "$cmd"; return 0 ;;
    esac
    if declare -F systui_map_package_name >/dev/null 2>&1; then
        systui_map_package_name "$cmd" && return 0
    fi
    entry="${PKG_MAP[$cmd]:-}"
    [ -n "$entry" ] || return 1
    read -r deb alpine arch fedora <<< "$entry"
    case "${PM:-}" in
        apt)  printf '%s\n' "$deb" ;;
        apk)  printf '%s\n' "$alpine" ;;
        pacman) printf '%s\n' "$arch" ;;
        dnf|yum|zypper) printf '%s\n' "$fedora" ;;
        *) printf '%s\n' "$deb" ;;
    esac
}

systui_smart_fix_missing_cmd() { # <rc> <desc> <excerpt> <argv...>
    local cmd pkg
    shift 3
    cmd="${1:-}"
    case "$cmd" in */*|'') return 1 ;; esac
    command -v "$cmd" >/dev/null 2>&1 && return 0
    pkg=$(_systui_smart_package_for_command "$cmd") || return 1
    [ -n "$pkg" ] && [ "$pkg" != SKIP ] || return 1
    systui_smart_log "missing_cmd: installing '$pkg' for '$cmd'"
    if declare -F systui_pm_install_batch >/dev/null 2>&1; then
        SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 systui_pm_install_batch "$pkg"
    elif declare -F pm_install >/dev/null 2>&1; then
        SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 pm_install "$pkg"
    else
        return 1
    fi
}

systui_smart_fix_network() { # <rc> <desc> <excerpt> <argv...>
    if [ -f /etc/resolv.conf ] && [ -w /etc/resolv.conf ] && \
       ! grep -q '^[[:space:]]*nameserver' /etc/resolv.conf 2>/dev/null; then
        printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' >> /etc/resolv.conf 2>/dev/null && \
            systui_smart_log 'network: added fallback nameservers to /etc/resolv.conf'
    fi
    sleep "$(systui_smart_backoff)"
    return 0
}

systui_smart_fix_perms() { # <rc> <desc> <excerpt> <argv...>
    local target
    shift 3
    target="${1:-}"
    case "$target" in
        ''|/*etc/*|/usr/*|/bin/*|/sbin/*|/lib/*|/lib64/*|/boot/*|/*..*/*) return 1 ;;
    esac
    [ -f "$target" ] && [ ! -x "$target" ] || return 1
    chmod +x -- "$target" 2>/dev/null && \
        systui_smart_log "perms: restored executable bit on $target"
}

systui_smart_fix_timeout() { # <rc> <desc> <excerpt> <argv...>
    local current
    current=$(systui_smart_whole_number "${SYSTUI_INSTALL_TIMEOUT:-2700}" 60 7200 2700)
    SYSTUI_SMART_RETRY_TIMEOUT=$(systui_smart_whole_number "$(( current + current / 2 ))" 60 7200 2700)
    systui_smart_log "timeout: retrying with ${SYSTUI_SMART_RETRY_TIMEOUT}s limit"
    return 0
}

systui_smart_fix_disk() { # <rc> <desc> <excerpt> <argv...>
    local dir
    for dir in "${SYSTUI_TMP_ROOT:-${TMPDIR:-/tmp}}"/systui.*; do
        [ -d "$dir" ] || continue
        [ "$dir" = "${SYSTUI_TMP:-}" ] && continue
        [ -f "$dir/.systui-owned" ] || continue
        rm -rf -- "$dir" 2>/dev/null && systui_smart_log "disk: cleaned stale workspace $dir"
    done
    if [ -n "${LOGFILE:-}" ] && [ -f "${LOGFILE}.1" ]; then
        : > "${LOGFILE}.1" 2>/dev/null && systui_smart_log 'disk: cleared rotated log'
    fi
    case "${PM:-}" in
        apt)  systui_smart_run_fix "Clean APT cache" apt-get clean || true ;;
        apk)  systui_smart_run_fix "Clean APK cache" apk cache clean || true ;;
        pacman) systui_smart_run_fix "Clean Pacman cache" pacman -Sc --noconfirm || true ;;
    esac
    return 0
}

systui_smart_fix_dpkg() { # <rc> <desc> <excerpt> <argv...>
    [ "${PM:-}" = apt ] || return 1
    systui_smart_run_fix "Configure interrupted dpkg packages" dpkg --configure -a || return 1
    systui_smart_run_fix "Repair APT dependencies" apt-get -f install -y
}

systui_smart_fix_broken_pkg() { # <rc> <desc> <excerpt> <argv...>
    case "${PM:-}" in
        apt)  systui_smart_run_fix "Repair APT dependencies" apt-get -f install -y ;;
        apk)  systui_smart_run_fix "Repair APK dependencies" apk fix ;;
        pacman) systui_smart_run_fix "Reinstall Pacman packages with missing dependencies" bash -c 'mapfile -t p < <(pacman -Qqtt); [ ${#p[@]} -eq 0 ] || pacman -S --noconfirm "${p[@]}"' ;;
        dnf)  systui_smart_run_fix "Repair DNF dependencies" dnf install --best --allowerasing -y ;;
        yum)  systui_smart_run_fix "Repair YUM dependencies" yum check ;;
        zypper) systui_smart_run_fix "Repair Zypper dependencies" zypper --non-interactive verify ;;
        *) return 1 ;;
    esac
}

systui_smart_fix_service() { # <rc> <desc> <excerpt> <argv...>
    if declare -F systui_detect_init >/dev/null 2>&1; then
        case "${SYSTUI_INIT_PROVIDER:-${INIT:-}}" in
            systemd) systui_smart_run_fix "Reload systemd manager configuration" systemctl daemon-reload ;;
            openrc)  systui_smart_run_fix "Refresh OpenRC service state" rc-service --list >/dev/null ;;
            *) return 1 ;;
        esac
    else
        command -v systemctl >/dev/null 2>&1 || return 1
        systui_smart_run_fix "Reload systemd manager configuration" systemctl daemon-reload
    fi
}

systui_smart_fix_pkgkey() { # <rc> <desc> <excerpt> <argv...>
    local text="${3,,}" keyid tmp=''
    case "${PM:-}" in
        apt)
            if systui_smart_key_import && command -v gpg >/dev/null 2>&1 && \
               [[ "$text" =~ (no_pubkey|expkeysig|keyexpired)[[:space:]]+([0-9a-f]{8,40}) ]]; then
                keyid="${BASH_REMATCH[2]}"
                if gpg --batch --keyserver keyserver.ubuntu.com --recv-keys "$keyid" >/dev/null 2>&1; then
                    tmp=$(mktemp /etc/apt/trusted.gpg.d/.systui-smart.XXXXXX 2>/dev/null) || tmp=''
                    if [ -n "$tmp" ] && \
                       gpg --batch --export "$keyid" 2>/dev/null | gpg --dearmor > "$tmp" 2>/dev/null && \
                       [ -s "$tmp" ]; then
                        chmod 0644 "$tmp"
                        mv -f "$tmp" /etc/apt/trusted.gpg.d/systui-smart.gpg 2>/dev/null && \
                            systui_smart_log "pkgkey: imported APT signing key $keyid"
                    else
                        [ -z "$tmp" ] || rm -f -- "$tmp"
                    fi
                fi
            fi
            systui_smart_run_fix "Refresh APT indexes after key repair" apt-get update || true
            ;;
        apk)
            if declare -F systui_pm_install_batch >/dev/null 2>&1; then
                SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 \
                    systui_pm_install_batch alpine-keys || true
            fi
            systui_smart_run_fix "Refresh APK indexes after key repair" apk update || true
            ;;
        pacman)
            systui_smart_run_fix "Initialize Pacman keyring" pacman-key --init || true
            systui_smart_run_fix "Populate Pacman keyring" pacman-key --populate || true
            ;;
        *) return 1 ;;
    esac
    sleep "$(systui_smart_backoff)"
    return 0
}

systui_smart_fix_pmdb() { # <rc> <desc> <excerpt> <argv...>
    case "${PM:-}" in
        apk)  systui_smart_run_fix "Repair APK database" apk fix --no-cache ;;
        pacman) systui_smart_run_fix "Upgrade Pacman database format" pacman-db-upgrade ;;
        dnf|yum|rpm) systui_smart_run_fix "Rebuild RPM database" rpm --rebuilddb ;;
        apt)  systui_smart_run_fix "Reconfigure dpkg database" dpkg --configure -a ;;
        *) return 1 ;;
    esac
}

_systui_smart_is_ish() {
    if declare -F systui_is_ish >/dev/null 2>&1 && systui_is_ish; then return 0; fi
    case "${SYSTUI_ISH_AOK:-}" in 1|yes|true) return 0 ;; esac
    case "${container:-}" in *ish*|*iSH*) return 0 ;; esac
    return 1
}

systui_smart_fix_ishmount() { # <rc> <desc> <excerpt> <argv...>
    local arg prev='' target='' dir created=0
    local -a tail=()
    _systui_smart_is_ish || return 1
    shift 3
    for arg in "$@"; do
        case "$prev" in chroot|-C|--root|-r) target="$arg" ;; esac
        case "$arg" in
            /opt/rootfs/*|/var/lib/systui/rootfs/*|/tmp/systui-rootfs*) target="$arg" ;;
        esac
        prev="$arg"
    done
    if [ -n "$target" ] && [ -d "$target" ]; then
        for dir in "$target/dev" "$target/dev/pts" "$target/proc" "$target/sys"; do
            mkdir -p "$dir" 2>/dev/null && created=1
        done
    fi
    if [ "${1:-}" = chroot ] && [ -n "$target" ]; then
        if ! command -v proot >/dev/null 2>&1 && \
           declare -F systui_pm_install_batch >/dev/null 2>&1; then
            SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 \
                systui_pm_install_batch proot || true
        fi
        if command -v proot >/dev/null 2>&1; then
            tail=("${@:2}")
            [ "${tail[0]:-}" = "$target" ] && tail=("${tail[@]:1}")
            SYSTUI_SMART_RETRY_ARGV=(proot -R "$target" "${tail[@]}")
            systui_smart_log "ishmount: retrying chroot via proot -R $target"
            sleep "$(systui_smart_backoff)"
            return 0
        fi
    fi
    [ "$created" -eq 1 ] || return 1
    systui_smart_log 'ishmount: ensured rootfs mountpoint directories'
    sleep "$(systui_smart_backoff)"
    return 0
}

systui_smart_fix_transient() { # <rc> <desc> <excerpt> <argv...>
    sleep "$(systui_smart_backoff)"
    return 0
}

# Optional alternate URLs for a failing download. Configured pairs take the form
# "https://bad-host=https://good-host" (comma separated); built-in per-distro
# catalogues cover Alpine CDN, Arch Linux ARM, Debian and Ubuntu mirrors; the
# rootfs download candidate generator is consulted as well. Never downgrades
# https to plain http.
systui_smart_mirror_candidates() { # <url>
    local url="$1" pair from to candidate seen=" "
    local -a pairs=()
    # 1. Operator-configured overrides come first.
    if [ -n "${SYSTUI_SMART_MIRRORS:-$(systui_smart_cfg smart_mirrors)}" ]; then
        IFS=, read -r -a pairs <<< "${SYSTUI_SMART_MIRRORS:-$(systui_smart_cfg smart_mirrors)}"
        for pair in "${pairs[@]}"; do
            from=${pair%%=*}; to=${pair#*=}
            [ "$from" != "$pair" ] && [ -n "$from" ] && [ -n "$to" ] || continue
            case "$url" in "$from"*)
                candidate="$to${url#"$from"}"
                case "$seen" in *" $candidate "*) ;; *) printf '%s\n' "$candidate"; seen+="$candidate " ;; esac
                ;;
            esac
        done
    fi
    # 2. Rootfs download host policy (Alpine CDN, Arch Linux ARM).
    if declare -F systui_dl_url_candidates >/dev/null 2>&1; then
        while IFS= read -r candidate; do
            [ -n "$candidate" ] || continue
            case "$url" in https://*)
                case "$candidate" in https://*) ;; *) continue ;; esac ;;
            esac
            case "$seen" in *" $candidate "*) ;; *) printf '%s\n' "$candidate"; seen+="$candidate " ;; esac
        done < <(systui_dl_url_candidates "$url")
    fi
    # 3. Built-in per-distro mirror catalogue.
    pairs=(
        'https://dl-2.alpinelinux.org|https://dl-cdn.alpinelinux.org'
        'https://dl-4.alpinelinux.org|https://dl-cdn.alpinelinux.org'
        'https://mirrors.alpinelinux.org|https://dl-cdn.alpinelinux.org'
        'https://dl-cdn.alpinelinux.org|https://dl-2.alpinelinux.org'
        'https://dl-cdn.alpinelinux.org|https://dl-4.alpinelinux.org'
        'http://dl-cdn.alpinelinux.org|https://dl-cdn.alpinelinux.org'
        'https://mirror.archlinuxarm.org|https://archlinuxarm.org'
        'https://mirror.archlinuxarm.org|https://ca.us.mirror.archlinuxarm.org'
        'https://os.archlinuxarm.org|https://archlinuxarm.org'
        'https://os.archlinuxarm.org|https://ca.us.mirror.archlinuxarm.org'
        'http://mirror.archlinuxarm.org|https://archlinuxarm.org'
        'http://os.archlinuxarm.org|https://archlinuxarm.org'
        'https://deb.debian.org/debian-security|https://security.debian.org/debian-security'
        'https://security.debian.org/debian-security|https://deb.debian.org/debian-security'
        'https://deb.debian.org/debian|https://cdn.debian.org/debian'
        'https://cdn.debian.org/debian|https://deb.debian.org/debian'
        'http://deb.debian.org/debian|https://deb.debian.org/debian'
        'https://archive.ubuntu.com/ubuntu-ports|https://ports.ubuntu.com/ubuntu-ports'
        'https://ports.ubuntu.com/ubuntu-ports|https://archive.ubuntu.com/ubuntu-ports'
        'https://security.ubuntu.com/ubuntu|https://archive.ubuntu.com/ubuntu'
        'https://security.ubuntu.com/ubuntu-ports|https://ports.ubuntu.com/ubuntu-ports'
        'https://us.archive.ubuntu.com/ubuntu|https://archive.ubuntu.com/ubuntu'
        'http://archive.ubuntu.com/ubuntu|https://archive.ubuntu.com/ubuntu'
        'http://ports.ubuntu.com/ubuntu-ports|https://ports.ubuntu.com/ubuntu-ports'
    )
    for pair in "${pairs[@]}"; do
        from=${pair%%|*}; to=${pair#*|}
        case "$url" in
            "$from"/*|"$from")
                candidate="$to${url#"$from"}"
                case "$seen" in *" $candidate "*) ;; *) printf '%s\n' "$candidate"; seen+="$candidate " ;; esac
                ;;
        esac
    done
    # 4. HTTPS upgrade for plain HTTP URLs (never the reverse).
    case "$url" in
        http://*)
            candidate="https://${url#http://}"
            case "$seen" in *" $candidate "*) ;; *) printf '%s\n' "$candidate" ;; esac ;;
    esac
    return 0
}

systui_smart_mirror_url() { # <url> [attempt]
    local url="$1" attempt="${2:-1}" n=0 candidate
    [ "$attempt" -ge 1 ] 2>/dev/null || attempt=1
    while IFS= read -r candidate; do
        [ -n "$candidate" ] || continue
        n=$((n + 1))
        if [ "$n" -eq "$attempt" ]; then printf '%s\n' "$candidate"; return 0; fi
    done < <(systui_smart_mirror_candidates "$url")
    return 1
}

systui_smart_fix_tls() { # <rc> <desc> <excerpt> <argv...>
    if declare -F systui_pm_install_batch >/dev/null 2>&1; then
        SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 \
            systui_pm_install_batch ca-certificates || true
    fi
    if command -v update-ca-certificates >/dev/null 2>&1; then
        systui_smart_run_fix "Refresh CA certificates" update-ca-certificates --fresh || true
    fi
    sleep "$(systui_smart_backoff)"
    return 0
}

systui_smart_fix_git() { # <rc> <desc> <excerpt> <argv...>
    shift 3
    [ "${1:-}" = git ] || return 1
    SYSTUI_SMART_RETRY_ARGV=(git -c http.version=HTTP/1.1 -c http.lowSpeedLimit=1024 \
        -c http.lowSpeedTime=60 "${@:2}")
    systui_smart_log 'git: retrying with HTTP/1.1 and low-speed guards'
    sleep "$(systui_smart_backoff)"
    return 0
}

systui_smart_fix_mirror() { # <rc> <desc> <excerpt> <argv...>
    local arg mapped changed=0 attempt=$((SYSTUI_SMART_MIRROR_ATTEMPT + 1))
    local -a new_argv=()
    shift 3
    for arg in "$@"; do
        case "$arg" in
            https://*|http://*)
                if mapped=$(systui_smart_mirror_url "$arg" "$attempt"); then
                    systui_smart_log "mirror: $arg -> $mapped"
                    new_argv+=("$mapped")
                    changed=1
                else
                    new_argv+=("$arg")
                fi ;;
            *) new_argv+=("$arg") ;;
        esac
    done
    [ "$changed" -eq 1 ] || return 1
    SYSTUI_SMART_MIRROR_ATTEMPT=$attempt
    SYSTUI_SMART_RETRY_ARGV=("${new_argv[@]}")
    sleep "$(systui_smart_backoff)"
    return 0
}

systui_smart_archive_safe_path() { # <path>
    case "$1" in
        "${SYSTUI_TMP:-/-none}"/*|"${SYSTUI_TMP_ROOT:-/none}"/*|/var/cache/systui/*|/tmp/systui-*)
            return 0 ;;
    esac
    return 1
}

systui_smart_fix_archive() { # <rc> <desc> <excerpt> <argv...>
    local arg url_found=0 removed=0
    shift 3
    for arg in "$@"; do
        case "$arg" in https://*|http://*) url_found=1 ;; esac
    done
    [ "$url_found" -eq 1 ] || return 1
    for arg in "$@"; do
        case "$arg" in
            *.tar.gz|*.tar.xz|*.tar.zst|*.tgz|*.zip|*.img|*.deb|*.apk)
                if [ -f "$arg" ] && systui_smart_archive_safe_path "$arg"; then
                    rm -f -- "$arg" 2>/dev/null && \
                        systui_smart_log "archive: removed truncated $arg for re-download" && removed=1
                fi ;;
        esac
    done
    [ "$removed" -eq 1 ] || return 1
    sleep "$(systui_smart_backoff)"
    return 0
}

systui_smart_fix_devnodes() { # <rc> <desc> <excerpt> <argv...>
    local arg prev='' target='' name kind maj min spec created=0 missing=0
    shift 3
    for arg in "$@"; do
        case "$prev" in chroot|-C|--root|-r) target="$arg" ;; esac
        case "$arg" in
            --rootfs=*) target="${arg#*=}" ;;
            /opt/rootfs/*|/var/lib/systui/rootfs/*|/tmp/systui-rootfs*) target="$arg" ;;
        esac
        prev="$arg"
    done
    [ -n "$target" ] && [ -d "$target" ] || return 1
    mkdir -p "$target/dev/pts" "$target/proc" "$target/sys" 2>/dev/null || return 1
    for spec in 'null c 1 3' 'zero c 1 5' 'random c 1 8' 'urandom c 1 9' 'tty c 5 0'; do
        read -r name kind maj min <<< "$spec"
        [ -e "$target/dev/$name" ] && continue
        missing=$((missing + 1))
        mknod -m 666 "$target/dev/$name" "$kind" "$maj" "$min" 2>/dev/null && \
            created=$((created + 1))
    done
    [ "$created" -gt 0 ] || [ "$missing" -eq 0 ] || return 1
    systui_smart_log "devnodes: ensured minimal device nodes in $target/dev"
    return 0
}

systui_smart_fix_locale() { # <rc> <desc> <excerpt> <argv...>
    if command -v locale-gen >/dev/null 2>&1; then
        systui_smart_run_fix "Regenerate system locales" locale-gen || true
    fi
    SYSTUI_SMART_RETRY_ENV=$'LC_ALL=C\nLANG=C'
    systui_smart_log 'locale: retrying with the C locale'
    return 0
}

systui_smart_env_push() {
    local pair key
    SYSTUI_SMART_SAVED_KEYS=(); SYSTUI_SMART_SAVED_VALS=(); SYSTUI_SMART_SAVED_UNSET=()
    while IFS= read -r pair; do
        [ -n "$pair" ] || continue
        key=${pair%%=*}
        SYSTUI_SMART_SAVED_KEYS+=("$key")
        if [ -n "${!key+x}" ]; then
            SYSTUI_SMART_SAVED_VALS+=("${!key}")
            SYSTUI_SMART_SAVED_UNSET+=('')
        else
            SYSTUI_SMART_SAVED_VALS+=('')
            SYSTUI_SMART_SAVED_UNSET+=(1)
        fi
        # Dynamic KEY=VALUE export: the key comes from a fix rule at runtime.
        # shellcheck disable=SC2163
        export "$pair" 2>/dev/null || true
    done <<< "$SYSTUI_SMART_RETRY_ENV"
}

systui_smart_env_pop() {
    local i key
    for i in "${!SYSTUI_SMART_SAVED_KEYS[@]}"; do
        key="${SYSTUI_SMART_SAVED_KEYS[i]}"
        if [ -n "${SYSTUI_SMART_SAVED_UNSET[i]}" ]; then
            unset "$key"
        else
            export "$key=${SYSTUI_SMART_SAVED_VALS[i]}"
        fi
    done
    SYSTUI_SMART_SAVED_KEYS=(); SYSTUI_SMART_SAVED_VALS=(); SYSTUI_SMART_SAVED_UNSET=()
}

# Fulfill missing/broken dependencies before retrying a package install.
systui_smart_fix_deps() { # <rc> <desc> <excerpt> <argv...>
    case "${PM:-}" in
        apt)
            systui_smart_run_fix "Configure dpkg packages" dpkg --configure -a || true
            DEBIAN_FRONTEND=noninteractive systui_smart_run_fix "Fulfill APT dependencies" apt-get -f install -y || return 1
            ;;
        apk)  systui_smart_run_fix "Fulfill APK dependencies" apk fix --no-cache || return 1 ;;
        pacman)
            if command -v pacman-db-upgrade >/dev/null 2>&1; then
                systui_smart_run_fix "Upgrade Pacman database" pacman-db-upgrade || true
            fi
            systui_smart_run_fix "Reinstall Pacman packages with missing dependencies" \
                bash -c 'mapfile -t p < <(pacman -Qqtt); [ ${#p[@]} -eq 0 ] || pacman -S --noconfirm "${p[@]}"' || true
            ;;
        dnf|yum)
            systui_smart_run_fix "Rebuild RPM database" rpm --rebuilddb || true
            systui_smart_run_fix "Resolve RPM dependencies" "$PM" install --best --allowerasing -y || return 1
            ;;
        zypper) systui_smart_run_fix "Repair Zypper dependencies" zypper --non-interactive verify --fix || return 1 ;;
        *) return 1 ;;
    esac
    return 0
}

# Unsafe/invalid package errors: repair dependencies, verify trust anchors,
# parse additional repos and refresh indexes before retrying.
systui_smart_fix_unsafe_pkg() { # <rc> <desc> <excerpt> <argv...>
    local rc="$1" desc="$2" excerpt="$3" pkg
    shift 3
    pkg=$(systui_smart_package_from_error "$excerpt" "$@")
    systui_smart_fix_deps "$rc" "$desc" "$excerpt" "$@" || true
    if [[ "${excerpt,,}" =~ (signature|pubkey|key|not\ signed|gpg) ]]; then
        systui_smart_fix_pkgkey "$rc" "$desc" "$excerpt" "$@" || true
    fi
    if [ -n "$pkg" ] && declare -F systui_repo_parse_additional >/dev/null 2>&1; then
        systui_repo_parse_additional "$pkg" || true
    fi
    systui_smart_fix_index "$rc" "$desc" "$excerpt" "$@" || true
    return 0
}

# Last-resort full resolution run: try every repair strategy in sequence with
# a fresh retry argv for URL/mirror variants, then let the caller retry once.
systui_smart_full_run() { # <rc> <desc> <excerpt> <argv...>
    local rc="$1" desc="$2" excerpt="$3" pkg
    shift 3
    systui_smart_log "full-run: starting comprehensive resolution for '$desc'"
    pkg=$(systui_smart_package_from_error "$excerpt" "$@")
    SYSTUI_SMART_RETRY_ARGV=()
    SYSTUI_SMART_RETRY_ENV=''
    SYSTUI_SMART_RETRY_TIMEOUT=''
    systui_smart_fix_lock "$rc" "$desc" "$excerpt" "$@" || true
    systui_smart_fix_pmdb "$rc" "$desc" "$excerpt" "$@" || true
    systui_smart_fix_dpkg "$rc" "$desc" "$excerpt" "$@" || true
    systui_smart_fix_pkgkey "$rc" "$desc" "$excerpt" "$@" || true
    if [ -n "$pkg" ] && declare -F systui_repo_parse_additional >/dev/null 2>&1; then
        systui_repo_parse_additional "$pkg" || true
    fi
    systui_smart_fix_index "$rc" "$desc" "$excerpt" "$@" || true
    systui_smart_fix_mirror "$rc" "$desc" "$excerpt" "$@" || true
    systui_smart_fix_deps "$rc" "$desc" "$excerpt" "$@" || true
    systui_smart_log "full-run: completed for '$desc'"
    return 0
}

systui_smart_apply_fix() { # <rule> <rc> <desc> <excerpt> <argv...>
    local rule="$1" fn="systui_smart_fix_$1"
    shift
    declare -F "$fn" >/dev/null 2>&1 || return 1
    "$fn" "$@"
}

# The single wrapping point: everything that runs through run_cmd becomes a
# smart, adjustable tool. The previous implementation (install guard runner)
# is preserved so its timeouts and noninteractive environment stay intact.
if declare -F run_cmd >/dev/null 2>&1 && ! declare -F _systui_base_run_cmd_smart_autofix >/dev/null 2>&1; then
    _systui_smart_run_cmd_def=$(declare -f run_cmd)
    _systui_smart_run_cmd_def=${_systui_smart_run_cmd_def/#run_cmd ()/_systui_base_run_cmd_smart_autofix ()}
    _systui_smart_run_cmd_def=${_systui_smart_run_cmd_def/#run_cmd()/_systui_base_run_cmd_smart_autofix()}
    eval "$_systui_smart_run_cmd_def"
    unset _systui_smart_run_cmd_def
fi

systui_smart_repeatable_rule() { # <rule>
    # Mirror retries rotate through distinct catalogue entries; every other
    # rule applies at most once per command invocation.
    [ "$1" = mirror ] && [ "${SYSTUI_SMART_MIRROR_ATTEMPT:-0}" -lt 5 ]
}

systui_smart_excerpt() { # <byte-offset>
    local logfile="${LOGFILE:-}" start="$1"
    [ -f "$logfile" ] || return 0
    tail -c "+$((start + 1))" "$logfile" 2>/dev/null | tail -c 16384
}

systui_smart_save_last() { # <rc> <desc> <rule>
    local dir="${SYSTUI_TMP:-${TMPDIR:-/tmp}}"
    [ -d "$dir" ] || return 0
    printf '%s|%s|%s\n' "$1" "$2" "$3" > "$dir/smart-fix-last" 2>/dev/null || true
}

systui_smart_report_failure() { # <desc> <rc> <rule>
    local desc="$1" rc="$2" rule="$3"
    if declare -F log >/dev/null 2>&1; then
        log "FAILED ($rc) after smart auto-fix${rule:+ [rule=$rule]}: $desc"
    fi
    if [ "${SYSTUI_TUI_PROGRESS:-1}" = 1 ] && [ -t 0 ] && [ -t 1 ] && [ -n "${TERM:-}" ] && \
       declare -F tui_msg >/dev/null 2>&1 && command -v "${DIALOG:-dialog}" >/dev/null 2>&1; then
        tui_msg "Command failed" "$desc (status $rc)\n\nSmart auto-fix could not repair this failure${rule:+ (rule: $rule)}.\n\nThe verbose output was saved to $LOGFILE" || true
    elif [ -t 0 ]; then
        read -rp "FAILED ($rc): $desc — see $LOGFILE  (press Enter)" _ || true
    else
        printf 'FAILED (%s): %s — see %s\n' "$rc" "$desc" "${LOGFILE:-unknown}" >&2
    fi
}

run_cmd() {
    local desc="${1:-}" rc=0 start=0 excerpt rule fix_desc fix_rc round mode retries scope
    local had_errexit=0 applied_rule='' slug full_run_done=0
    shift
    case $- in *e*) had_errexit=1 ;; esac

    # Fixes and their retries bypass the wrapper so no rule can recurse.
    if [ "${SYSTUI_SMART_INTERNAL:-0}" = 1 ]; then
        _systui_base_run_cmd_smart_autofix "$desc" "$@"
        return $?
    fi

    slug=$(systui_smart_slug "$desc")
    mode=$(systui_smart_mode_for "$slug")
    retries=$(systui_smart_retries_for "$slug")
    scope=$(systui_smart_scope_for "$slug")

    # When auto-fix is disabled or out of scope, keep the original runner's
    # behavior and error reporting byte-for-byte.
    if [ "$mode" = off ] || [ "$retries" -le 0 ] || ! systui_smart_scope_match "$scope" "$desc" "$@"; then
        _systui_base_run_cmd_smart_autofix "$desc" "$@"
        return $?
    fi

    [ -f "${LOGFILE:-}" ] && start=$(wc -c < "$LOGFILE" 2>/dev/null || printf '0')
    SYSTUI_SMART_QUIET_FAIL=1 _systui_base_run_cmd_smart_autofix "$desc" "$@"
    rc=$?
    if [ "$rc" -eq 0 ]; then
        [ "$had_errexit" = 1 ] && set -e || set +e
        return 0
    fi
    systui_smart_save_last "$rc" "$desc" ''
    SYSTUI_SMART_MIRROR_ATTEMPT=0

    set +e
    for ((round=1; round<=retries; round++)); do
        excerpt=$(systui_smart_excerpt "$start")
        rule=$(systui_smart_classify "$rc" "$desc" "$excerpt")
        [ -n "$rule" ] || break
        systui_smart_enabled "$rule" || break
        [ "$rule" != "$applied_rule" ] || systui_smart_repeatable_rule "$rule" || break
        fix_desc=$(systui_smart_fix_description "$rule")

        if [ "$mode" = ask ]; then
            if ! tui_yesno "Smart Auto-Fix" "'$desc' failed (status $rc).\n\nDetected: $rule\nProposed fix: $fix_desc\n\nApply the fix and retry?"; then
                systui_smart_log "ask: fix declined for '$desc' ($rule)"
                systui_smart_history_append "$desc" "$rule" skipped
                break
            fi
        fi

        systui_smart_log "applying '$rule' for '$desc' (status $rc)"
        SYSTUI_SMART_RETRY_TIMEOUT=''
        SYSTUI_SMART_RETRY_ENV=''
        SYSTUI_SMART_RETRY_ARGV=()
        SYSTUI_SMART_INTERNAL=1 systui_smart_apply_fix "$rule" "$rc" "$desc" "$excerpt" "$@"
        fix_rc=$?
        if [ "$fix_rc" -ne 0 ]; then
            systui_smart_log "fix '$rule' failed (status $fix_rc) for '$desc'"
            systui_smart_history_append "$desc" "$rule" failed "fix status $fix_rc"
            applied_rule="$rule"
            break
        fi

        [ -f "${LOGFILE:-}" ] && start=$(wc -c < "$LOGFILE" 2>/dev/null || printf '0')
        local -a retry_argv=("$@")
        [ "${#SYSTUI_SMART_RETRY_ARGV[@]}" -eq 0 ] || retry_argv=("${SYSTUI_SMART_RETRY_ARGV[@]}")
        [ -z "${SYSTUI_SMART_RETRY_ENV:-}" ] || systui_smart_env_push
        if [ -n "${SYSTUI_SMART_RETRY_TIMEOUT:-}" ]; then
            SYSTUI_INSTALL_TIMEOUT="$SYSTUI_SMART_RETRY_TIMEOUT" \
            SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 \
                _systui_base_run_cmd_smart_autofix "$desc" "${retry_argv[@]}"
        else
            SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 \
                _systui_base_run_cmd_smart_autofix "$desc" "${retry_argv[@]}"
        fi
        rc=$?
        [ -z "${SYSTUI_SMART_RETRY_ENV:-}" ] || systui_smart_env_pop
        if [ "$rc" -eq 0 ]; then
            systui_smart_log "fixed '$desc' with rule '$rule' on retry $round"
            systui_smart_history_append "$desc" "$rule" fixed "retry $round"
            systui_smart_save_last 0 "$desc" "$rule"
            systui_smart_notify "Repaired '$desc' automatically.\n\nFix: $fix_desc"
            break
        fi
        applied_rule="$rule"
        systui_smart_log "retry $round failed ($rc) for '$desc' (rule $rule)"
    done

    # Last resort: no single-rule repair resolved the failure. Run the full
    # dependency/trust/repository/mirror resolution pipeline once and retry.
    if [ "$rc" -ne 0 ] && [ "$full_run_done" -eq 0 ] && systui_smart_full_run_enabled; then
        full_run_done=1
        excerpt=$(systui_smart_excerpt "$start")
        SYSTUI_SMART_RETRY_TIMEOUT=''
        SYSTUI_SMART_RETRY_ENV=''
        SYSTUI_SMART_RETRY_ARGV=()
        SYSTUI_SMART_INTERNAL=1 systui_smart_full_run "$rc" "$desc" "$excerpt" "$@"
        [ -f "${LOGFILE:-}" ] && start=$(wc -c < "$LOGFILE" 2>/dev/null || printf '0')
        local -a retry_argv=("$@")
        [ "${#SYSTUI_SMART_RETRY_ARGV[@]}" -eq 0 ] || retry_argv=("${SYSTUI_SMART_RETRY_ARGV[@]}")
        SYSTUI_SMART_QUIET_FAIL=1 SYSTUI_SMART_INTERNAL=1 \
            _systui_base_run_cmd_smart_autofix "$desc" "${retry_argv[@]}"
        rc=$?
        if [ "$rc" -eq 0 ]; then
            systui_smart_log "full-run fixed '$desc'"
            systui_smart_history_append "$desc" full-run fixed 'comprehensive resolution'
            systui_smart_save_last 0 "$desc" full-run
            systui_smart_notify "Resolved '$desc' automatically with the full repair run."
        else
            systui_smart_log "full-run could not fix '$desc' (status $rc)"
            systui_smart_history_append "$desc" full-run failed "status $rc"
        fi
    fi

    systui_smart_save_last "$rc" "$desc" "${rule:-}"
    if [ "$rc" -ne 0 ]; then
        systui_smart_history_append "$desc" "${rule:-transient}" failed "status $rc"
        systui_smart_report_failure "$desc" "$rc" "${rule:-}"
    fi
    [ "$had_errexit" = 1 ] && set -e || set +e
    return "$rc"
}

export -n -f run_cmd 2>/dev/null || true

###############################################################################
# ADJUSTABLE SMART TOOL SETTINGS (TUI)
###############################################################################

systui_smart_status_report() { # <output-file>
    local out="$1" file rule history_file slug mode retries scope rules notify log
    slug=$(systui_smart_slug "${SYSTUI_SMART_TAG:-all tools}")
    mode=$(systui_smart_mode_for "$slug")
    retries=$(systui_smart_retries_for "$slug")
    scope=$(systui_smart_scope_for "$slug")
    rules="${SYSTUI_SMART_RULES:-$(systui_smart_cfg smart_rules "$(systui_smart_rule_ids)")}"
    notify="${SYSTUI_SMART_NOTIFY:-$(systui_smart_cfg smart_notify 1)}"
    log="${SYSTUI_SMART_LOG:-$(systui_smart_cfg smart_log 1)}"
    {
        printf 'SMART ADJUSTABLE TOOLS — CURRENT SETTINGS\n'
        printf 'Generated: %s\n\n' "$(date '+%F %T')"
        printf 'Mode:            %s (auto | ask | off)\n' "$mode"
        printf 'Max fix rounds:  %s\n' "$retries"
        printf 'Scope:           %s (all | install | network | rootfs)\n' "$scope"
        printf 'Enabled rules:   %s\n' "$rules"
        printf 'Notifications:   %s\n' "$notify"
        printf 'Fix logging:     %s\n' "$log"
        printf 'Backoff:         %ss\n' "$(systui_smart_backoff)"
        printf 'Full repair run: %s\n' "$(systui_smart_full_run_enabled && echo on || echo off)"
        printf 'Mirror map:      %s\n' "${SYSTUI_SMART_MIRRORS:-$(systui_smart_cfg smart_mirrors '(per-distro catalogue)')}"
        printf 'APT key import:  %s\n' "$(systui_smart_key_import && echo on || echo off)"
        printf 'Config file:     %s\n' "$(systui_config_file)"
        printf '\nRULES\n'
        for rule in $(systui_smart_rule_ids | tr ',' ' '); do
            printf '  %-12s %s  %s\n' "$rule" \
                "$(systui_smart_enabled "$rule" && echo on || echo off)" \
                "$(systui_smart_fix_description "$rule")"
        done
        file="${SYSTUI_TMP:-/tmp}/smart-fix-last"
        if [ -f "$file" ]; then
            printf '\nLAST FAILURE\n'
            printf '  %s\n' "$(cat -- "$file" 2>/dev/null)"
        fi
        history_file=$(systui_smart_history_file)
        if [ -f "$history_file" ]; then
            printf '\nRECENT AUTOMATIC FIXES (newest last, max 200)\n'
            tail -n 20 -- "$history_file" 2>/dev/null
        fi
    } > "$out"
}

systui_smart_diagnose_last() {
    local file="${SYSTUI_TMP:-/tmp}/smart-fix-last" rc desc rule excerpt out
    out="${SYSTUI_TMP:-/tmp}/smart-fix-diagnose"
    if [ ! -f "$file" ]; then
        tui_msg "Smart Auto-Fix" "No failed command has been recorded in this session yet."
        return 0
    fi
    IFS='|' read -r rc desc rule < "$file"
    excerpt=$(systui_smart_excerpt 0)
    rule=$(systui_smart_classify "$rc" "$desc" "$excerpt")
    {
        printf 'Last failed tool: %s (status %s)\n' "$desc" "$rc"
        printf 'Detected rule:    %s\n' "$rule"
        printf 'Rule enabled:     %s\n' "$(systui_smart_enabled "$rule" && echo yes || echo no)"
        printf 'Proposed fix:     %s\n\n' "$(systui_smart_fix_description "$rule")"
        printf 'Recent log output:\n'
        printf '%s\n' "$excerpt" | tail -n 30
    } > "$out"
    tui_text "Smart Auto-Fix Diagnosis" "$out"
}

systui_smart_tool_choices() {
    local history_file line slug
    history_file=$(systui_smart_history_file)
    printf 'all|All tools (global default)\n'
    [ -f "$history_file" ] || return 0
    while IFS='|' read -r _ desc _ _ _; do
        [ -n "${desc:-}" ] || continue
        slug=$(systui_smart_slug "$desc")
        printf '%s|%s\n' "$slug" "$desc"
    done < "$history_file" | sort -u
}

systui_smart_mirror_pairs_valid() { # <pairs-string>
    local list="$1" pair from to
    local -a pairs=()
    [ -n "$list" ] || return 0
    IFS=, read -r -a pairs <<< "$list"
    for pair in "${pairs[@]}"; do
        case "$pair" in
            *=http://*|*=https://*) ;;
            *) return 1 ;;
        esac
        from=${pair%%=*}; to=${pair#*=}
        [ -n "$from" ] || return 1
        case "$from" in
            https://*) case "$to" in https://*) ;; *) return 1 ;; esac ;;
        esac
    done
    return 0
}

systui_smart_settings_menu() {
    local val choice mode current
    while true; do
        mode=$(systui_smart_mode_for "$(systui_smart_slug 'all tools')")
        choice=$(tui_menu "Smart Tools Settings" \
            "Auto-fix: $mode  ·  retries: $(systui_smart_retries_for "$(systui_smart_slug 'all tools')")  ·  scope: $(systui_smart_scope_for)  ·  APT key import: $(systui_smart_key_import && echo on || echo off)\n\nEvery tool executes through the smart runner.$(tui_hint_line Change)" \
            mode      "Auto-fix mode — auto apply, ask, or off" \
            retry     "Number of automatic fix rounds (0-5)" \
            scope     "Which tools are covered" \
            rules     "Enable/disable individual repair rules" \
            tool      "Adjust a single tool" \
            notify    "Toggle fix notifications" \
            mirrors   "Configure alternate download mirrors" \
            keyimport "Allow automatic APT signing key import" \
            fullrun   "Toggle comprehensive last-resort repair run" \
            back      "Back") || return 0
        case "$choice" in
            mode)
                val=$(tui_radio "Smart Auto-Fix Mode" "Choose how failures are handled:" \
                    auto "Apply a matching fix automatically" "${mode:-auto}" \
                    ask  "Ask before applying a fix" "$([ "$mode" = ask ] && echo on || echo off)" \
                    off  "Never apply automatic fixes" "$([ "$mode" = off ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                set_config smart_mode "$val" || tui_msg "Error" "Could not write config."
                ;;
            retry)
                val=$(tui_input "Fix Rounds" "Maximum fix-and-retry rounds (0-5):" \
                    "$(systui_smart_retries_for "$(systui_smart_slug 'all tools')")") || continue
                val=$(systui_smart_whole_number "$val" 0 5 2)
                set_config smart_retries "$val" || tui_msg "Error" "Could not write config."
                ;;
            scope)
                val=$(tui_radio "Auto-Fix Scope" "Limit which kinds of tools may auto-repair:" \
                    all     "Every tool" "$([ "$(systui_smart_scope_for)" = all ] && echo on || echo off)" \
                    install "Package installation and updates" "$([ "$(systui_smart_scope_for)" = install ] && echo on || echo off)" \
                    network "Downloads, network and repository tools" "$([ "$(systui_smart_scope_for)" = network ] && echo on || echo off)" \
                    rootfs  "Rootfs build and management tools" "$([ "$(systui_smart_scope_for)" = rootfs ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                set_config smart_scope "$val" || tui_msg "Error" "Could not write config."
                ;;
            rules)
                local -a rule_opts=() rule
                for rule in $(systui_smart_rule_ids | tr ',' ' '); do
                    rule_opts+=("$rule" "$(systui_smart_fix_description "$rule")" \
                        "$([ "$(systui_smart_enabled "$rule" && echo on || echo off)" = on ] && echo on || echo off)")
                done
                val=$(tui_check "Repair Rules" "SPACE toggles a rule; ENTER saves:" "${rule_opts[@]}") || continue
                val=${val//\"/}; val=${val//$'\n'/ }
                [ -n "${val//[[:space:]]/}" ] || { tui_msg "Repair Rules" "At least one rule must stay enabled."; continue; }
                set_config smart_rules "${val// /,}" || tui_msg "Error" "Could not write config."
                ;;
            tool)
                local -a tool_opts=() line slug label
                while IFS='|' read -r slug label; do
                    tool_opts+=("$slug" "$label")
                done < <(systui_smart_tool_choices)
                choice=$(tui_menu_no_tags "Adjust One Tool" "Pick a tool to tune individually:" "${tool_opts[@]}") || continue
                [ -n "$choice" ] || continue
                if [ "$choice" = all ]; then
                    tui_msg "Adjust One Tool" "Use the Mode / Rounds options for the global default."
                    continue
                fi
                val=$(tui_radio "Tool Mode: $choice" "Override auto-fix for this tool:" \
                    inherit "Use global setting" "$([ -z "$(systui_smart_cfg "smart_tool.$choice")" ] && echo on || echo off)" \
                    auto    "Always auto-fix" "$([ "$(systui_smart_cfg "smart_tool.$choice")" = auto ] && echo on || echo off)" \
                    ask     "Ask before fixing" "$([ "$(systui_smart_cfg "smart_tool.$choice")" = ask ] && echo on || echo off)" \
                    off     "Never auto-fix this tool" "$([ "$(systui_smart_cfg "smart_tool.$choice")" = off ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                if [ "$val" = inherit ]; then
                    sed -i "/^smart_tool\.$choice=/d" "$(systui_config_file)" 2>/dev/null || true
                else
                    set_config "smart_tool.$choice" "$val" || tui_msg "Error" "Could not write config."
                fi
                val=$(tui_input "Tool Fix Rounds: $choice" "Override fix rounds (blank = global):" \
                    "$(systui_smart_cfg "smart_tool_retries.$choice")") || continue
                if [ -n "$val" ]; then
                    set_config "smart_tool_retries.$choice" "$(systui_smart_whole_number "$val" 0 5 2)" || true
                else
                    sed -i "/^smart_tool_retries\.$choice=/d" "$(systui_config_file)" 2>/dev/null || true
                fi
                ;;
            notify)
                local current="${SYSTUI_SMART_NOTIFY:-$(systui_smart_cfg smart_notify 1)}"
                tui_yesno "Fix Notifications" "Show a short message when a fix succeeds? Currently: $current" && \
                    set_config smart_notify 1 || set_config smart_notify 0
                ;;
            mirrors)
                val=$(tui_input "Download Mirrors" \
                    "Comma-separated old-prefix=https://new-prefix pairs.\nBlank uses the built-in per-distro catalogue (Alpine, Arch Linux ARM, Debian, Ubuntu); custom pairs take priority." \
                    "$(systui_smart_cfg smart_mirrors)") || continue
                if systui_smart_mirror_pairs_valid "$val"; then
                    set_config smart_mirrors "$val" || tui_msg "Error" "Could not write config."
                else
                    tui_msg "Download Mirrors" \
                        "Expected pairs like https://bad.example=https://good.example.\nAn https source cannot be mapped to http."
                fi
                ;;
            keyimport)
                current=$(systui_smart_key_import && echo on || echo off)
                val=$(tui_radio "APT Signing Key Import" \
                    "Allow importing missing APT signing keys from keyserver.ubuntu.com on NO_PUBKEY/EXPKEYSIG:" \
                    on  "Import the missing key ID and retry" "$([ "$current" = on ] && echo on || echo off)" \
                    off "Refresh indexes only; leave trust store unchanged" "$([ "$current" = off ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                set_config smart_key_import "$val" || tui_msg "Error" "Could not write config."
                ;;
            fullrun)
                current=$(systui_smart_full_run_enabled && echo on || echo off)
                val=$(tui_radio "Full Repair Run" \
                    "When no single repair resolves a failure, run a comprehensive dependency/trust/repository/mirror pass:" \
                    on  "Attempt a full resolution run once" "$([ "$current" = on ] && echo on || echo off)" \
                    off "Stop after targeted repairs" "$([ "$current" = off ] && echo on || echo off)") || continue
                [ -n "$val" ] || continue
                set_config smart_full_run "$val" || tui_msg "Error" "Could not write config."
                ;;
            back|'') return 0 ;;
        esac
    done
}

menu_smart_tools() {
    local choice out
    while true; do
        choice=$(tui_menu "Smart Tools" \
            "Every tool repairs itself when a command fails.$(tui_hint_line Open)" \
            status   "Settings, rules and recent automatic fixes" \
            diagnose "Analyze the last failed command" \
            settings "Adjust auto-fix mode, retries, scope and rules" \
            back     "Back to main menu") || return 0
        case "$choice" in
            status)
                out="${SYSTUI_TMP:-/tmp}/smart-fix-status"
                systui_smart_status_report "$out"
                tui_text "Smart Tools Status" "$out" ;;
            diagnose) systui_smart_diagnose_last ;;
            settings) systui_smart_settings_menu ;;
            back|'') return 0 ;;
        esac
    done
}
