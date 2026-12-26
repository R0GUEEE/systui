#!/usr/bin/env bash
# shellcheck shell=bash
# Rootfs builder — authoritative per-distribution bootstrap implementations.
# Extracted from feature 003 so the build engine lives in src/rootfs/.
# Loaded by 003-rootfs.sh after its helpers are defined.
#
# Backends: debfamily (debootstrap/mmdebstrap/cdebootstrap/multistrap),
# Alpine (apk.static), Arch (pacstrap/arch-bootstrap/alarm-tarball),
# Fedora (dnf --installroot), openSUSE (zypper --root), Gentoo (stage3),
# Void (ROOTFS tarball), Bedrock (Debian base + hijack).

build_debfamily() { # distro release arch mirror target pkgs use_qemu backend
    local distro="$1" release="$2" arch="$3" mirror="$4" target="$5" pkgs="$6" use_qemu="$7"
    local backend="${8:-debootstrap}" wgetrc="" selected_mirror=""

    # Derive foreign/native mode from the actual host and target architectures.
    # Native Ubuntu builds must use plain debootstrap. QEMU is only introduced
    # for a genuinely foreign target architecture.
    if needs_qemu "$arch"; then
        use_qemu=1
    else
        use_qemu=0
    fi
    rootfs_backend_config_load "$target" "$distro" "$backend"
    rootfs_backend_require_ca_include
    case "$backend" in
        debootstrap|qemu-debootstrap)
            command -v "$backend" >/dev/null 2>&1 || {
                tui_msg "Missing tool" "$backend is required for the selected backend.\nInstall it with the host package manager and retry."
                return 1
            }
            # qemu-debootstrap delegates suite handling to debootstrap.
            command -v debootstrap >/dev/null 2>&1 || {
                tui_msg "Missing tool" "debootstrap is required for the selected backend.\nInstall debootstrap with the host package manager and retry."
                return 1
            }
            if ! rootfs_validate_debootstrap_suite "$release"; then
                tui_msg "Unsupported release" "The installed debootstrap does not support suite '$release'.\n\nUpdate debootstrap, select mmdebstrap, or choose a supported release."
                rootfs_set_build_stage "$target" unsupported-release
                return 1
            fi
            ;;
        mmdebstrap)
            command -v mmdebstrap >/dev/null 2>&1 || {
                tui_msg "Missing tool" "mmdebstrap is required for the selected backend.\nInstall mmdebstrap with the host package manager and retry."
                return 1
            }
            ;;
        cdebootstrap|multistrap)
            command -v "$backend" >/dev/null 2>&1 || {
                tui_msg "Missing tool" "$backend is required for the selected backend.\nInstall it with the host package manager and retry."
                return 1
            }
            ;;
        bdebstrap)
            command -v bdebstrap >/dev/null 2>&1 || {
                tui_msg "Missing tool" "bdebstrap is required for the selected backend.\nInstall it with the host package manager and retry."
                return 1
            }
            # bdebstrap is a front end for mmdebstrap and cannot work without it.
            command -v mmdebstrap >/dev/null 2>&1 || {
                tui_msg "Missing tool" "bdebstrap drives mmdebstrap, which is not installed.\nInstall mmdebstrap and retry."
                return 1
            }
            ;;
        *)
            tui_msg "Unsupported backend" "'$backend' cannot build a Debian-family rootfs."
            return 1
            ;;
    esac

    if [ "$distro" = ubuntu ]; then
        selected_mirror=$(rootfs_select_ubuntu_mirror "$mirror" "$arch" "$release" 2>/dev/null || true)
        if [ -z "$selected_mirror" ]; then
            tui_msg "Ubuntu mirror unreachable" "No Ubuntu mirror could be reached for $release/$arch.

Check that iSH-AOK has network access and DNS resolution, then retry. The builder tested the selected mirror plus Ubuntu's official fallback endpoints."
            return 1
        fi
        [ "$selected_mirror" = "$mirror" ] || log "rootfs: using reachable Ubuntu fallback mirror $selected_mirror"
        mirror="$selected_mirror"
    elif ! rootfs_probe_deb_mirror "$mirror" "$release"; then
        tui_msg "Repository unreachable" "The repository preflight failed for:\n$mirror/dists/$release/InRelease\n\nCheck the mirror, release name, DNS, and network connectivity."
        rootfs_set_build_stage "$target" mirror-preflight-failed
        return 1
    fi

    wgetrc=$(rootfs_ipv4_wgetrc 2>/dev/null || true)

    # Use the matching archive keyring when available. This is especially
    # important when building Ubuntu from a Debian/Devuan host.
    local keyring="" keyring_pkg=""
    case "$distro" in
        debian)
            keyring_pkg="debian-archive-keyring"
            [ -r /usr/share/keyrings/debian-archive-keyring.gpg ] && keyring=/usr/share/keyrings/debian-archive-keyring.gpg
            ;;
        devuan)
            keyring_pkg="devuan-keyring"
            for k in /usr/share/keyrings/devuan-archive-keyring.gpg /usr/share/keyrings/devuan-keyring.gpg; do
                [ -r "$k" ] && { keyring="$k"; break; }
            done
            ;;
        ubuntu)
            keyring_pkg="ubuntu-keyring"
            [ -r /usr/share/keyrings/ubuntu-archive-keyring.gpg ] && keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg
            ;;
        kali)
            keyring_pkg="kali-archive-keyring"
            [ -r /usr/share/keyrings/kali-archive-keyring.gpg ] && keyring=/usr/share/keyrings/kali-archive-keyring.gpg
            ;;
    esac

    if [ "$ROOTFS_BACKEND_KEYRING_MODE" = custom ]; then
        [ -r "$ROOTFS_BACKEND_KEYRING_PATH" ] || {
            tui_msg "Keyring unavailable" "The configured keyring is not readable:\n$ROOTFS_BACKEND_KEYRING_PATH"
            return 1
        }
        keyring="$ROOTFS_BACKEND_KEYRING_PATH"
    fi

    if [ -z "$keyring" ] && [ -n "$keyring_pkg" ] && command -v apt-get >/dev/null 2>&1; then
        log "rootfs: attempting to install missing keyring package $keyring_pkg"
        DEBIAN_FRONTEND=noninteractive apt-get update >>"$LOGFILE" 2>&1 || true
        DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "$keyring_pkg" >>"$LOGFILE" 2>&1 || true
        case "$distro" in
            debian) [ -r /usr/share/keyrings/debian-archive-keyring.gpg ] && keyring=/usr/share/keyrings/debian-archive-keyring.gpg ;;
            devuan)
                for k in /usr/share/keyrings/devuan-archive-keyring.gpg /usr/share/keyrings/devuan-keyring.gpg; do
                    [ -r "$k" ] && { keyring="$k"; break; }
                done ;;
            ubuntu) [ -r /usr/share/keyrings/ubuntu-archive-keyring.gpg ] && keyring=/usr/share/keyrings/ubuntu-archive-keyring.gpg ;;
            kali) [ -r /usr/share/keyrings/kali-archive-keyring.gpg ] && keyring=/usr/share/keyrings/kali-archive-keyring.gpg ;;
        esac
    fi

    if [ "$distro" = ubuntu ] && [ -z "$keyring" ]; then
        keyring=$(rootfs_fetch_ubuntu_keyring 2>/dev/null || true)
    fi
    if [ "$distro" = ubuntu ] && [ -z "$keyring" ] \
        && ! { [ "$backend" = cdebootstrap ] && [ "$ROOTFS_CDEBOOTSTRAP_ALLOW_UNAUTH" = yes ]; } \
        && ! { [ "$backend" = multistrap ] && [ -n "$ROOTFS_MULTISTRAP_CONFIG" ]; }; then
        tui_msg "Ubuntu keyring missing" \
"Ubuntu rootfs verification requires ubuntu-archive-keyring.gpg.

