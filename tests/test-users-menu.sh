#!/usr/bin/env bash
# Configuration > Users: one Users menu, a flat Advanced screen, validated
# login.defs policy values, colon-safe passwords, idempotent SSH key appends.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT
FEATURES="$ROOT/src/features"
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

# --- one Users menu; the shadowed 006 copy is gone -----------------------------
check "exactly one menu_users definition" \
    test "$(grep -l '^menu_users() {' "$FEATURES"/*.sh | wc -l | tr -d ' ')" = 1
check "menu_users lives in 054-sysconfig-audit-fixes.sh" \
    grep -q '^menu_users() {' "$FEATURES/054-sysconfig-audit-fixes.sh"
check "006 no longer carries a shadowed menu_users" \
    bash -c '! grep -q "^menu_users() {" "$1"' _ "$FEATURES/006-sysconfig.sh"

# --- flat Advanced menu --------------------------------------------------------
awk '/^menu_user_advanced\(\) \{/,/^}$/' "$FEATURES/055-sysconfig-audit-polish.sh" > "$tmp/adv.body"
check "the Advanced user settings menu is one level" bash -c '
    body=$(cat "$1")
    for tag in defaults aging umask sessions lastlog back; do
        case "$body" in *" $tag "*) ;; *) echo "missing $tag"; exit 1 ;; esac
    done
    printf "%s" "$body" | grep -Fq "sysconfig_user_policy_aging" &&
    printf "%s" "$body" | grep -Fq "sysconfig_user_policy_umask" &&
    printf "%s" "$body" | grep -Fq "sysconfig_user_show_sessions" &&
    printf "%s" "$body" | grep -Fq "sysconfig_user_show_lastlog"' _ "$tmp/adv.body"
check "the nested policy wrapper capture is gone" bash -c '
    ! grep -Rq "_systui_base_menu_user_advanced_polish" "$1"' _ "$FEATURES"

# --- login.defs policy values are validated -----------------------------------
cat > "$tmp/aging.sh" <<'AGING_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"

f="$tmp/login.defs"
printf 'PASS_MAX_DAYS\t99999\nPASS_MIN_DAYS\t0\nPASS_WARN_AGE\t7\n' > "$f"
export SYSTUI_LOGIN_DEFS="$f"
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/aging.log"; }

# a slash or & would break the sed replacement if it reached the file
tui_input() { case "$2" in *PASS_MAX_DAYS*) printf '1/2\n' ;; *PASS_MIN_DAYS*) printf '0\n' ;; *) printf '7\n' ;; esac; }
sysconfig_user_policy_aging
grep -Fxq 'PASS_MAX_DAYS	99999' "$f"

tui_input() { case "$2" in *PASS_MAX_DAYS*) printf '90\n' ;; *PASS_MIN_DAYS*) printf 'abc\n' ;; *) printf '7\n' ;; esac; }
sysconfig_user_policy_aging
grep -Fxq 'PASS_MAX_DAYS	99999' "$f"

# valid values update the file and leave a backup
tui_input() { case "$2" in *PASS_MAX_DAYS*) printf '90\n' ;; *PASS_MIN_DAYS*) printf '1\n' ;; *) printf '14\n' ;; esac; }
sysconfig_user_policy_aging
grep -Fxq 'PASS_MAX_DAYS	90' "$f"
grep -Fxq 'PASS_MIN_DAYS	1' "$f"
grep -Fxq 'PASS_WARN_AGE	14' "$f"
ls "$f".bak.* >/dev/null
AGING_EOF
: > "$tmp/aging.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/aging.sh" 2>/dev/null; then
    check "invalid aging values are rejected before sed runs" \
        grep -Fq 'MSG:Invalid:' "$tmp/aging.log"
    check "valid aging values are written with a backup" true
else
    check "aging policy walk runs" false
fi

# --- passwords with a colon are rejected --------------------------------------
check "add and passwd reject a colon in the password" bash -c '
    body=$(awk "/^menu_users\\(\\)/,/^}$/" "$1")
    [ "$(printf "%s" "$body" | grep -c "\*:\*) tui_msg \"Invalid password\"")" = 2 ]' _ "$FEATURES/054-sysconfig-audit-fixes.sh"
check "the SSH key entry is not appended twice" bash -c '
    awk "/^menu_users\\(\\)/,/^}$/" "$1" | grep -Fq "grep -Fqx -- \"\$key\""' _ "$FEATURES/054-sysconfig-audit-fixes.sh"
check "adding to a non-existent group is refused with the names" bash -c '
    awk "/^menu_users\\(\\)/,/^}$/" "$1" | grep -Fq "No such group:"' _ "$FEATURES/054-sysconfig-audit-fixes.sh"

# --- runtime walk: Advanced opens one screen; a repeated key is appended once ---
cat > "$tmp/walk.sh" <<'WALK_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
. "$ROOT/src/features/054-sysconfig-audit-fixes.sh"
. "$ROOT/src/features/055-sysconfig-audit-polish.sh"

ANS="$tmp/answers"
printf 'sshkey\nsshkey\nback\n' > "$ANS"
next_answer() { local a; if [ -s "$ANS" ]; then a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0; fi; printf 'back'; return 1; }
tui_menu() { printf '%s|%s\n' "$1" "$2" >> "$tmp/titles"; next_answer; return 0; }
tui_input() {
    case "$2" in
        *Username*) printf 'root\n' ;;
        *"public-key"*) printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKey test@example\n' ;;
        *) printf '\n' ;;
    esac
    return 0
}
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/walk.log"; }
tui_text() { :; }
tui_yesno() { return 1; }
tui_radio() { return 1; }
tui_password() { return 1; }
user_home() { printf '%s\n' "$tmp/keyhome"; }
run_cmd() { :; }

FMHOME="$tmp/keyhome"; mkdir -p "$FMHOME"
menu_users
WALK_EOF
: > "$tmp/titles"; : > "$tmp/walk.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/walk.sh" 2>/dev/null; then
    check "the Users menu title is rendered once per pass" \
        test "$(grep -c '^Users|' "$tmp/titles")" -eq 3
    check "a repeated SSH key is reported as already authorized" \
        grep -Fq 'MSG:Exists:That key is already authorized for root.' "$tmp/walk.log"
    check "the authorized_keys file holds one copy of the key" \
        test "$(grep -c 'ssh-ed25519 AAAAC3' "$tmp/keyhome/.ssh/authorized_keys")" -eq 1
else
    check "users walk runs" false
fi

printf '\nUsers menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
