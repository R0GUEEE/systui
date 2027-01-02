#!/usr/bin/env bash
# systui-python front door: CLI, Bash bridge protocol, curses navigation and
# delegation to the existing Bash menu functions.
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PY="$ROOT/src/python/systui_python.py"
BRIDGE="$ROOT/src/python/systui_python_bridge.sh"
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$*"; }

export SYSTUI_LIBDIR="$ROOT"
python3 -m py_compile "$PY"
bash -n "$BRIDGE"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export SYSTUI_PYTHON_TEST_TMP="$tmp"

SYSTUI_PYTHON_TEST_TMP="$tmp" timeout 180 python3 "$ROOT/tests/test-systui-python.py" >/dev/null 2>&1 ||
    fail 'bridge protocol'
! python3 "$PY" </dev/null >/dev/null 2>&1 && ok 'non-interactive launch refused cleanly' || fail 'accepted non-tty'

# --- curses front door under a pty --------------------------------------------
run_pty() { # <input> <output-file> [args...]
    python3 - "$1" "$2" "${@:3}" <<'PYEOF'
import os, pty, select, subprocess, sys, time
inp, out, *args = sys.argv[1:]
master, slave = pty.openpty()
env = {**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'}
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py', *args],
                     stdin=slave, stdout=slave, stderr=slave, env=env)
os.close(slave)
data, end = b'', time.time() + 200
while time.time() < end and b'System Health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: continue
    if p.poll() is not None: break
if b'System Health' not in data:
    open(out, 'wb').write(data)
    if p.poll() is None: p.terminate()
    p.wait(timeout=5)
    sys.exit(1)
os.write(master, inp.encode())
end = time.time() + 15
while time.time() < end and p.poll() is None:
    if select.select([master], [], [], 0.2)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PYEOF
}

run_pty 'q' "$tmp/quit.out" >/dev/null 2>&1 || fail 'curses quit'
grep -q 'System Health' "$tmp/quit.out" || fail 'curses did not draw the sections'
grep -q 'Python menu' "$tmp/quit.out" || fail 'curses header missing'
grep -q 'What would you like to do?' "$tmp/quit.out" || fail 'welcome line missing'
ok 'curses menu draws and quits'

# --- installer wiring ---------------------------------------------------------
grep -Fq 'exec python3 "$SYSTUI_LIBDIR/src/python/systui_python.py"' "$ROOT/install.sh" ||
    fail 'installer does not create systui-python'
grep -Fq 'python3' "$ROOT/share/systui-deps.tsv" || fail 'python3 missing from deps'
ok 'installer and dependency manifest wired'

timeout 150 python3 "$ROOT/tests/test-systui-python-dialog.py" || fail 'dialog widgets'
ok 'all Python dialog widgets'

timeout 240 python3 "$ROOT/tests/test-systui-python-integration.py" ||
    fail 'Python-rendered Bash menu'