Install ubuntu-keyring on the host or use System Configuration > Packages > Repos > Keys, then retry."
        return 1
    fi

    local opts=(--arch="$arch") csv_include="${ROOTFS_BACKEND_INCLUDE// /,}" csv_exclude="${ROOTFS_BACKEND_EXCLUDE// /,}"
    [ "$ROOTFS_BACKEND_VARIANT" = default ] || opts+=(--variant="$ROOTFS_BACKEND_VARIANT")
    [ -n "$ROOTFS_BACKEND_COMPONENTS" ] && opts+=(--components="$ROOTFS_BACKEND_COMPONENTS")
    [ -n "$csv_include" ] && opts+=(--include="$csv_include")
    [ -n "$csv_exclude" ] && opts+=(--exclude="$csv_exclude")
    case "$ROOTFS_BACKEND_MERGED" in yes) opts+=(--merged-usr);; no) opts+=(--no-merged-usr);; esac
    [ "$ROOTFS_BACKEND_VERBOSE" = yes ] && opts+=(--verbose)
    [ -n "$keyring" ] && opts+=(--keyring="$keyring")

    # Additional packages are intentionally not passed through --include.
    # A missing optional package or failing maintainer script must not destroy
    # an otherwise valid base rootfs. Extras are installed after bootstrap.
    if [ "$backend" = bdebstrap ]; then
        # bdebstrap takes the same shape of options as mmdebstrap but writes a
        # reproducible config alongside the tree, which is the reason to pick
        # it over calling mmdebstrap directly.
        local bdopts=(--name systui --target "$target" --mode "$ROOTFS_MMDEBSTRAP_MODE" \
                      --format directory --variant "$ROOTFS_BACKEND_VARIANT" \
                      --architectures "$arch" --suite "$release" --mirrors "$mirror")
        [ -n "$ROOTFS_BACKEND_COMPONENTS" ] && bdopts+=(--components "${ROOTFS_BACKEND_COMPONENTS//,/ }")
        [ -n "$keyring" ] && bdopts+=(--keyring "$keyring")
        local bd_pkg
        for bd_pkg in $ROOTFS_BACKEND_INCLUDE; do bdopts+=(--packages "$bd_pkg"); done
        [ "$ROOTFS_BACKEND_VERBOSE" = yes ] && bdopts+=(--verbose)
        rootfs_set_build_stage "$target" bootstrap
        run_cmd "bdebstrap $distro/$release ($arch)" \
            env DEBIAN_FRONTEND=noninteractive bdebstrap "${bdopts[@]}" \
            || { rm -f "$wgetrc"; return 1; }
        rootfs_set_build_stage "$target" bootstrap-complete
    elif [ "$backend" = mmdebstrap ]; then
        local mmopts=(--mode="$ROOTFS_MMDEBSTRAP_MODE" --format=directory --variant="$ROOTFS_BACKEND_VARIANT" --architectures="$arch" --skip=check/empty)
        [ -n "$ROOTFS_BACKEND_COMPONENTS" ] && mmopts+=(--components="$ROOTFS_BACKEND_COMPONENTS")
        [ -n "$keyring" ] && mmopts+=(--keyring="$keyring")
        local mm_include="$ROOTFS_BACKEND_INCLUDE" p
        for p in $ROOTFS_BACKEND_EXCLUDE; do mm_include+=" ${p}-"; done
        [ -n "${mm_include//[[:space:]]/}" ] && mmopts+=(--include="${mm_include# }")
        if [ "$ROOTFS_MMDEBSTRAP_PRUNE" = yes ]; then
            mmopts+=(
                --dpkgopt='path-exclude=/usr/share/man/*'
                --dpkgopt='path-exclude=/usr/share/locale/*'
                --dpkgopt='path-include=/usr/share/locale/locale.alias'
                --dpkgopt='path-exclude=/usr/share/doc/*'
                --dpkgopt='path-include=/usr/share/doc/*/copyright'
            )
        fi
        [ "$ROOTFS_BACKEND_VERBOSE" = yes ] && mmopts+=(--verbose)
        rootfs_set_build_stage "$target" bootstrap
        run_cmd "mmdebstrap $distro/$release ($arch)" \
            env DEBIAN_FRONTEND=noninteractive \
            mmdebstrap "${mmopts[@]}" "$release" "$target" "$mirror" || { rm -f "$wgetrc"; return 1; }
        rootfs_set_build_stage "$target" bootstrap-complete
    elif [ "$backend" = qemu-debootstrap ]; then
        rootfs_set_build_stage "$target" bootstrap
        run_cmd "qemu-debootstrap $distro/$release ($arch)" \
            env ${wgetrc:+WGETRC="$wgetrc"} DEBOOTSTRAP_DOWNLOAD_RETRIES=3 \
            qemu-debootstrap "${opts[@]}" "$release" "$target" "$mirror" || { rm -f "$wgetrc"; return 1; }
        rootfs_set_build_stage "$target" bootstrap-complete
    elif [ "$backend" = cdebootstrap ]; then
        local cdopts=(--arch="$arch" --flavour="$ROOTFS_BACKEND_VARIANT")
        [ -n "$csv_include" ] && cdopts+=(--include="$csv_include")
        [ -n "$csv_exclude" ] && cdopts+=(--exclude="$csv_exclude")
        [ -n "$keyring" ] && cdopts+=(--keyring="$keyring")
        [ -n "$ROOTFS_CDEBOOTSTRAP_CONFIGDIR" ] && cdopts+=(--configdir="$ROOTFS_CDEBOOTSTRAP_CONFIGDIR")
        [ "$ROOTFS_CDEBOOTSTRAP_ALLOW_UNAUTH" = yes ] && cdopts+=(--allow-unauthenticated)
        [ "$ROOTFS_BACKEND_VERBOSE" = yes ] && cdopts+=(--verbose)
        [ "$use_qemu" = 1 ] && cdopts+=(--foreign)
        rootfs_set_build_stage "$target" bootstrap
        run_cmd "cdebootstrap $distro/$release ($arch)" \
            cdebootstrap "${cdopts[@]}" "$release" "$target" "$mirror" || { rm -f "$wgetrc"; return 1; }
        if [ "$use_qemu" = 1 ]; then setup_qemu_chroot "$target" "$arch" || { rm -f "$wgetrc"; return 1; }; fi
        rootfs_chroot_exec "$target" "Configure cdebootstrap packages" \
            'export DEBIAN_FRONTEND=noninteractive; dpkg --configure -a' || { rm -f "$wgetrc"; return 1; }
        rootfs_set_build_stage "$target" bootstrap-complete
    elif [ "$backend" = multistrap ]; then
        local msconf="" mspkg="$ROOTFS_MULTISTRAP_KEYRING_PACKAGE"
        if [ -n "$ROOTFS_MULTISTRAP_CONFIG" ]; then
            msconf="$ROOTFS_MULTISTRAP_CONFIG"
        else
            msconf=$(mktemp "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-multistrap.XXXXXX.conf") || return 1
            [ -n "$mspkg" ] || mspkg="$keyring_pkg"
            rootfs_multistrap_config_write "$msconf" "$arch" "$target" "$mirror" "$release" \
                "$ROOTFS_BACKEND_COMPONENTS" "$ROOTFS_BACKEND_INCLUDE" "$mspkg"
        fi
        rootfs_set_build_stage "$target" bootstrap
        run_cmd "multistrap $distro/$release ($arch)" multistrap -a "$arch" -d "$target" -f "$msconf" || {
            [ "$msconf" = "$ROOTFS_MULTISTRAP_CONFIG" ] || rm -f "$msconf"
            rm -f "$wgetrc"
            return 1
        }
        [ "$msconf" = "$ROOTFS_MULTISTRAP_CONFIG" ] || rm -f "$msconf"
        if [ "$use_qemu" = 1 ]; then setup_qemu_chroot "$target" "$arch" || { rm -f "$wgetrc"; return 1; }; fi
        rootfs_chroot_exec "$target" "Configure multistrap packages" \
            'export DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true LC_ALL=C LANGUAGE=C LANG=C; dpkg --configure -a' || { rm -f "$wgetrc"; return 1; }
        rootfs_set_build_stage "$target" bootstrap-complete
    elif [ "$use_qemu" = 1 ]; then
        opts+=(--foreign)
        rootfs_set_build_stage "$target" bootstrap-first-stage
        run_cmd "debootstrap --foreign $distro/$release ($arch)" \
            env ${wgetrc:+WGETRC="$wgetrc"} DEBOOTSTRAP_DOWNLOAD_RETRIES=3 \
            debootstrap "${opts[@]}" "$release" "$target" "$mirror" || { rm -f "$wgetrc"; return 1; }

        rootfs_set_build_stage "$target" bootstrap-second-stage
        if run_cmd "debootstrap second stage ($arch)" rootfs_run_second_stage "$target" "$arch" 1; then
            rootfs_set_build_stage "$target" bootstrap-complete
        else
            rootfs_set_build_stage "$target" bootstrap-second-stage-failed
            rm -f "$wgetrc"
            return 1
        fi
    else
        rootfs_set_build_stage "$target" bootstrap
        run_cmd "debootstrap $distro/$release" \
            env ${wgetrc:+WGETRC="$wgetrc"} DEBOOTSTRAP_DOWNLOAD_RETRIES=3 \
            debootstrap "${opts[@]}" "$release" "$target" "$mirror" || { rm -f "$wgetrc"; return 1; }
        rootfs_set_build_stage "$target" bootstrap-complete
    fi
    rm -f -- "$wgetrc"
    rootfs_deb_finish "$target" "$distro" "$release" "$arch" "$mirror" "$pkgs"

}


