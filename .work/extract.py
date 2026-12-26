from pathlib import Path as P

root = P('/root/systui')
p = root / 'src/features/003-rootfs.sh'
lines = p.read_text().splitlines(keepends=True)
start = 4848 - 1   # build_debfamily
end = 5909 - 1     # before rootfs_bedrock_strata_menu
block = ''.join(lines[start:end])
header = '''#!/usr/bin/env bash
# shellcheck shell=bash
# Rootfs builder — authoritative per-distribution bootstrap implementations.
# Extracted from feature 003 so the build engine is a standalone, testable
# module in src/rootfs/. Loaded by 003-rootfs.sh after its helpers are defined.
#
# Backends: debfamily (debootstrap/mmdebstrap/cdebootstrap/multistrap),
# Alpine (apk.static), Arch (pacstrap/arch-bootstrap/alarm-tarball),
# Fedora (dnf --installroot), openSUSE (zypper --root), Gentoo (stage3),
# Void (ROOTFS tarball), Bedrock (Debian base + hijack).

'''
out = root / 'src/rootfs/bootstrap.sh'
out.write_text(header + block)
p.write_text(''.join(lines[:start]) + '''# The per-distribution bootstrap implementations live in src/rootfs/bootstrap.sh.
# shellcheck source=../rootfs/bootstrap.sh
. "${BASH_SOURCE[0]%/*}/../rootfs/bootstrap.sh" || return 1

''' + ''.join(lines[end:]))
print('extracted', len(block.splitlines()), 'lines')
