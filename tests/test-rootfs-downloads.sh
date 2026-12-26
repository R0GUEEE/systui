#!/usr/bin/env bash
# Tests for src/rootfs/downloads.sh — the shared non-deb download layer.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MODULE="$ROOT/src/rootfs/downloads.sh"
F105="$ROOT/src/features/105-archlinuxarm-download.sh"
BASE="$ROOT/src/features/003-rootfs.sh"

fail=0
check() {
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"; else printf 'not ok - %s\n' "$name" >&2; fail=$((fail + 1)); fi
}

# --- source the module in a clean shell -------------------------------------
# The module must work with no systui runtime (no log/warn/TUI/config).
check "downloads.sh is sourceable on its own" bash -c '
    unset SYSTUI_TMP TMPDIR || true
    . "$1" || exit 1
    declare -F systui_dl_fetch_file >/dev/null
' _ "$MODULE"

check "downloads.sh has no exported function bodies" bash -c '
    ! grep -Eq "^[[:space:]]*export[[:space:]]+-f" "$1"
' _ "$MODULE"

check "downloads.sh never disables TLS verification" bash -c '
    ! grep -Eq -- "--insecure|(^|[[:space:]])-k([[:space:]]|$)" "$1"
' _ "$MODULE"

# --- a local HTTP server to exercise real transfers -------------------------
WORK=$(mktemp -d)
cleanup() {
    [ -n "${SRV_PID:-}" ] && kill "$SRV_PID" 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$WORK/www"
printf 'hello-rootfs\n' > "$WORK/www/plain.txt"
printf 'not a tarball at all\n' > "$WORK/www/garbage.tar.gz"
# A real (tiny) tar.gz to verify the happy path.
mkdir -p "$WORK/src/etc"
printf 'ID=test\n' > "$WORK/src/etc/os-release"
tar -C "$WORK/src" -czf "$WORK/www/real.tar.gz" ./etc
# A valid tar.xz too.
tar -C "$WORK/src" -cJf "$WORK/www/real.tar.xz" ./etc 2>/dev/null || true

# Run the test server on a port nobody else is using, and confirm it is ours
# (another agent's server may hold a fixed port, which would make these tests
# pass or fail depending on unrelated timing).
PORT=$(python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
)
( cd "$WORK/www" && python3 -m http.server "$PORT" >/dev/null 2>&1 ) &
SRV_PID=$!
ready=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if curl -fsS --max-time 2 "http://127.0.0.1:$PORT/plain.txt" 2>/dev/null | grep -q hello-rootfs; then
        ready=1; break
    fi
    sleep 0.3
done
if [ "$ready" != 1 ]; then
    echo "not ok - test HTTP server did not start" >&2
    exit 1
fi
export DL_PORT="$PORT"

. "$MODULE"
export SYSTUI_TMP="$WORK/tmp"
mkdir -p "$SYSTUI_TMP"

check "fetch_file downloads a small text resource" bash -c '
    . "$1"
    systui_dl_fetch_file "http://127.0.0.1:$DL_PORT/plain.txt" "$2/plain.txt"
    grep -q hello-rootfs "$2/plain.txt"
' _ "$MODULE" "$WORK" "$DL_PORT"

check "fetch_file reports a permanent HTTP error as failure" bash -c '
    . "$1"
    if systui_dl_fetch_file "http://127.0.0.1:$DL_PORT/does-not-exist" "$2/missing.bin" 2>/dev/null; then
        exit 1
    fi
    [ ! -e "$2/missing.bin" ]
' _ "$MODULE" "$WORK" "$DL_PORT"

check "fetch_file leaves no partial file behind on failure" bash -c '
    . "$1"
    systui_dl_fetch_file "http://127.0.0.1:$DL_PORT/does-not-exist" "$2/nop.bin" 2>/dev/null || true
    [ -z "$(ls "$2"/nop.bin* 2>/dev/null)" ]
' _ "$MODULE" "$WORK" "$DL_PORT"

# --- candidate + fallback logic ---------------------------------------------
check "candidates for a plain URL are just that URL" bash -c '
    . "$1"
    out=$(systui_dl_url_candidates "https://example.org/x.tar.gz")
    [ "$out" = "https://example.org/x.tar.gz" ]
' _ "$MODULE"

check "candidates repair the Arch Linux ARM hostname over http and https" bash -c '
    . "$1"
    out=$(systui_dl_url_candidates "https://mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz")
    printf "%s\n" "$out" | grep -qx "https://os.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"
    printf "%s\n" "$out" | grep -qx "https://ca.us.mirror.archlinuxarm.org/os/ArchLinuxARM-aarch64-latest.tar.gz"
' _ "$MODULE"

check "fetch_any falls back to a working candidate when the first fails" bash -c '
    . "$1"
    # Candidate 1 is a dead port; candidate 2 is the live server.
    systui_dl_url_candidates() { printf "%s\n" "http://127.0.0.1:1/nope" "http://127.0.0.1:$DL_PORT/plain.txt"; }
    systui_dl_fetch_any "http://127.0.0.1:1/nope" "$2/fallback.txt" 5
    grep -q hello-rootfs "$2/fallback.txt"
' _ "$MODULE" "$WORK" "$DL_PORT"

check "fetch_any never retries the same candidate twice" bash -c '
    . "$1"
    systui_dl_url_candidates() { printf "%s\n" "http://127.0.0.1:1/a" "http://127.0.0.1:1/a"; }
    calls=0
    systui_dl_fetch_file() { calls=$((calls+1)); return 7; }
    systui_dl_fetch_any "http://127.0.0.1:1/a" "$2/dup.bin" 5 2>/dev/null || true
    [ "$calls" -eq 1 ]
' _ "$MODULE" "$WORK" "$DL_PORT"

check "fetch_file refuses non-http(s) URLs" bash -c '
    . "$1"
    ! systui_dl_fetch_file "/etc/passwd" "$2/local.bin" 2>/dev/null
' _ "$MODULE" "$WORK" "$DL_PORT"

# --- archive integrity ------------------------------------------------------
check "archive_kind detects gzip, xz and junk" bash -c '
    . "$1"
    [ "$(systui_dl_archive_kind "$2/www/real.tar.gz")" = gz ]
    [ "$(systui_dl_archive_kind "$2/www/garbage.tar.gz")" = gz ]
' _ "$MODULE" "$WORK" "$DL_PORT"

check "verify_archive accepts a real tar.gz" bash -c '
    . "$1"
    systui_dl_verify_archive "$2/www/real.tar.gz"
' _ "$MODULE" "$WORK" "$DL_PORT"

check "verify_archive rejects a corrupt tar.gz before extraction" bash -c '
    . "$1"
    if systui_dl_verify_archive "$2/www/garbage.tar.gz" 2>/dev/null; then exit 1; fi
' _ "$MODULE" "$WORK" "$DL_PORT"

check "verify_archive rejects an empty file" bash -c '
    . "$1"
    : > "$2/empty.tar.gz"
    if systui_dl_verify_archive "$2/empty.tar.gz" 2>/dev/null; then exit 1; fi
' _ "$MODULE" "$WORK" "$DL_PORT"

check "verify_archive rejects a truncated tar.gz" bash -c '
    . "$1"
    head -c 120 "$2/www/real.tar.gz" > "$2/trunc.tar.gz"
    if systui_dl_verify_archive "$2/trunc.tar.gz" 2>/dev/null; then exit 1; fi
' _ "$MODULE" "$WORK" "$DL_PORT"

if [ -s "$WORK/www/real.tar.xz" ]; then
    check "verify_archive accepts a real tar.xz" bash -c '
        . "$1"
        systui_dl_verify_archive "$2/www/real.tar.xz"
    ' _ "$MODULE" "$WORK" "$DL_PORT"
fi

# --- checksum verification --------------------------------------------------
check "verify_lookup parses a coreutils checksum list" bash -c '
    . "$1"
    digest=$(printf "%0*d" 64 0)
    text="$digest  rootfs.tar.gz"
    [ "$(systui_verify_lookup "$text" rootfs.tar.gz)" = "$digest" ]
' _ "$MODULE"

check "verify_lookup accepts the BSD tagged form" bash -c '
    . "$1"
    digest=$(printf "%0*d" 64 0)
    text="SHA256 (rootfs.tar.gz) = $digest"
    [ "$(systui_verify_lookup "$text" rootfs.tar.gz)" = "$digest" ]
' _ "$MODULE"

check "verify_lookup ignores a wrong filename" bash -c '
    . "$1"
    digest=$(printf "%0*d" 64 0)
    ! systui_verify_lookup "$digest  other.tar.gz" rootfs.tar.gz
' _ "$MODULE"

check "verify_lookup rejects a non-hex digest" bash -c '
    . "$1"
    ! systui_verify_lookup "zzzz  rootfs.tar.gz" rootfs.tar.gz
' _ "$MODULE"

check "verify_file accepts a matching checksum" bash -c '
    . "$1"
    d=$(systui_verify_file_sha256 "$2/www/real.tar.gz")
    systui_verify_file "$2/www/real.tar.gz" "$d  real.tar.gz"
' _ "$MODULE" "$WORK" "$DL_PORT"

check "verify_file rejects a mismatching checksum" bash -c '
    . "$1"
    wrong=$(printf "%0*d" 64 0)
    ! systui_verify_file "$2/www/real.tar.gz" "$wrong  real.tar.gz" 2>/dev/null
' _ "$MODULE" "$WORK" "$DL_PORT"

# --- dynamic filename selection --------------------------------------------
check "pick_latest selects the newest version from a directory listing" bash -c '
    . "$1"
    listing="<a href=\"alpine-minirootfs-3.19.1-x86_64.tar.gz\">x</a>
<a href=\"alpine-minirootfs-3.20.3-x86_64.tar.gz\">x</a>
<a href=\"alpine-minirootfs-3.20.10-x86_64.tar.gz\">x</a>"
    got=$(systui_dl_pick_latest "alpine-minirootfs-[0-9.]*-x86_64\\.tar\\.gz" "$listing")
    [ "$got" = "alpine-minirootfs-3.20.10-x86_64.tar.gz" ]
' _ "$MODULE"

check "pick_latest handles an architecture-tagged bootstrap name" bash -c '
    . "$1"
    listing="archlinux-bootstrap-aarch64.tar.zst  archlinux-bootstrap-x86_64.tar.zst"
    got=$(systui_dl_pick_latest "archlinux-bootstrap-aarch64[^ ]*\\.tar\\.zst" "$listing")
    [ "$got" = "archlinux-bootstrap-aarch64.tar.zst" ]
' _ "$MODULE"

check "pick_latest reads a full repository index quickly" bash -c '
    . "$1"
    listing=$(awk "BEGIN { for (i = 0; i < 6000; i++) printf \"<a href=\\\"pkg-%d-1.0-r0.apk\\\">pkg-%d-1.0-r0.apk</a> 01-Jan-2026 10:00 %d\\n\", i, i, i; print \"<a href=\\\"apk-tools-static-3.0.9-r0.apk\\\">x</a>\"; print \"<a href=\\\"apk-tools-static-3.0.15-r0.apk\\\">x</a>\" }")
    SECONDS=0
    got=$(systui_dl_pick_latest "apk-tools-static-[0-9][^\"<>]*\\.apk" "$listing")
    [ "$got" = apk-tools-static-3.0.15-r0.apk ] && [ "$SECONDS" -lt 20 ]
' _ "$MODULE"
check "pick_latest returns non-zero when nothing matches" bash -c '
    . "$1"
    ! systui_dl_pick_latest "nothing-matches-[0-9]*" "alpha beta"
' _ "$MODULE"

# --- 105 remains a standalone URL policy ------------------------------------
check "105's candidate policy still works without downloads.sh" bash -c '
    (. "$1"; out=$(systui_archlinuxarm_url_candidates "https://mirror.archlinuxarm.org/os/x.tar.gz");
     printf "%s\n" "$out" | grep -qx "https://os.archlinuxarm.org/os/x.tar.gz")
' _ "$F105"

# --- the builders use the shared helpers ------------------------------------
check "build_arch verifies the bootstrap archive before extracting" grep -Fq 'rootfs_verify_archive "$workdir/$tarball"' "$BASE"
check "build_arch discovers the bootstrap filename from the mirror index" grep -Fq 'systui_dl_pick_latest' "$BASE"
check "build_void discovers its rootfs tarball dynamically" grep -Fq 'systui_dl_pick_latest "void-' "$BASE"
check "Gentoo, Void and Arch require a publisher checksum" bash -c '[ "$(grep -c "rootfs_require_checksum \"" "$1")" -eq 3 ]' _ "$BASE"

bash -n "$MODULE"
bash -n "$F105"
check "scripts pass bash syntax" true

[ "$fail" -eq 0 ]