# alpine-chroot-install is upstream's own installer: it fetches apk.static,
# initialises the database and wires up the virtual filesystems in one step.
# It only ever produces a NATIVE chroot, so a foreign target must stay on the
# apk.static path where --arch does the cross work.
build_alpine_chroot_install() { # release arch mirror target pkgs
    local release="$1" arch="$2" mirror="$3" target="$4" pkgs="$5"
    local mapped; mapped=$(map_packages alpine $pkgs)
    command -v alpine-chroot-install >/dev/null 2>&1 || {
        tui_msg "Missing tool" "alpine-chroot-install is not installed.\n\nGet it from github.com/alpinelinux/alpine-chroot-install, or choose the apk.static backend."
        return 1
    }
    local host_alpine_arch=""
    case "$(uname -m)" in
        x86_64|amd64)  host_alpine_arch=x86_64 ;;
        aarch64|arm64) host_alpine_arch=aarch64 ;;
        armv7l|armhf)  host_alpine_arch=armv7 ;;
        i686|i386|x86) host_alpine_arch=x86 ;;
        riscv64)       host_alpine_arch=riscv64 ;;
    esac
    if [ -n "$host_alpine_arch" ] && [ "$arch" != "$host_alpine_arch" ]; then
        tui_msg "Native only" \
"alpine-chroot-install builds a chroot for the HOST architecture
($host_alpine_arch); $arch was requested.

Use the apk.static backend for cross-architecture Alpine roots."
        return 1
    fi
    local aci=(-d "$target" -m "$mirror")
    # The installer takes a branch such as v3.20 or edge.
    [ -n "$release" ] && aci+=(-b "$release")
    [ -n "${mapped// }" ] && aci+=(-p "$mapped")
    # Seed the keyring ahead of time so the installer's first apk run can
    # verify the repository signature (same chicken-and-egg as build_alpine).
    rootfs_seed_alpine_keys "$target" "$mirror" "$release" "$(rootfs_apk_arch "$arch")" >/dev/null 2>&1 || true
    rootfs_set_build_stage "$target" bootstrap
    run_cmd "alpine-chroot-install ($release/$arch)" alpine-chroot-install "${aci[@]}" || return 1
    rootfs_set_build_stage "$target" bootstrap-complete
    # The installer leaves its own enter/destroy helpers and live mounts behind.
    # systui manages mounts itself, so detach them rather than shipping a tree
    # with the host's /proc and /dev bound into it.
    rootfs_wb_detach_all "$target" >/dev/null 2>&1 || true
    return 0
}

# ---------------------------------------------------------------------------
# Map any recognised architecture spelling onto the Alpine repositories'
# architecture basename (the directory under <mirror>/<release>/main/).
rootfs_apk_arch() { # <debarch|alpine-arch> -> alpine repos basename
    case "$1" in
        amd64|x86_64|x86-64)   echo x86_64 ;;
        arm64|aarch64|armv8)   echo aarch64 ;;
        armhf|armv7|armv7l|armv6l|armv7hl) echo armv7 ;;
        i386|x86|i686|i586)    echo x86 ;;
        riscv64|rv64gc)        echo riscv64 ;;
        *) echo "$1" ;;
    esac
}

rootfs_key_file_valid() { # <path> -> 0 when it is a PEM public key
    local f="$1"
    [ -s "$f" ] || return 1
    # Reject an HTML error page served for a missing key filename.
    if head -c 64 "$f" 2>/dev/null | grep -qi '<!doctype\|<html'; then return 1; fi
    grep -q -- '-----BEGIN PUBLIC KEY-----' "$f" 2>/dev/null
}

rootfs_keys_install() { # <source-file> <key-directory> -> 0 when installed
    local src="$1" dir="$2" name
    [ -s "$src" ] || return 1
    mkdir -p "$dir" || return 1
    rootfs_key_file_valid "$src" || return 1
    name=$(basename -- "$src")
    case "$name" in *.pub) ;; *) name="$name.pub" ;; esac
    install -m 644 "$src" "$dir/$name" 2>/dev/null || cp -f "$src" "$dir/$name" || return 1
    return 0
}

# Does the repository index publish a digest for this package file?
# APKINDEX (and its APKINDEX.tar.gz) records `C:` checksums per package, but the
# directory listing used here is plain HTML; a 64-hex token adjacent to the
# filename is the only reliable signal, and its absence just means "no digest
# advertised", not "reject".
rootfs_alpine_index_digest() { # <index-text> <filename> -> sha256 hex or empty
    local text="$1" name="$2" line rest hex
    [ -n "$text" ] && [ -n "$name" ] || return 1
    while IFS= read -r line; do
        case "$line" in *"$name"*) ;; *) continue ;; esac
        rest="$line"
        while [ -n "$rest" ]; do
            hex="${rest%%[^0-9a-fA-F]*}"
            hex="${hex#}"
            rest="${rest#*[0-9a-fA-F]}"
            case "${#hex}" in 64) printf '%s\n' "$hex"; return 0 ;; esac
            [ -n "$rest" ] || break
        done
    done <<EOF
$text
EOF
    return 1
}

