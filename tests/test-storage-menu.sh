#!/usr/bin/env bash
# Configuration > Storage: macOS-like front door (manage + Local Files), one
# Storage menu, exact fstab matching for noatime, and block-device / name
# validation in the destructive storage actions.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
export ROOT
FEATURES="$ROOT/src/features"
sys006="$FEATURES/006-sysconfig.sh"
sys054="$FEATURES/054-sysconfig-audit-fixes.sh"
sys103="$FEATURES/103-storage-local-files.sh"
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

# --- one effective Storage menu ------------------------------------------------
effective=$(while IFS= read -r f; do
    [ -n "$f" ] || continue
    grep -q '^menu_storage() {' "$FEATURES/$f" 2>/dev/null && last="$f"
done < "$FEATURES/.load-order"; printf '%s\n' "${last:-}")
check "the effective menu_storage is 103-storage-local-files.sh" \
    test "$effective" = "103-storage-local-files.sh"
check "the shadowed menu_storage copies are gone from 033 and 006" bash -c '
    ! grep -q "^menu_storage() {" "$1" && ! grep -q "^menu_storage() {" "$2"' _ \
    "$FEATURES/033-local-files.sh" "$sys006"
check "the unused base-menu capture is gone from 054" bash -c '
    ! grep -q "_systui_base_menu_storage_audit" "$1"' _ "$sys054"
check "033 no longer exports menu_storage" bash -c '
    ! grep -q "export -f systui_local_files_mount menu_storage" "$1"' _ "$FEATURES/033-local-files.sh"

awk '/^menu_storage\(\) \{/,/^}$/' "$sys103" > "$tmp/front.body"
check "the Storage front door offers manage, iCloud, iPhone and back" bash -c '
    for tag in manage icloud iphone back; do
        grep -q " $tag " "$1" || { echo "missing $tag"; exit 1; }
    done' _ "$tmp/front.body"
check "the manage entry opens the audited Storage menu" \
    grep -Fq '_systui_storage_before_local_files_final' "$tmp/front.body"

awk '/^menu_storage\(\) \{/,/^}$/' "$sys054" > "$tmp/manage.body"
check "the Storage management menu offers its actions" bash -c '
    for tag in list mount umount bind fstab label swap tmpfs format reserve smart usage advanced back; do
        grep -q " $tag " "$1" || { echo "missing $tag"; exit 1; }
    done' _ "$tmp/manage.body"

# --- validation wiring ----------------------------------------------------------
check "the destructive storage actions require a block device" bash -c '
    [ "$(grep -c "is not a block device" "$1")" -ge 3 ]' _ "$tmp/manage.body"
check "fstab rejects a device/source with whitespace" \
    grep -Fq 'The device/source must be one field without spaces.' "$tmp/manage.body"

awk '/^menu_storage_advanced\(\) \{/,/^}$/' "$sys006" > "$tmp/adv.body"
check "noatime matches the mountpoint as an exact fstab field" bash -c '
    grep -Fq "\$2 == mp" "$1" && ! grep -q "grep -qE" "$1"' _ "$tmp/adv.body"
check "LUKS mapper names are validated" bash -c '
    [ "$(grep -c "Invalid mapper name" "$1")" -eq 2 ]' _ "$tmp/adv.body"
check "a btrfs subvolume path must be absolute" \
    grep -Fq 'The subvolume path must be absolute.' "$tmp/adv.body"

# --- runtime: noatime hits only the exact fstab entry --------------------------
cat > "$tmp/noatime.sh" <<'NOATIME_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"

ff="$tmp/fstab"
cat > "$ff" <<'FSTAB'
# /etc/fstab test copy
UUID=aaaa /mnt/a.b ext4 defaults 0 2
UUID=bbbb /mnt/axb ext4 defaults 0 2
FSTAB
export SYSTUI_FSTAB="$ff"
INIT=systemd
ANS="$tmp/answers"
next_answer() { local a; if [ -s "$ANS" ]; then a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0; fi; printf 'back'; return 1; }
tui_menu() { next_answer; return 0; }
tui_input() { next_answer; return 0; }
tui_radio() { return 1; }
tui_yesno() { return 1; }
tui_text() { :; }
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/noatime.log"; }
mount() { :; }

printf 'noatime\n/mnt/a.b\nback\n' > "$ANS"
menu_storage_advanced
grep -Fxq 'UUID=aaaa	/mnt/a.b	ext4	defaults,noatime	0	2' "$ff"
grep -Fxq 'UUID=bbbb /mnt/axb ext4 defaults 0 2' "$ff"
ls "$ff".bak.* >/dev/null

printf 'noatime\n/mnt/a.b\nback\n' > "$ANS"
menu_storage_advanced
[ "$(grep -c noatime "$ff")" = 1 ]
NOATIME_EOF
: > "$tmp/noatime.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/noatime.sh" 2>/dev/null; then
    check "noatime edits only the exact fstab entry and keeps a backup" true
    check "a second noatime run reports it as already set" \
        grep -Fq 'MSG:Already set:noatime already present for /mnt/a.b.' "$tmp/noatime.log"
else
    check "noatime walk runs" false
fi

# --- runtime: rejected device/name never reaches cryptsetup --------------------
cat > "$tmp/luks.sh" <<'LUKS_EOF'
set -e
. "$ROOT/src/core/config.sh" >/dev/null 2>&1
. "$ROOT/src/core/tui-widgets.sh" >/dev/null 2>&1
. "$ROOT/src/core/common.sh" >/dev/null 2>&1
. "$ROOT/src/features/006-sysconfig.sh"
INIT=systemd
ANS="$tmp/lans"
next_answer() { local a; if [ -s "$ANS" ]; then a=$(head -n 1 "$ANS"); sed -i '1d' "$ANS"; printf '%s' "$a"; return 0; fi; printf 'back'; return 1; }
tui_menu() { next_answer; return 0; }
tui_input() { next_answer; return 0; }
tui_radio() { next_answer; return 0; }
tui_password() { next_answer; return 0; }
tui_yesno() { return 1; }
tui_text() { :; }
tui_msg() { printf 'MSG:%s:%s\n' "$1" "$2" >> "$tmp/luks.log"; }
run_cmd() { printf 'RUN:%s\n' "$*" >> "$tmp/luks.log"; }
cryptsetup() { printf 'CRYPTSETUP:%s\n' "$*" >> "$tmp/luks.log"; }
command() { case "$1" in -v) case "${2:-}" in cryptsetup) return 0 ;; esac ;; esac; builtin command "$@"; }

printf 'luksopen\nopen\n/dev/null\nbad/name\nback\n' > "$ANS"
menu_storage_advanced
printf 'luks\n/tmp/not-a-device\nback\n' > "$ANS"
menu_storage_advanced
LUKS_EOF
: > "$tmp/luks.log"
if SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp/systui" LOGFILE="$tmp/log" HOME="$tmp/home" \
    bash "$tmp/luks.sh" 2>/dev/null; then
    check "a mapper name with a slash is rejected before cryptsetup" \
        grep -Fq 'MSG:Invalid mapper name:' "$tmp/luks.log"
    check "a non-block device is rejected for luksFormat" \
        grep -Fq 'MSG:Invalid device:/tmp/not-a-device is not a block device.' "$tmp/luks.log"
    check "rejected inputs never run cryptsetup" \
        bash -c '! grep -q "CRYPTSETUP\|^RUN:.*cryptsetup" "$1"' _ "$tmp/luks.log"
else
    check "luks walk runs" false
fi

printf '\nStorage menu: %d failed\n' "$fail"
[ "$fail" -eq 0 ]
