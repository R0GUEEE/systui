from pathlib import Path as P

p = P('/root/systui/src/features/137-desktop-environments.sh')
s = p.read_text()
a = s.index('# Parse both catalogues once at load time')
b = s.index('systui_desktop_available() {', a)
s = s[:a] + '''# Parse both catalogues once at load time; no external process per menu row.
declare -A SYSTUI_DESKTOP_ROWS=()
declare -A SYSTUI_DESKTOP_UTILS=()
systui_desktop_index_env() { # <catalog> <dest-array-name>
    local _line _tag _catalog="$1" _dest="$2"
    while IFS= read -r _line; do
        _tag=${_line%%|*}
        [ -n "$_tag" ] || continue
        case "$_dest" in
            SYSTUI_DESKTOP_ROWS)  SYSTUI_DESKTOP_ROWS["$_tag"]=$_line ;;
            SYSTUI_DESKTOP_UTILS) SYSTUI_DESKTOP_UTILS["$_tag"]=$_line ;;
        esac
    done <<EOF
$_catalog
EOF
}
systui_desktop_index_env "$SYSTUI_DESKTOP_CATALOG" SYSTUI_DESKTOP_ROWS
systui_desktop_index_env "$SYSTUI_DESKTOP_UTILITY_CATALOG" SYSTUI_DESKTOP_UTILS

systui_desktop_row() { # <catalog> <tag> <family> -> prints the row
    local _row=""
    if [ "$1" = "$SYSTUI_DESKTOP_UTILITY_CATALOG" ]; then
        _row=${SYSTUI_DESKTOP_UTILS[$2]:-}
    else
        _row=${SYSTUI_DESKTOP_ROWS[$2]:-}
    fi
    [ -n "$_row" ] || return 1
    printf '%s\\n' "$_row"
}

systui_desktop_packages_for() { # <catalog> <tag> -> space-separated native names
    local _row _col _family
    _row=$(systui_desktop_row "$1" "$2") || return 1
    _family=$(systui_desktop_family)
    case "$_family" in
        apt)    _col=4 ;;
        apk)    _col=5 ;;
        pacman) _col=6 ;;
        dnf)    _col=7 ;;
        zypper) _col=8 ;;
        xbps)   _col=9 ;;
    esac
    local IFS='|'
    local -a _fields=()
    read -ra _fields <<< "$_row"
    local _pkgs="${_fields[_col - 1]:-}"
    [ "$_pkgs" != '*' ] || return 1
    printf '%s\\n' "$_pkgs"
}

''' + s[b:]
s = s.replace('''    local c tag title list col family''', '''    local c tag title list family''')
s = s.replace('''    case "$family" in
        apt) col=4 ;; apk) col=5 ;; pacman) col=6 ;; dnf) col=7 ;; zypper) col=8 ;; xbps) col=9 ;;
    esac
    while true; do''', '''    while true; do''')
p.write_text(s)
print('indexed v2')
