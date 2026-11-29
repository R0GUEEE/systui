#!/usr/bin/env bash
# Dashboard guards: the collector must produce one value per field, degrade
# honestly on a host without the probes, cache per shell, and the menu must keep
# the dialog argument shape while offering the real sections.
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n src/features/dashboard.sh

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# shellcheck disable=SC1091
. src/core/tui-widgets.sh
# shellcheck disable=SC1091
. src/features/dashboard.sh

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { printf '  ok: %s\n' "$*"; }

# --- load order and launcher wiring -----------------------------------------
grep -Fxq 'dashboard.sh' src/features/.load-order || fail 'dashboard is not in the load order'
grep -Fq 'dashboard "Dashboard — system overview and status"' install.sh || fail 'launcher does not offer the dashboard'
grep -Fq 'dashboard) systui_dash_menu ;;' install.sh || fail 'launcher does not dispatch the dashboard'
pass 'manifest and launcher wiring'

# --- collector format --------------------------------------------------------
out=$(systui_dash_collect --fresh)
for key in os kernel runtime init pm mem mem_state disk disk_state load load_state \
           services network images image_size checkout; do
    printf '%s\n' "$out" | grep -q "^$key=" || fail "collector omitted $key"
done
pass 'collector emits every field'

# Every value is one line: a field with a newline would shift the layout.
lines=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
[ "$lines" -eq 16 ] || fail "collector emitted $lines lines, expected 16"
pass 'collector is one line per field'

# --- field lookup ------------------------------------------------------------
[ "$(systui_dash_field "$out" kernel)" = "$(uname -r) $(uname -m)" ] || fail 'kernel field mismatch'
[ "$(systui_dash_field "$out" missing-key)" = "" ] || fail 'unknown key returned a value'
pass 'field lookup'

# --- state words and verdict -------------------------------------------------
[ "$(systui_dash_state_word 50 disk)" = ok ] || fail '50% is not ok'
[ "$(systui_dash_state_word 90 disk)" = warning ] || fail '90% is not a warning'
[ "$(systui_dash_state_word 99 mem)" = critical ] || fail '99% is not critical'
[ "$(systui_dash_state_word n/a mem)" = unknown ] || fail 'n/a is not unknown'
[ "$(systui_dash_state_word 6 load)" = high ] || fail 'load 6 is not high'
[ "$(systui_dash_state_word 0 load)" = idle ] || fail 'load 0 is not idle'
pass 'state words'

verdict=$(systui_dash_verdict 'disk_state=critical
mem_state=ok
load_state=idle
services=3 running')
case "$verdict" in 'Disk is almost full'*) ;; *) fail "critical disk not reported: $verdict" ;; esac
verdict=$(systui_dash_verdict 'disk_state=ok
mem_state=ok
load_state=idle
services=failed: nginx.service')
case "$verdict" in *nginx*) ;; *) fail "failed service not named: $verdict" ;; esac
verdict=$(systui_dash_verdict 'disk_state=ok
mem_state=ok
load_state=idle
services=3 running')
[ "$verdict" = 'No immediate problems detected.' ] || fail "healthy verdict wrong: $verdict"
pass 'verdict prioritisation'

# --- missing /proc and tools degrade instead of aborting ---------------------
(
    # Reads that fail must degrade, not abort. The probe is stubbed rather
    # than the PATH: removing coreutils from PATH also breaks the assertions.
    systui_dash_mem_percent() { printf 'n/a\n'; }
    systui_dash_field() { local t="$1" k="$2" l; while IFS= read -r l; do case "$l" in "$k="*) printf '%s\n' "${l#*=}"; return 0;; esac; done <<EOF
$t
EOF
return 0; }
    unset SYSTUI_DASH_CACHE SYSTUI_DASH_CACHE_AT
    out=$(systui_dash_collect --fresh)
    [ "$(systui_dash_field "$out" mem)" = 'n/a%' ] || { echo "mem=$out" >&2; exit 1; }
    case "$(systui_dash_field "$out" mem_state)" in unknown) ;; *) exit 1 ;; esac
) || fail 'collector did not degrade without probes'
pass 'degrades without probes'

# --- caching -----------------------------------------------------------------
SYSTUI_DASH_TTL=30
systui_dash_collect --fresh >/dev/null
SYSTUI_DASH_CACHE="os=cached
kernel=cached
runtime=cached
init=cached
pm=cached
mem=1%
mem_state=ok
disk=1%
disk_state=ok
load=0
load_state=idle
services=0 running
network=none
images=0
image_size=0 KiB
checkout=not checked out"
SYSTUI_DASH_CACHE_AT=${SECONDS:-0}
second=$(systui_dash_collect)
[ "$second" = "$SYSTUI_DASH_CACHE" ] || fail 'a warm cache was not reused'
[ "$(systui_dash_field "$second" os)" = cached ] || fail 'cached value not returned'
systui_dash_invalidate
[ -z "$SYSTUI_DASH_CACHE" ] || fail 'invalidate kept the cache'
pass 'per-shell cache'

# --- renderer ----------------------------------------------------------------
SYSTUI_DASH_CACHE="os=Test OS
kernel=6.0 aarch64
runtime=ish-aok
init=openrc
pm=apk
mem=42%
mem_state=ok
disk=71%
disk_state=ok
load=0.4
load_state=idle
services=5 running
network=10.0.0.2
images=2
image_size=48 MiB
checkout=present"
SYSTUI_DASH_CACHE_AT=${SECONDS:-0}
SYSTUI_DASH_TTL=30
text=$(systui_dash_text "$SYSTUI_DASH_CACHE")
for want in 'Host       : Test OS' 'Kernel     : 6.0 aarch64' 'Memory     : 42% used (ok)' \
            'Disk /     : 71% used (ok)' 'Guests     : 2 image(s), 48 MiB' 'Checkout: present' \
            'No immediate problems detected.'; do
    printf '%s\n' "$text" | grep -Fq "$want" || fail "renderer lost: $want"
done
pass 'renderer'

# --- menu shape --------------------------------------------------------------
(
    tui_capture_menu() {
        local dest="$1"; shift 2
        [ $(( $# % 2 )) -eq 0 ] || { echo "odd pairs: $#" >&2; exit 9; }
        printf '%s\n' "$@" > "$T/dash-args"
        printf -v "$dest" '%s' back
    }
    SYSTUI_DASH_TTL=30
    systui_dash_menu
)
for tag in health rootfs ish_aok packages config refresh back; do
    grep -Fxq "$tag" "$T/dash-args" || fail "dashboard lacks $tag"
done
# The menu text is several lines; entries start after the first blank line.
# The menu text ends at the first blank line; each tag is followed by its
# description, so halving the remaining non-empty lines counts entries.
entries=0
seen=0
while IFS= read -r line; do
    if [ "$seen" -eq 1 ] && [ -n "$line" ]; then entries=$((entries + 1)); fi
    [ -z "$line" ] && seen=1
done < "$T/dash-args"
entries=$((entries / 2))
[ "$entries" -le 14 ] || fail "dashboard has $entries entries; more than the dialog shows"
pass 'dashboard menu shape'

# --- main menu ---------------------------------------------------------------
(
    tui_menu() { printf 'quit\n'; }
    main_menu
)
pass 'main menu quits cleanly'

echo 'Dashboard tests passed'
