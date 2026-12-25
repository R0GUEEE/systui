#!/usr/bin/env bash
# systui-python front door: CLI, Bash bridge protocol, curses navigation and
# delegation to the existing Bash menu functions.
set -euo pipefail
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

SYSTUI_PYTHON_TEST_TMP="$tmp" timeout 120 python3 "$ROOT/tests/test-systui-python.py" >/dev/null 2>&1 ||
    fail 'bridge protocol'
! python3 "$PY" </dev/null >/dev/null 2>&1 && ok 'non-interactive launch refused cleanly' || fail 'accepted non-tty'

# --- curses front door under a pty --------------------------------------------
run_pty() { # <input> <output-file> [args...]
    python3 - "$1" "$2" "${@:3}" <<'PY'
import os, pty, subprocess, sys, time
inp, out, *args = sys.argv[1:]
master, slave = pty.openpty()
env = {**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'}
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py', *args],
                     stdin=slave, stdout=slave, stderr=slave, env=env)
os.close(slave)
time.sleep(2.0)
os.write(master, inp.encode())
data, end = b'', time.time() + 20
while time.time() < end:
    try:
        d = os.read(master, 65536)
        if not d: break
        data += d
    except OSError: break
    if p.poll() is not None: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PY
}

run_pty 'q' "$tmp/quit.out" >/dev/null 2>&1 || fail 'curses quit'
grep -q 'System Health' "$tmp/quit.out" || fail 'curses did not draw the sections'
grep -q 'Python menu' "$tmp/quit.out" || fail 'curses header missing'
ok 'curses menu draws and quits'

# --- installer wiring ---------------------------------------------------------
grep -Fq 'exec python3 "$SYSTUI_LIBDIR/src/python/systui_python.py"' "$ROOT/install.sh" ||
    fail 'installer does not create systui-python'
grep -Fq 'python3' "$ROOT/share/systui-deps.tsv" || fail 'python3 missing from deps'
ok 'installer and dependency manifest wired'

printf 'systui-python: all checks passed\n'
