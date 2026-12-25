#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
F="$ROOT/src/features/105-archlinuxarm-download.sh"
LOAD="$ROOT/src/features/.load-order"

bash -n "$F"
grep -Fqx '105-archlinuxarm-download.sh' "$LOAD"
# The repair goes to HTTPS first (both the official rootfs host and a mirror
# that presents a valid certificate for its own name); plain HTTP is only a
# fallback when the caller started from an http:// URL.
grep -Fq "https://os.archlinuxarm.org" "$F"
grep -Fq 'https://ca.us.mirror.archlinuxarm.org' "$F"
! grep -Fq -- '--insecure' "$F"
! grep -Fq -- ' -k ' "$F"

source "$F"
out=$(systui_archlinuxarm_url_candidates 'https://mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz')
grep -qx 'https://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz' <<<"$out"
grep -qx 'https://ca.us.mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz' <<<"$out"
# https first
[ "$(printf '%s\n' "$out" | head -n1)" = 'https://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz' ]

printf 'ok - Arch Linux ARM download endpoint repair\n'
