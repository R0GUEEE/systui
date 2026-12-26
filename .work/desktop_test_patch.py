from pathlib import Path as P

p = P('/root/systui/src/features/137-desktop-environments.sh')
s = p.read_text()
old = '''    mkdir -p /etc/systui /usr/share/xsessions /usr/share/wayland-sessions 2>/dev/null || true
    cat > /etc/systui/desktop.conf <<EOF'''
new = '''    local root="${SYSTUI_DESKTOP_ROOT:-/}"
    mkdir -p "$root/etc/systui" "$root/usr/share/xsessions" "$root/usr/share/wayland-sessions" 2>/dev/null || true
    cat > "$root/etc/systui/desktop.conf" <<EOF'''
assert s.count(old) == 1
s = s.replace(old, new)
old = '''    if [ -d /etc/lightdm ]; then
        printf '[Seat:*]\\nuser-session=%s\\n' "$session" > /etc/lightdm/lightdm.conf.d/99-systui.conf 2>/dev/null || true
    fi
    if [ -d /etc/sddm.conf.d ]; then
        printf '[Autologin]\\nSession=%s\\n' "$session" > /etc/sddm.conf.d/99-systui.conf 2>/dev/null || true
    fi'''
new = '''    if [ -d "$root/etc/lightdm" ]; then
        printf '[Seat:*]\\nuser-session=%s\\n' "$session" > "$root/etc/lightdm/lightdm.conf.d/99-systui.conf" 2>/dev/null || true
    fi
    if [ -d "$root/etc/sddm.conf.d" ]; then
        printf '[Autologin]\\nSession=%s\\n' "$session" > "$root/etc/sddm.conf.d/99-systui.conf" 2>/dev/null || true
    fi'''
assert s.count(old) == 1
s = s.replace(old, new)
s = s.replace('Saved in /etc/systui/desktop.conf.', 'Saved in ${root%/}/etc/systui/desktop.conf.')
p.write_text(s)

p = P('/root/systui/tests/test-desktop-environments.sh')
s = p.read_text()
s = s.replace('''export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/build.log"''',
              '''export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/build.log"
export SYSTUI_DESKTOP_ROOT="$tmp"
mkdir -p "$tmp/bin" "$tmp/etc/lightdm/lightdm.conf.d" "$tmp/etc/sddm.conf.d"
export PATH="$tmp/bin:$PATH"''')
s = s.replace('tui_capture_menu() { local -n _c=$2; _c=install; }', 'tui_capture_menu() { local -n _c=$1; _c=install; }')
s = s.replace('/etc/systui/desktop.conf', '"$tmp/etc/systui/desktop.conf"')
s = s.replace('cat > /usr/bin/lightdm', 'cat > "$tmp/bin/lightdm"')
s = s.replace('rm -f /usr/bin/lightdm "$tmp/etc/systui/desktop.conf"', 'rm -f "$tmp/bin/lightdm" "$tmp/etc/systui/desktop.conf"')
p.write_text(s)
print('patched')
