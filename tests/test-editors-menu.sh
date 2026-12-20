#!/usr/bin/env bash
# Configuration > Editors: helix offered everywhere an editor list is shown,
# vim/micro configuration keeps the user's existing settings, and the micro
# plugins user guard rejects unknown users.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT
FEATURES="$ROOT/src/features"
sys="$FEATURES/006-sysconfig.sh"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp
mkdir -p "$tmp/home" "$tmp/systui"

fail=0
check() {
    local desc="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$desc"
    else printf 'not ok - %s\n' "$desc" >&2; fail=$((fail + 1)); fi
}

# --- one menu, helix offered wherever editors are listed ----------------------
check "exactly one menu_editors definition" \
    test "$(grep -l '^menu_editors() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')" = 1
check "menu_editors lives in 006-sysconfig.sh" grep -q '^menu_editors() {' "$sys"

awk '/^menu_editors\(\) \{/,/^\}/' "$sys" > "$tmp/menu_editors.body"
check "menu_editors offers the eight entries" bash -c '
    for tag in install nanocfg vimcfg nvimcfg microcfg mappings default advanced back; do
        grep -q " $tag " "$1" || { echo "missing entry: $tag" >&2; exit 1; }
    done' _ "$tmp/menu_editors.body"
check "the Editors install checklist includes helix" \
    grep -Fq 'helix "Helix ${SYSTUI_CMD_STATUS[helix]}" off' "$tmp/menu_editors.body"
check "the default-editor radio includes helix" \
    grep -Fq 'helix "helix ${SYSTUI_CMD_STATUS[helix]}" "$(est helix)"' "$tmp/menu_editors.body"
check "menu_editors refreshes helix status" \
    grep -Fq 'systui_refresh_cmd_status nano vim nvim micro emacs helix' "$tmp/menu_editors.body"

check "the catalogue Editors checklist aligns with the menu (all off, helix listed)" bash -c '
    body=$(awk "/^pkg_catalogue_cli\\(\\)/,/^}/" "$1")
    printf "%s" "$body" | grep -Fq "nano \"Nano \${SYSTUI_CMD_STATUS[nano]}\" off" &&
    printf "%s" "$body" | grep -Fq "helix \"Helix \${SYSTUI_CMD_STATUS[helix]}\" off"' _ "$sys"

# --- write_marked_block comment prefix ---------------------------------------
cat > "$tmp/marked.sh" <<'MARKED_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
f="$tmp/marked.vimrc"
printf '" keeper line\n' > "$f"
printf '%s\n' 'syntax on' | write_marked_block "$f" "vim defaults" '"'
printf '%s\n' 'set number' | write_marked_block "$f" "vim defaults" '"'
grep -Fxq '" keeper line' "$f"
grep -Fq '" >>> systui vim defaults >>>' "$f"
grep -Fq '" <<< systui vim defaults <<<' "$f"
[ "$(grep -c '>>> systui vim defaults >>>' "$f")" = 1 ]
grep -Fxq 'set number' "$f"
! grep -Fxq 'syntax on' "$f"
# a legacy hash-marked block for the same marker is folded away
g="$tmp/legacy.vimrc"
printf '# >>> systui vim defaults >>>\nsyntax on\n# <<< systui vim defaults <<<\n' > "$g"
printf '%s\n' 'set number' | write_marked_block "$g" "vim defaults" '"'
! grep -q '^# >>> systui vim defaults >>>' "$g"
[ "$(grep -c '>>> systui vim defaults >>>' "$g")" = 1 ]
MARKED_EOF
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/marked.sh" 2>/dev/null; then
    check "write_marked_block honours the comment prefix and drops the legacy hash block" true
else
    check "write_marked_block honours the comment prefix and drops the legacy hash block" false
fi
awk '/^menu_vim_plugins\(\) \{/,/^\}/' "$sys" > "$tmp/vim_plugins.body"
cat > "$tmp/vim_plugins.expect" <<'PAT'
write_marked_block "$rc" "vim plugins" '"'
PAT
check "the vim plugins block uses quote markers (hash is an Ex command in vim)" \
    grep -Fq "$(cat "$tmp/vim_plugins.expect")" "$tmp/vim_plugins.body"

