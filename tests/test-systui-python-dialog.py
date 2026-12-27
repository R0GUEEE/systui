#!/usr/bin/env python3
"""Test every widget in the Python dialog renderer under a pty."""
from __future__ import annotations

import os
import pty
import select
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIALOG = ROOT / "src/python/systui_dialog.py"


def run_widget(args: list[str], keys: bytes, stdout_file=None) -> tuple[int, str, str]:
    master, slave = pty.openpty()
    env = {**os.environ, "TERM": "xterm", "LINES": "24", "COLUMNS": "80"}
    import fcntl
    import termios

    def controlling_tty() -> None:
        os.setsid()
        fcntl.ioctl(slave, termios.TIOCSCTTY, 0)

    out = open(stdout_file, "wb") if stdout_file else slave
    p = subprocess.Popen(
        [sys.executable, str(DIALOG), "--backtitle", "BT", "--title", "T"] + args,
        stdin=slave, stdout=out, stderr=subprocess.PIPE, env=env,
        preexec_fn=controlling_tty,
    )
    os.close(slave)
    if stdout_file:
        out.close()
    data, end = b"", time.time() + 10
    while time.time() < end:
        if select.select([master], [], [], 0.2)[0]:
            try:
                d = os.read(master, 65536)
                if not d:
                    break
                data += d
            except OSError:
                break
        if p.poll() is not None:
            break
        if keys and any(w in data for w in (b"System Health", b"Choose", b"Pick", b"Value", b"Secret", b"Continue?", b"Hello", b"line one", b"Working", b"alpha")):
            os.write(master, keys)
            keys = b""
    if keys:
        os.write(master, keys)
    end = time.time() + 5
    while time.time() < end and p.poll() is None:
        if select.select([master], [], [], 0.1)[0]:
            try: data += os.read(master, 65536)
            except OSError: break
    try:
        err = p.communicate(timeout=3)[1].decode(errors="replace")
    except subprocess.TimeoutExpired:
        p.kill()
        err = p.communicate()[1].decode(errors="replace")
    os.close(master)
    return p.returncode, err.strip(), data.decode(errors="replace")


def check(cond: bool, msg: str, screen: str = "") -> None:
    if not cond:
        raise AssertionError(f"{msg}\nscreen={screen[:600]}")
    print(f"  ok: {msg}")


