#!/usr/bin/env bash
# systui-python bridge.
#
# Loads the same Bash feature stack as the `systui` launcher, then answers
# line-based requests from the Python front door on fd 3. stdout and stderr
# stay attached to the terminal so dialog menus called by this process draw
# normally while curses is suspended.
#
# Protocol on fd 3 (one line per reply):
#   READY                       feature stack loaded
#   STATUS k=v k=v ...          current runtime state
#   DONE <rc>                   a menu function returned
#   BYE                         shutting down
#
# Requests on stdin:
#   status                      emit STATUS
#   call:<function>:<label>     run tui_call_menu <function> <label>
#   quit                        exit

LIBDIR="${SYSTUI_LIBDIR:?SYSTUI_LIBDIR is required}"
REPLY_FD=3
if [ -n "${SYSTUI_PYTHON_REPLY_FD:-}" ] && [ "$SYSTUI_PYTHON_REPLY_FD" != 3 ]; then
    eval "exec 3>&$SYSTUI_PYTHON_REPLY_FD"
    eval "exec $SYSTUI_PYTHON_REPLY_FD>&-"
fi
if [ -z "${SYSTUI_PYTHON_CMD_FD:-}" ]; then
    echo "systui-python bridge: SYSTUI_PYTHON_CMD_FD is required" >&2
    exit 2
fi
if [ "$SYSTUI_PYTHON_CMD_FD" != 4 ]; then
    eval "exec 4<&$SYSTUI_PYTHON_CMD_FD"
    eval "exec $SYSTUI_PYTHON_CMD_FD<&-"
fi

# The command channel is fd 4, so stdin/stdout/stderr can be attached to the
# terminal for dialog widgets (the same as systui_ensure_tty in the launcher).
for _fd in 0 1 2; do
    eval "[ -t $_fd ]" && continue
    if (: < /dev/tty) 2>/dev/null; then
        eval "exec $_fd<>/dev/tty"
    fi
done
unset _fd

. "$LIBDIR/src/core/config.sh" || exit 1
. "$LIBDIR/src/core/tui-widgets.sh" || exit 1
. "$LIBDIR/src/core/common.sh" || exit 1
. "$LIBDIR/src/core/loader.sh" || exit 1
systui_load_features || exit 1
detect_pm || true
detect_init || true
detect_distro || true
BACKTITLE="${SYSTUI_ENVIRONMENT:-linux} · systui v${SYSTUI_VERSION:-dev} · python"
export BACKTITLE
require_root || exit 1

# Count loaded feature modules without leaving an exported function table behind.
_feature_count=0
while IFS= read -r _rel || [ -n "$_rel" ]; do
    case "$_rel" in ''|'#'*) continue ;; esac
    _feature_count=$((_feature_count + 1))
done < "$LIBDIR/src/features/.load-order"

printf 'READY\n' >&"$REPLY_FD"

while IFS= read -r -u 4 _cmd || [ -n "$_cmd" ]; do
    case "$_cmd" in
        status)
            printf 'STATUS version=%q runtime=%q init=%q pm=%q distro=%q logfile=%q features=%q\n' \
                "${SYSTUI_VERSION:-dev}" "${SYSTUI_ENVIRONMENT:-unknown}" \
                "${INIT:-unknown}" "${PM:-unknown}" "${DISTRO:-unknown}" \
                "${LOGFILE:-unknown}" "$_feature_count" >&"$REPLY_FD"
            ;;
        doctor)
            printf 'DOCTOR\n' >&"$REPLY_FD"
            if declare -F rootfs_engine_doctor >/dev/null 2>&1; then
                eval "rootfs_engine_doctor >&$REPLY_FD" 2>/dev/null || true
            else
                printf 'doctor unavailable\n' >&"$REPLY_FD"
            fi
            printf 'DOCTOR_END\n' >&"$REPLY_FD"
            ;;
        functions)
            _menus=()
            while IFS= read -r _name; do
                case "$_name" in menu_*) _menus+=("$_name") ;; esac
            done < <(declare -F | awk '{print $3}' | sort -u)
            printf 'FUNCTIONS %s\n' "${_menus[*]}" >&"$REPLY_FD"
            ;;
        call:*)
            _fn=${_cmd#call:}
            _fn=${_fn%%:*}
            _label=${_cmd#call:$_fn:}
            case "$_fn" in
                ''|*[!A-Za-z0-9_]*)
                    printf 'DONE 2\n' >&"$REPLY_FD"
                    continue ;;
            esac
            case "$_label" in
                *$'\n'*|*$'\r'*) _label="" ;;
            esac
            if declare -F "$_fn" >/dev/null 2>&1; then
                tui_call_menu "$_fn" "${_label:-$_fn}"
                printf 'DONE %s\n' "$?" >&"$REPLY_FD"
            else
                printf 'DONE 127\n' >&"$REPLY_FD"
            fi
            ;;
        quit) break ;;
        *) printf 'DONE 2\n' >&"$REPLY_FD" ;;
    esac
done

printf 'BYE\n' >&"$REPLY_FD"