# --- vimcfg keeps existing content and owns only its block ---------------------
cat > "$tmp/vimcfg.sh" <<'VIMCFG_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"

f="$tmp/vimrc.local"
printf 'set background=dark\n" hand written\n' > "$f"
ANS="$tmp/vim.answers"
printf 'vimcfg\nback\n' > "$ANS"
next_answer() { local a; if [ -s "$ANS" ]; then a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0; fi; printf 'back'; return 1; }
tui_menu() { next_answer; return 0; }
tui_check() { printf ' syntax number '; return 0; }
tui_msg() { :; }
tui_text() { :; }
tui_yesno() { return 1; }
tui_input() { return 1; }
tui_radio() { return 1; }

menu_editors
grep -Fxq 'set background=dark' "$f"
grep -Fq '" >>> systui vim defaults >>>' "$f"
grep -Fxq 'syntax on' "$f"
grep -Fxq 'set number' "$f"
VIMCFG_EOF
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    SYSTUI_VIMRC_LOCAL="$tmp/vimrc.local" bash "$tmp/vimcfg.sh" 2>/dev/null; then
    check "vimcfg keeps existing lines and writes a quote-marked managed block" true
else
    check "vimcfg keeps existing lines and writes a quote-marked managed block" false
fi

# --- micro settings: merge other keys, validate tab size ----------------------
cat > "$tmp/micro.sh" <<'MICRO_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"

f="$tmp/micro/settings.json"
mkdir -p "$(dirname "$f")"
cat > "$f" <<'JSON'
{
    "colorscheme": "dracula",
    "tabsize": 2,
    "truecolor": "on"
}
JSON
micro_settings_write "$f" 8
python3 -c "import json,sys; d=json.load(open('$f')); assert d['tabsize']==8 and d['tabstospaces'] and d['autoindent'] and d['colorscheme']=='dracula' and d['truecolor']=='on', d"
micro_settings_write "$f" 4
[ "$(grep -c '"tabsize"' "$f")" = 1 ]
! grep -q '"colorscheme": "default"' "$f"
# non-flat content is backed up before it is replaced
g="$tmp/micro/nested.json"
printf '{\n  "nested": {"a": 1},\n  "tabsize": 2\n}\n' > "$g"
micro_settings_write "$g" 6
[ -f "$g.systui.bak" ]
json_check=$(python3 -c "import json; d=json.load(open('$g')); print(d.get('tabsize'))")
[ "$json_check" = 6 ]
MICRO_EOF
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/micro.sh" 2>/dev/null; then
    check "micro settings keep other keys and back up non-flat files" true
else
    check "micro settings keep other keys and back up non-flat files" false
fi
check "microcfg rejects a non-numeric tab size" bash -c '
    awk "/microcfg\\)/,/;;/" "$1" | grep -q "Tab size must be a number"' _ "$sys"

# --- the micro plugins user guard ---------------------------------------------
cat > "$tmp/microguard.sh" <<'GUARD_EOF'
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"

micro() { :; }
export -f micro 2>/dev/null || true
user_home() { return 0; }
tui_input() { printf 'no-such-user\n'; }
tui_check() { echo "fzf"; }
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/guard.log"; }
su() { printf 'SU called\n' >> "$tmp/guard.log"; }
run_cmd() { printf 'RUNCMD %s\n' "$*" >> "$tmp/guard.log"; }

menu_micro_plugins
GUARD_EOF
: > "$tmp/guard.log"
PATH="$tmp/bin:$PATH"
mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/micro"; chmod +x "$tmp/bin/micro"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    PATH="$tmp/bin:$PATH" bash "$tmp/microguard.sh" 2>/dev/null; then
    check "micro plugins rejects an unknown user" grep -Fq 'MSG:Error:User no-such-user not found.' "$tmp/guard.log"
    check "micro plugins does not run su for an unknown user" bash -c '! grep -q "SU called\|RUNCMD" "$1"' _ "$tmp/guard.log"
else
    check "micro plugins guard walk runs" false
fi

printf '\nEditors menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
