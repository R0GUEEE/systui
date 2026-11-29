#!/bin/bash
# systui — home dashboard.
#
# The main menu used to be four labels with a one-line detection header. This
# module turns it into a status screen: one collector (systui_dash_collect)
# probes the host once per redraw, and one renderer (systui_dash_menu) draws the
# result with real actions. Probing and drawing are separate functions so the
# collector can be tested without a terminal, and every probe is optional: a
# missing tool degrades to "n/a" instead of aborting the screen.
#
# Nothing heavy runs here. Package integrity and failed-service checks live in
# System Health where they belong; this screen only reads what is already cheap
# (os-release, /proc, df, package counts that the platform layer cached).

# Per-shell memo so a redraw does not re-stat the same paths.
SYSTUI_DASH_CACHE=""
SYSTUI_DASH_CACHE_AT=0

systui_dash_cache_ttl() {
    local ttl="${SYSTUI_DASH_TTL:-2}"
    case "$ttl" in ''|*[!0-9]*) ttl=2 ;; esac
    printf '%s\n' "$ttl"
}

systui_dash_invalidate() {
    SYSTUI_DASH_CACHE=""
    SYSTUI_DASH_CACHE_AT=0
}

# --- individual probes -------------------------------------------------------
# Each prints exactly one line, never fails, and never blocks on the network.

systui_dash_os() {
    local name=""
    if [ -r /etc/os-release ]; then
        name=$(
            # shellcheck disable=SC1091
            . /etc/os-release 2>/dev/null
            printf '%s' "${PRETTY_NAME:-${NAME:-Linux}}"
        )
    fi
    [ -n "$name" ] || name="$(uname -s 2>/dev/null || printf 'Linux')"
    printf '%s\n' "$name"
}

systui_dash_kernel() {
    printf '%s %s\n' "$(uname -r 2>/dev/null || printf '?')" "$(uname -m 2>/dev/null || printf '?')"
}

systui_dash_mem_percent() {
    local t=0 a=0
    if [ -r /proc/meminfo ]; then
        t=$(awk '/^MemTotal:/{print $2; exit}' /proc/meminfo 2>/dev/null)
        a=$(awk '/^MemAvailable:/{print $2; exit}' /proc/meminfo 2>/dev/null)
    fi
    case "$t" in ''|*[!0-9]*) t=0 ;; esac
    case "$a" in ''|*[!0-9]*) a=0 ;; esac
    if [ "$t" -gt 0 ]; then
        printf '%s\n' $(( (t - a) * 100 / t ))
    else
        printf 'n/a\n'
    fi
}

systui_dash_disk_percent() {
    local used=""
    used=$(df -P / 2>/dev/null | awk 'NR==2 {gsub(/%/,"",$5); print $5+0; exit}')
    case "$used" in ''|*[!0-9]*) printf 'n/a\n' ;; *) printf '%s\n' "$used" ;; esac
}

systui_dash_load() {
    local load=""
    load=$(awk '{printf "%s", $1; exit}' /proc/loadavg 2>/dev/null)
    [ -n "$load" ] && printf '%s\n' "$load" || printf 'n/a\n'
}

# The word is what the menu shows; the number only ranks severity.
systui_dash_state_word() { # <percent|load> <mem|disk|load>
    local v="$1" kind="${2:-mem}"
    case "$v" in ''|*[!0-9]*) printf 'unknown\n'; return 0 ;; esac
    case "$kind" in
        load) awk -v v="$v" 'BEGIN { if (v >= 4) print "high"; else if (v >= 2) print "busy"; else print "idle" }' ;;
        *)    if [ "$v" -ge 95 ]; then printf 'critical\n'
              elif [ "$v" -ge 85 ]; then printf 'warning\n'
              else printf 'ok\n'; fi ;;
    esac
}

systui_dash_services() {
    local failed="" running=""
    if command -v systemctl >/dev/null 2>&1; then
        failed=$(systemctl --failed --no-legend --no-pager 2>/dev/null | awk 'NF{print $1; exit}')
        if [ -n "$failed" ]; then printf 'failed: %s\n' "$failed"; return 0; fi
        running=$(systemctl list-units --type=service --state=running --no-legend --no-pager 2>/dev/null | awk 'NF{c++} END{print c+0}')
        printf '%s running\n' "${running:-0}"
        return 0
    fi
    if command -v rc-service >/dev/null 2>&1 && [ -d /etc/init.d ]; then
        running=$(find /etc/init.d -maxdepth 1 -type f 2>/dev/null | wc -l | tr -d ' ')
        printf '%s units\n' "${running:-0}"
        return 0
    fi
    printf 'no init manager\n'
}

systui_dash_init() {
    if [ -n "${INIT:-}" ]; then printf '%s\n' "$INIT"; return 0; fi
    systui_detect_init 2>/dev/null || printf 'unknown\n'
}

systui_dash_pm() {
    if [ -n "${PM:-}" ]; then printf '%s\n' "$PM"; return 0; fi
    systui_detect_pm 2>/dev/null || printf 'unknown\n'
}