# Seed <target>/etc/apk/keys with the release's signing keys.
#   1. host keyring (iSH/AOK ship one) — copied, then verified as PEM
#   2. the mirror's alpine-keys package — digest-checked against the index
#   3. individual key files from alpinelinux.org — verified as PEM
rootfs_seed_alpine_keys() { # <target> <mirror> <release> <apkarch>
    local target="$1" mirror="${2%/}" release="$3" apkarch="$4"
    local seeded=0 keydir="$target/etc/apk/keys" work idx digest k
    mkdir -p "$keydir" || return 1

    # 1) Fast path: the host already carries an Alpine keyring (iSH/AOK). Reuse.
    if [ -d /etc/apk/keys ]; then
        for k in /etc/apk/keys/*.pub; do
            [ -f "$k" ] || continue
            rootfs_keys_install "$k" "$keydir" && seeded=1
        done
    fi

    # 2) Robust path: pull the keys out of the mirror's own `alpine-keys`
    #    package. Works on any host (Kali included) with just curl/wget + tar.
    if [ "$seeded" = 0 ]; then
        work=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-apkkeys.XXXXXX") || return 1
        idx=""
        digest=""
        systui_dl_fetch_text_any "$mirror/$release/main/$apkarch/" > "$work/index.html" 2>>"$LOGFILE" || true
        idx=$(systui_dl_pick_latest 'alpine-keys-[0-9][^"<>]*\.apk' "$(cat "$work/index.html" 2>/dev/null)" 2>/dev/null || true)
        if [ -n "$idx" ]; then
            rootfs_fetch_file "$mirror/$release/main/$apkarch/$idx" "$work/alpine-keys.apk" 2>>"$LOGFILE"
            digest=$(rootfs_alpine_index_digest "$(cat "$work/index.html" 2>/dev/null)" "$idx" 2>/dev/null || true)
            if [ -n "$digest" ]; then
                if ! rootfs_verify_file "$work/alpine-keys.apk" \
                        "$(printf 'SHA256 (%s) = %s\n' "$idx" "$digest")" >/dev/null 2>&1; then
                    warn "The alpine-keys package from $mirror failed its published SHA256 check — refusing to trust it."
                    rm -rf "$work"
                    return 1
                fi
            fi
            if rootfs_verify_archive "$work/alpine-keys.apk" 2>>"$LOGFILE"; then
                tar -xzf "$work/alpine-keys.apk" -C "$work" 2>>"$LOGFILE" || true
                for k in "$work"/etc/apk/keys/*.pub "$work"/usr/share/apk/keys/*/*.pub; do
                    [ -f "$k" ] || continue
                    rootfs_keys_install "$k" "$keydir" && seeded=1
                done
            fi
        fi
        rm -rf "$work"
    fi

    # 3) Last resort: fetch known individual key files (the directory listing
    #    is 403 but the files themselves are served). Covers edge/later
    #    releases whose alpine-keys hash differs from the one we mis-pick.
    if [ "$seeded" = 0 ]; then
        work=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-apkkeys.XXXXXX") || return 1
        for k in alpine-devel@lists.alpinelinux.org-616ae350.rsa.pub \
                 alpine-devel@lists.alpinelinux.org-6165ee59.rsa.pub \
                 alpine-devel@lists.alpinelinux.org-4a6a0840.rsa.pub \
                 alpine-devel@lists.alpinelinux.org-58199dcc.rsa.pub; do
            rootfs_fetch_file "https://alpinelinux.org/keys/$k" "$work/$k" 2>>"$LOGFILE" || continue
            rootfs_key_file_valid "$work/$k" || continue
            rootfs_keys_install "$work/$k" "$keydir" && seeded=1
        done
        rm -rf "$work"
    fi

    if [ "$seeded" = 0 ]; then
        warn "Could not seed Alpine signing keys into $keydir — the bootstrap may fail signature verification."
        return 1
    fi
    log "rootfs: seeded Alpine signing keys into $keydir"
    return 0
}

# The apk.static backend: fetch apk-tools-static from the mirror, verify it,
# seed the signing keys and let apk build the root with --initdb.
build_alpine() { # release arch mirror target pkgs
    local release="$1" arch="$2" mirror="$3" target="$4" pkgs="$5"
    local mapped; mapped=$(map_packages alpine $pkgs)
    local workdir; workdir=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-apk.XXXXXX") || return 1
    # apk.static must match the HOST arch; --arch selects the TARGET arch.
    # Use the Alpine repository's architecture names for common hosts and fail
    # loudly for anything unknown — silently falling back to the target arch
    # produces a binary that cannot execute on this host.
    local host_apk_arch
    case "$(uname -m)" in
        x86_64|amd64)        host_apk_arch="x86_64" ;;
        aarch64|arm64)       host_apk_arch="aarch64" ;;
        armv7l|armv6l|armhf) host_apk_arch="armv7" ;;
        i686|i586|i386|x86)  host_apk_arch="x86" ;;
        ppc64le|ppc64)       host_apk_arch="ppc64le" ;;
        s390x)               host_apk_arch="s390x" ;;
        riscv64)             host_apk_arch="riscv64" ;;
        *)
            warn "Unknown host architecture '$(uname -m)' — cannot select an apk.static that matches the host."
            rm -rf "$workdir"; return 1
            ;;
    esac
    local apkdir="$mirror/$release/main/$host_apk_arch"

    log "Fetching apk.static index from $apkdir"
    local tools_apk
    systui_dl_fetch_text_any "$apkdir/" > "$workdir/index.html" 2>>"$LOGFILE" || true
    tools_apk=$(systui_dl_pick_latest 'apk-tools-static-[0-9][^"<>]*\.apk' "$(cat "$workdir/index.html" 2>/dev/null)" 2>/dev/null || true)
    if [ -z "$tools_apk" ]; then
        warn "Could not locate apk-tools-static at $apkdir"
        rm -rf "$workdir"; return 1
    fi
    rootfs_fetch_file "$apkdir/$tools_apk" "$workdir/apk-tools.apk" || { rm -rf "$workdir"; return 1; }
    # The binary is executed, so refuse a corrupt download before unpacking it.
    rootfs_verify_archive "$workdir/apk-tools.apk" 2>>"$LOGFILE" || {
        warn "apk-tools-static from $apkdir failed its archive integrity check"
        rm -rf "$workdir"; return 1
    }
    tar -xzf "$workdir/apk-tools.apk" -C "$workdir" 2>>"$LOGFILE" || { warn "Failed to extract apk-tools-static package"; rm -rf "$workdir"; return 1; }
    [ -x "$workdir/sbin/apk.static" ] || { warn "apk.static missing after extraction"; rm -rf "$workdir"; return 1; }

    # The fresh --initdb DB has no trusted keys, so a signing-verified
    # bootstrap would immediately fail with "untrusted signature / no such
    # package". Seed the keyring before the very first apk run.
    if ! rootfs_seed_alpine_keys "$target" "$mirror" "$release" "$(rootfs_apk_arch "$arch")"; then
        rm -rf "$workdir"; return 1
    fi

    run_cmd "apk.static bootstrap (alpine $release/$arch)" \
        "$workdir/sbin/apk.static" \
            -X "$mirror/$release/main" --arch "$(rootfs_apk_arch "$arch")" \
            --root "$target" --initdb add alpine-base $mapped \
        || { warn "apk.static bootstrap failed"; rm -rf "$workdir"; return 1; }
    printf '%s/%s/main\n%s/%s/community\n' "$mirror" "$release" "$mirror" "$release" \
        > "$target/etc/apk/repositories"
    rm -rf "$workdir"
    return 0
}