with tempfile.TemporaryDirectory() as td:
    tmp = Path(td)
    rc, err, screen = run_widget(["--menu", "Choose", "10", "40", "3", "health", "System Health", "rootfs", "Root Filesystems"], b"\r")
    check(rc == 0 and err == "health" and "System Health" in screen, "menu selects first tag", screen)

    rc, err, _ = run_widget(["--menu", "Choose", "10", "40", "3", "health", "System Health", "rootfs", "Root Filesystems"], b"\x1b")
    check(rc == 255 and err == "", "menu Esc cancels")

    rc, err, _ = run_widget(["--no-tags", "--menu", "Choose", "10", "40", "3", "a", "First", "b", "Second"], b"\x1b[B\r")
    check(rc == 0 and err == "b", "no-tags menu navigation")

    rc, err, _ = run_widget(
        ["--radiolist", "Pick", "10", "40", "3", "a", "First", "off", "b", "Second", "on"], b"\x1b[B\r")
    check(rc == 0 and err == "b", "radiolist navigation and selection")

    rc, err, _ = run_widget(
        ["--checklist", "Pick", "10", "40", "3", "a", "First", "off", "b", "Second", "on"], b"\r")
    check(rc == 0 and err == "b", "checklist quotes tags only when needed")
    rc, err, _ = run_widget(
        ["--checklist", "Pick", "10", "40", "3", "a b", "First", "on", "c", "Second", "on"], b"\r")
    check(rc == 0 and err == '"a b" c', "checklist quotes tags with spaces")
    radio = ["--radiolist", "Pick", "10", "40", "3", "a", "First", "off", "b", "Second", "on"]
    rc, err, _ = run_widget(radio, b"\r")
    check(rc == 0 and err == "b", "radiolist Enter keeps the current choice")
    rc, err, _ = run_widget(radio, b"\x1b[A \r")
    check(rc == 0 and err == "a", "radiolist Space changes the choice")

    rc, err, _ = run_widget(["--inputbox", "Value", "10", "40", "initial"], b"XY\r")
    check(rc == 0 and err == "initialXY", "inputbox edits text")

    rc, err, _ = run_widget(["--inputbox", "Value", "10", "40", ""], "é日".encode() + b"\r")
    check(rc == 0 and err == "é日", "inputbox accepts UTF-8")
    rc, err, _ = run_widget(["--inputbox", "Value", "10", "40", "x"], b"\x1b[24;5~y\r")
    check(rc == 0 and err == "xy", "an unknown key neither cancels nor types")

    rc, err, _ = run_widget(["--passwordbox", "Secret", "10", "40"], b"abc\r")
    check(rc == 0 and err == "abc", "passwordbox returns text")

    rc, err, _ = run_widget(["--yesno", "Continue?", "8", "40"], b"y")
    check(rc == 0, "yesno y accepts")
    rc, err, _ = run_widget(["--yesno", "Continue?", "8", "40"], b"\r")
    check(rc == 0, "yesno Enter accepts, like dialog")
    rc, err, _ = run_widget(["--defaultno", "--yesno", "Continue?", "8", "40"], b"\r")
    check(rc == 1, "yesno --defaultno Enter declines")
    rc, err, _ = run_widget(["--yesno", "Continue?", "8", "40"], b"n")
    check(rc == 1, "yesno n declines")
    rc, err, screen = run_widget(["--msgbox", "Hello", "8", "40"], b"\r")
    check(rc == 0 and "Hello" in screen, "msgbox displays text", screen)

    rc, err, screen = run_widget(["--msgbox", "Hello\\nthere", "8", "40"], b"\r")
    check("\\n" not in screen, "backslash-n becomes a line break", screen)
    tf = tmp / "long.txt"
    tf.write_text("line one\n" + "".join(f"row{i}\n" for i in range(500)) + "zz final zz\n")
    rc, err, screen = run_widget(["--textbox", str(tf), "8", "40"], b"\x1b[F\r")
    check("zz final zz" in screen, "textbox reaches the end of a long file", screen)

    tf = tmp / "info.txt"
    tf.write_text("line one\nline two\n")
    rc, err, screen = run_widget(["--textbox", str(tf), "8", "40"], b"\r")
    check(rc == 0 and "line one" in screen, "textbox shows file", screen)

    rc, err, screen = run_widget(["--gauge", "Working", "8", "40", "42"], b"\r")
    check(rc == 0 and "42%" in screen, "gauge shows percent", screen)

    ef = tmp / "edit.txt"
    ef.write_text("alpha\n")
    rc, err, _ = run_widget(["--editbox", str(ef), "12", "40"], b"X\x13")
    check(rc == 0 and err == "Xalpha", "editbox returns the text on stderr, like dialog")

    # Filter bar
    menu = ["--menu", "Choose", "10", "40", "3",
            "alpha", "First item", "beta", "Second item", "gamma", "Third item"]
    rc, err, _ = run_widget(menu, b"/beta\r\r")
    check(rc == 0 and err == "beta", "filter selects a matching entry")
    rc, err, _ = run_widget(menu, b"/beta\r\x1b\r")
    check(rc == 0 and err == "alpha", "Esc clears the filter")
    rc, err, _ = run_widget(menu, b"/zzz\r\r")
    check(rc == 1, "empty filter result cancels cleanly")

    # Mouse wheel and click (SGR sequences with TERM=xterm)
    rc, err, _ = run_widget(menu, b"\x1b[<65;5;8M\r")
    check(rc == 0 and err == "beta", "mouse wheel down moves the selection")
    rc, err, _ = run_widget(menu, b"\x1b[<0;5;9M\r")
    check(rc == 0 and err == "beta", "mouse click selects a row")
    rc, err, _ = run_widget(menu, b"\x1b[<0;5;8M")
    check(rc == 0 and err == "alpha", "mouse click on a menu row selects it")

    # Clickable OK / Cancel footer buttons (SGR mouse coords are 1-based)
    rc, err, _ = run_widget(menu, b"\x1b[<0;63;23M")
    check(rc == 0 and err == "alpha", "clicking OK accepts the menu")
    rc, err, _ = run_widget(menu, b"\x1b[<0;73;23M")
    check(rc == 255 and err == "", "clicking Cancel dismisses the menu")
    rc, err, _ = run_widget(["--yesno", "Sure?", "8", "40"], b"\x1b[<0;65;23M")
    check(rc == 0, "clicking Yes accepts")
    rc, err, _ = run_widget(["--yesno", "Sure?", "8", "40"], b"\x1b[<0;74;23M")
    check(rc == 1, "clicking No declines")
    rc, err, _ = run_widget(["--msgbox", "Done", "8", "40"], b"\x1b[<0;75;23M")
    check(rc == 0, "clicking OK closes msgbox")

    # Keyboard button focus (Tab / Shift-Tab / Enter)
    menu = ["--menu", "Choose", "10", "40", "3",
            "alpha", "First item", "beta", "Second item", "gamma", "Third item"]
    rc, err, _ = run_widget(menu, b"\t\r")
    check(rc == 255 and err == "", "Tab focuses Cancel; Enter cancels")
    rc, err, _ = run_widget(menu, b"\t\t\r")
    check(rc == 0 and err == "alpha", "Tab twice focuses OK; Enter accepts")
    rc, err, _ = run_widget(menu, b"\t\x1b[Z\r")
    check(rc == 0 and err == "alpha", "Shift-Tab returns focus to OK")
    rc, err, _ = run_widget(["--yesno", "Sure?", "8", "40"], b"\t\r")
    check(rc == 1, "Tab focuses No; Enter declines")
    rc, err, _ = run_widget(["--inputbox", "Value", "10", "40", "hi"], b"\t\r")
    check(rc == 0 and err == "hi", "Tab with one button keeps OK focused")

print("systui_dialog: all widgets passed")
