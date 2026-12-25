# shellcheck shell=bash
###############################################################################
# iSH-AOK — background services: keep the app running in the background
#
# iOS suspends an app that has no background mode running. iSH-AOK and
# AOK-Workstation expose two of them as guest device nodes:
#
#   location  an open read of /dev/location runs background location updates
#             (AOK ships the same idea as its runbg service)
#   audio     silence written to /dev/dsp keeps the audio session in the
#             playback category (UIBackgroundModes: audio); the app mixes with
#             other audio, so nothing else goes quiet
#
# This menu installs the worker that holds the node open, wires it into the
# guest init and records the chosen method in
# /etc/systui/ish-aok-background.conf.
#
# Every installed path is rooted at ${SYSTUI_AOK_BG_ROOT:-} (empty in
# production, a temp directory in tests); the device nodes can be redirected
# with SYSTUI_AOK_BG_LOCATION_DEV / SYSTUI_AOK_BG_AUDIO_DEV and the init
# provider with SYSTUI_AOK_BG_PROVIDER.
###############################################################################

SYSTUI_AOK_BG_SERVICE=systui-aok-keepalive

systui_aok_bg_root()    { printf '%s\n' "${SYSTUI_AOK_BG_ROOT:-}"; }
systui_aok_bg_conf()    { printf '%s%s/ish-aok-background.conf\n' "$(systui_aok_bg_root)" "${SYSTUI_STATE_DIR:-/etc/systui}"; }
systui_aok_bg_rundir()  { printf '%s\n' "${SYSTUI_AOK_BG_RUN_DIR:-$(systui_aok_bg_root)/run}"; }
systui_aok_bg_worker()  { printf '%s/usr/local/lib/systui/ish-aok-keepalive.sh\n' "$(systui_aok_bg_root)"; }
systui_aok_bg_initd()   { printf '%s/etc/init.d/%s\n' "$(systui_aok_bg_root)" "$SYSTUI_AOK_BG_SERVICE"; }
systui_aok_bg_unit()    { printf '%s/etc/systemd/system/%s.service\n' "$(systui_aok_bg_root)" "$SYSTUI_AOK_BG_SERVICE"; }
systui_aok_bg_runit()   { printf '%s/etc/sv/%s/run\n' "$(systui_aok_bg_root)" "$SYSTUI_AOK_BG_SERVICE"; }
systui_aok_bg_rc_local(){ printf '%s/etc/rc.local\n' "$(systui_aok_bg_root)"; }
systui_aok_bg_pidfile() { printf '%s/%s.pid\n' "$(systui_aok_bg_rundir)" "$SYSTUI_AOK_BG_SERVICE"; }
systui_aok_bg_fixfile() { printf '%s/%s.fix\n' "$(systui_aok_bg_rundir)" "$SYSTUI_AOK_BG_SERVICE"; }

systui_aok_bg_device() { # <location|audio>
    case "$1" in
        location) printf '%s\n' "${SYSTUI_AOK_BG_LOCATION_DEV:-/dev/location}" ;;
        audio)    printf '%s\n' "${SYSTUI_AOK_BG_AUDIO_DEV:-/dev/dsp}" ;;
        *) return 1 ;;
    esac
}

systui_aok_bg_present() {
    if [ -e "$1" ]; then printf 'present'; else printf 'missing'; fi
}

# --- configuration -----------------------------------------------------------

systui_aok_bg_get() { # <MODE|AUTOSTART> <default>
    local key=$1 value='' conf
    case "$key" in MODE|AUTOSTART) ;; *) return 2 ;; esac
    conf=$(systui_aok_bg_conf)
    if [ -r "$conf" ]; then
        value=$(sed -n "s/^$key=//p" "$conf" | tail -n 1)
    fi
    printf '%s\n' "${value:-$2}"
}

systui_aok_bg_set() { # <MODE|AUTOSTART> <value>
    local key=$1 value=$2 conf tmp line
    case "$key:$value" in
        MODE:off|MODE:location|MODE:audio|AUTOSTART:on|AUTOSTART:off) ;;
        *) return 2 ;;
    esac
    conf=$(systui_aok_bg_conf)
    mkdir -p "${conf%/*}" || return 1
    tmp="$conf.tmp.$$"
    {
        if [ -r "$conf" ]; then
            while IFS= read -r line || [ -n "$line" ]; do
                case "$line" in "$key="*) continue ;; esac
                printf '%s\n' "$line"
            done < "$conf"
        fi
        printf '%s=%s\n' "$key" "$value"
    } > "$tmp" || return 1
    mv -f -- "$tmp" "$conf"
}

