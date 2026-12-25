#!/bin/bash
# Rootfs target architecture verification.
#
# Non-deb bootstrappers (dnf --installroot for Fedora, zypper --root for
# openSUSE, Alpine's apk.static, the tar-based Arch/Void/Gentoo roots) happily
# accept a target architecture that does not match the payload they pull, or a
# repository that has no such architecture at all. The build then "succeeds"
# while producing a tree whose binaries cannot run, whose package database
# records a different arch than the manifest claims, or which is simply empty.
#
# This module is the single source of truth for:
#   * the native architecture name for each distribution family
#   * whether that family even publishes a given architecture
#   * reading the architecture a built tree actually contains
#   * a pre-flight check (before any download) and a post-build check
#
# Standalone: sourceable on its own, no TUI/logger/config needed.

# ---------------------------------------------------------------------------
# Native architecture names
# ---------------------------------------------------------------------------
sysver_log() {
    if declare -F log >/dev/null 2>&1; then log "$1"; else printf '%s\n' "$1" >&2; fi
}

sysver_warn() {
    if declare -F warn >/dev/null 2>&1; then warn "$1"; else printf 'systui: %s\n' "$1" >&2; fi
}

# Map any accepted spelling of an architecture onto the canonical token systui
# uses internally (the Debian-style name).
sysver_normalize() { # <arch> -> canonical token
    local a="${1:-}"
    a=$(printf '%s' "$a" | tr 'A-Z' 'a-z')
    case "$a" in
        amd64|x86_64|x86-64|x64) printf 'amd64\n' ;;
        arm64|aarch64|armv8|armv8l) printf 'arm64\n' ;;
        armhf|armv7|armv7l|armv7hl|armv6l|armhfp|arm) printf 'armhf\n' ;;
        i386|i686|i586|x86|386) printf 'i386\n' ;;
        riscv64|rv64gc|riscv) printf 'riscv64\n' ;;
        *) printf '%s\n' "$a" ;;
    esac
}

# The architecture name a distribution publishes for a canonical token.
# Returns 1 when the family has no such architecture at all.
sysver_native_arch() { # <family> <arch>
    local family="${1:-}" arch
    arch=$(sysver_normalize "${2:-}")
    case "$family" in
        fedora)
            case "$arch" in
                amd64)   printf 'x86_64\n' ;;
                arm64)   printf 'aarch64\n' ;;
                armhf)   printf 'armhfp\n' ;;
                i386)    printf 'i386\n' ;;
                riscv64) printf 'riscv64\n' ;;
                *) return 1 ;;
            esac ;;
        suse|opensuse|tumbleweed|sles)
            case "$arch" in
                amd64)   printf 'x86_64\n' ;;
                arm64)   printf 'aarch64\n' ;;
                armhf)   printf 'armv7hl\n' ;;
                i386)    printf 'i586\n' ;;
                riscv64) printf 'riscv64\n' ;;
                *) return 1 ;;
            esac ;;
        alpine)
            case "$arch" in
                amd64)   printf 'x86_64\n' ;;
                arm64)   printf 'aarch64\n' ;;
                armhf)   printf 'armv7\n' ;;
                i386)    printf 'x86\n' ;;
                riscv64) printf 'riscv64\n' ;;
                *) return 1 ;;
            esac ;;
        arch|archlinux)
            case "$arch" in
                amd64)   printf 'x86_64\n' ;;
                arm64)   printf 'aarch64\n' ;;
                armhf)   printf 'armv7\n' ;;
                riscv64) printf 'riscv64\n' ;;
                *) return 1 ;;
            esac ;;
        void)
            case "$arch" in
                amd64)   printf 'x86_64\n' ;;
                arm64)   printf 'aarch64\n' ;;
                armhf)   printf 'armv7l\n' ;;
                i386)    printf 'i686\n' ;;
                riscv64) printf 'riscv64\n' ;;
                *) return 1 ;;
            esac ;;
        gentoo)
            case "$arch" in
                amd64)   printf 'amd64\n' ;;
                arm64)   printf 'arm64\n' ;;
                armhf)   printf 'armv7a\n' ;;
                i386)    printf 'x86\n' ;;
                riscv64) printf 'rv64_lp64d\n' ;;
                *) return 1 ;;
            esac ;;
        debian|devuan|ubuntu|kali|deb|debarch)
            case "$arch" in
                amd64|arm64|armhf|i386|riscv64) printf '%s\n' "$arch" ;;
                *) return 1 ;;
            esac ;;
        bedrock)
            case "$arch" in
                amd64)   printf 'x86_64\n' ;;
                arm64)   printf 'aarch64\n' ;;
                armhf)   printf 'armv7l\n' ;;
                i386)    printf 'i686\n' ;;
                *) return 1 ;;
            esac ;;
        *) return 1 ;;
    esac
}

