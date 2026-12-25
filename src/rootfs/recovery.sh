# shellcheck shell=bash
# Write the recovery metadata for a tree, filling gaps that the build state may
# not carry (notably MIRROR for imported or older roots).
rootfs_deb_recovery_metadata() { # <target> -> distro|release|arch|mirror|packages|use_qemu|backend
    local t="$1" distro release arch mirror pkgs use_qemu backend

    distro=$(rootfs_state_get "$t" DISTRO 2>/dev/null || true)
    release=$(rootfs_state_get "$t" RELEASE 2>/dev/null || true)
    arch=$(rootfs_state_get "$t" ARCH 2>/dev/null || true)
    mirror=$(rootfs_state_get "$t" MIRROR 2>/dev/null || true)
    pkgs=$(rootfs_state_get "$t" PACKAGES 2>/dev/null || true)
    use_qemu=$(rootfs_state_get "$t" USE_QEMU 2>/dev/null || true)
    backend=$(rootfs_state_get "$t" BACKEND 2>/dev/null || true)

    [ -n "$distro" ] || distro=$(sed -n 's/^ID=//p' "$t/etc/os-release" 2>/dev/null | tr -d '"' | head -n1)
    [ -n "$release" ] || release=$(sed -n 's/^VERSION_CODENAME=//p' "$t/etc/os-release" 2>/dev/null | tr -d '"' | head -n1)
    if [ -z "$arch" ]; then
        arch=$(rootfs_tree_arch "$t" 2>/dev/null || true)
        case "$arch" in amd64|arm64|armhf|i386|riscv64) ;; *) arch=$(host_debarch) ;; esac
    fi
    [ -n "$mirror" ] || mirror=$(rootfs_deb_mirror_from_tree "$t" 2>/dev/null || true)
    [ -n "$mirror" ] || mirror=$(rootfs_deb_default_mirror "$distro" "$arch" 2>/dev/null || true)
    [ -n "$use_qemu" ] || { needs_qemu "$arch" && use_qemu=1 || use_qemu=0; }

    # A backend recorded by another machine can be unusable here (for example an
    # arm64 rootfs recorded on an x86_64 host, where the catalogue offers
    # qemu-debootstrap instead of mmdebstrap). Fall back to whatever this host
    # can actually use, and only keep the recorded name when nothing else
    # resolves, so the caller can still report it.
    local recorded="$backend" resolved=""
    resolved=$(rootfs_resolve_backend "$distro" "${recorded:-auto}" "$arch" "$release" 2>/dev/null || true)
    if [ -z "$resolved" ] && [ -n "$recorded" ]; then
        warn "rootfs: backend '$recorded' is not offered for $distro $release ($arch) here; resolving another"
        resolved=$(rootfs_resolve_backend "$distro" auto "$arch" "$release" 2>/dev/null || true)
    fi
    [ -n "$resolved" ] || resolved="$recorded"
    backend="$resolved"

    printf '%s|%s|%s|%s|%s|%s|%s\n' \
        "$distro" "$release" "$arch" "$mirror" "$pkgs" "$use_qemu" "$backend"
}

# Mirror recorded inside the rootfs itself, if any. APT lines are either
#   deb http://host/debian suite components
#   deb [arch=arm64 signed-by=...] http://host/debian suite components
#   URIs: http://host/debian            (deb822 sources)
# Ignore disabled deb822 stanzas and source-only repositories.
rootfs_deb_mirror_from_tree() { # <target>
    local f
    for f in "$1/etc/apt/sources.list" "$1"/etc/apt/sources.list.d/*.list "$1"/etc/apt/sources.list.d/*.sources; do
        [ -r "$f" ] || continue
        local mirror
        mirror=$(awk 'BEGIN { RS=""; FS="\n" }
            {
                binary=0; enabled=1; url=""
                for (i=1;i<=NF;i++) {
                    line=$i; sub(/^[ \t]+/,"",line); sub(/[ \t]*#.*/,"",line)
                    if (tolower(line) ~ /^enabled:[ \t]*no/) enabled=0
                    if (tolower(line) ~ /^types:.*[ \t]deb([ \t]|$)/) binary=1
                    if (tolower(line) ~ /^(uris:|deb)[ \t]/) {
                        n=split(line,parts,/[ \t]+/)
                        for(j=2;j<=n;j++) if(parts[j] ~ /^https?:\/\//) {
                            if(parts[1]=="deb") {print parts[j];exit}
                            url=parts[j];break
                        }
                    }
                }
                if(binary && enabled && url!="") {print url;exit}
            }' "$f") || continue
        if [[ -n $mirror ]] && rootfs_valid_mirror "$mirror"; then printf '%s\n' "$mirror"; return 0; fi
    done
    return 1
}

# Distribution default mirror, used when the build state and the in-rootfs APT
# configuration carry none.
rootfs_deb_default_mirror() { # <distro>
    case "$1" in
        debian) printf 'https://deb.debian.org/debian\n' ;;
        devuan) printf 'https://devuan.bio.lmu.de/merged\n' ;;
        ubuntu) case "${2:-}" in
            arm64|armhf|riscv64) printf 'https://ports.ubuntu.com/ubuntu-ports\n' ;;
            *) printf 'https://archive.ubuntu.com/ubuntu\n' ;;
        esac ;;
        kali)   printf 'https://http.kali.org/kali\n' ;;
        *) return 1 ;;
    esac
}
