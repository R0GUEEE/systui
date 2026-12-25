#!/bin/bash
# Debian-family repository handling: mirror probing/selection, Ubuntu deb822
# sources, APT CA trust bootstrap and strict index refresh.
#
# Extracted from feature 003 (the region between `rootfs_probe_deb_mirror` and
# `build_alpine_chroot_install`) so the builder, the systemd installer (063),
# the reliability layer (077) and the package installer share one definition.
# Feature 003 keeps thin forwarding wrappers for the two entry points other
# files call (rootfs_prepare_ubuntu_apt, rootfs_apt_force_ipv4) so a reduced
# build that sources 003 alone still works.
#
# Standalone contract: source it on its own (tests, reduced builds) with no
# logger, no TUI, no config and no root. It never calls `exit`, never exports
# functions, and never switches TLS verification off.
#
# Trust model
# -----------
# A minimal Debian-family bootstrap (debootstrap minbase, mmdebstrap, …) ships
# no CA certificates. The first HTTPS index fetch then fails certificate
# verification and apt either refuses or silently keeps stale lists (exit 0
# with "W: Failed to fetch"). Options that switch certificate verification
# off are never written, anywhere. The only supported recovery points apt at
# a real, trusted bundle:
#
#   1. The tree already has a usable native bundle (/etc/ssl/certs/
#      ca-certificates.crt or the extracted tls-ca-bundle.pem): use it as is.
#   2. Otherwise a trusted bundle from the HOST is copied into a dedicated
#      temporary file inside the tree (`/tmp/systui-ca-XXXXXX.crt`, created
#      with mktemp) and apt is told about it for these commands only with
#      `Acquire::https::CaInfo=<file>`. It never lands in the tree's own CA
#      paths, so a native ca-certificates.crt that apt/dpkg installs later is
#      never overwritten or deleted. The temporary file is removed on every
#      outcome (success, failure, interrupt via the caller's EXIT trap or the
#      explicit release call).
#   3. `apt-get install ca-certificates` then runs with that option so the
#      real package is installed. Afterwards the tree MUST carry a native
#      bundle; when it does not, the trust step fails (strict) instead of
#      leaving a tree that cannot verify HTTPS.
#   4. When no host bundle exists at all (no native bundle, no host CA store)
#      the step fails: nothing is trusted that was not verified.

# ---------------------------------------------------------------------------
# Logging shims
# ---------------------------------------------------------------------------
systui_apt_log() {
    if declare -F log >/dev/null 2>&1; then log "$1"; else printf '%s\n' "$1" >&2; fi
}

systui_apt_warn() {
    if declare -F warn >/dev/null 2>&1; then warn "$1"; else printf 'systui: %s\n' "$1" >&2; fi
}

# Scratch directory safe for logs: inside the target when writable, otherwise
# the host's private tmp.
systui_apt_tmp() { # <target>
    if [ -n "${1:-}" ] && [ -d "${1%/}/tmp" ] && [ -w "${1%/}/tmp" ]; then
        printf '%s/tmp\n' "${1%/}"
    else
        printf '%s\n' "${SYSTUI_TMP:-${TMPDIR:-/tmp}}"
    fi
}

# ---------------------------------------------------------------------------
# IPv4 / transport policy
# ---------------------------------------------------------------------------
# iSH-AOK often resolves mirror hostnames to an IPv6 address without a route, so
# the old code wrote Acquire::ForceIPv4 "true" into every tree. That forced a
# single address family on hosts and networks where the opposite one works
# (and on IPv6-only networks made apt unusable), so the default is now apt's
# own "auto": let apt pick the address family per connection.
#
# The function name is kept because features 037, 042, 043, 044 and 063 call
# it. With network mode 'auto' (the default) it writes nothing. Setting
# SYSTUI_APT_FORCE_IPV4=1 opts back into forcing IPv4, and a tree that already
# has the old 99systui-force-ipv4 file with ForceIPv4 is cleaned up unless
# that opt-in is set.
rootfs_apt_force_ipv4() { # <target>
    local target="${1%/}" legacy="${1%/}/etc/apt/apt.conf.d/99systui-force-ipv4"
    [ -n "$target" ] || return 1
    mkdir -p "$target/etc/apt/apt.conf.d" || return 1
    case "${SYSTUI_APT_FORCE_IPV4:-0}" in
        1|yes|true|on)
            local want='// iSH-AOK may resolve IPv6 addresses without providing an IPv6 route.