# Does <family> publish <arch> at all? Separate from sysver_native_arch so a
# caller can tell "unknown family" from "known family, unsupported arch".
sysver_arch_supported() { # <family> <arch>
    sysver_native_arch "${1:-}" "${2:-}" >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Architecture actually present in a built tree
# ---------------------------------------------------------------------------
# Two sources, with a strict precedence:
#   1. the ELF header of the tree's own binaries (read with od; `file` is not
#      available on the iSH/Alpine hosts this runs on) -- authoritative,
#      because it is what will actually execute and it cannot lie about the
#      machine;
#   2. the package manager's recorded architecture -- a hint only. Each manager
#      has a spelling that means "not a machine arch" and must be ignored:
#      dpkg's first Architecture field is `all` for an architecture-independent
#      tree, pacman's `Architecture = auto` means "detect it yourself", and
#      `rpm --eval '%{_arch}'` reports the HOST architecture regardless of
#      --root.
sysver_valid_metadata_arch() { # <token> -> 0 when it is a real machine arch
    case "${1:-}" in
        x86_64|amd64|aarch64|arm64|armv7|armv7l|armv7hl|armv7a|armv6l|armhfp|arm|\
        i386|i486|i586|i686|x86|riscv64|ppc64le|ppc64|s390x) return 0 ;;
        *) return 1 ;;   # "all", "auto", "noarch", "any", empty, ...
    esac
}

