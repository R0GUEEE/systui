#!/usr/bin/env bash
# Configuration > File managers: one menu per layer, custom plugin installs
# validate and quote their repository, searches are literal substrings, the
# default-config action backs up what it overwrites and removals report
# truthfully.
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

# --- the menu shape ------------------------------------------------------------
check "exactly one menu_file_managers definition" \
    test "$(grep -l '^menu_file_managers() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')" = 1
check "exactly one menu_file_manager_one definition" \
    test "$(grep -l '^menu_file_manager_one() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')" = 1
check "exactly one menu_fm_plugins definition" \
    test "$(grep -l '^menu_fm_plugins() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')" = 1
check "the File Managers menu lives in 006-sysconfig.sh" grep -q '^menu_file_managers() {' "$sys"

awk '/^menu_file_managers\(\) \{/,/^}$/' "$sys" > "$tmp/menu.body"
check "the menu offers the nine file managers and back" bash -c '
    for tag in mc lf tere yazi ranger nnn vifm broot xplr back; do
        grep -q " $tag " "$1" || { echo "missing entry: $tag" >&2; exit 1; }
    done' _ "$tmp/menu.body"

awk '/^menu_file_manager_one\(\) \{/,/^}$/' "$sys" > "$tmp/one.body"
check "the per-manager menu offers the nine actions" bash -c '
    for tag in install remove configure default edit mappings plugins launch back; do
        grep -q " $tag " "$1" || { echo "missing action: $tag" >&2; exit 1; }
    done' _ "$tmp/one.body"

# --- static safety checks ------------------------------------------------------
check "custom plugin install validates the repository and destination" bash -c '
    body=$(awk "/^fm_plugins_custom\\(\\) \\{/,/^}$/" "$1")
    printf "%s" "$body" | grep -Fq "fm_plugin_valid_repo" &&
    printf "%s" "$body" | grep -Fq "fm_plugin_valid_dest" &&
    printf "%s" "$body" | grep -Fq "fm_sh_quote"' _ "$sys"
check "custom plugin install no longer interpolates the raw URL" bash -c '
    ! awk "/^fm_plugins_custom\\(\\) \\{/,/^}$/" "$1" | grep -Fq "\x27\$url\x27"' _ "$sys"
check "plugin search is a literal substring match" bash -c '
    body=$(awk "/^fm_plugins_search\\(\\) \\{/,/^}$/" "$1")
    printf "%s" "$body" | grep -Fq "index(tolower(" &&
    ! printf "%s" "$body" | grep -Eq "~ *q"' _ "$sys"
check "default configuration backs up files before overwriting" bash -c '
    body=$(awk "/^fm_write_default_config\\(\\) \\{/,/^}$/" "$1")
    printf "%s" "$body" | grep -Fq "fm_backup_config \"\$h/.config/lf/lfrc\"" &&
    printf "%s" "$body" | grep -Fq "fm_backup_config \"\$h/.config/mc/ini\"" &&
    printf "%s" "$body" | grep -Fq "fm_backup_config \"\$h/.config/yazi/yazi.toml\"" &&
    printf "%s" "$body" | grep -Fq "fm_backup_config \"\$h/.config/vifm/vifmrc\""' _ "$sys"
check "fm_home fails for an unknown user" bash -c '
    . "$1/src/core/config.sh" >/dev/null 2>&1
    . "$1/src/core/common.sh" >/dev/null 2>&1
    . "$2"
    ! fm_home definitely_no_such_user_zz >/dev/null' _ "$ROOT" "$sys"

# --- runtime: custom plugin install is not injectable -------------------------
cat > "$tmp/custom.sh" <<'CUSTOM_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"

FMHOME="$tmp/customhome"; mkdir -p "$FMHOME"
HOME="$FMHOME"; export HOME
fm_target_user() { printf 'root\n'; }
fm_home() { printf '%s\n' "$FMHOME"; }
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/custom.log"; }
fm_as_user() { bash -c "$2"; }

# hostile input must be rejected before any command runs
tui_input() { printf '%s\n' "https://github.com/ok/repo'; touch $tmp/PWNED #"; }
fm_plugins_custom lf
[ ! -e "$tmp/PWNED" ]