build_arch() { # mirror target pkgs backend [arch]
    local mirror="$1" target="$2" pkgs="$3" backend="${4:-auto}" arch="${5:-}"
    local mapped; mapped=$(map_packages arch $pkgs)
    [ "$backend" = auto ] && backend=$(rootfs_resolve_backend arch auto "$arch")
    if [ "$backend" = pacstrap ]; then
        command -v pacstrap >/dev/null 2>&1 || { tui_msg "Missing tool" "pacstrap is not installed."; return 1; }
        run_cmd "pacstrap (Arch)" pacstrap -c "$target" base $mapped
    elif [ "$backend" = arch-bootstrap ]; then
        rootfs_backend_available arch-bootstrap || { tui_msg "Missing tools" "The Arch bootstrap tarball backend requires tar, zstd, and curl or wget."; return 1; }
        # Arch publishes the bootstrap by mirror, and its file name follows the
        # architecture. Discover it from the mirror's index instead of assuming
        # the x86_64 name: an aarch64/riscv64 mock rootfs (or any mirror that
        # renames the file) has no "archlinux-bootstrap-x86_64.tar.zst".
        local tarball workdir listing zstd_ok=""
        workdir=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-arch.XXXXXX") || return 1
        systui_dl_fetch_text_any "${mirror%/}/iso/latest/" > "$workdir/index.html" 2>>"$LOGFILE" || true
        listing=$(cat "$workdir/index.html" 2>/dev/null || true)
        tarball=$(systui_dl_pick_latest 'archlinux-bootstrap(-[a-z0-9_]+)?\.tar\.[a-z0-9]+' "$listing" 2>/dev/null || true)
        if [ -z "$tarball" ]; then
            # No index (mirrors often disable listing): fall back to the
            # canonical name for the requested architecture.
            case "$(printf '%s' "$arch" | tr 'A-Z' 'a-z')" in
                amd64|x86_64|'') tarball="archlinux-bootstrap-x86_64.tar.zst" ;;
                arm64|aarch64)   tarball="archlinux-bootstrap-aarch64.tar.zst" ;;
                riscv64)         tarball="archlinux-bootstrap-riscv64.tar.zst" ;;
                *)
                    tui_msg "Unsupported architecture" "Arch Linux publishes no bootstrap tarball for '$arch'.\nUse the Arch Linux ARM or RISC-V backend for this architecture."
                    rm -rf "$workdir"; return 1 ;;
            esac
        fi
        run_cmd "Downloading Arch bootstrap tarball ($tarball)" \
            rootfs_fetch_file "${mirror%/}/iso/latest/$tarball" "$workdir/$tarball" || { rm -rf "$workdir"; return 1; }
    rootfs_require_checksum "$workdir/$tarball" "${mirror%/}/iso/latest/$tarball" || { rm -rf "$workdir"; return 1; }
        rootfs_verify_archive "$workdir/$tarball" 2>>"$LOGFILE" || {
            warn "The Arch bootstrap tarball failed its integrity check — refusing to extract it."
            rm -rf "$workdir"; return 1
        }
        # `tar -xf` picks the decompressor from the COMPRESSED file's magic, so
        # a mirror that switched to .tar.xz or plain .tar keeps working.
        if ! command -v zstd >/dev/null 2>&1; then
            case "$tarball" in *.zst|*.tzst)
                tui_msg "Missing tools" "The Arch bootstrap tarball is zstd-compressed; install zstd and retry."; rm -rf "$workdir"; return 1 ;;
            esac
        fi
        zstd_ok=$tarball
        run_cmd "Extracting bootstrap tarball" \
            tar -C "$target" --strip-components=1 --numeric-owner \
                -xf "$workdir/$zstd_ok" || { rm -rf "$workdir"; return 1; }
        rm -rf "$workdir"
        # Must not be the last statement: a false test would become this
        # function's exit status and report a successful build as a failure.
        [ -n "${mapped// }" ] && warn "Install these inside the chroot: pacman -S $mapped"
        return 0
    elif [ "$backend" = alarm-tarball ]; then
        # Arch Linux ARM publishes a complete rebootstrapping rootfs per arch.
        # $mirror here is expected to be the mirror.archlinuxarm.org root (or a
        # mirror that carries the same /os/ tree).
        rootfs_backend_available alarm-tarball || { tui_msg "Missing tools" "The Arch Linux ARM backend requires tar, gzip, and curl or wget."; return 1; }
        local alarm_arch tarball workdir listing
        case "${arch:=$(host_debarch)}" in
            arm64|aarch64)         alarm_arch=aarch64 ;;
            armhf|armv7|armv7l)    alarm_arch=armv7 ;;
            *) tui_msg "Unsupported architecture" "Arch Linux ARM provides aarch64 and armv7 rootfs tarballs; $arch was requested."; return 1 ;;
        esac
        workdir=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-alarm.XXXXXX") || return 1
        # The 'latest' tarball is republished with a dated name on some
        # mirrors. Prefer the architecture match the mirror actually serves.
        systui_dl_fetch_text_any "${mirror%/}/os/" > "$workdir/index.html" 2>>"$LOGFILE" || true
        listing=$(cat "$workdir/index.html" 2>/dev/null || true)
        tarball=$(systui_dl_pick_latest "ArchLinuxARM-${alarm_arch}-[^\"]*\.tar\.[a-z0-9]+" "$listing" 2>/dev/null || true)
        [ -n "$tarball" ] || tarball="ArchLinuxARM-${alarm_arch}-latest.tar.gz"
        run_cmd "Downloading Arch Linux ARM tarball ($alarm_arch)" \
            rootfs_fetch_file "${mirror%/}/os/$tarball" "$workdir/$tarball" || { rm -rf "$workdir"; return 1; }
        rootfs_verify_archive "$workdir/$tarball" 2>>"$LOGFILE" || {
            warn "The Arch Linux ARM rootfs tarball failed its integrity check — refusing to extract it."
            rm -rf "$workdir"; return 1
        }
        run_cmd "Extracting Arch Linux ARM rootfs" \
            tar -C "$target" --numeric-owner -xpf "$workdir/$tarball" || { rm -rf "$workdir"; return 1; }
        rm -rf "$workdir"
        [ -n "${mapped// }" ] && warn "Install these inside the chroot: pacman -S $mapped"
        return 0
    elif [ "$backend" = archriscv-tarball ]; then
        # The archriscv port (archriscv.felixc.at) publishes a complete
        # rootfs image per release; $mirror is the site root (or a mirror).
        # The image ships pacman already configured for the archriscv
        # binary repositories ([core]/[extra]/[unsupported]).
        rootfs_backend_available archriscv-tarball || { tui_msg "Missing tools" "The Arch Linux RISC-V backend requires tar, zstd, and curl or wget."; return 1; }
        local tarball workdir listing
        workdir=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-archriscv.XXXXXX") || return 1
        systui_dl_fetch_text_any "${mirror%/}/images/" > "$workdir/index.html" 2>>"$LOGFILE" || true
        listing=$(cat "$workdir/index.html" 2>/dev/null || true)
        tarball=$(systui_dl_pick_latest 'archriscv[^"<>]*\.tar\.[a-z0-9]+' "$listing" 2>/dev/null || true)
        [ -n "$tarball" ] || tarball="archriscv-latest.tar.zst"
        run_cmd "Downloading Arch Linux RISC-V rootfs ($tarball)" \
            rootfs_fetch_file "${mirror%/}/images/$tarball" "$workdir/$tarball" || { rm -rf "$workdir"; return 1; }
        rootfs_verify_archive "$workdir/$tarball" 2>>"$LOGFILE" || {
            warn "The Arch Linux RISC-V rootfs tarball failed its integrity check — refusing to extract it."
            rm -rf "$workdir"; return 1
        }
        run_cmd "Extracting Arch Linux RISC-V rootfs" \
            tar -C "$target" --numeric-owner -I zstd -xf "$workdir/$tarball" 2>/dev/null \
            || tar -C "$target" --numeric-owner -xf "$workdir/$tarball" \
            || { rm -rf "$workdir"; return 1; }
        rm -rf "$workdir"
        [ -n "${mapped// }" ] && warn "Install these inside the chroot: pacman -S $mapped"
        return 0
    else
        tui_msg "Unsupported backend" "'$backend' cannot build an Arch rootfs."
        return 1
    fi
}

build_fedora() { # release arch mirror target pkgs
    local release="$1" arch="$2" mirror="$3" target="$4" pkgs="$5"
    local native_arch
    native_arch=$(rootfs_arch_gate fedora "$release" "$arch") || return 1
    [ -n "$native_arch" ] || native_arch="$arch"
    if ! command -v dnf >/dev/null; then
        tui_msg "Missing tool" \
"Fedora bootstrapping needs 'dnf' on the host.
Debian/Ubuntu: apt install dnf    Arch: pacman -S dnf
Then retry."
        return 1
    fi
    local mapped; mapped=$(map_packages fedora $pkgs)
    local repo="$mirror/releases/$release/Everything/$native_arch/os/"
    # --repofrompath makes this work on non-Fedora hosts (no fedora repo files).
    # --forcearch pins the payload to the requested architecture: without it
    # dnf silently resolves the host's arch when --releasever is the only
    # input, and a host-arch tree was reported as a successful foreign build.
    local rc=0
    run_cmd "dnf --installroot (fedora $release/$native_arch)" \
        dnf -y --installroot="$target" --releasever="$release" \
            --forcearch="$native_arch" \
            --repofrompath="systui-fedora,$repo" \
            --disablerepo='*' --enablerepo=systui-fedora \
            --setopt=install_weak_deps=False \
            install fedora-release dnf bash $mapped || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    rootfs_arch_confirm "$target" fedora "$arch" || {
        warn "The dnf installroot does not contain $arch packages — inspect $target before using it."
        return 1
    }
    return 0
}


