#!/usr/bin/env python3
"""Direct tests of the systui-python bridge protocol and CLI."""
from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "src" / "python"))
import systui_python as sp  # noqa: E402

tmp = Path(os.environ["SYSTUI_PYTHON_TEST_TMP"])
dialog = tmp / "dialog"
dialog.write_text("""#!/bin/sh
# Every menu gets Back, which exits cleanly without recursing.
back=0
for arg in "$@"; do
    [ "$arg" = "--menu" ] && back=1
done
[ "$back" = 1 ] && printf 'back\\n'
exit 0
""")
dialog.chmod(0o755)

# --- CLI ---
assert sp.version() == (ROOT / "src/VERSION").read_text().strip()
assert subprocess.run([sys.executable, sp.__file__, "--help"], capture_output=True).returncode == 0
out = subprocess.run([sys.executable, sp.__file__, "--list"], capture_output=True, text=True, check=True).stdout
for tag in ("health", "ish_aok", "rootfs", "config", "touch"):
    assert any(line.startswith(tag + "\t") for line in out.splitlines()), tag

# --- bridge ---
env = {**os.environ, "SYSTUI_LIBDIR": str(ROOT), "DIALOG": str(dialog),
       "SYSTUI_PYTHON_USE_DIALOG": "1"}
os.environ.update(env)
sp.LIBDIR = ROOT
sp.BRIDGE = ROOT / "src/python/systui_python_bridge.sh"
b = sp.Bridge()
b.start()
status = b.status or {}
assert status.get("version") == sp.version(), status
assert int(status.get("features", 0)) > 100, status
menus = b.menus()
assert len(menus) > 100 and "menu_health" in menus and "menu_ish_aok_tools" in menus, len(menus)
assert "menu_touch_screen" in menus
assert b.call("menu_ish_aok_tools", "iSH-AOK Tools") == 0
try:
    b.call("bad;name", "evil")
    raise AssertionError("unsafe name accepted by Python")
except ValueError:
    pass
# The bridge rejects unsafe names too when spoken to directly.
b.commands.write("call:bad;name:evil\n")
b.commands.flush()
assert b.replies.readline().strip() == "DONE 2"
b.close()
print("  ok: CLI, bridge READY/STATUS/call/rejection")
