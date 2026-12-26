from pathlib import Path as P

p = P('/root/systui/src/features/137-desktop-environments.sh')
s = p.read_text()
a = s.index('systui_desktop_packages_for() {')
b = s.index('systui_desktop_installed() {', a)
s = s[:a] + '''# Zero-subshell lookup: sets <outvar> to the native package list for <tag>,
# or to '*' if the environment is unavailable for this package manager.
systui_desktop_pkgs_of() { # <catalog> <tag> <outvar>
    local _row="" _col=4 _family
    if [ "$1" = "$SYSTUI_DESKTOP_UTILITY_CATALOG" ]; then
        _row=${SYSTUI_DESKTOP_UTILS[$2]:-}
    else
        _row=${SYSTUI_DESKTOP_ROWS[$2]:-}
    fi
    case "${PM:-}" in
        apk) _family=apk ;; pacman) _family=pacman ;;
        dnf|yum) _family=dnf ;; zypper) _family=zypper ;;
        xbps) _family=xbps ;; *) _family=apt ;;
    esac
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
    printf -v "$3" '%s' "${_fields[_col - 1]:-*}"
}

systui_desktop_packages_for() { # <catalog> <tag> -> space-separated native names
    local _pkgs=''
    systui_desktop_pkgs_of "$1" "$2" _pkgs
    [ "$_pkgs" != '*' ] || return 1
    printf '%s\\n' "$_pkgs"
}

''' + s[b:]
s = s.replace('''systui_desktop_available() { # <tag> -> 0 if offered by this package manager
    local pkgs
    pkgs=$(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$1") || return 1
    [ -n "${pkgs// }" ]
}''', '''systui_desktop_available() { # <tag> -> 0 if offered by this package manager
    local pkgs=''
    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$1" pkgs
    [ "$pkgs" != '*' ] && [ -n "${pkgs// }" ]
}''')
s = s.replace('''                    local p
                    p=$(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$tag") || continue
                    local -a _more=(); read -ra _more <<< "$p"; pkgs+=("${_more[@]}")''',
              '''                    local p=''
                    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$tag" p
                    local -a _more=(); read -ra _more <<< "$p"; pkgs+=("${_more[@]}")''')
s = s.replace('''                        pkgs=$(systui_desktop_packages_for "$SYSTUI_DESKTOP_CATALOG" "$c")
                        tui_yesno''', '''                        local p=''
                        systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$c" p
                        pkgs=$p
                        tui_yesno''')
s = s.replace('''        list=$(systui_desktop_packages_for "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$c") || continue
        [ "$list" != '*' ] || { tui_msg "Unavailable" "Not available for $PM."; continue; }''',
              '''        local list=''
        systui_desktop_pkgs_of "$SYSTUI_DESKTOP_UTILITY_CATALOG" "$c" list
        [ "$list" != '*' ] && [ -n "$list" ] || { tui_msg "Unavailable" "Not available for $PM."; continue; }''')
p.write_text(s)
print('zero-subshell')