systui_aok_bg_mode() {
    local mode
    mode=$(systui_aok_bg_get MODE off)
    case "$mode" in
        location|audio) printf '%s\n' "$mode" ;;
        *) printf 'off\n' ;;
    esac
}

systui_aok_bg_mode_label() {
    case "$1" in
        location) printf 'Location services' ;;
        audio)    printf 'Silent audio' ;;
        *)        printf 'Off' ;;
    esac
}

systui_aok_bg_provider() {
    if [ -n "${SYSTUI_AOK_BG_PROVIDER:-}" ]; then
        printf '%s\n' "$SYSTUI_AOK_BG_PROVIDER"
        return 0
    fi
    case "${INIT:-}" in
        ish-systemd-compat)
            # /etc/rc.local is only run by the systui compatibility launcher.
            if [ -x "$(systui_aok_bg_root)/usr/local/sbin/systui-ish-init" ]; then
                printf '%s\n' "$INIT"
            else
                printf 'none\n'
            fi
            return 0 ;;
        openrc|systemd|runit|sysvinit)
            printf '%s\n' "$INIT"
            return 0 ;;
    esac
    case "${SYSTUI_INIT_PROVIDER:-}" in
        openrc|systemd|runit|sysvinit)
            printf '%s\n' "$SYSTUI_INIT_PROVIDER"
            return 0 ;;
    esac
    printf 'none\n'
}

# --- worker state ------------------------------------------------------------

# /run survives an app restart, so a stale pidfile can name a reused PID.
# Without /proc there is nothing to compare, and the PID is taken as is.
systui_aok_bg_is_worker() { # <pid>
    local cmd
    [ -r "/proc/$1/cmdline" ] || return 0
    cmd=$(tr '\0' ' ' < "/proc/$1/cmdline" 2>/dev/null) || return 0
    case "$cmd" in *ish-aok-keepalive*) return 0 ;; esac
    return 1
}

systui_aok_bg_running_pid() {
    local pid=''
    pid=$(cat "$(systui_aok_bg_pidfile)" 2>/dev/null) || return 1
    case "$pid" in ''|*[!0-9]*) return 1 ;; esac
    kill -0 "$pid" 2>/dev/null || return 1
    systui_aok_bg_is_worker "$pid" || return 1
    printf '%s\n' "$pid"
}

systui_aok_bg_state_label() {
    local pid
    if pid=$(systui_aok_bg_running_pid); then
        printf 'running (pid %s)' "$pid"
    else
        printf 'stopped'
    fi
}

systui_aok_bg_nap() { sleep 0.1 2>/dev/null || sleep 1; }

systui_aok_bg_wait_running() {
    local i=0
    while [ "$i" -lt 20 ]; do
        systui_aok_bg_running_pid >/dev/null 2>&1 && return 0
        systui_aok_bg_nap
        i=$((i + 1))
    done
    return 1
}

# --- the worker --------------------------------------------------------------