sysver_metadata_arch() { # <target> -> arch recorded in a package database
    local t="${1%/}" v="" f
    [ -d "$t" ] || return 66

    # apk: /etc/apk/arch holds the exact repository architecture.
    if [ -r "$t/etc/apk/arch" ]; then
        v=$(head -n1 "$t/etc/apk/arch" 2>/dev/null | tr -d ' \r')
        sysver_valid_metadata_arch "$v" && { printf '%s\n' "$v"; return 0; }
    fi

    # dpkg: the FIRST Architecture field can be `all` for a tree that only has
    # architecture-independent packages. Take the first distinct value that is
    # a real machine architecture.
    if [ -r "$t/var/lib/dpkg/status" ]; then
        for v in $(sed -n 's/^Architecture:[[:space:]]*//p' "$t/var/lib/dpkg/status" 2>/dev/null | tr -d ' \r' | sort -u); do
            sysver_valid_metadata_arch "$v" && { printf '%s\n' "$v"; return 0; }
        done
    fi

    # pacman: `Architecture = auto` is not a value -- keep looking.
    if [ -r "$t/etc/pacman.conf" ]; then
        for v in $(sed -n 's/^[[:space:]]*Architecture[[:space:]]*=[[:space:]]*//p' "$t/etc/pacman.conf" 2>/dev/null | tr -d ' \r' | sort -u); do
            sysver_valid_metadata_arch "$v" && { printf '%s\n' "$v"; return 0; }
        done
    fi

    # zypper / openSUSE: /etc/zypp/zypp.conf may pin the architecture.
    if [ -r "$t/etc/zypp/zypp.conf" ]; then
        for v in $(sed -n 's/^[[:space:]]*arch[[:space:]]*=[[:space:]]*\([^[:space:],]*\).*/\1/p' "$t/etc/zypp/zypp.conf" 2>/dev/null | tr -d ' \r' | sort -u); do
            sysver_valid_metadata_arch "$v" && { printf '%s\n' "$v"; return 0; }
        done
    fi

    # rpm (dnf/yum/zypper roots): the rpmdb records the arch per package. Read
    # it from the database file -- never `rpm --eval '%{_arch}'`, which answers
    # with the HOST architecture whatever --root points at.
    for f in "$t/usr/lib/sysimage/rpm/rpmdb.sqlite" "$t/var/lib/rpm/rpmdb.sqlite" \
             "$t/usr/lib/sysimage/rpm/Packages" "$t/var/lib/rpm/Packages"; do
        [ -r "$f" ] || continue
        for v in $(strings -- "$f" 2>/dev/null | grep -E '^(x86_64|aarch64|armhfp|armv7hl|i386|i586|riscv64|ppc64le|s390x)$' | sort -u); do
            sysver_valid_metadata_arch "$v" && { printf '%s\n' "$v"; return 0; }
        done
    done

    # xbps (Void): an explicit architecture= in /etc/xbps.d.
    if [ -d "$t/etc/xbps.d" ]; then
        for v in $(sed -n 's/^[[:space:]]*architecture=[[:space:]]*//p' "$t"/etc/xbps.d/*.conf 2>/dev/null | tr -d ' \r' | sort -u); do
            sysver_valid_metadata_arch "$v" && { printf '%s\n' "$v"; return 0; }
        done
    fi

    # Gentoo: make.conf ARCH, first token only.
    if [ -r "$t/etc/portage/make.conf" ]; then
        v=$(sed -n 's/^[[:space:]]*ARCH=[[:space:]]*"\([^"]*\)".*/\1/p' "$t/etc/portage/make.conf" 2>/dev/null | head -n1)
        v=${v%% *}
        sysver_valid_metadata_arch "$v" && { printf '%s\n' "$v"; return 0; }
    fi
    return 1
}

sysver_tree_arch_raw() { # <target> -- raw metadata value (compatibility name)
    sysver_metadata_arch "$@"
}

# Read the ELF machine type of the tree's shell binary. `file` is unavailable
# on iSH/Alpine, and it would only read the same header anyway: byte 5 is
# EI_CLASS, byte 6 is EI_DATA, and e_machine is the 2-byte value at offset 18.
# Read two bytes of a file as an unsigned 16-bit little-endian value, without
# any external tool that might mangle NUL bytes (od prints the raw bytes for
# the ident as well, and text pipelines in the shell drop them).
sysver_le16() { # <file> <1-based offset>
    local b0 b1 v
    b0=$(od -An -tu1 -j "$(( $2 - 1 ))" -N1 -- "$1" 2>/dev/null | tr -cd '0-9')
    b1=$(od -An -tu1 -j "$2" -N1 -- "$1" 2>/dev/null | tr -cd '0-9')
    [ -n "$b0" ] && [ -n "$b1" ] || return 1
    v=$(( b0 + b1 * 256 ))
    printf '%s\n' "$v"
}

sysver_binary_arch() { # <target> -> canonical token
    local t="${1%/}" f magic machine
    for f in bin/sh usr/bin/sh bin/busybox usr/bin/busybox usr/bin/bash usr/bin/dash \
             bin/dash usr/bin/ash bin/ash; do
        [ -f "$t/$f" ] || continue
        # ELF magic: the first four bytes are \x7f E L F. od prints them as
        # decimal fields.
        magic=$(od -An -tu1 -N4 -- "$t/$f" 2>/dev/null | tr -s ' \n' ' ')
        case "$magic" in
            *'127 69 76 70'*) ;;
            *) continue ;;
        esac
        # e_machine lives at file offset 18 (1-based offset 19 here).
        machine=$(sysver_le16 "$t/$f" 19) || continue
        case "$machine" in
            62)  printf 'amd64\n'; return 0 ;;    # EM_X86_64
            183) printf 'arm64\n'; return 0 ;;    # EM_AARCH64
            40)  printf 'armhf\n'; return 0 ;;    # EM_ARM
            3)   printf 'i386\n'; return 0 ;;     # EM_386
            243) printf 'riscv64\n'; return 0 ;;  # EM_RISCV
            21)  printf 'ppc64le\n'; return 0 ;;  # EM_PPC64
            22)  printf 's390x\n'; return 0 ;;    # EM_S390
        esac
    done
    return 1
}

# Canonical architecture of a built tree. ELF wins; metadata is the fallback.
sysver_tree_arch() { # <target>
    local t="${1%/}" raw canon=""
    if canon=$(sysver_binary_arch "$t" 2>/dev/null) && [ -n "$canon" ]; then
        printf '%s\n' "$canon"
        return 0
    fi
    raw=$(sysver_metadata_arch "$t" 2>/dev/null) || raw=""
    [ -n "$raw" ] && canon=$(sysver_normalize "$raw")
    [ -n "$canon" ] || return 1
    printf '%s\n' "$canon"
}

# ---------------------------------------------------------------------------
# Pre-flight: is <arch> a target this family can actually build?
# ---------------------------------------------------------------------------
# Called before any download. Prints nothing; returns 1 and records a reason in
# SYSVER_LAST_ERROR so the caller can show one actionable message.
sysver_preflight() { # <family> <arch>
    local family="${1:-}" arch="${2:-}" native
    SYSVER_LAST_ERROR=""
    [ -n "$family" ] || { SYSVER_LAST_ERROR="no distribution family given"; return 64; }
    [ -n "$arch" ] || { SYSVER_LAST_ERROR="no target architecture given"; return 64; }
    if ! native=$(sysver_native_arch "$family" "$arch"); then
        SYSVER_LAST_ERROR="$family publishes no '$arch' target (supported: $(sysver_supported_list "$family"))"
        return 1
    fi
    case "$family" in
        fedora)
            case "$(sysver_normalize "$arch")" in
                i386|riscv64)
                    SYSVER_LAST_ERROR="Fedora's repositories do not publish $(sysver_normalize "$arch") packages (supported: $(sysver_supported_list "$family"))"
                    return 1 ;;
            esac ;;
        suse|opensuse|tumbleweed|sles)
            case "$(sysver_normalize "$arch")" in
                i386)
                    SYSVER_LAST_ERROR="openSUSE Leap 15.x retired i586; only Tumbleweed still ships it (supported here: $(sysver_supported_list "$family"))"
                    return 1 ;;
                riscv64)
                    case "${SYSVER_SUITE:-${3:-}}" in
                        tumbleweed|current|'') ;;
                        *) SYSVER_LAST_ERROR="openSUSE Leap has no riscv64 tree; riscv64 is Tumbleweed only"; return 1 ;;
                    esac ;;
            esac ;;
    esac
    printf '%s\n' "$native"
    return 0
}

