#!/usr/bin/env bash
# Every debfamily bootstrap must carry ca-certificates: a minbase tree has no
# CA bundle, so the first HTTPS index fetch fails verification.
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
fail() { echo "FAIL: $*" >&2; exit 1; }
export SYSTUI_LIBDIR="$ROOT" LOGFILE=/dev/null SYSTUI_TMP=/tmp
# shellcheck disable=SC1090
. "$ROOT/src/features/003-rootfs.sh" 2>/dev/null || true
declare -F rootfs_backend_require_ca_include >/dev/null || fail 'guard function is missing'

run_guard() { # <initial include> -> include after the guard
    ROOTFS_BACKEND_INCLUDE="$1"
    rootfs_backend_require_ca_include
    printf '%s\n' "$ROOTFS_BACKEND_INCLUDE"
}

out=$(run_guard "")
[ "$out" = ca-certificates ] || fail "empty include gave '$out'"

out=$(run_guard "vim curl")
case " $out " in *" ca-certificates "*) ;; *) fail "ca-certificates missing from '$out'" ;; esac
case " $out " in *" vim "*) ;; *) fail "vim dropped: '$out'" ;; esac
case " $out " in *" curl "*) ;; *) fail "curl dropped: '$out'" ;; esac

out=$(run_guard "ca-certificates vim")
count=0
for w in $out; do [ "$w" = ca-certificates ] && count=$((count + 1)); done
[ "$count" -eq 1 ] || fail "ca-certificates duplicated: '$out'"

echo 'ok: every debfamily bootstrap carries ca-certificates, without duplicates'