# location: the descriptor stays open across reads (a read returns one
# "lat,lon" line per location update), because closing it stops the updates.
# audio: zeros are silence in the S16LE formats the node accepts, and the
# write blocks at playback rate, so nothing busy-spins.
systui_aok_bg_worker_source() {
    printf '#!/bin/sh\n'
    printf "default_conf='%s'\n" "$(systui_aok_bg_conf)"
    printf "default_rundir='%s'\n" "$(systui_aok_bg_rundir)"
    cat <<'WORKER'
# systui — iSH-AOK background keepalive worker (written by the Background
# services menu; edits are overwritten when the keepalive is enabled again).
#
#   location  keeps /dev/location open: an open read is what runs background
#             location updates, which keep the app executing when backgrounded.
#   audio     writes zeros (silence) to /dev/dsp: the playback stream keeps
#             the audio session active (UIBackgroundModes: audio).
#
# Exits 0 when MODE is off or the node is absent.

conf=${SYSTUI_AOK_BG_CONF:-$default_conf}
rundir=${SYSTUI_AOK_BG_RUN_DIR:-$default_rundir}
name=systui-aok-keepalive
pidfile="$rundir/$name.pid"
fixfile="$rundir/$name.fix"
child=

stop() {
    if [ -n "$child" ]; then kill "$child" 2>/dev/null; fi
    rm -f "$pidfile" 2>/dev/null
    exit 0
}
trap stop INT TERM
trap 'rm -f "$pidfile" 2>/dev/null' 0

mode=off
if [ -r "$conf" ]; then
    while IFS='=' read -r key value; do
        [ "$key" = MODE ] && mode=$value
    done < "$conf"
fi

mkdir -p "$rundir" 2>/dev/null
printf '%s\n' "$$" > "$pidfile" 2>/dev/null || true

case "$mode" in
    location)
        dev=${SYSTUI_AOK_BG_LOCATION_DEV:-/dev/location}
        while [ -r "$dev" ]; do
            {
                last=
                while IFS= read -r fix; do
                    [ -n "$fix" ] && [ "$fix" != "$last" ] || continue
                    last=$fix
                    printf '%s\n' "$fix" > "$fixfile" 2>/dev/null || true
                done
            } < "$dev" &
            child=$!
            wait "$child" 2>/dev/null
            child=
            sleep 1
        done
        ;;
    audio)
        dev=${SYSTUI_AOK_BG_AUDIO_DEV:-/dev/dsp}
        while [ -w "$dev" ]; do
            cat /dev/zero > "$dev" 2>/dev/null &
            child=$!
            wait "$child" 2>/dev/null
            child=
            sleep 1
        done
        ;;
esac
exit 0
WORKER
}

systui_aok_bg_install_worker() {
    local worker tmp
    worker=$(systui_aok_bg_worker)
    mkdir -p "${worker%/*}" || return 1
    tmp="$worker.tmp.$$"
    systui_aok_bg_worker_source > "$tmp" || return 1
    chmod 0755 "$tmp" || return 1
    mv -f -- "$tmp" "$worker"
}

# --- service definition ------------------------------------------------------

systui_aok_bg_sysv_script() { # <worker> <pidfile>
    printf '%s\n' \
        '#!/bin/sh' \
        '### BEGIN INIT INFO' \
        '# Provides:          systui-aok-keepalive' \
        '# Required-Start:    $local_fs' \
        '# Required-Stop:     $local_fs' \
        '# Default-Start:     2 3 4 5' \
        '# Default-Stop:      0 1 6' \
        '# Short-Description: iSH-AOK background keepalive (systui)' \
        '### END INIT INFO' \
        '' \
        "WORKER='$1'" \
        "PIDFILE='$2'" \
        'running() {' \
        '    [ -s "$PIDFILE" ] || return 1' \
        '    pid=$(cat "$PIDFILE")' \
        '    kill -0 "$pid" 2>/dev/null || return 1' \
        '    [ -r "/proc/$pid/cmdline" ] || return 0' \
        '    tr "\\0" " " < "/proc/$pid/cmdline" | grep -q ish-aok-keepalive' \
        '}' \
        '' \
        'case "$1" in' \
        '    start)' \
        '        if running; then exit 0; fi' \
        '        mkdir -p "${PIDFILE%/*}" 2>/dev/null' \
        '        /bin/sh "$WORKER" >/dev/null 2>&1 &' \
        '        ;;' \
        '    stop)' \
        '        if running; then' \
        '            kill "$(cat "$PIDFILE")" 2>/dev/null' \
        '            i=0' \
        '            while running && [ "$i" -lt 10 ]; do sleep 1; i=$((i + 1)); done' \
        '            rm -f "$PIDFILE"' \
        '        fi' \
        '        ;;' \
        '    restart)' \
        '        "$0" stop' \
        '        "$0" start' \
        '        ;;' \
        '    status)' \
        '        if running; then echo "systui-aok-keepalive running (pid $(cat "$PIDFILE"))"; else echo "systui-aok-keepalive stopped"; exit 3; fi' \
        '        ;;' \
        '    *) echo "Usage: $0 {start|stop|restart|status}"; exit 2 ;;' \
        'esac' \
        ''
}