Acquire::ForceIPv4 "true";
Acquire::Retries "3";
Dpkg::Use-Pty "0";'
            if [ -r "$legacy" ] && [ "$(cat "$legacy" 2>/dev/null)" = "$want" ]; then
                return 0
            fi
            printf '%s\n' "$want" > "$legacy"
            return 0 ;;
    esac
    # Default: network auto. Remove a ForceIPv4 stanza this code wrote
    # earlier (its exact content is known); leave anything a user wrote in
    # that file or elsewhere alone.
    if [ -r "$legacy" ] && grep -q '^// iSH-AOK may resolve IPv6 addresses' "$legacy" 2>/dev/null; then
        rm -f -- "$legacy" 2>/dev/null || true
    fi
    return 0
}

# A wgetrc that prevents debootstrap's downloader from choosing an unusable
# IPv6 route. GNU wget reads this through WGETRC.
rootfs_ipv4_wgetrc() {
    local f
    f=$(mktemp "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-wgetrc.XXXXXX") || return 1
    cat >"$f" <<'EOF'
inet4_only = on
timeout = 30
tries = 3
retry_connrefused = on
EOF
    printf '%s\n' "$f"
}

# ---------------------------------------------------------------------------
# Mirror probing and selection
# ---------------------------------------------------------------------------
# Test a repository path over IPv4. iSH-AOK environments may expose IPv6 DNS
# records even when no usable IPv6 route exists, producing "No route to host".
rootfs_probe_deb_mirror() { # mirror release
    local mirror release probe
    mirror="${1%/}"
    release="$2"
    probe="$mirror/dists/$release/InRelease"
    if command -v curl >/dev/null 2>&1; then
        curl -LfsS --connect-timeout 8 --max-time 20 --range 0-1023 "$probe" -o /dev/null 2>>"${LOGFILE:-/dev/null}"
    elif command -v wget >/dev/null 2>&1; then
        wget -q --spider --timeout=20 --tries=1 "$probe" 2>>"${LOGFILE:-/dev/null}"
    else
        return 2
    fi
}

# Select a reachable Ubuntu endpoint. The selected architecture determines
# whether the regular archive or Ubuntu Ports archive is valid.
rootfs_select_ubuntu_mirror() { # requested arch release
    local requested="${1%/}" arch="$2" release="$3" candidate
    local -a candidates=()
    [ -n "$requested" ] && candidates+=("$requested")
    case "$arch" in
        arm64|armhf|riscv64)
            candidates+=(
                "https://ports.ubuntu.com/ubuntu-ports"
                "http://ports.ubuntu.com/ubuntu-ports"
            ) ;;
        *)
            candidates+=(
                "https://archive.ubuntu.com/ubuntu"
                "https://us.archive.ubuntu.com/ubuntu"
                "http://archive.ubuntu.com/ubuntu"
                "http://us.archive.ubuntu.com/ubuntu"
            ) ;;
    esac
    local seen=" "
    for candidate in "${candidates[@]}"; do
        candidate=${candidate%/}
        case "$seen" in *" $candidate "*) continue ;; esac
        seen+="$candidate "
        systui_apt_log "rootfs: probing Ubuntu mirror over IPv4: $candidate"
        if rootfs_probe_deb_mirror "$candidate" "$release"; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

# ---------------------------------------------------------------------------
# Ubuntu deb822 sources
# ---------------------------------------------------------------------------
# Ubuntu 24.04+ bootstraps write /etc/apt/sources.list.d/ubuntu.sources in the
# deb822 format with one stanza per pocket. The old builder replaced that with
# a single legacy one-line entry, which dropped -updates/-security and made
# universe packages (and security fixes) invisible. The rewrite here is deb822
# as well, and it lists only the pockets the mirror actually publishes so a
# development or EOL release does not make every refresh warn about a missing
# index.

