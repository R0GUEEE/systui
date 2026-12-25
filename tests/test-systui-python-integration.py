#!/usr/bin/env python3
"""Integration: Bash menu rendered by the Python dialog shim over the bridge."""
from __future__ import annotations

import os
import pty
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src/python"))

master, slave = pty.openpty()
cmd_r, cmd_w = os.pipe()
rep_r, rep_w = os.pipe()
for fd in (cmd_r, rep_w):
    os.set_inheritable(fd, True)

env = {**os.environ, "TERM": "xterm", "LINES": "24", "COLUMNS": "80",
       "SYSTUI_LIBDIR": str(ROOT), "SYSTUI_PYTHON_CMD_FD": str(cmd_r),
       "SYSTUI_PYTHON_REPLY_FD": str(rep_w),
       "DIALOG": str(ROOT / "src/python/systui_dialog.py")}
p = subprocess.Popen(["bash", str(ROOT / "src/python/systui_python_bridge.sh")],
                     stdin=slave, stdout=slave, stderr=slave, env=env,
                     pass_fds=(cmd_r, rep_w))
os.close(slave)
os.close(cmd_r)
os.close(rep_w)

seen = bytearray()
done = threading.Event()


def pump() -> None:
    while not done.is_set():
        try:
            chunk = os.read(master, 65536)
        except OSError:
            break
        if not chunk:
            break
        seen.extend(chunk)


thread = threading.Thread(target=pump, daemon=True)
thread.start()

replies = os.fdopen(rep_r, "r", buffering=1)
assert replies.readline().strip() == "READY", "bridge did not become ready"

os.write(cmd_w, b"call:menu_health:System Health\n")
end = time.time() + 90
while time.time() < end and b"Scan system health" not in seen:
    time.sleep(0.2)
import re

plain = re.sub(rb"\x1b\[[0-9;?]*[A-Za-z]", b"", bytes(seen))
assert b"Scan system health" in plain, "Bash menu was not rendered by Python dialog"
assert b"systui" in plain, f"Python dialog backtitle missing: {plain[:600]!r}"
os.write(master, b"\x1b")
reply = replies.readline().strip()
assert reply == "DONE 0", f"unexpected reply: {reply}"

os.write(cmd_w, b"quit\n")
assert replies.readline().strip() == "BYE"
p.wait(timeout=10)
assert p.returncode == 0
done.set()
replies.close()
os.close(master)
os.close(cmd_w)
print("  ok: Bash menu renders through the Python dialog shim")
