from pathlib import Path as P

p = P('/root/systui/src/features/137-desktop-environments.sh')
s = p.read_text()
a = s.index('systui_desktop_row() {')
b = s.index('systui_desktop_available() {', a)
s = s[:a] + '''# Parse both catalogues once at load time; no external process per menu row.
declare -A SYSTUI_DESKTOP_ROWS=() SYSTUI_DESKTOP_UTILS=()
systui_desktop_index() { # <catalog> <assoc-name>
    local _line _tag _out="$2"
    while IFS= read -r _line; do
        _tag=${_line%%|*}
        [ -n "$_tag" ] || continue
        printf -v "$_out[$_tag]" '%s' "$_line"
    done <<EOF
$1
EOF
}
systui_desktop_index "$SYSTUI_DESKTOP_CATALOG" SYSTUI_DESKTOP_ROWS
systui_desktop_index "$SYSTUI_DESKTOP_UTILITY_CATALOG" SYSTUI_DESKTOP_UTILS

systui_desktop_row() { # <catalog> <tag> <family> -> prints the row
    local _map=SYSTUI_DESKTOP_ROWS
    [ "$1" != "$SYSTUI_DESKTOP_CATALOG" ] || _map=SYSTUI_DESKTOP_ROWS
    [ "$1" != "$SYSTUI_DESKTOP_UTILITY_CATALOG" ] || _map=SYSTUI_DESKTOP_UTILS
    local _row="${!_map[$2]:-}"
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
p.write_text(s)
print('indexed')
