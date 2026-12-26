from pathlib import Path as P

p = P('/root/systui/src/features/137-desktop-environments.sh')
s = p.read_text()
a = s.index('systui_desktop_row() {')
b = s.index('systui_desktop_installed() {', a)
s = s[:a] + '''systui_desktop_row() { # <catalog> <tag> <family> -> prints the row
    awk -F'|' -v want="$2" '$1 == want { print; found=1; exit } END { exit !found }' <<EOF
$1
EOF
}

systui_desktop_packages_for() { # <catalog> <tag> -> space-separated native names
    local family col
    family=$(systui_desktop_family)
    case "$family" in
        apt)    col=4 ;;
        apk)    col=5 ;;
        pacman) col=6 ;;
        dnf)    col=7 ;;
        zypper) col=8 ;;
        xbps)   col=9 ;;
    esac
    awk -F'|' -v want="$2" -v col="$col" '
        $1 == want { print $col; exit ($col == "*") }
        END { if (!found) exit 1 }
        { found=1 }' <<EOF
$1
EOF
}

''' + s[b:]
p.write_text(s)
print('optimized')