systui_aok_bg_install_service() {
    local provider worker initd unit run pidfile dir
    provider=$(systui_aok_bg_provider)
    worker=$(systui_aok_bg_worker)
    initd=$(systui_aok_bg_initd)
    unit=$(systui_aok_bg_unit)
    run=$(systui_aok_bg_runit)
    pidfile=$(systui_aok_bg_pidfile)
    case "$provider" in
        openrc)
            mkdir -p "${initd%/*}" || return 1
            {
                printf '#!/sbin/openrc-run\n'
                printf '# systui — iSH-AOK background keepalive (managed by SystUI).\n'
                printf 'description="iSH-AOK background keepalive (systui)"\n'
                printf 'command="/bin/sh"\n'
                printf 'command_args="%s"\n' "$worker"
                printf 'command_background="yes"\n'
                printf 'pidfile="%s"\n' "$pidfile"
            } > "$initd" || return 1
            chmod 0755 "$initd" || return 1
            ;;
        systemd)
            mkdir -p "${unit%/*}" || return 1
            {
                printf '[Unit]\n'
                printf 'Description=iSH-AOK background keepalive (systui)\n'
                printf 'After=local-fs.target\n\n'
                printf '[Service]\n'
                printf 'Type=simple\n'
                printf 'ExecStart=/bin/sh %s\n' "$worker"
                printf 'Restart=on-failure\n'
                printf 'RestartSec=5\n\n'
                printf '[Install]\n'
                printf 'WantedBy=multi-user.target\n'
            } > "$unit" || return 1
            ;;
        sysvinit|ish-systemd-compat)
            mkdir -p "${initd%/*}" || return 1
            systui_aok_bg_sysv_script "$worker" "$pidfile" > "$initd" || return 1
            chmod 0755 "$initd" || return 1
            ;;
        runit)
            dir=${run%/*}
            mkdir -p "$dir" || return 1
            {
                printf '#!/bin/sh\n'
                printf 'exec 2>&1\n'
                printf 'exec /bin/sh %s\n' "$worker"
            } > "$run" || return 1
            chmod 0755 "$run" || return 1
            ;;
        *) return 1 ;;
    esac
    return 0
}

systui_aok_bg_remove_service() {
    local provider initd unit run dir
    provider=$(systui_aok_bg_provider)
    initd=$(systui_aok_bg_initd)
    unit=$(systui_aok_bg_unit)
    run=$(systui_aok_bg_runit)
    dir=${run%/*}
    case "$provider" in
        systemd) rm -f -- "$unit" ;;
        runit)
            rm -f -- "$run"
            rmdir "$dir" 2>/dev/null || true ;;
        *) rm -f -- "$initd" ;;
    esac
}

# --- autostart wiring --------------------------------------------------------

systui_aok_bg_rc_local_add() {
    local f initd line
    f=$(systui_aok_bg_rc_local)
    initd=$(systui_aok_bg_initd)
    line="if [ -x '$initd' ]; then '$initd' start >/dev/null 2>&1; fi  # systui background services"
    mkdir -p "${f%/*}" || return 1
    [ -e "$f" ] || printf '#!/bin/sh\n' > "$f"
    if ! grep -Fq '# systui background services' "$f" 2>/dev/null; then
        printf '%s\n' "$line" >> "$f" || return 1
    fi
    chmod 0755 "$f"
}

systui_aok_bg_rc_local_remove() {
    local f
    f=$(systui_aok_bg_rc_local)
    [ -e "$f" ] || return 0
    sed -i '/# systui background services$/d' "$f"
}

systui_aok_bg_autostart_on() {
    local provider svc root
    provider=$(systui_aok_bg_provider)
    svc=$SYSTUI_AOK_BG_SERVICE
    root=$(systui_aok_bg_root)
    case "$provider" in
        openrc)
            if command -v rc-update >/dev/null 2>&1; then
                rc-update add "$svc" default >/dev/null 2>&1 || return 1
            else
                mkdir -p "$root/etc/runlevels/default" || return 1
                ln -sfn "/etc/init.d/$svc" "$root/etc/runlevels/default/$svc"
            fi ;;
        systemd)
            if command -v systemctl >/dev/null 2>&1; then
                systemctl daemon-reload >/dev/null 2>&1 || true
                systemctl enable "$svc.service" >/dev/null 2>&1 || return 1
            else
                mkdir -p "$root/etc/systemd/system/multi-user.target.wants" || return 1
                ln -sfn "/etc/systemd/system/$svc.service" \
                    "$root/etc/systemd/system/multi-user.target.wants/$svc.service"
            fi ;;
        sysvinit)
            if command -v update-rc.d >/dev/null 2>&1; then
                update-rc.d "$svc" defaults >/dev/null 2>&1 || return 1
            elif command -v chkconfig >/dev/null 2>&1; then
                chkconfig --add "$svc" >/dev/null 2>&1 || return 1
            else
                return 1
            fi ;;
        runit)
            mkdir -p "$root/var/service" || return 1
            ln -sfn "/etc/sv/$svc" "$root/var/service/$svc" ;;
        ish-systemd-compat)
            systui_aok_bg_rc_local_add || return 1 ;;
        *) return 1 ;;
    esac
    return 0
}

systui_aok_bg_autostart_off() {
    local provider svc root
    provider=$(systui_aok_bg_provider)
    svc=$SYSTUI_AOK_BG_SERVICE
    root=$(systui_aok_bg_root)
    case "$provider" in
        openrc)
            if command -v rc-update >/dev/null 2>&1; then
                rc-update del "$svc" default >/dev/null 2>&1 || true
            else
                rm -f -- "$root/etc/runlevels/default/$svc"
            fi ;;
        systemd)
            if command -v systemctl >/dev/null 2>&1; then
                systemctl disable "$svc.service" >/dev/null 2>&1 || true
            else
                rm -f -- "$root/etc/systemd/system/multi-user.target.wants/$svc.service"
            fi ;;
        sysvinit)
            if command -v update-rc.d >/dev/null 2>&1; then
                update-rc.d -f "$svc" remove >/dev/null 2>&1 || true
            elif command -v chkconfig >/dev/null 2>&1; then
                chkconfig --del "$svc" >/dev/null 2>&1 || true
            fi ;;
        runit)
            rm -f -- "$root/var/service/$svc" ;;
        ish-systemd-compat)
            systui_aok_bg_rc_local_remove || true ;;
    esac
    return 0
}

# --- start / stop / enable / disable -----------------------------------------

systui_aok_bg_start() {
    local provider svc worker
    provider=$(systui_aok_bg_provider)
    svc=$SYSTUI_AOK_BG_SERVICE
    worker=$(systui_aok_bg_worker)
    systui_aok_bg_running_pid >/dev/null 2>&1 && return 0
    mkdir -p "$(systui_aok_bg_rundir)" 2>/dev/null || true
    case "$provider" in
        openrc)
            if command -v rc-service >/dev/null 2>&1; then
                # No worker is running here, so a "started" mark is stale.
                rc-service "$svc" zap >/dev/null 2>&1 || true
                rc-service "$svc" start >/dev/null 2>&1 && return 0
            fi ;;
        systemd)
            if command -v systemctl >/dev/null 2>&1; then
                systemctl start "$svc.service" >/dev/null 2>&1 && return 0
            fi ;;
        sysvinit|ish-systemd-compat)
            if [ -x "$(systui_aok_bg_initd)" ]; then
                "$(systui_aok_bg_initd)" start >/dev/null 2>&1 && return 0
            fi ;;
        runit)
            if command -v sv >/dev/null 2>&1; then
                sv up "$svc" >/dev/null 2>&1 && return 0
            fi ;;
    esac
    # Direct start: the worker writes its own pidfile.
    if command -v nohup >/dev/null 2>&1; then
        nohup /bin/sh "$worker" >/dev/null 2>&1 &
    else
        /bin/sh "$worker" >/dev/null 2>&1 &
    fi
    return 0
}

systui_aok_bg_stop() {
    local provider svc pid i=0
    provider=$(systui_aok_bg_provider)
    svc=$SYSTUI_AOK_BG_SERVICE
    case "$provider" in
        openrc)
            if command -v rc-service >/dev/null 2>&1; then
                rc-service "$svc" stop >/dev/null 2>&1 || true
            fi ;;
        systemd)
            if command -v systemctl >/dev/null 2>&1; then
                systemctl stop "$svc.service" >/dev/null 2>&1 || true
            fi ;;
        runit)
            if command -v sv >/dev/null 2>&1; then
                sv down "$svc" >/dev/null 2>&1 || true
            fi ;;
        sysvinit|ish-systemd-compat)
            if [ -x "$(systui_aok_bg_initd)" ]; then
                "$(systui_aok_bg_initd)" stop >/dev/null 2>&1 || true
            fi ;;
    esac
    if pid=$(systui_aok_bg_running_pid); then
        kill "$pid" 2>/dev/null || true
        while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 20 ]; do
            systui_aok_bg_nap
            i=$((i + 1))
        done
        if kill -0 "$pid" 2>/dev/null; then kill -9 "$pid" 2>/dev/null || true; fi
    fi
    rm -f -- "$(systui_aok_bg_pidfile)" 2>/dev/null || true
    return 0
}

systui_aok_bg_enable() {
    local mode dev provider autostart=off
    mode=$(systui_aok_bg_mode)
    [ "$mode" != off ] || return 2
    dev=$(systui_aok_bg_device "$mode")
    [ -e "$dev" ] || return 3
    provider=$(systui_aok_bg_provider)
    systui_aok_bg_install_worker || return 1
    # Without a recognised init there is nothing to wire into: the worker
    # still starts now, and AUTOSTART stays off so the state is honest.
    if [ "$provider" != none ]; then
        systui_aok_bg_install_service || return 4
        systui_aok_bg_autostart_on || return 5
        autostart=on
    fi
    systui_aok_bg_set AUTOSTART "$autostart" || return 1
    systui_aok_bg_start || return 6
    systui_aok_bg_wait_running || true
    return 0
}

systui_aok_bg_disable() {
    systui_aok_bg_stop
    systui_aok_bg_autostart_off || true
    systui_aok_bg_remove_service || true
    systui_aok_bg_set AUTOSTART off || true
    rm -f -- "$(systui_aok_bg_fixfile)" 2>/dev/null || true
    return 0
}

# --- text --------------------------------------------------------------------

systui_aok_bg_hint() { # <mode>
    case "$1" in
        location)
            printf '%s\n' 'Location services keeps /dev/location open. iOS asks for location access the first time the node is read: allow it and choose "Always Allow" so background updates continue while the app is not on screen.' ;;
        audio)
            printf '%s\n' 'Silent audio writes zeros to /dev/dsp; nothing is audible and other audio keeps playing. BEST EFFORT: the app only counts location updates and its own Music player as keep-alives, so it may still pause the guest filesystem in the background. If background jobs stall, use location services.' ;;
    esac
}

systui_aok_bg_status_text() {
    local mode provider state last dev
    mode=$(systui_aok_bg_mode)
    provider=$(systui_aok_bg_provider)
    state=$(systui_aok_bg_state_label)
    printf 'iSH-AOK background services\n'
    printf '===========================\n\n'
    printf 'Method       : %s\n' "$(systui_aok_bg_mode_label "$mode")"
    printf 'Worker       : %s\n' "$state"
    printf 'Start at boot: %s\n' "$(systui_aok_bg_get AUTOSTART off)"
    printf 'Init system  : %s\n' "$provider"
    printf 'Config       : %s\n' "$(systui_aok_bg_conf)"
    printf 'Worker file  : %s (%s)\n' "$(systui_aok_bg_worker)" "$(systui_aok_bg_present "$(systui_aok_bg_worker)")"
    if [ "$mode" = location ] || [ "$mode" = audio ]; then
        dev=$(systui_aok_bg_device "$mode")
        printf 'Device       : %s (%s)\n' "$dev" "$(systui_aok_bg_present "$dev")"
    fi
    if [ "$mode" = location ]; then
        last=$(cat "$(systui_aok_bg_fixfile)" 2>/dev/null || true)
        printf 'Last fix     : %s\n' "${last:-none yet}"
    fi
    printf '\nService definition\n'
    case "$provider" in
        openrc|sysvinit|ish-systemd-compat) printf '  %s\n' "$(systui_aok_bg_initd)" ;;
        systemd) printf '  %s\n' "$(systui_aok_bg_unit)" ;;
        runit) printf '  %s\n' "$(systui_aok_bg_runit)" ;;
        *) printf '  none — the init system was not recognised\n' ;;
    esac
    printf '\nNotes\n'
    printf '  - location needs iOS location access for this app ("Always Allow");\n'
    printf '    "Last fix" stops updating while permission is denied.\n'
    printf '  - silent audio is best effort: the app does not count /dev/dsp as a\n'
    printf '    keep-alive and may pause the guest filesystem in the background.\n'
    printf '  - the nodes exist only in iSH-AOK / AOK-Workstation.\n'
}

systui_aok_bg_show() { # <title> <function> [args...]
    local title=$1 f
    shift
    f=$(mktemp 2>/dev/null) || f="${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-aok-bg.$$"
    "$@" > "$f" 2>&1 || true
    tui_text "$title" "$f"
    rm -f -- "$f" 2>/dev/null || true
}

# --- actions -----------------------------------------------------------------

systui_aok_bg_enable_message() { # <enable status> <mode>
    local rc=$1 mode=$2
    case "$rc" in
        0)
            if [ "$(systui_aok_bg_get AUTOSTART off)" = on ]; then
                tui_msg 'Background services' "Enabled: $(systui_aok_bg_mode_label "$mode")\n\nWorker: $(systui_aok_bg_state_label)\n\n$(systui_aok_bg_hint "$mode")"
            else
                tui_msg 'Background services' "Started: $(systui_aok_bg_mode_label "$mode")\n\nWorker: $(systui_aok_bg_state_label)\n\nNo supported boot hook was found, so the keepalive starts now only and will not come back after a reboot.\n\n$(systui_aok_bg_hint "$mode")"
            fi ;;
        3) tui_msg 'Background services' "The device node $(systui_aok_bg_device "$mode") is not available.\n\nBackground keepalive needs iSH-AOK / AOK-Workstation: the device nodes exist only in the app." ;;
        5) tui_msg 'Background services' 'The worker and its service definition are installed, but the init system refused the autostart entry.' ;;
        *) tui_msg 'Background services' "Could not enable the keepalive (status $rc)." ;;
    esac
}

systui_aok_bg_enable_action() {
    local mode rc=0
    mode=$(systui_aok_bg_mode)
    if [ "$mode" = off ]; then
        # Nothing to enable yet: let the user pick the method, then carry on.
        systui_aok_bg_method_menu
        mode=$(systui_aok_bg_mode)
    fi
    if [ "$mode" = off ]; then return 0; fi
    systui_aok_bg_enable || rc=$?
    systui_aok_bg_enable_message "$rc" "$mode"
    return 0
}

systui_aok_bg_disable_action() {
    systui_aok_bg_disable
    tui_msg 'Background services' 'Background keepalive stopped and removed from boot.'
}

systui_aok_bg_method_menu() {
    local choice rc=0 active=off
    choice=$(tui_menu 'Background method' 'How should the app be kept running while in the background?' \
        location 'Location services (recommended) — needs location permission' \
        audio 'Silent audio (best effort) — inaudible, no location access' \
        off 'Off — do not keep the app alive') || return 0
    [ -n "$choice" ] || return 0
    case "$choice" in location|audio|off) ;; *) return 1 ;; esac
    if ! systui_aok_bg_set MODE "$choice"; then
        tui_msg 'Background method' 'Could not save the method.'
        return 1
    fi
    if [ "$(systui_aok_bg_get AUTOSTART off)" = on ] || systui_aok_bg_running_pid >/dev/null 2>&1; then
        active=on
    fi
    # A running worker read the method at start, so an enabled keepalive is
    # stopped first: the restart picks up the new method.
    if [ "$choice" = off ]; then
        if [ "$active" = on ]; then systui_aok_bg_disable; fi
        tui_msg 'Background method' 'Background keepalive is off.'
        return 0
    fi
    if [ "$active" = on ]; then
        systui_aok_bg_stop
        systui_aok_bg_enable || rc=$?
        systui_aok_bg_enable_message "$rc" "$choice"
        return 0
    fi
    tui_msg 'Background method' "Method: $(systui_aok_bg_mode_label "$choice")\n\n$(systui_aok_bg_hint "$choice")"
    return 0
}

menu_ish_aok_background() {
    local c mode
    while true; do
        mode=$(systui_aok_bg_mode)
        tui_capture_menu c tui_menu_no_tags 'iSH-AOK background services' \
"Keep the app running while it is in the background.
Method: $(systui_aok_bg_mode_label "$mode")   Worker: $(systui_aok_bg_state_label)   Start at boot: $(systui_aok_bg_get AUTOSTART off)$(tui_hint_line Open)" \
            method  'Method — location services, silent audio or off' \
            enable  'Enable — install, wire into boot and start now' \
            disable 'Disable — stop now and remove from boot' \
            status  'Status and diagnostics' \
            back    'Back' || return $?
        case "$c" in
            method)  systui_aok_bg_method_menu ;;
            enable)  systui_aok_bg_enable_action ;;
            disable) systui_aok_bg_disable_action ;;
            status)  systui_aok_bg_show 'Background keepalive status' systui_aok_bg_status_text ;;
            back|'') return 0 ;;
        esac
    done
}