tui_input() { printf '%s\n' "owner/repo; touch $tmp/PWNED2"; }
fm_plugins_custom lf
[ ! -e "$tmp/PWNED2" ]

tui_input() { printf '%s\n' "owner/.."; }
fm_plugins_custom lf

# A valid repository is accepted and cloned into the manager's plugin dir.
# git is stubbed (PATH shim, so bash -c sees it) to record its arguments.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/git" <<'GITSTUB'
#!/bin/sh
if [ "${1:-}" = clone ]; then
    # git clone --depth 1 <url> <dest>
    printf 'CLONE:%s:%s\n' "$4" "$5" >> "$GIT_LOG"
    exit 0
fi
exit 0
GITSTUB
chmod +x "$tmp/bin/git"
export GIT_LOG="$tmp/git.log"
tui_input() { printf '%s\n' "https://github.com/owner/my-tool.git"; }
export PATH="$tmp/bin:$PATH"
fm_plugins_custom lf
grep -Fxq "CLONE:https://github.com/owner/my-tool.git:$FMHOME/.config/lf/plugins/my-tool" "$tmp/git.log"
[ -d "$FMHOME/.config/lf/plugins" ]
CUSTOM_EOF
: > "$tmp/custom.log"; : > "$tmp/git.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    GIT_LOG="$tmp/git.log" bash "$tmp/custom.sh" 2>/dev/null; then
    check "hostile custom repository input never reaches the shell" true
    check "hostile custom repository input is rejected with a message" \
        grep -Fq 'MSG:Invalid repository:' "$tmp/custom.log"
    check "a valid repository is cloned into the manager plugin directory" \
        grep -Fq 'CLONE:https://github.com/owner/my-tool.git:' "$tmp/git.log"
else
    check "custom plugin walk runs" false
fi

# --- runtime: search is literal ------------------------------------------------
cat > "$tmp/search.sh" <<'SEARCH_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"

fm_target_user() { printf 'root\n'; }
fm_home() { printf '%s\n' "$FMHOME"; }
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/search.log"; }
fm_plugin_registry() {
    printf 'a\tCurated\tName [square]\trepo/a\t.config/lf/plugins/a\tdesc [one]\n'
    printf 'b\tCurated\tPlain\t\trepo/b\t.config/lf/plugins/b\tplain description\n'
}
FMHOME="$tmp/searchhome"; mkdir -p "$FMHOME/.config/lf/plugins"
tui_check() { printf 'ARGS:%s\n' "$*" >> "$tmp/search.args"; printf ''; }
tui_input() { printf '%s\n' '['; }
fm_plugins_search lf
SEARCH_EOF
: > "$tmp/search.log"; : > "$tmp/search.args"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/search.sh" 2>"$tmp/search.err"; then
    check "a query with a regex metacharacter does not break search" \
        bash -c '! grep -q "bad regex" "$1"' _ "$tmp/search.err"
    check "a literal metacharacter matches only its own row" \
        bash -c 'grep -Fq "Name [square]" "$1" && ! grep -Fq "plain description" "$1"' _ "$tmp/search.args"
else
    check "search walk runs" false
fi

# --- runtime: default config backs up existing files ----------------------------
cat > "$tmp/default.sh" <<'DEFAULT_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
source "$ROOT/src/features/006-sysconfig.sh"

FMHOME="$tmp/defhome"; mkdir -p "$FMHOME/.config/lf"
HOME="$FMHOME"
printf 'set hidden false\n' > "$FMHOME/.config/lf/lfrc"
fm_target_user() { printf 'root\n'; }
fm_home() { printf '%s\n' "$FMHOME"; }
tui_msg() { :; }
fm_as_user() { bash -c "$2"; }
fm_write_default_config lf
ls "$FMHOME/.config/lf"/lfrc.systui.bak.* >/dev/null
grep -Fxq 'set hidden true' "$FMHOME/.config/lf/lfrc"
DEFAULT_EOF
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    FMHOME="$tmp/defhome" bash "$tmp/default.sh" 2>/dev/null; then
    check "default configuration backs up the existing file before overwriting" true
else
    check "default configuration backs up the existing file before overwriting" false
fi

printf '\nFile managers menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