# Pocket names a release has, base first. -updates does not exist for the
# development series (questing, resolute); -backports is never added here.
rootfs_ubuntu_pockets() { # <release>
    local release="$1"
    printf '%s\n' "$release"
    case "$release" in
        questing|resolute|devel) ;;
        *) printf '%s-updates\n' "$release" ;;
    esac
    printf '%s-security\n' "$release"
}

# Write a deb822 sources file for an Ubuntu tree. Signed-By points at
# ubuntu-keyring's archive keyring only when the tree carries it; without one
# the field is omitted so apt uses its own trusted keyring store instead of a
# path that does not exist (which makes the whole file fail).
rootfs_ubuntu_deb822_write() { # <target> <release> <arch> <mirror> [file]
    local target="${1%/}" release="$2" arch="$3" mirror="${4%/}" file="${5:-}" keyring=""
    [ -n "$file" ] || file="$target/etc/apt/sources.list.d/systui-ubuntu.sources"
    mkdir -p "$(dirname "$file")" || return 1
    if [ -r "$target/usr/share/keyrings/ubuntu-archive-keyring.gpg" ]; then
        keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg
    fi
    local pocket out=""
    while IFS= read -r pocket; do
        [ -n "$pocket" ] || continue
        out="$out${out:+

}Types: deb
URIs: $mirror
Suites: $pocket
Components: main restricted universe multiverse"
        [ -n "$keyring" ] && out="$out
Signed-By: $keyring"
    done <<EOF
$(rootfs_ubuntu_pockets "$release")
EOF
    printf '%s\n' "$out" > "$file"
}

# Prepare the Ubuntu APT configuration of a freshly bootstrapped tree.
#  - an existing deb822 ubuntu.sources is kept (it carries the distro's own
#    pockets and Signed-By wiring); only its URIs are pointed at the mirror
#    that was actually reached, and a legacy sources.list is removed so apt
#    does not read the same suite twice;
#  - without one, a deb822 file is written and the legacy one-line file that
#    debootstrap/cdebootstrap may have left is removed.
# IPv4 and retry policy is applied in both cases.
rootfs_prepare_ubuntu_apt() { # <target> <release> <arch> <mirror>
    local target="${1%/}" release="$2" arch="$3" mirror="${4%/}" native="" u tmp
    mkdir -p "$target/etc/apt/apt.conf.d" "$target/etc/apt/sources.list.d" || return 1
    rootfs_apt_force_ipv4 "$target" || true

    native="$target/etc/apt/sources.list.d/ubuntu.sources"
    if [ -s "$native" ]; then
        tmp="$native.systui-tmp.$$"
        : > "$tmp" || return 1
        while IFS= read -r u || [ -n "$u" ]; do
            case "$u" in
                URIs:*)
                    # keep any whitespace after the colon, replace the URL
                    printf 'URIs: %s\n' "$mirror" >> "$tmp" ;;
                *)
                    printf '%s\n' "$u" >> "$tmp" ;;
            esac
        done < "$native"
        mv -f "$tmp" "$native" || { rm -f "$tmp"; return 1; }
        rm -f "$target/etc/apt/sources.list" 2>/dev/null || true
        return 0
    fi

    rootfs_ubuntu_deb822_write "$target" "$release" "$arch" "$mirror" \
        "$target/etc/apt/sources.list.d/systui-ubuntu.sources" || return 1
    rm -f "$target/etc/apt/sources.list" 2>/dev/null || true
    return 0
}

# ---------------------------------------------------------------------------
# ca-certificates in the bootstrap include list
# ---------------------------------------------------------------------------
# A minbase bootstrap ships no CA bundle, so the first HTTPS apt index fetch
# fails certificate verification and apt reports stale or missing indexes.
# Every debfamily backend gets ca-certificates in its include list, whatever the
# saved configuration says. Idempotent: an existing entry is not duplicated.
rootfs_backend_require_ca_include() {
    case " ${ROOTFS_BACKEND_INCLUDE:-} " in
        *" ca-certificates "*) ;;
        *) ROOTFS_BACKEND_INCLUDE="${ROOTFS_BACKEND_INCLUDE:+$ROOTFS_BACKEND_INCLUDE }ca-certificates" ;;
    esac
}