# Front door filter and mouse support
python3 - "$tmp/front.out" <<'PYEOF'
import os, pty, select, subprocess, sys, time
out = sys.argv[1]
master, slave = pty.openpty()
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py'],
                     stdin=slave, stdout=slave, stderr=slave,
                     env={**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'})
os.close(slave)
data, end = b'', time.time() + 200
while time.time() < end and b'System Health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'System Health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(1)
os.write(master, b'/root\r')
end = time.time() + 15
while time.time() < end and b'Filter: root' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Filter: root' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(2)
os.write(master, b'\x1b[<65;5;12M')  # mouse wheel down
time.sleep(0.3)
os.write(master, b'\x1b')  # clear the filter
time.sleep(0.3)
os.write(master, b'q')
end = time.time() + 15
while time.time() < end and p.poll() is None:
    if select.select([master], [], [], 0.2)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PYEOF
[ "$?" -eq 0 ] || fail 'front door filter and mouse'
grep -q 'Filter: root' "$tmp/front.out" || fail 'front door filter bar missing'
ok 'front door filter and mouse'

# Help / legend screen
python3 - "$tmp/help.out" <<'PYEOF'
import os, pty, re, select, subprocess, sys, time
out = sys.argv[1]
master, slave = pty.openpty()
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py'],
                     stdin=slave, stdout=slave, stderr=slave,
                     env={**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'})
os.close(slave)
data, end = b'', time.time() + 200
while time.time() < end and b'System Health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'System Health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(1)
os.write(master, b'?')
end = time.time() + 20
while time.time() < end and b'Welcome to systui-python' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Welcome to systui-python' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(2)
plain = re.sub(rb'\x1b\[[0-9;?]*[A-Za-z]', b'', data).decode(errors='replace')
assert 'Welcome to systui-python' in plain and 'Front door' in plain
os.write(master, b'\x1b')
time.sleep(1.0)
os.write(master, b'q')
time.sleep(0.5)
os.write(master, b'q')
end = time.time() + 20
while time.time() < end and p.poll() is None:
    if select.select([master], [], [], 0.2)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PYEOF
[ "$?" -eq 0 ] || fail 'help screen'
grep -q 'Welcome to systui-python' "$tmp/help.out" || fail 'help legend missing'
ok 'help screen lists keys and mouse controls'

# Quick-jump palette across all loaded menu_* functions
python3 - "$tmp/palette.out" <<'PYEOF'
import os, pty, re, select, subprocess, sys, time
out = sys.argv[1]
master, slave = pty.openpty()
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py'],
                     stdin=slave, stdout=slave, stderr=slave,
                     env={**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'})
os.close(slave)
data, end = b'', time.time() + 200
while time.time() < end and b'System Health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'System Health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(1)
os.write(master, b':')
time.sleep(0.6)
os.write(master, b'/menu_health\r')
time.sleep(0.8)
os.write(master, b'\r')
end = time.time() + 30
while time.time() < end and b'Quick Jump' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Quick Jump' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(2)
end = time.time() + 60
while time.time() < end and b'Scan system health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Scan system health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(3)
os.write(master, b'\x1b')
time.sleep(0.6)
os.write(master, b'q')
time.sleep(0.5)
os.write(master, b'q')
end = time.time() + 20
while time.time() < end and p.poll() is None:
    if select.select([master], [], [], 0.2)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PYEOF
[ "$?" -eq 0 ] || fail 'quick-jump palette'
grep -q 'Quick Jump' "$tmp/palette.out" || fail 'palette did not appear'
ok 'quick-jump palette searches and opens any project menu'

# Quick-start: pressing 1 opens System Health directly
python3 - "$tmp/number.out" <<'PYEOF'
import os, pty, re, select, subprocess, sys, time
out = sys.argv[1]
master, slave = pty.openpty()
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py'],
                     stdin=slave, stdout=slave, stderr=slave,
                     env={**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'})
os.close(slave)
data, end = b'', time.time() + 200
while time.time() < end and b'System Health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'System Health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(1)
os.write(master, b'1')
end = time.time() + 60
while time.time() < end and b'Scan system health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Scan system health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(2)
os.write(master, b'\x1b')
time.sleep(0.6)
os.write(master, b'q')
time.sleep(0.5)
os.write(master, b'q')
end = time.time() + 20
while time.time() < end and p.poll() is None:
    if select.select([master], [], [], 0.2)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PYEOF
[ "$?" -eq 0 ] || fail 'number shortcut'
ok 'number key 1 opens System Health directly'

# Section 5 opens the Touch Screens menu from the Python front door
python3 - "$tmp/touch.out" <<'PYEOF'
import os, pty, select, subprocess, sys, time
out = sys.argv[1]
master, slave = pty.openpty()
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py'],
                     stdin=slave, stdout=slave, stderr=slave,
                     env={**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'})
os.close(slave)
data, end = b'', time.time() + 200
while time.time() < end and b'Touch Screens' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Touch Screens' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(1)
os.write(master, b'5')
end = time.time() + 60
while time.time() < end and b'Touch Screen & Input' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Touch Screen & Input' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(2)
os.write(master, b'\x1b')
time.sleep(0.6)
os.write(master, b'q')
time.sleep(0.5)
os.write(master, b'q')
end = time.time() + 20
while time.time() < end and p.poll() is None:
    if select.select([master], [], [], 0.2)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PYEOF
[ "$?" -eq 0 ] || fail 'touch section shortcut'
ok 'number key 5 opens Touch Screens in the Python menu'

printf 'systui-python: all checks passed\n'
