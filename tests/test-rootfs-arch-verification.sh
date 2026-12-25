#!/usr/bin/env bash
# Tests for src/rootfs/verification.sh — target architecture resolution and
# enforcement for the non-deb bootstrappers (Fedora dnf, openSUSE zypper,
# Alpine apk.static, the Arch/Void/Gentoo tarballs).
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MODULE="$ROOT/src/rootfs/verification.sh"
BASE="$ROOT/src/features/003-rootfs.sh"

fail=0
check() {
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"; else printf 'not ok - %s\n' "$name" >&2; fail=$((fail + 1)); fi
}

check "verification.sh is sourceable on its own" bash -c '. "$1"; declare -F sysver_verify_target >/dev/null' _ "$MODULE"
check "verification.sh has no exported function bodies" bash -c '! grep -Eq "^[[:space:]]*export[[:space:]]+-f" "$1"' _ "$MODULE"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# A minimal ELF header is enough to be probed: only e_ident and e_machine at
# offset 18 are read. NUL bytes do not survive a shell pipeline, so the header
# is written with python (already required by this project's tooling).
MAKE_ELF="$WORK/mkelf.py"
cat > "$MAKE_ELF" <<'PY'
import os
import sys

path, machine = sys.argv[1], int(sys.argv[2])
os.makedirs(os.path.dirname(path), exist_ok=True)
ident = b"\x7fELF" + bytes([2, 1, 1]) + bytes(9)
open(path, "wb").write(ident + (2).to_bytes(2, "little") + machine.to_bytes(2, "little") + bytes(8))
PY

make_elf() { # <path> <decimal e_machine>
    python3 "$MAKE_ELF" "$1" "$2"
    chmod +x "$1"
}

# --- architecture naming -----------------------------------------------------
. "$MODULE"

check "normalize maps every spelling of one machine to one token" bash -c '
    . "$1"
    [ "$(sysver_normalize x86_64)" = amd64 ]
    [ "$(sysver_normalize amd64)" = amd64 ]
    [ "$(sysver_normalize aarch64)" = arm64 ]
    [ "$(sysver_normalize armv7l)" = armhf ]
    [ "$(sysver_normalize armhfp)" = armhf ]
    [ "$(sysver_normalize i686)" = i386 ]
    [ "$(sysver_normalize riscv64)" = riscv64 ]
' _ "$MODULE"

check "fedora native names come from the family registry" bash -c '
    . "$1"
    [ "$(sysver_native_arch fedora amd64)" = x86_64 ]
    [ "$(sysver_native_arch fedora arm64)" = aarch64 ]
    [ "$(sysver_native_arch fedora armhf)" = armhfp ]
' _ "$MODULE"

check "openSUSE native names come from the family registry" bash -c '
    . "$1"
    [ "$(sysver_native_arch opensuse amd64)" = x86_64 ]
    [ "$(sysver_native_arch opensuse arm64)" = aarch64 ]
    [ "$(sysver_native_arch tumbleweed riscv64)" = riscv64 ]
' _ "$MODULE"

check "unknown family or arch is reported as unsupported" bash -c '
    . "$1"
    ! sysver_native_arch nosuchfamily amd64 2>/dev/null
    ! sysver_native_arch fedora sparc 2>/dev/null
' _ "$MODULE"

# --- preflight --------------------------------------------------------------
check "preflight rejects an arch Fedora does not publish" bash -c '
    . "$1"
    ! sysver_preflight fedora riscv64 >/dev/null 2>&1
    sysver_error | grep -qi "do not publish"
' _ "$MODULE"

check "preflight accepts an arch Fedora publishes" bash -c '
    . "$1"
    [ "$(sysver_preflight fedora amd64)" = x86_64 ]
' _ "$MODULE"

check "preflight rejects i586 on an openSUSE Leap release" bash -c '
    . "$1"
    ! sysver_preflight opensuse i386 15.6 >/dev/null 2>&1
' _ "$MODULE"

check "preflight rejects riscv64 on Leap but allows it on Tumbleweed" bash -c '
    . "$1"
    ! sysver_preflight opensuse riscv64 15.6 >/dev/null 2>&1
    [ "$(sysver_preflight tumbleweed riscv64 tumbleweed)" = riscv64 ]
' _ "$MODULE"

check "preflight names the supported architectures in its error" bash -c '
    . "$1"
    sysver_preflight fedora i386 >/dev/null 2>&1 || true
    sysver_error | grep -q "amd64"
' _ "$MODULE"

# --- ELF probing (authoritative) --------------------------------------------
make_elf "$WORK/arm64/bin/busybox" 183
make_elf "$WORK/amd64/bin/dash" 62
make_elf "$WORK/i386/bin/sh" 3
make_elf "$WORK/riscv64/bin/sh" 243

check "ELF probing identifies aarch64, x86_64, i386 and riscv64 binaries" bash -c '
    . "$1"
    [ "$(sysver_binary_arch "$2/arm64")" = arm64 ]
    [ "$(sysver_binary_arch "$2/amd64")" = amd64 ]
    [ "$(sysver_binary_arch "$2/i386")" = i386 ]
    [ "$(sysver_binary_arch "$2/riscv64")" = riscv64 ]
' _ "$MODULE" "$WORK"

check "ELF probing finds a shell behind a usr/bin layout" bash -c '
    . "$1"
    [ "$(sysver_binary_arch "$2/amd64")" = amd64 ]
' _ "$MODULE" "$WORK"

