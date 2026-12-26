from pathlib import Path as P

p = P('/root/systui/src/features/137-desktop-environments.sh')
s = p.read_text()
a = s.index('    local c tag title desc row\n    local -a fields=() opts=()')
b = s.index('        case "$c" in', a)
s = s[:a] + '''    local c tag title desc row
    local -a fields=() env_opts=()
    while true; do
        while IFS='|' read -r tag title desc _rest; do
            [ -n "$tag" ] || continue
            systui_desktop_available "$tag" || continue
            env_opts+=("$tag" "$title — $desc $(systui_desktop_status "$tag")")
        done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
        systui_refresh_cmd_status gdm3 gdm sddm lightdm ly
        tui_capture_menu c tui_menu_no_tags "Desktop Environments" \\
            "Package manager: ${PM:-unknown}  ·  Init: ${INIT:-unknown}  ·  Display manager: $(systui_desktop_dm)$(tui_hint_line Open)" \\
            install   "Install a desktop environment" \\
            configure "Configure display manager and default session" \\
            utilities "Display servers, display managers and desktop utilities" \\
            status    "Inspect desktop, display manager and init" \\
            "${env_opts[@]}" \\
            back      "Back to System Configuration" || return $?
''' + s[b:]
p.write_text(s)
print('static entries')