systui_dash_ip() {
    local addr=""
    if command -v ip >/dev/null 2>&1; then
        addr=$(ip -4 route get 192.0.2.1 2>/dev/null | awk 'NR==1 {for (i=1;i<NF;i++) if ($i=="src") {print $(i+1); exit}}')
        [ -n "$addr" ] || addr=$(ip -4 addr show scope global 2>/dev/null | awk '/inet /{split($2,a,"/"); print a[1]; exit}')
    fi
    [ -n "$addr" ] && printf '%s\n' "$addr" || printf 'offline\n'
}

# Storage and guest inventory are systui's own on-disk state, so they are read
# from the configured directories rather than inferred from the host.
systui_dash_images() {
    local dir="${IOSKIT_IMAGES_DIR:-}" n=0
    [ -n "$dir" ] && [ -d "$dir" ] || { printf '0\n'; return 0; }
    n=$(find "$dir" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | wc -l | tr -d ' ')
    printf '%s\n' "${n:-0}"
}

systui_dash_checkout() {
    local src="${IOSKIT_SRC_DIR:-}" state="not checked out"
    if [ -n "$src" ] && [ -d "$src/.git" ]; then
        state="present"
    elif [ -n "$src" ] && [ -d "$src" ]; then
        state="tree without git"
    fi
    printf '%s\n' "$state"
}

systui_dash_image_size() {
    local dir="${IOSKIT_IMAGES_DIR:-}" kb=0
    [ -n "$dir" ] && [ -d "$dir" ] || { printf '0\n'; return 0; }
    kb=$(du -sk "$dir" 2>/dev/null | awk '{print $1; exit}')
    case "$kb" in ''|*[!0-9]*) kb=0 ;; esac
    printf '%s\n' "$kb"
}

systui_dash_human_size() { # <kilobytes>
    local kb="$1"
    case "$kb" in ''|*[!0-9]*) kb=0 ;; esac
    if [ "$kb" -ge 1048576 ]; then printf '%s GiB\n' $(( kb / 1048576 ))
    elif [ "$kb" -ge 1024 ]; then printf '%s MiB\n' $(( kb / 1024 ))
    else printf '%s KiB\n' "$kb"; fi
}

# --- collector ---------------------------------------------------------------
# Echoes key=value lines. One line per field keeps the format parseable by the
# tests and by any future front end without a JSON dependency.
# shellcheck disable=SC2120
systui_dash_collect() { # [--fresh]
    local now ttl
    if [ "${1:-}" = --fresh ]; then systui_dash_invalidate; fi
    ttl=$(systui_dash_cache_ttl)
    now=${SECONDS:-0}
    if [ -n "$SYSTUI_DASH_CACHE" ] && [ $(( now - SYSTUI_DASH_CACHE_AT )) -lt "$ttl" ] \
        && [ $(( now - SYSTUI_DASH_CACHE_AT )) -ge 0 ]; then
        printf '%s\n' "$SYSTUI_DASH_CACHE"
        return 0
    fi
    local os kernel mem disk load mem_state disk_state load_state
    local svc init pm ip images checkout image_kb runtime
    os=$(systui_dash_os)
    kernel=$(systui_dash_kernel)
    mem=$(systui_dash_mem_percent)
    mem_state=$(systui_dash_state_word "$mem" mem)
    disk=$(systui_dash_disk_percent)
    disk_state=$(systui_dash_state_word "$disk" disk)
    load=$(systui_dash_load)
    load_state=$(systui_dash_state_word "$load" load)
    svc=$(systui_dash_services)
    init=$(systui_dash_init)
    pm=$(systui_dash_pm)
    ip=$(systui_dash_ip)
    images=$(systui_dash_images)
    image_kb=$(systui_dash_image_size)
    checkout=$(systui_dash_checkout)
    runtime="${SYSTUI_ENVIRONMENT:-unknown}"
    SYSTUI_DASH_CACHE="os=$os
kernel=$kernel
runtime=$runtime
init=$init
pm=$pm
mem=${mem}%
mem_state=$mem_state
disk=${disk}%
disk_state=$disk_state
load=$load
load_state=$load_state
services=$svc
network=$ip
images=$images
image_size=$(systui_dash_human_size "$image_kb")
checkout=$checkout"
    SYSTUI_DASH_CACHE_AT=$now
    printf '%s\n' "$SYSTUI_DASH_CACHE"
}

systui_dash_field() { # <collected text> <key>
    local text="$1" key="$2" line
    while IFS= read -r line; do
        case "$line" in
            "$key="*) printf '%s\n' "${line#*=}"; return 0 ;;
        esac
    done <<EOF
$text
EOF
    printf '\n'
}