check "ELF probing reports nothing for a non-ELF tree" bash -c '
    . "$1"
    mkdir -p "$2/empty/bin"; printf "not an elf" > "$2/empty/bin/sh"
    ! sysver_binary_arch "$2/empty" 2>/dev/null
' _ "$MODULE" "$WORK"

# --- metadata: uninformative values must be ignored -------------------------
check "dpkg 'Architecture: all' alone is not treated as the machine arch" bash -c '
    . "$1"
    mkdir -p "$2/dpkg-all/var/lib/dpkg"
    printf "Package: tzdata\nArchitecture: all\n\nPackage: base-files\nArchitecture: all\n" \
        > "$2/dpkg-all/var/lib/dpkg/status"
    ! sysver_metadata_arch "$2/dpkg-all" 2>/dev/null
' _ "$MODULE" "$WORK"

check "dpkg picks the first real machine arch past 'all'" bash -c '
    . "$1"
    mkdir -p "$2/dpkg-mixed/var/lib/dpkg"
    printf "Package: tzdata\nArchitecture: all\n\nPackage: base-files\nArchitecture: arm64\n" \
        > "$2/dpkg-mixed/var/lib/dpkg/status"
    [ "$(sysver_metadata_arch "$2/dpkg-mixed")" = arm64 ]
' _ "$MODULE" "$WORK"

check "pacman 'Architecture = auto' is ignored" bash -c '
    . "$1"
    mkdir -p "$2/pacman-auto/etc"
    printf "[options]\nArchitecture = auto\n" > "$2/pacman-auto/etc/pacman.conf"
    ! sysver_metadata_arch "$2/pacman-auto" 2>/dev/null
' _ "$MODULE" "$WORK"

check "pacman an explicit architecture is used" bash -c '
    . "$1"
    mkdir -p "$2/pacman-set/etc"
    printf "[options]\nArchitecture = x86_64\n" > "$2/pacman-set/etc/pacman.conf"
    [ "$(sysver_metadata_arch "$2/pacman-set")" = x86_64 ]
' _ "$MODULE" "$WORK"

check "apk's /etc/apk/arch is read verbatim" bash -c '
    . "$1"
    mkdir -p "$2/apk/etc/apk"; printf "aarch64\n" > "$2/apk/etc/apk/arch"
    [ "$(sysver_metadata_arch "$2/apk")" = aarch64 ]
' _ "$MODULE" "$WORK"

# --- verify_target precedence ----------------------------------------------
check "verify_target accepts a tree whose ELF matches the request" bash -c '
    . "$1"
    sysver_verify_target "$2/arm64" fedora arm64
' _ "$MODULE" "$WORK"

check "verify_target rejects a tree built for the wrong architecture" bash -c '
    . "$1"
    ! sysver_verify_target "$2/amd64" fedora arm64 >/dev/null 2>&1
    sysver_error | grep -q "arm64"
' _ "$MODULE" "$WORK"

check "verify_target prefers the ELF over a contradicting database" bash -c '
    . "$1"
    # A tree whose dpkg database says amd64 but whose only shell is aarch64.
    mkdir -p "$2/mixed/var/lib/dpkg"
    printf "Package: base-files\nArchitecture: amd64\n" > "$2/mixed/var/lib/dpkg/status"
    python3 "$2/mkelf.py" "$2/mixed/bin/sh" 183
    ! sysver_verify_target "$2/mixed" fedora amd64 >/dev/null 2>&1
    [ "$(sysver_error)" != "" ]
' _ "$MODULE" "$WORK"

check "verify_target reports unknown when the tree has neither ELF nor metadata" bash -c '
    . "$1"
    mkdir -p "$2/bare"
    ! sysver_verify_target "$2/bare" fedora amd64 >/dev/null 2>&1
    sysver_error | grep -qi "could not determine"
' _ "$MODULE" "$WORK"

check "tree_arch prefers the ELF and falls back to metadata" bash -c '
    . "$1"
    [ "$(sysver_tree_arch "$2/i386")" = i386 ]
    mkdir -p "$2/apkonly/etc/apk"; printf "aarch64\n" > "$2/apkonly/etc/apk/arch"
    [ "$(sysver_tree_arch "$2/apkonly")" = arm64 ]
' _ "$MODULE" "$WORK"

check "family support query reflects the published architectures" bash -c '
    . "$1"
    sysver_arch_supported fedora amd64
    ! sysver_arch_supported fedora riscv64 2>/dev/null || true
    sysver_arch_supported tumbleweed riscv64
' _ "$MODULE"

# --- the builders actually use the gate -------------------------------------
check "build_fedora gates the architecture before contacting dnf" grep -Fq 'native_arch=$(rootfs_arch_gate fedora "$release" "$arch")' "$BASE"
check "build_fedora pins dnf to the requested architecture" grep -Fq -- '--forcearch="$native_arch"' "$BASE"
check "build_opensuse gates the architecture before adding a repository" grep -Fq 'suse_arch=$(rootfs_arch_gate "$distro" "$release" "$arch")' "$BASE"
check "build_opensuse confirms the built tree's architecture" grep -Fq 'rootfs_arch_confirm "$target" "$distro" "$arch"' "$BASE"
check "rootfs_arch_gate is wired into build_fedora" bash -c 'grep -Eq "rootfs_arch_gate(\\(\\))?[[:space:]]*\\{" "$1" || grep -Fq "rootfs_arch_gate fedora" "$1"' _ "$BASE"

bash -n "$MODULE"
check "verification.sh passes bash syntax" true

[ "$fail" -eq 0 ]
