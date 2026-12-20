#!/usr/bin/env bash
# Configuration > Shells: one direct front door, one default-shell setter,
# purpose-aware user prompts and the readline entry routed to the mappings view.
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

# --- one front door ----------------------------------------------------------
check "exactly one menu_shells definition" \
    test "$(grep -l '^menu_shells() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')" = 1
check "menu_shells lives in 006-sysconfig.sh" grep -q '^menu_shells() {' "$sys"
check "the effective menu_shell_hierarchy is the one in 108" bash -c '
    grep -q "^menu_shell_hierarchy() {" "$1/108-tmux-shells-menu-integration.sh" &&
    ! grep -Eq "^menu_shell_hierarchy\(\) \{" \
        "$1/060-sysconfig-shell-runtime-command.sh" \
        "$1/073-sysconfig-init-service-manager.sh" \
        "$1/076-sysconfig-init-routing.sh" &&
    [ "$(grep -l "^menu_shell_hierarchy() {" "$1"/*.sh | sort | tail -n 1)" = "$1/108-tmux-shells-menu-integration.sh" ]' _ "$FEATURES"
check "no wrapper capture of menu_shells remains" bash -c '
    ! grep -REq "_systui_shells_before_tmux_overhaul|_systui_base_menu_shells_initlogin" "$1"' _ "$FEATURES"
check "the login-init wrapper menu is gone" bash -c '
    ! grep -Eq "^menu_shell_init_login\(\)|^menu_shell_init_login \(\)" "$1"/*.sh' _ "$FEATURES"

awk '/^menu_shells\(\) \{/,/^\}/' "$sys" > "$tmp/menu_shells.body"
check "menu_shells offers the nine direct entries" bash -c '
    for tag in managers config aliases mappings plugins tmux readline default advanced back; do
        grep -q " $tag " "$1" || { echo "missing entry: $tag" >&2; exit 1; }
    done
    ! grep -q "logininit" "$1"' _ "$tmp/menu_shells.body"
check "the tmux entry opens the consolidated tmux manager" \
    grep -Fq 'menu_tmux_manager' "$tmp/menu_shells.body"
check "the readline entry opens the global mappings view" \
    grep -Fq 'readline) menu_shell_mappings global ;;' "$tmp/menu_shells.body"
check "the mappings menu accepts a pre-selected layer" \
    grep -q '^menu_shell_mappings() { # \[bash|zsh|fish|global\]' "$sys"

# --- one default-shell setter -------------------------------------------------
check "sysconfig_shell_set_user delegates to menu_set_default_shell" \
    grep -Fq 'sysconfig_shell_set_user() { menu_set_default_shell "$@"; }' \
    "$FEATURES/058-sysconfig-shell-init-login.sh"
check "menu_set_default_shell also lists executable /etc/shells entries" bash -c '
    awk "/^menu_set_default_shell\\(\\)/,/^}/" "$1" | grep -q "done < /etc/shells"' _ "$sys"
check "menu_set_default_shell sets the shell with usermod or chsh" bash -c '
    body=$(awk "/^menu_set_default_shell\\(\\)/,/^}/" "$1")
    printf "%s" "$body" | grep -q "usermod -s" &&
    printf "%s" "$body" | grep -q "chsh -s" &&
    printf "%s" "$body" | grep -q "Add to /etc/shells"' _ "$sys"
check "the dropped sysconfig_shell_for_user helper is gone" bash -c '
    ! grep -Rq "sysconfig_shell_for_user" "$1"' _ "$FEATURES"

# --- purpose-aware user prompts ------------------------------------------------
check "the shell target helper takes the purpose for its prompt" \
    grep -Fq 'tui_input "User" "Configure $what for which user?"' "$sys"
check "shellcfg_target passes its purpose through" \
    grep -Fq 'shell_plugin_target "${1:-shell configuration}"' "$sys"
check "the alias manager asks for an aliases target user" \
    grep -Fq 'shellcfg_target "aliases"' "$sys"

# --- runtime walks -------------------------------------------------------------
cat > "$tmp/walk.sh" <<'WALK_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/058-sysconfig-shell-init-login.sh"

ANS="$tmp/answers"
printf 'tmux\nreadline\nback\n' > "$ANS"
next_answer() {
    local a
    if [ -s "$ANS" ]; then
        a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0
    fi
    printf 'back'; return 1
}
tui_menu() { printf '%s\n' "$1" > "$tmp/last.title"; next_answer; return 0; }
tui_input() { next_answer; return 0; }
tui_radio() { return 1; }
tui_msg() { :; }
tui_text() { :; }
tui_yesno() { return 1; }
menu_tmux_manager() { printf 'tmux-manager\n' >> "$tmp/calls"; }
menu_shell_mappings() { printf 'mappings:%s\n' "${1:-}" >> "$tmp/calls"; }

menu_shells
WALK_EOF
: > "$tmp/calls"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" \
    HOME="$tmp/home" DIALOG=true TERM=xterm bash "$tmp/walk.sh" 2>/dev/null; then
    check "menu_shells opens directly on the Shells menu" grep -Fxq 'Shells' "$tmp/last.title"
    check "choosing tmux opens the tmux manager" grep -Fxq 'tmux-manager' "$tmp/calls"
    check "choosing readline routes to the global mappings view" grep -Fxq 'mappings:global' "$tmp/calls"
else
    check "menu_shells walk runs" false
fi

cat > "$tmp/prompt.sh" <<'PROMPT_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
tui_input() { printf '%s\n' "$2" >> "$tmp/prompts"; printf 'root\n'; }
user_home() { printf '/root\n'; }
shellcfg_target "aliases" >/dev/null
shellcfg_target >/dev/null
shell_plugin_target >/dev/null
PROMPT_EOF
: > "$tmp/prompts"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" \
    HOME="$tmp/home" bash "$tmp/prompt.sh" 2>/dev/null; then
    check "the alias manager prompt names aliases" grep -Fxq 'Configure aliases for which user?' "$tmp/prompts"
    check "the config manager prompt names shell configuration" grep -Fxq 'Configure shell configuration for which user?' "$tmp/prompts"
    check "the plugins manager prompt names shell plugins" grep -Fxq 'Configure shell plugins for which user?' "$tmp/prompts"
else
    check "prompt walk runs" false
fi

cat > "$tmp/setter.sh" <<'SETTER_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/058-sysconfig-shell-init-login.sh"
menu_set_default_shell() { printf 'canonical\n' >> "$tmp/setter.calls"; }
sysconfig_shell_set_user
SETTER_EOF
: > "$tmp/setter.calls"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" \
    HOME="$tmp/home" bash "$tmp/setter.sh" 2>/dev/null; then
    check "sysconfig_shell_set_user calls the canonical setter" grep -Fxq 'canonical' "$tmp/setter.calls"
else
    check "setter delegation walk runs" false
fi

printf '\nShells menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