# ---------------------------------------------------------------------------
# APT trust (CA bootstrap), including existing trees
# ---------------------------------------------------------------------------
# CA bundle locations inside a tree, most authoritative first.
systui_apt_bundle_paths() {
    printf '%s\n' /etc/ssl/certs/ca-certificates.crt \
        /etc/ca-certificates/extracted/tls-ca-bundle.pem
}

systui_apt_bundle_usable() { # <file>
    [ -r "$1" ] && [ -s "$1" ] || return 1
    grep -q -- '-----BEGIN CERTIFICATE-----' "$1" 2>/dev/null
}

# Does the tree carry its own (native) trusted bundle?
systui_apt_has_bundle() { # <target>
    local p
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        systui_apt_bundle_usable "$1$p" && return 0
    done <<EOF
$(systui_apt_bundle_paths)
EOF
    return 1
}

# Is ca-certificates really installed according to dpkg?
systui_apt_ca_installed() { # <target>
    local t="${1%/}"
    [ -r "$t/var/lib/dpkg/info/ca-certificates.list" ] && return 0
    [ -r "$t/var/lib/dpkg/status" ] || return 1
    awk '
        /^Package: ca-certificates$/ { keep = 1; next }
        keep && /^[^ \t]/ { keep = 0 }
        keep && /^Status:/ { if ($0 ~ /install ok installed/) ok = 1 }
        END { exit !ok }
    ' "$t/var/lib/dpkg/status" 2>/dev/null
}

# The trusted bundle on the HOST to borrow for these commands only. This is
# the host's own verified CA set: nothing fetched from the network, and never
# another rootfs tree (a tree's contents are not a trust anchor).
systui_apt_host_bundle() { # -> path, or 1
    local c
    for c in \
        /etc/ssl/certs/ca-certificates.crt \
        /etc/ca-certificates/extracted/tls-ca-bundle.pem \
        /etc/pki/tls/certs/ca-bundle.crt; do
        systui_apt_bundle_usable "$c" || continue
        printf '%s\n' "$c"
        return 0
    done
    return 1
}

# Create a dedicated temporary bundle inside the tree.
#   $1 target  $2 host bundle
# Prints the in-tree path (/tmp/systui-ca-XXXXXX.crt) and remembers it in
# SYSTUI_APT_TEMP_BUNDLES so release removes it even when the caller lost the
# path. Never writes into the tree's CA directories.
systui_apt_temp_bundle_create() { # <target> <host-bundle> -> in-tree path
    local t="${1%/}" src="$2" in
    [ -d "$t" ] || return 1
    systui_apt_bundle_usable "$src" || return 1
    mkdir -p "$t/tmp" 2>/dev/null || return 1
    # mktemp inside the tree: /tmp/systui-ca-XXXXXX.crt
    in=$(mktemp "$t/tmp/systui-ca-XXXXXX.crt" 2>/dev/null) || return 1
    if ! cp -L "$src" "$in" 2>/dev/null; then
        rm -f -- "$in" 2>/dev/null || true
        return 1
    fi
    chmod 0644 "$in" 2>/dev/null || true
    SYSTUI_APT_TEMP_BUNDLES="${SYSTUI_APT_TEMP_BUNDLES:-}${SYSTUI_APT_TEMP_BUNDLES:+$'\n'}$in"
    printf '%s\n' "$in"
}

# Remove one temporary bundle (safe when it is already gone).
systui_apt_temp_bundle_remove() { # <in-tree path>
    local in="${1:-}"
    [ -n "$in" ] || return 0
    rm -f -- "$in" 2>/dev/null || true
    if [ -n "${SYSTUI_APT_TEMP_BUNDLES:-}" ]; then
        SYSTUI_APT_TEMP_BUNDLES=$(printf '%s\n' "$SYSTUI_APT_TEMP_BUNDLES" | awk -v x="$in" '$0 != "" && $0 != x')
    fi
    return 0
}