# rinse bootstraps an RPM distribution from a Debian/Ubuntu host, covering the
# case dnf --installroot cannot: a host with no dnf/zypper at all.
build_rinse() { # distro release debarch target pkgs
    local distro="$1" release="$2" arch="$3" target="$4" pkgs="$5"
    command -v rinse >/dev/null 2>&1 || {
        tui_msg "Missing tool" "rinse is not installed.\nInstall it with the host package manager and retry."
        return 1
    }
    local rinse_arch dist
    case "$arch" in
        amd64) rinse_arch=amd64 ;;
        i386)  rinse_arch=i386 ;;
        *)
            tui_msg "Unsupported architecture" \
"rinse only bootstraps i386 and amd64 targets; $arch was requested.

Use the native dnf or zypper backend on a matching host."
            return 1 ;;
    esac
    # rinse identifies distributions by name-version, listed in
    # /etc/rinse/rinse.conf on the host.
    case "$distro" in
        fedora)              dist="fedora-core-$release" ;;
        opensuse|tumbleweed) dist="opensuse-$release" ;;
        *) tui_msg "Unsupported distribution" "rinse cannot bootstrap $distro."; return 1 ;;
    esac
    if ! rinse --list-distributions 2>/dev/null | awk "{print \$1}" | grep -qx -- "$dist"; then
        tui_msg "Unknown rinse distribution" \
"The installed rinse does not list '$dist'.

Run 'rinse --list-distributions' to see what this host supports,
then pick a matching release or use the native backend."
        return 1
    fi
    rootfs_set_build_stage "$target" bootstrap
    run_cmd "rinse $dist ($rinse_arch)" \
        rinse --directory "$target" --distribution "$dist" --arch "$rinse_arch" || return 1
    rootfs_set_build_stage "$target" bootstrap-complete
    [ -n "${pkgs// }" ] && warn "rinse installs only a base system; add extras with Rootfs > Workbench once the tree is built."
    return 0
}

