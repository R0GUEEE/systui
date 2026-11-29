#!/usr/bin/env bash
# TUI presentation guards: theme selection, the hint footer and the single
# widget spawn point. These are what a user notices on a light terminal or a
# narrow iSH screen, and they are easy to break without a test.
set -euo pipefail
cd "$(dirname "$0")/.."
FILE=src/core/tui-widgets.sh
bash -n "$FILE"
[ -f "$FILE" ] || { echo 'missing tui core' >&2; exit 1; }
pass() { printf '  ok: %s\n' "$*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# shellcheck disable=SC1091
# shellcheck disable=SC1090
. "$FILE"

# --- every widget goes through one spawn point -------------------------------
n=$(grep -c 'systui_tui_run --' "$FILE" || true)
[ "$n" -eq 10 ] || fail "expected 10 widgets on systui_tui_run, found $n"
# The spawn helper itself is the only place $DIALOG may be executed.
others=$(grep -nE '^[[:space:]]*"?\$\{?DIALOG' "$FILE" | grep -v -- '--backtitle "$BACKTITLE" $theme' || true)
[ -z "$others" ] || fail "unexpected \$DIALOG use: $others"
pass 'single spawn point'

# --- theme selection ---------------------------------------------------------
export SYSTUI_TUI_THEME=dark
[ "$(tui_theme_options)" = '--theme dark' ] || fail 'dark theme not selected'
export SYSTUI_TUI_THEME=light
[ "$(tui_theme_options)" = '--theme light' ] || fail 'light theme not selected'
export SYSTUI_TUI_THEME=auto
[ "$(tui_theme_options)" = '--theme auto' ] || fail 'auto theme not selected'
export SYSTUI_TUI_THEME=none
[ -z "$(tui_theme_options)" ] || fail 'none still emits options'
export SYSTUI_TUI_THEME=purple
[ "$(tui_theme_options)" = '--theme auto' ] || fail 'unknown theme does not fall back to auto'
export SYSTUI_TUI_THEME=dark SYSTUI_TUI_DISABLE=theme
[ -z "$(tui_theme_options)" ] || fail 'disable switch ignored'
unset SYSTUI_TUI_THEME SYSTUI_TUI_DISABLE
pass 'theme selection'

# --- hint footer -------------------------------------------------------------
export SYSTUI_TUI_HINTS=1
hint=$(tui_hint_line Open)
case "$hint" in *Open*) ;; *) fail "hint lost the enter label: $hint" ;; esac
case "$hint" in *Esc*) ;; *) fail 'hint does not name Esc' ;; esac
export SYSTUI_TUI_HINTS=0
[ -z "$(tui_hint_line Open)" ] || fail 'hints could not be disabled'
unset SYSTUI_TUI_HINTS
[ "$(tui_hint_line Open 'extra bit')" = 'extra bit' ] && fail 'extra text replaced the hint'
case "$(tui_hint_line Open 'extra bit')" in *'extra bit') ;; *) fail 'extra text missing' ;; esac
pass 'hint footer'

# --- a widget passes them through in order -----------------------------------
# A recorder DIALOG shows exactly what the child would have run.
REC=$PWD/tests/.tui-rec.$$
cat > "$REC" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "${TUI_REC_OUT:?}"
EOF
chmod +x "$REC"
cleanup() { rm -f "$REC" "$REC".*; }
trap cleanup EXIT
export TUI_REC_OUT="$REC.ok"
export DIALOG="$REC" SYSTUI_TUI_THEME=light SYSTUI_TUI_HINTS=1 BACKTITLE='test · systui'
tui_msg 'Title' 'Body'
line=$(cat "$TUI_REC_OUT")
case "$line" in
    '--backtitle test · systui --theme light --title Title --msgbox Body '*) ;;
    *) fail "widget option order changed: $line" ;;
esac
pass 'widget option order'

# --- narrow terminals keep a usable list -------------------------------------
LINES=24 COLUMNS=80
tui_refresh_terminal_size
tui_geometry menu >/dev/null
[ "$TUI_LIST" -ge 4 ] || fail 'list shrank below 4 on an 80x24 screen'
[ $((TUI_H - 2)) -ge "$TUI_LIST" ] || fail 'list does not fit in the dialog height'
pass 'narrow-screen geometry'

echo 'TUI presentation tests passed'
