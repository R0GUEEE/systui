from pathlib import Path as P
p = P('/root/systui/tests/test-build-utilities.sh')
s = p.read_text()
a = "printf 'build utilities: all checks passed\\n'"
assert s.count(a) == 1
add = '''# Per-tool management: reset, verify, dependency submenu and tool extras.
systui_bt_config_set BT_JOBS 6
systui_bt_config_set CMAKE_GENERATOR Ninja
tui_yesno() { return 0; }
systui_bt_tool_reset cmake
[ "$(systui_bt_config_get BT_JOBS 1)" = 6 ] || fail 'reset removed another tool setting'
[ "$(systui_bt_config_get CMAKE_GENERATOR Unix)" = Unix ] || fail 'reset did not restore default'
run_cmd() { printf 'RUN %s\\n' "$*" >> "$tmp"; return 0; }
systui_bt_verify make
grep -q 'RUN make --version' "$tmp" || fail 'verify did not run the tool'
systui_bt_tool_extras_menu ccache
printf 'stats\\n' > "$tmp/e1"
tui_menu_no_tags() { IFS= read -r c < "$tmp/e1"; printf '%s\\n' "$c"; }
systui_bt_tool_extras_menu ccache
grep -q 'RUN ccache -s' "$tmp" || fail 'ccache stats action missing'
printf 'clear\\n' > "$tmp/e1"
systui_bt_tool_extras_menu ccache
grep -q 'RUN ccache -C' "$tmp" || fail 'ccache clear action missing'
printf 'sdk\\n' > "$tmp/e1"
systui_bt_tool_extras_menu xcross
ok 'per-tool configuration, reset, verification and management actions'

'''
p.write_text(s.replace(a, add + a))
print('test added')