build_opensuse() { # distro release debarch mirror target pkgs
    local distro="$1" release="$2" arch="$3" mirror="$4" target="$5" pkgs="$6"
    # map_packages has no openSUSE family entry, so catalogue names pass
    # through unchanged and are handed to zypper as-is.
    local mapped; mapped=$(map_packages opensuse $pkgs)
    [ -z "${mapped// }" ] || warn "openSUSE has no package-name mapping — names are passed to zypper as entered; verify they exist in the $distro repos."
    local suse_arch
    suse_arch=$(rootfs_arch_gate "$distro" "$release" "$arch") || return 1
    if [ -z "$suse_arch" ]; then
        warn "Unsupported architecture '$arch' for $distro — zypper cannot bootstrap it."
        return 1
    fi
    command -v zypper >/dev/null 2>&1 || {
        tui_msg "Missing tool" "openSUSE bootstrapping requires zypper on the host."; return 1; }
    local repo
    if [ "$distro" = tumbleweed ]; then
        repo="$mirror"
    else
        repo="$mirror/$release/repo/oss/"
    fi
    # The repository path for a port lives under /ports/<arch>/, not under the
    # x86_64 tree: zypper happily adds the x86_64 repo to an aarch64 rootfs and
    # then fails to install anything (or installs nothing and reports success).
    if [ "$distro" != tumbleweed ]; then
        case "$suse_arch" in
            aarch64|armv7hl|riscv64)
                case "$repo" in
                    */ports/*) ;;
                    https://download.opensuse.org/*|http://download.opensuse.org/*)
                        repo="${repo/download.opensuse.org\//download.opensuse.org/ports/$suse_arch/}" ;;
                esac ;;
        esac
    fi
    if [ "$repo" = "$mirror" ]; then
        log "rootfs: openSUSE $distro repository: $repo"
    fi
    local rc=0
    run_cmd "zypper --root ($distro $release/$suse_arch)" \
        zypper --root "$target" --non-interactive ar -f "$repo" systui-oss || return 1
    run_cmd "Installing openSUSE base" \
        zypper --root "$target" --non-interactive --gpg-auto-import-keys install \
        filesystem bash coreutils rpm zypper ca-certificates iproute2 $mapped || rc=$?
    [ "$rc" -eq 0 ] || return "$rc"
    # A root whose zypp configuration names another architecture was fed the
    # wrong repository: the package database cannot satisfy anything later.
    if declare -F sysver_verify_target >/dev/null 2>&1; then
        rootfs_arch_confirm "$target" "$distro" "$arch" || {
            warn "The zypper root does not contain $arch packages — the repository ($repo) probably serves another architecture."
            return 1
        }
    fi
    return 0
}

build_gentoo() { # flavor debarch mirror target pkgs
    local flavor="$1" arch="$2" mirror="$3" target="$4" pkgs="$5"
    local garch stage url meta tarball workdir; workdir=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-gentoo.XXXXXX") || return 1
    case "$arch" in
        amd64) garch=amd64; stage="stage3-amd64-$flavor" ;;
        arm64) garch=arm64; stage="stage3-arm64-$flavor" ;;
        armhf) garch=arm; stage="stage3-armv7a-$flavor" ;;
        i386) garch=x86; stage="stage3-i686-$flavor" ;;
        riscv64) garch=riscv; stage="stage3-rv64_lp64d-$flavor" ;;
        *) warn "Unsupported Gentoo architecture: $arch"; return 1 ;;
    esac
    url="$mirror/$garch/autobuilds/current-$stage"
    meta="latest-$stage.txt"
    local mtxt=""
    systui_dl_fetch_text_any "$url/$meta" > "$workdir/meta" 2>>"$LOGFILE" || true
    mtxt=$(cat "$workdir/meta" 2>/dev/null || true)
    tarball=$(printf '%s\n' "$mtxt" | awk '!/^#/ && /tar\.(xz|bz2)/ {print $1; exit}')
    if [ -z "$tarball" ]; then
        # The manifest may be behind a redirect or absent on a mirror; fall
        # back to the directory index so the build still finds the stage3.
        systui_dl_fetch_text_any "$url/" > "$workdir/index.html" 2>>"$LOGFILE" || true
        tarball=$(systui_dl_pick_latest "stage3[^\"]*\.tar\.[a-z0-9]+" "$(cat "$workdir/index.html" 2>/dev/null || true)" 2>/dev/null || true)
    fi
    [ -n "$tarball" ] || { warn "Could not discover Gentoo stage3 at $url/$meta"; rm -rf "$workdir"; return 1; }
    # The top-level manifest lists dated paths; current-* lists bare names.
    local stage_url="$url/$tarball" file="$workdir/${tarball##*/}"
    case "$tarball" in */*) stage_url="$mirror/$garch/autobuilds/$tarball" ;; esac
    run_cmd "Downloading Gentoo stage3" rootfs_fetch_file "$stage_url" "$file" || { rm -rf "$workdir"; return 1; }
    rootfs_require_checksum "$file" "$stage_url" || { rm -rf "$workdir"; return 1; }
    rootfs_verify_archive "$workdir/$(basename "$tarball")" 2>>"$LOGFILE" || {
        warn "The Gentoo stage3 failed its archive integrity check — refusing to extract it."
        rm -rf "$workdir"; return 1
    }
    run_cmd "Extracting Gentoo stage3" tar -C "$target" --numeric-owner -xpf "$workdir/$(basename "$tarball")" || { rm -rf "$workdir"; return 1; }
    rm -rf "$workdir"
    printf 'GENTOO_MIRRORS="%s"\n' "${mirror%/releases}" >> "$target/etc/portage/make.conf"
    # Must not be the last statement: a false test would become this function's
    # exit status and report a successful build as a failure.
    [ -n "${pkgs// }" ] && warn "Gentoo extras were not installed automatically. Use Rootfs > Manage > Packages after entering the rootfs."
    return 0
}

build_void() { # arch mirror target pkgs use_qemu
    local arch="$1" mirror="$2" target="$3" pkgs="$4" use_qemu="$5"
    local mapped; mapped=$(map_packages void $pkgs)
    local listing tarball workdir; workdir=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-void.XXXXXX") || return 1
    systui_dl_fetch_text_any "$mirror/live/current/" > "$workdir/index.html" 2>>"$LOGFILE" || true
    listing=$(cat "$workdir/index.html" 2>/dev/null || true)
    # Void names its tarballs void-<arch>-ROOTFS-<date>.tar.xz but also
    # publishes .tar.zst and dated variants; pick the newest matching entry
    # instead of spelling one name.
    tarball=$(systui_dl_pick_latest "void-${arch}-ROOTFS[^\"]*\.tar\.[a-z0-9]+" "$listing" 2>/dev/null || true)
    if [ -z "$tarball" ]; then
        warn "Could not find a void-${arch}-ROOTFS tarball at $mirror/live/current/"
        rm -rf "$workdir"; return 1
    fi
    run_cmd "Downloading Void rootfs ($tarball)" \
        rootfs_fetch_file "$mirror/live/current/$tarball" "$workdir/$tarball" || { rm -rf "$workdir"; return 1; }
    rootfs_require_checksum "$workdir/$tarball" "$mirror/live/current/$tarball" || { rm -rf "$workdir"; return 1; }
    rootfs_verify_archive "$workdir/$tarball" 2>>"$LOGFILE" || {
        warn "The Void rootfs tarball failed its integrity check — refusing to extract it."
        rm -rf "$workdir"; return 1
    }
    run_cmd "Extracting Void rootfs" \
        tar -C "$target" --numeric-owner -xpf "$workdir/$tarball" || { rm -rf "$workdir"; return 1; }
    rm -rf "$workdir"
    if [ -n "${mapped// }" ]; then
        # Try installing extra packages via xbps inside the (possibly qemu) chroot.
        if [ "$use_qemu" = 1 ]; then
            local void_debarch=""
            case "$arch" in
                aarch64) void_debarch="arm64" ;;
                armv7l)  void_debarch="armhf" ;;
                x86_64)  void_debarch="amd64" ;;
                i686)    void_debarch="i386" ;;
                riscv64) void_debarch="riscv64" ;;
            esac
            if [ -n "$void_debarch" ]; then
                setup_qemu_chroot "$target" "$void_debarch" >>"$LOGFILE" 2>&1 || return 1
            fi
        fi
        printf 'nameserver 1.1.1.1\n' > "$target/etc/resolv.conf"
        local void_args=() vp
        local -a void_pkgs=()
        mapped=$(rootfs_sanitize_packages "$mapped") || return 1
        read -r -a void_pkgs <<< "$mapped" || true
        for vp in "${void_pkgs[@]}"; do void_args+=("$vp"); done
        if in_chroot "$target" xbps-install -Syu xbps && in_chroot "$target" xbps-install -y "${void_args[@]}"; then
            log "void: extra packages installed in chroot"
        else
            warn "Could not install extras in the Void chroot. Inside it, run: xbps-install -Syu && xbps-install $mapped"
        fi
    fi
}


# Map a systui debarch onto the Bedrock installer's architecture slug.
rootfs_bedrock_asset_arch() { # <debarch>
    case "$1" in
        amd64)  echo x86_64 ;;
        arm64|aarch64) echo aarch64 ;;
        armhf|armv7|armv7l) echo armv7l ;;
        i386|i486|i586|i686) echo i686 ;;
        *) echo "" ;;
    esac
}

# Resolve the Bedrock release string into the version used in installer URLs.
# "current" always tracks the newest stable line (0.7.31 at the time of writing);
# anything else is passed through so a specific tag can be requested.
rootfs_bedrock_release_version() { # <release>
    case "${1:-current}" in
        current|latest|stable) echo 0.7.31 ;;
        *) echo "$1" ;;
    esac
}

# Verify the BUILD HOST can give Bedrock the FUSE it needs, and provide a clear,
# actionable error otherwise. Bedrock's hijack installer hard-aborts unless
# /proc/filesystems contains "fuse" and /dev/fuse exists. Loading a kernel module
# is a host operation (cannot be done from inside a chroot), so when FUSE is
# genuinely unavailable we must fail the build up front with useful guidance
# rather than let the installer die mid-hijack.
rootfs_bedrock_preflight_fuse() { # -> 0 when FUSE available, 1 + explanation otherwise
    local fuse_reg=0 dev_fuse=0

    # WSL does not support the features Bedrock needs.
    if [ -r /proc/sys/kernel/osrelease ] && grep -qi 'microsoft' /proc/sys/kernel/osrelease; then
        tui_msg "FUSE unavailable" \
"Bedrock Linux requires the host kernel's FUSE support, but this looks like
Windows Subsystem for Linux (WSL), which does not provide it.
Install Bedrock on a native Linux machine or VM."
        return 1
    fi

    # Try to load the fuse module on the host (harmless if already loaded).
    command -v modprobe >/dev/null 2>&1 && modprobe fuse 2>/dev/null || true

    if [ -r /proc/filesystems ]; then
        grep -q '\bfuse\b' /proc/filesystems && fuse_reg=1
    fi
    [ -e /dev/fuse ] && dev_fuse=1

    # If the host has neither, we cannot make FUSE appear from inside the chroot.
    if [ "$fuse_reg" = 0 ] || [ "$dev_fuse" = 0 ]; then
        local why=""
        if [ "$fuse_reg" = 0 ] && [ ! -r /proc/filesystems ]; then
            why="No /proc/filesystems is visible (e.g. iSH/AOK or a restricted kernel)."
        elif [ "$fuse_reg" = 0 ]; then
            why="The 'fuse' filesystem is not in /proc/filesystems — the host kernel's fuse module is not loaded."
        else
            why="The fuse module is registered but /dev/fuse is missing (not created by the host)."
        fi
        tui_msg "FUSE is required for Bedrock" \
"Bedrock Linux cannot be built on a host without working FUSE.

$why

To fix this on a native Linux host (as root):
    modprobe fuse
    # confirm /dev/fuse now exists:  ls -l /dev/fuse   (major 10, minor 229)
# then re-run the build (select 'Retry').

If you are on iSH/AOK (a userspace terminal emulator), the kernel has no FUSE
at all, so a functional Bedrock rootfs cannot be produced here. Build the
Bedrock rootfs on a real Linux host or VM instead."
        return 1
    fi
    return 0
}

# Bedrock is not a standalone bootstrap: it hijacks an existing Linux install
# in-place. build_bedrock() therefore (1) builds a Debian minbase into $target,
# (2) runs the official Bedrock release script with --hijack inside that chroot.
# The wizard's "release" names the Bedrock version and "mirror" configures the
# Debian base; base suite is pinned to Debian stable (trixie).
build_bedrock() { # release arch mirror target pkgs use_qemu backend
    local release="$1" arch="$2" mirror="$3" target="$4" pkgs="$5" use_qemu="$6" backend="$7"
    local base_suite="trixie"
    local asset_arch ver installer_url workdir name listing

    # ---- 0. Resolve arch + version before building anything ----
    asset_arch=$(rootfs_bedrock_asset_arch "$arch")
    if [ -z "$asset_arch" ]; then
        tui_msg "Unsupported architecture" "No Bedrock Linux installer exists for arch '$arch'.\n\nBedrock ships x86_64, aarch64, armv7, i686 (and more)."
        return 1
    fi
    ver=$(rootfs_bedrock_release_version "$release")
    if ! rootfs_valid_release "$ver"; then
        tui_msg "Invalid Bedrock release" "The release tag '$release' is not a valid version (letters, digits, . _ + - only)."
        return 1
    fi
    # Discover the installer name from the release's asset list rather than
    # hard-coding it: Bedrock has renamed the artefact between releases
    # (bedrock-linux-<ver>-<arch>.sh, ...-<arch>-<ver>.sh, ...-static.sh), and a
    # 404 on the guessed name used to surface as a confusing "download failed".
    workdir=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-bedrock.XXXXXX") || return 1
    name=""
    installer_url=""
    # GitHub's API answers for tags that exist; a rate-limited or offline API
    # leaves the fallback name in place.
    listing=$(systui_dl_fetch_text "https://api.github.com/repos/bedrocklinux/bedrocklinux-userland/releases/tags/${ver}" 30 2>/dev/null || true)
    if [ -n "$listing" ]; then
        name=$(printf '%s\n' "$listing" \
            | grep -o '"name"[[:space:]]*:[[:space:]]*"bedrock-linux-[^"]*'"$asset_arch"'[^"]*\.sh"' \
            | sed -n 's/.*"\(bedrock-linux[^"]*\.sh\)"$/\1/p' | head -n1)
    fi
    [ -n "$name" ] || name="bedrock-linux-${ver}-${asset_arch}.sh"
    installer_url="https://github.com/bedrocklinux/bedrocklinux-userland/releases/download/${ver}/${name}"

    # ---- 0.5 Fail fast on FUSE before spending time building the Debian base.
    # Bedrock's hijack installer aborts without the host kernel's FUSE, which
    # cannot be created from inside a chroot.
    if ! rootfs_bedrock_preflight_fuse; then
        rootfs_set_build_stage "$target" bedrock-fuse-unavailable
        rm -rf "$workdir"
        return 1
    fi

    # ---- 1. Build the Debian base that Bedrock will hijack ----
    if ! build_debfamily debian "$base_suite" "$arch" "$mirror" "$target" "$pkgs" "$use_qemu" "$backend"; then
        warn "Bedrock base (Debian $base_suite) bootstrap failed."
        rm -rf "$workdir"
        return 1
    fi

    if ! rootfs_fetch_file "$installer_url" "$workdir/$name"; then
        # One retry against the release's "latest" asset name before giving up:
        # GitHub occasionally re-publishes an asset under a different suffix.
        if [ "$name" != "bedrock-linux-${ver}-${asset_arch}.sh" ]; then
            name="bedrock-linux-${ver}-${asset_arch}.sh"
            installer_url="https://github.com/bedrocklinux/bedrocklinux-userland/releases/download/${ver}/${name}"
            rootfs_fetch_file "$installer_url" "$workdir/$name" || name=""
        else
            name=""
        fi
        if [ -z "$name" ]; then
            tui_msg "Download failed" "Could not fetch the Bedrock hijack installer:\n$installer_url\n\nCheck the release tag and connectivity."
            rm -rf "$workdir"; return 1
        fi
    fi

    # The installer is executed as root inside the new rootfs, so verify it
    # before it ever runs. Upstream publishes a checksum next to the asset
    # (SHA1SUMS / <asset>.sha256 / the release API digest) — a mismatch is
    # fatal, an absent checksum is logged.
    local vsrc=""
    rootfs_verify_sibling "$workdir/$name" "$installer_url" || {
        warn "The Bedrock installer ($name) does not match its published checksum — refusing to run it."
        rm -rf "$workdir"; return 1
    }
    if [ -n "$listing" ]; then
        # The release API embeds a sha256 per asset; prefer it when present.
        local api_digest
        api_digest=$(printf '%s\n' "$listing" | tr ',' '\n' | grep -A2 "\"name\":\"$name\"" 2>/dev/null | sed -n 's/.*"digest"[[:space:]]*:[[:space:]]*"sha256:\([0-9a-fA-F]*\)".*/\1/p' | head -n1)
        if [ -n "$api_digest" ]; then
            vsrc=$(printf 'SHA256 (%s) = %s\n' "$name" "$api_digest")
            rootfs_verify_file "$workdir/$name" "$vsrc" || {
                warn "The Bedrock installer hash does not match GitHub's published digest — refusing to run it."
                rm -rf "$workdir"; return 1
            }
        fi
    fi

    # ---- 4. Run the hijack inside the chroot ----
    # Bedrock needs /proc, /sys and /dev mounted so its installer can probe the
    # kernel; /dev/fuse is created/verified before we hand over to the installer.
    rootfs_mount_chroot_fs "$target" || true
    # /dev is bind-mounted by rootfs_mount_chroot_fs, so the host's /dev/fuse
    # surfaces inside the chroot. Belt-and-braces: create the node if absent.
    if ! [ -e "$target/dev/fuse" ]; then
        in_chroot "$target" mknod -m 666 /dev/fuse c 10 229 2>/dev/null || \
            { rootfs_bedrock_preflight_fuse; rootfs_set_build_stage "$target" bedrock-fuse-unavailable; rm -rf "$workdir"; return 1; }
    fi
    cp "$workdir/$name" "$target/tmp/bedrock-installer.sh" || { rm -rf "$workdir"; return 1; }

    # The installer prompts for a literal "Not reversible!" confirmation; feed it
    # via a pipeline that runs entirely inside the chroot.
    rootfs_set_build_stage "$target" bedrock-hijack
    if ! rootfs_chroot_exec "$target" "Bedrock hijack install (${ver}, $asset_arch)" \
        "printf 'Not reversible!\\n' | /bin/sh /tmp/bedrock-installer.sh --hijack bedrock"; then
        warn "Bedrock hijack installer failed. Review $LOGFILE."
        rootfs_unmount_chroot_fs "$target" >/dev/null 2>&1 || true
        rm -f "$target/tmp/bedrock-installer.sh"; rm -rf "$workdir"
        return 1
    fi

    rootfs_unmount_chroot_fs "$target" >/dev/null 2>&1 || true
    rm -f "$target/tmp/bedrock-installer.sh"
    rm -rf "$workdir"

    # The hijack must leave a Bedrock layout behind. If it did not, the build
    # did not fail but the tree is not a Bedrock system either — say so rather
    # than reporting success and letting the next stratum step mystify the user.
    if ! rootfs_is_bedrock "$target"; then
        warn "The Bedrock installer completed but $target has no /bedrock layout — the rootfs is a plain Debian $base_suite tree."
        rootfs_set_build_stage "$target" bedrock-hijack-incomplete
        return 1
    fi

    # Select and fetch extra strata (if the user asked for any). Selections were
    # captured by the wizard into the build-state file, so recovery/re-runs
    # re-apply the same set without re-prompting.
    local bstrata barch bextra
    bstrata=$(rootfs_state_get "$target" BEDROCK_STRATA 2>/dev/null || true)
    if [ -n "$bstrata" ]; then
        barch=$(rootfs_state_get "$target" BEDROCK_ARCH 2>/dev/null || true)
        bextra=$(rootfs_state_get "$target" BEDROCK_EXTRA 2>/dev/null || true)
        if ! rootfs_bedrock_fetch_strata "$target" "$bstrata" "$bextra" "$barch" "$use_qemu" "$arch"; then
            warn "One or more Bedrock strata could not be fetched. The base Bedrock rootfs is intact; add strata later with: brl fetch"
            rootfs_set_build_stage "$target" bedrock-hijacked-strata-failed
            return 1
        fi
        rootfs_set_build_stage "$target" bedrock-hijacked-strata-complete
    fi

    rootfs_set_build_stage "$target" bedrock-hijacked
    return 0
}

# Curated, actively-maintained `brl fetch` strata names for the common cases.
# The exact set varies by architecture/release (brl fetch --list), so this is
# a convenience checklist; unknown/custom names can be typed in the "extra"
# input and Bedrock will still attempt them.
