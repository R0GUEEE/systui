# shellcheck shell=bash
# PHASE 72 — final init-manager routing and iSH systemd config compatibility.

sysconfig_refresh_init_state() {
    if declare -F systui_detect_init >/dev/null 2>&1; then
        systui_detect_init >/dev/null 2>&1 || true
    elif declare -F detect_init >/dev/null 2>&1; then
        detect_init >/dev/null 2>&1 || true
    fi
}

# Treat all centralized systemd provider states as systemd configuration paths.
sysconfig_service_config_path() { # <service>
    local s="$1" provider
    sysconfig_refresh_init_state
    provider=${SYSTUI_INIT_PROVIDER:-${INIT_PROVIDER:-${INIT:-}}}
    case "$provider" in
        systemd|ish-systemd-compat|systemd-offline)
            case "$s" in *.service) ;; *) s="$s.service" ;; esac
            # Never edit package-owned unit files for ordinary configuration.
            # Existing /etc units are user-owned; packaged units get a drop-in.
            if [ -f "/etc/systemd/system/$s" ]; then
                printf '%s\n' "/etc/systemd/system/$s"
            else
                printf '%s\n' "/etc/systemd/system/$s.d/override.conf"
            fi
            ;;
        openrc) printf '%s\n' "/etc/conf.d/${s%.service}" ;;
        runit)
            s=${s%.service}
            if [ -d "/etc/sv/$s" ]; then printf '%s\n' "/etc/sv/$s/run"
            elif [ -d "/etc/runit/sv/$s" ]; then printf '%s\n' "/etc/runit/sv/$s/run"
            else return 1; fi
            ;;
        sysvinit)
            s=${s%.service}
            if [ -f "/etc/default/$s" ]; then printf '%s\n' "/etc/default/$s"
            elif [ -f "/etc/sysconfig/$s" ]; then printf '%s\n' "/etc/sysconfig/$s"
            elif [ -f "/etc/init.d/$s" ]; then printf '%s\n' "/etc/init.d/$s"
            else return 1; fi
            ;;
        *) return 1 ;;
    esac
}

sysconfig_systemd_provider_present() {
    sysconfig_refresh_init_state
    [ "${SYSTUI_INIT_PROVIDER:-${INIT_PROVIDER:-}}" = systemd ]
}

sysconfig_final_systemd_state() {
    local s
    if ! sysconfig_systemd_provider_present; then
        printf 'absent\n'
        return 1
    fi
    if declare -F systui_systemd_online >/dev/null 2>&1 && systui_systemd_online; then
        s=$(systui_systemd_state 2>/dev/null || printf 'online\n')
        printf '%s\n' "$s"
    else
        printf 'offline\n'
    fi
}


return 0 2>/dev/null || true
