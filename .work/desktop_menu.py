from pathlib import Path as P

p = P('/root/systui/src/features/137-desktop-environments.sh')
s = p.read_text()
a = s.index('menu_desktop_environments() {')
b = s.index('menu_desktop_display_manager() {', a)
block = s[a:b]
# Replace the dynamic main menu with a static action menu + a dynamic environment submenu.
start = block.index('    local c tag title desc row\n')
end = block.index('        case "$c" in', start)
block = block[:start] + '''    local c
    while true; do
        systui_refresh_cmd_status gdm3 gdm sddm lightdm ly
        tui_capture_menu c tui_menu_no_tags "Desktop Environments" \\
            "Package manager: ${PM:-unknown}  ·  Init: ${INIT:-unknown}  ·  Display manager: $(systui_desktop_dm)$(tui_hint_line Open)" \\
            install      "Install a desktop environment" \\
            environments "Open a specific desktop environment" \\
            configure    "Configure display manager and default session" \\
            utilities    "Display servers, display managers and desktop utilities" \\
            status       "Inspect desktop, display manager and init" \\
            back         "Back to System Configuration" || return $?
''' + block[end:]
# Remove the now-redundant dynamic `*) direct environment` branch? Keep it harmless
# (audit ignores `*`) but cleaner to drop; replace with nothing.
star = block.index('            *)  # Direct environment selection')
block_end = block.index('        esac\n    done\n}\n', star)
block = block[:star] + block[block_end:]
# Add the submenu before menu_desktop_environments.
submenu = '''# Dynamic list of available desktop environments (installed status shown).
menu_desktop_environment_list() {
    local c tag title desc row
    local IFS='|'
    local -a fields=() opts=()
    while true; do
        opts=()
        while IFS='|' read -r tag title desc _rest; do
            [ -n "$tag" ] || continue
            systui_desktop_available "$tag" || continue
            opts+=("$tag" "$title — $desc $(systui_desktop_status "$tag")")
        done <<EOF
$SYSTUI_DESKTOP_CATALOG
EOF
        tui_capture_menu c tui_menu_no_tags "Desktop environments" \\
            "Choose an environment to install or configure:$(tui_hint_line Open)" \\
            "${opts[@]}" \\
            back "Back" || return $?
        case "$c" in
            back|'') return 0 ;;
            *)
                systui_desktop_available "$c" || continue
                IFS='|' read -r tag title desc _rest <<< "$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$c" "$(systui_desktop_family)")"
                if systui_desktop_installed "$c"; then
                    tui_yesno "$title" "$title is already installed.\\n\\nSet it as the default session?" &&
                        systui_desktop_configure_session "$c"
                else
                    local p='' dm=''
                    systui_desktop_pkgs_of "$SYSTUI_DESKTOP_CATALOG" "$c" p
                    tui_yesno "Install $title" "Install $title (${PM:-native} packages)?\\n\\n$desc" || continue
                    if systui_desktop_install_packages "$p"; then
                        row=$(systui_desktop_row "$SYSTUI_DESKTOP_CATALOG" "$c" "$(systui_desktop_family)")
                        IFS='|' read -ra fields <<< "$row"
                        dm=${fields[9]:-}
                        if [ -n "$dm" ] && [ "$dm" != none ] && command -v "$dm" >/dev/null 2>&1; then
                            tui_yesno "Enable display manager" "Enable '$dm' at boot?" && systui_desktop_set_dm "$dm"
                        fi
                        systui_desktop_configure_session "$c" || true
                    fi
                fi
                ;;
        esac
    done
}

'''
# In the main menu, add the `environments` arm.
block = block.replace('''            install)
''', '''            environments) menu_desktop_environment_list ;;
            install)
''', 1)
p.write_text(s[:a] + submenu + block + s[b:])
print('menu split')
