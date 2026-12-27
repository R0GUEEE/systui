#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
F="$ROOT/install.sh"

bash -n "$F"
grep -Fq 'startup_die()' "$F"
grep -Fq 'systui_startup_check()' "$F"
grep -Fq -- '--diagnose|--doctor' "$F"
grep -Fq 'dialog failed to open the main menu' "$F"
grep -Fq 'neither stdout nor stderr is a terminal' "$F"
grep -Fq "terminal type '\$TERM' has no usable terminfo entry" "$F"
# A dialog execution failure must no longer be swallowed by `|| return 0`.
! grep -Fq 'choice=$(tui_menu' "$F" || ! grep -Fq ') || return 0' "$F"

printf 'ok - systui launcher reports startup/dialog failures instead of silently exiting\n'

if [ "$(id -u)" -ne 0 ] || ! command -v dialog >/dev/null 2>&1 || ! command -v python3 >/dev/null 2>&1; then
    printf 'skip - real launcher startup requires root, dialog and python3\n'
    exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
INSTALL_PREFIX="$tmp/prefix" SYSTUI_STATE_DIR="$tmp/state" \
    sh "$F" --no-deps >"$tmp/install.log" 2>&1

python3 - "$tmp" <<'PY'
import fcntl
import os
import pty
import select
import struct
import subprocess
import sys
import termios
import time

tmp = sys.argv[1]
master, slave = pty.openpty()
fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))

def controlling_terminal():
    os.setsid()
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)

env = os.environ.copy()
env.update(TERM="xterm", SYSTUI_DEBUG_STARTUP="1", SYSTUI_TMP_ROOT=tmp,
           SYSTUI_LOGFILE=os.path.join(tmp, "systui.log"))
env.pop("SYSTUI_TUI_THEME", None)
env.pop("SYSTUI_TUI_DISABLE", None)
process = subprocess.Popen(
    [os.path.join(tmp, "prefix/bin/systui")], stdin=slave, stdout=slave,
    stderr=slave, env=env, preexec_fn=controlling_terminal,
)
os.close(slave)
output = bytearray()
menu_seen = False
try:
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline and process.poll() is None:
        if select.select([master], [], [], 0.2)[0]:
            try:
                output.extend(os.read(master, 65536))
            except OSError:
                break
        if b"Main Menu" in output:
            menu_seen = True
            os.write(master, b"\x1b\x1b")
            break
    # Keep draining the pty: an unread terminal blocks the launcher's redraw.
    deadline = time.monotonic() + 30
    while process.poll() is None and time.monotonic() < deadline:
        if select.select([master], [], [], 0.2)[0]:
            try:
                output.extend(os.read(master, 65536))
            except OSError:
                break
    try:
        rc = process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.terminate()
        rc = process.wait(timeout=5)
    while select.select([master], [], [], 0)[0]:
        try:
            output.extend(os.read(master, 65536))
        except OSError:
            break
    if not menu_seen or rc != 0:
        sys.stderr.write(f"launcher startup failed: menu_seen={menu_seen}, exit={rc}\n")
        sys.stderr.write(output.decode(errors="replace") + "\n")
        sys.exit(1)
finally:
    if process.poll() is None:
        process.kill()
        process.wait()
    os.close(master)
print("ok - installed launcher opens the real dialog main menu")
PY
