#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export SYSTUI_CONFIG_DIR="$tmp/cfg" SYSTUI_TMP_ROOT="$tmp" SYSTUI_LOGFILE="$tmp/log"
. "$ROOT/src/core/config.sh"
set_config abc one
[ "$(get_config 'a.*' fallback)" = fallback ]
[ "$(get_config abc fallback)" = one ]
[ "$(get_config absent fallback)" = fallback ]
if set_config multiline $'a\nsecond=yes'; then echo 'accepted newline' >&2; exit 1; fi
[ "$(get_config second fallback)" = fallback ]
if set_config 'a.*' invalid; then echo 'accepted invalid key' >&2; exit 1; fi
printf 'prefix=before\n' > "$SYSTUI_CONFIG_DIR/config"
set_config abc updated
[ "$(get_config prefix)" = before ]
[ "$(get_config abc)" = updated ]
printf 'ok: literal keys and atomic single-line settings\n'