# --- health line -------------------------------------------------------------
# One sentence naming the most important condition, derived only from collected
# values so it can never disagree with the screen above it.
systui_dash_verdict() { # <collected text>
    local text="$1" mem_state disk_state load_state services
    mem_state=$(systui_dash_field "$text" mem_state)
    disk_state=$(systui_dash_field "$text" disk_state)
    load_state=$(systui_dash_field "$text" load_state)
    services=$(systui_dash_field "$text" services)
    case "$disk_state" in
        critical) printf 'Disk is almost full — free space before installing anything.\n'; return 0 ;;
    esac
    case "$mem_state" in
        critical) printf 'Memory is almost exhausted — stop background work first.\n'; return 0 ;;
    esac
    case "$services" in
        failed*) printf 'A service has failed: %s\n' "${services#failed: }"; return 0 ;;
    esac
    case "$disk_state:$mem_state" in
        *warning*) printf 'Resources are tight — see System Health for details.\n'; return 0 ;;
    esac
    case "$load_state" in
        high) printf 'Load is high — commands will feel slow.\n'; return 0 ;;
    esac
    printf 'No immediate problems detected.\n'
}

# --- renderer ----------------------------------------------------------------
systui_dash_text() { # <collected text>
    local text="$1"
    printf 'Host       : %s\n' "$(systui_dash_field "$text" os)"
    printf 'Kernel     : %s\n' "$(systui_dash_field "$text" kernel)"
    printf 'Runtime    : %s   Init: %s   Packages: %s\n' \
        "$(systui_dash_field "$text" runtime)" \
        "$(systui_dash_field "$text" init)" \
        "$(systui_dash_field "$text" pm)"
    printf 'Memory     : %s used (%s)\n' \
        "$(systui_dash_field "$text" mem)" "$(systui_dash_field "$text" mem_state)"
    printf 'Disk /     : %s used (%s)\n' \
        "$(systui_dash_field "$text" disk)" "$(systui_dash_field "$text" disk_state)"
    printf 'Load       : %s (%s)\n' \
        "$(systui_dash_field "$text" load)" "$(systui_dash_field "$text" load_state)"
    printf 'Services   : %s\n' "$(systui_dash_field "$text" services)"
    printf 'Network    : %s\n' "$(systui_dash_field "$text" network)"
    printf 'Guests     : %s image(s), %s   Checkout: %s\n' \
        "$(systui_dash_field "$text" images)" \
        "$(systui_dash_field "$text" image_size)" \
        "$(systui_dash_field "$text" checkout)"
    printf '\n%s' "$(systui_dash_verdict "$text")"
}

systui_dash_menu() {
    local c text
    while true; do
        text=$(systui_dash_collect)
        tui_capture_menu c tui_menu_no_tags "systui dashboard" \
            "$(systui_dash_text "$text")$(tui_hint_line Open)" \
            health   "System health — full report, repairs and cleanup" \
            rootfs   "Root filesystems — build, acquire and workbench" \
            ish_aok  "iSH-AOK — iOS-linuxkit runtime, AOT JIT and optimization" \
            packages "Packages — install, catalogue and repositories" \
            config   "System configuration — network, users, services, storage" \
            refresh  "Refresh this screen" \
            back     "Back" || return $?
        case "$c" in
            health)   tui_call_menu menu_health "System Health" ;;
            rootfs)   tui_call_menu menu_rootfs "Root Filesystems" ;;
            ish_aok)  tui_call_menu menu_ish_aok_tools "iSH-AOK Tools" ;;
            packages) tui_call_menu menu_packages "Packages" ;;
            config)   tui_call_menu menu_sysconfig "System Configuration" ;;
            refresh)  systui_dash_invalidate ;;
            back|'')  return 0 ;;
        esac
        systui_dash_invalidate
    done
}

# The installed wrapper embedded its own main menu before this module existed.
# Redefining it here means an update, not a reinstall, exposes the dashboard;
# install.sh writes the same shape into the launcher for fresh installs.
main_menu() {
    local choice runtime rc
    runtime="${SYSTUI_ENVIRONMENT:-unknown}"
    while true; do
        choice=$(tui_menu "Main Menu" "Runtime: $runtime  ·  Init: ${INIT:-unknown}  ·  Packages: ${PM:-unknown}\n\nOpen the live dashboard for a one-screen overview, or jump straight to a section.$(tui_hint_line Open 'Quit on quit')" \
            dashboard "Dashboard — system overview and status" \
            health "System Health & diagnostics" \
            ish_aok "iSH-AOK Tools" \
            rootfs "Root Filesystems — build, enter and manage" \
            config "System Configuration" \
            quit "Quit")
        rc=$?
        case "$rc" in
            0) ;;
            1|255) return 0 ;;
            *) return "$rc" ;;
        esac
        case "$choice" in
            dashboard) systui_dash_menu ;;
            health) tui_call_menu menu_health "System Health" ;;
            ish_aok) tui_call_menu menu_ish_aok_tools "iSH-AOK Tools" ;;
            rootfs) tui_call_menu menu_rootfs "Root Filesystems" ;;
            config) tui_call_menu menu_sysconfig "System Configuration" ;;
            quit|'') return 0 ;;
        esac
    done
}

return 0 2>/dev/null || true