# Remove every temporary bundle this process created for a tree.
systui_apt_temp_bundles_release() { # [target]
    local t="${1%/}" line rest=""
    [ -n "${SYSTUI_APT_TEMP_BUNDLES:-}" ] || return 0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        case "$line" in
            "$t"/*) rm -f -- "$line" 2>/dev/null || true ;;
            *) rest="${rest:+$rest$'\n'}$line" ;;
        esac
    done <<EOF
$SYSTUI_APT_TEMP_BUNDLES
EOF
    SYSTUI_APT_TEMP_BUNDLES="$rest"
    return 0
}

# Run a command inside a target. Prefers the builder's chroot entry point,
# falls back to a plain chroot so the module works in tests and reduced builds.
# stdout/stderr are NOT redirected here: callers capture them into their own
# log files so they can read apt's output back (apt exits 0 on failed indexes).
# `in_chroot` is the guarded builder entry point (078 wraps it with a timeout);
# rootfs_exec_raw and a plain chroot are the fallbacks for reduced builds.
systui_apt_in_chroot() { # <target> <command> [args...]
    local t="$1"; shift
    if declare -F in_chroot >/dev/null 2>&1; then
        in_chroot "$t" "$@"
    elif declare -F rootfs_exec_raw >/dev/null 2>&1; then
        rootfs_exec_raw "$t" "$@"
    else
        chroot "$t" "$@"
    fi
}

# Prepare APT trust for a tree. Returns 0 when the tree can verify HTTPS, 1
# when that could not be arranged (the caller must stop, not install from
# unverifiable or stale sources). Sets SYSTUI_APT_TEMP_BUNDLE (in-tree path)
# when a temporary CaInfo bundle remains in use, so the caller can release it.
#
#   $1 target  [$2 in-tree temporary bundle already created by the caller]
#
# Never disables verification. Never writes into /etc/ssl/certs.
rootfs_apt_prepare_trust() { # <target> [temp-bundle]
    local t="${1%/}" temp="${2:-}" host="" rc=0
    [ -d "$t" ] || return 1
    SYSTUI_APT_TEMP_BUNDLE=""
    # 1) Native bundle already in the tree: nothing to do.
    if systui_apt_has_bundle "$t"; then
        [ -n "$temp" ] && systui_apt_temp_bundle_remove "$temp"
        SYSTUI_APT_TEMP_BUNDLE=""
        return 0
    fi
    # 2) Install ca-certificates. With a temporary CaInfo bundle when the
    #    caller provided one (or the host has a trusted bundle to borrow).
    command -v apt-get >/dev/null 2>&1 || [ -x "$t/usr/bin/apt-get" ] || return 1
    local opts=""
    if [ -n "$temp" ] || [ -x "$t/usr/bin/apt-get" ]; then
        if [ -z "$temp" ]; then
            host=$(systui_apt_host_bundle 2>/dev/null) || host=""
            [ -n "$host" ] || return 1
            temp=$(systui_apt_temp_bundle_create "$t" "$host" 2>/dev/null) || temp=""
            [ -n "$temp" ] || return 1
        fi
        # The in-tree path as apt (inside the chroot) sees it.
        case "$temp" in
            "$t"/*) opts=" -o Acquire::https::CaInfo=${temp#"$t"}" ;;
        esac
    fi
    systui_apt_in_chroot "$t" /bin/sh -c \
        "export DEBIAN_FRONTEND=noninteractive; apt-get update$opts -o Dpkg::Use-Pty=0 -o APT::Update::Error-Mode=any && apt-get install -y --no-install-recommends$opts -o Dpkg::Use-Pty=0 -o APT::Update::Error-Mode=any ca-certificates" \
        >>"${LOGFILE:-/dev/null}" 2>&1 || rc=$?

    # 3) Strict: after the install the tree must carry a NATIVE bundle. A
    #    temporary bundle never counts as trust.
    if systui_apt_has_bundle "$t"; then
        systui_apt_temp_bundle_remove "$temp"
        SYSTUI_APT_TEMP_BUNDLE=""
        return 0
    fi
    if [ -n "$temp" ]; then
        # Keep it for the commands the caller runs next (CaInfo only), or drop
        # it when the caller does not use one. The caller releases it.
        SYSTUI_APT_TEMP_BUNDLE="${temp#"$t"}"
        systui_apt_warn "rootfs: ca-certificates did not install in $t (apt rc=${rc:-?}); HTTPS verification is not available in this tree"
    fi
    return 1
}

# Options string for apt commands that should use the current temporary
# bundle, e.g. `apt-get $(rootfs_apt_cainfo_opts)`. Empty when none is active.
rootfs_apt_cainfo_opts() {
    local in="${SYSTUI_APT_TEMP_BUNDLE:-}"
    [ -n "$in" ] && printf '%s' "-o Acquire::https::CaInfo=$in"
    return 0
}

# Drop a temporary bundle once the caller has finished with the tree.
rootfs_apt_release_trust() { # <target>
    local t="${1%/}"
    systui_apt_temp_bundles_release "$t"
    # The bundle is created in a subshell, so also remove it by its path.
    [ -z "${SYSTUI_APT_TEMP_BUNDLE:-}" ] || rm -f -- "$t$SYSTUI_APT_TEMP_BUNDLE"
    SYSTUI_APT_TEMP_BUNDLE=""
    return 0
}

# Is the tree able to verify an HTTPS repository right now?
rootfs_apt_trust_ready() { # <target>
    systui_apt_has_bundle "${1%/}"
}

# Strict refresh: apt exits 0 when some indexes fail ("W: Failed to fetch …
# Some index files failed to download. They have been ignored, or old ones
# used instead"), so the exit status alone is not a refresh. APT's own
# Error-Mode plus a read of the output makes a partial refresh fail.
# Uses the temporary CaInfo bundle when rootfs_apt_prepare_trust left one.
# Output is appended to $LOGFILE and printed on stdout.
rootfs_apt_update_strict() { # <target>
    local t="${1%/}" rc=0 opts=""
    [ -n "${SYSTUI_APT_TEMP_BUNDLE:-}" ] && opts=" -o Acquire::https::CaInfo=$SYSTUI_APT_TEMP_BUNDLE"
    # Run the refresh and capture its output, then read the output back: apt
    # exits 0 when indexes fail (stale lists "ignored, or old ones used
    # instead"), so the output is the real signal. The log lives inside the
    # target at the path apt output is expected in.
    mkdir -p "$t/tmp" 2>/dev/null || true
    rm -f "$t/tmp/systui-apt-update.log" 2>/dev/null || true
    systui_apt_in_chroot "$t" /bin/sh -c \
        "export DEBIAN_FRONTEND=noninteractive; apt-get update$opts -o APT::Update::Error-Mode=any -o Dpkg::Use-Pty=0" \
        >"$t/tmp/systui-apt-update.log" 2>&1 || rc=$?
    # Append to the build log and echo to the caller's own log/capture, too.
    cat "$t/tmp/systui-apt-update.log" >>"${LOGFILE:-/dev/null}" 2>/dev/null || true
    cat "$t/tmp/systui-apt-update.log" 2>/dev/null || true
    if [ "$rc" -ne 0 ] || grep -Eq '^(Err:|E: |W: Failed to fetch|W: Some index files failed)' "$t/tmp/systui-apt-update.log" 2>/dev/null; then
        rm -f -- "$t/tmp/systui-apt-update.log" 2>/dev/null
        return 1
    fi
    rm -f -- "$t/tmp/systui-apt-update.log" 2>/dev/null
    return 0
}

# Every repository URL the tree's APT configuration points at, deduplicated.
systui_apt_tree_mirrors() { # <target>
    local t="${1%/}" f
    for f in "$t/etc/apt/sources.list" "$t"/etc/apt/sources.list.d/*.list "$t"/etc/apt/sources.list.d/*.sources; do
        [ -r "$f" ] || continue
        case "$f" in
            *.sources)
                awk 'BEGIN{RS="";FS="\n"}{
                        for (i=1;i<=NF;i++) {
                            l=$i; sub(/^[ \t]+/,"",l)
                            if (tolower(l) ~ /^uris:/) {
                                sub(/^[^:]*:[ \t]*/,"",l)
                                n=split(l,p,/[ \t]+/)
                                for (j=1;j<=n;j++) if (p[j] ~ /^https?:\/\//) { print p[j]; break }
                            }
                        }
                    }' "$f" 2>/dev/null ;;
            *)
                awk '{ sub(/#.*/,""); if ($1 == "deb" || $1 == "deb-src") {
                        for (i=2;i<=NF;i++) if ($i ~ /^https?:\/\//) { print $i; break }
                    } }' "$f" 2>/dev/null ;;
        esac
    done | awk 'NF && !seen[$0]++'
}