# Last failure reason recorded by sysver_preflight / sysver_verify_target.
sysver_error() {
    printf '%s\n' "${SYSVER_LAST_ERROR:-}"
}

sysver_supported_list() { # <family> -> csv of canonical tokens
    local family="${1:-}" a out=""
    for a in amd64 arm64 armhf i386 riscv64; do
        sysver_native_arch "$family" "$a" >/dev/null 2>&1 || continue
        case "$family:$a" in
            fedora:i386|fedora:riscv64) continue ;;
            suse:i386|opensuse:i386) continue ;;
        esac
        out="${out:+$out,}$a"
    done
    printf '%s\n' "$out"
}

# ---------------------------------------------------------------------------
# Post-build verification
# ---------------------------------------------------------------------------
# Returns 0 when the tree's recorded architecture matches what was requested.
# Prints a one-line diagnosis on failure (and stores it in SYSVER_LAST_ERROR).
sysver_verify_target() { # <target> <family> <arch>
    local t="${1%/}" family="${2:-}" want="${3:-}" have raw
    SYSVER_LAST_ERROR=""
    [ -d "$t" ] || { SYSVER_LAST_ERROR="target $t does not exist"; return 66; }

    want=$(sysver_normalize "$want")

    # The ELF machine type of the tree's binaries is the authoritative answer.
    if have=$(sysver_binary_arch "$t" 2>/dev/null) && [ -n "$have" ]; then
        if [ "$have" = "$want" ]; then
            return 0
        fi
        SYSVER_LAST_ERROR="tree binaries are $have but $want was requested"
        return 1
    fi

    # No readable ELF (a very minimal or stripped tree): fall back to the
    # package database. Values such as "all"/"auto" are filtered out by
    # sysver_metadata_arch, so an uninformative database reports "unknown"
    # rather than a false mismatch.
    if raw=$(sysver_metadata_arch "$t" 2>/dev/null) && [ -n "$raw" ]; then
        have=$(sysver_normalize "$raw")
        if [ "$have" = "$want" ]; then
            return 0
        fi
        SYSVER_LAST_ERROR="package database records '$raw' but $want was requested"
        return 1
    fi
    SYSVER_LAST_ERROR="could not determine the architecture of the built tree"
    return 1
}

# Does the tree's package database record a repository architecture that the
# family actually publishes? Catches a tree built from an empty/foreign repo.
sysver_verify_family() { # <target> <family>
    local t="${1%/}" family="${2:-}" have
    have=$(sysver_tree_arch "$t" 2>/dev/null) || return 1
    sysver_arch_supported "$family" "$have"
}

# ---------------------------------------------------------------------------
# Compatibility wrappers for feature code
# ---------------------------------------------------------------------------
rootfs_arch_native() { sysver_native_arch "$@"; }
rootfs_arch_normalize() { sysver_normalize "$@"; }
rootfs_tree_arch() { sysver_tree_arch "$@"; }
rootfs_verify_tree_arch() { sysver_verify_target "$@"; }
rootfs_arch_preflight() { sysver_preflight "$@"; }

# A short, user-facing architecture summary for build reports.
sysver_describe() { # <target>
    local t="${1%/}" have meta
    have=$(sysver_tree_arch "$t" 2>/dev/null) || have=""
    meta=$(sysver_metadata_arch "$t" 2>/dev/null) || meta=""
    if [ -n "$have" ]; then
        printf 'architecture: %s\n' "$have"
        if [ -n "$meta" ] && [ "$(sysver_normalize "$meta")" != "$have" ]; then
            printf 'architecture (package database): %s\n' "$meta"
        fi
    elif [ -n "$meta" ]; then
        printf 'architecture: %s\n' "$meta"
    else
        printf 'architecture: unknown\n'
    fi
}
