#!/usr/bin/env python3
"""systui-python — alternative Python/curses front door for systui.

The Bash feature stack remains authoritative: this front door loads the same
core modules and features through a persistent Bash bridge, then calls the same
menu functions via ``tui_call_menu``. Every widget is rendered in Python/curses
by ``systui_dialog.py``, which implements the dialog CLI used by
``systui_tui_run``, so the entire project's menu graph runs through Python.

Usage:
    systui-python              interactive menu (needs a terminal and root)
    systui-python --status     print detected runtime state and exit
    systui-python --list       print the section list and exit
    systui-python --version    print the systui version and exit
"""
from __future__ import annotations

import argparse
import curses
import os
import shlex
import subprocess
import sys
import time
from dataclasses import dataclass

import systui_dialog
from pathlib import Path

HERE = Path(__file__).resolve().parent


def resolve_libdir() -> Path:
    """Find the installed systui tree (or the checkout when run from source)."""
    env = os.environ.get("SYSTUI_LIBDIR")
    if env:
        return Path(env)
    candidates = (
        HERE.parent.parent,                # running from src/python in a checkout
        HERE.parent.parent / "lib" / "systui",  # /usr/bin -> /usr/lib/systui
        Path("/usr/local/lib/systui"),
        Path("/usr/lib/systui"),
    )
    for base in candidates:
        if (base / "src" / "VERSION").is_file():
            return base
    return HERE.parent.parent


LIBDIR = resolve_libdir()
VERSION_FILE = LIBDIR / "src" / "VERSION"
BRIDGE = LIBDIR / "src" / "python" / "systui_python_bridge.sh"
REPLY_FD = 3

HELP_TEXT = """Welcome to systui-python
========================
Choose a section below to open its menus. Everything is rendered in Python,
while the commands and menus come from the same systui feature stack.

Front door (this screen)
  1 - 6               open a section directly by number

Front door (this screen)
  Up / Down / j / k   move between sections
  Enter or double-click  open the selected section
  Single-click        select a row
  /                   filter sections by name, tag or description
  : or Ctrl-P         quick-jump palette (search all project menus)
  Esc                 clear the filter, or quit when empty
  r                   refresh detected runtime status
  ? or h              show this help screen
  q / Esc             quit

Dialog screens (all menus in the project)
  Up / Down / j / k   move between entries
  PageUp / PageDown   move a page at a time
  Space               toggle (checklist) or select (radiolist)
  /                   filter entries by tag or description
  Tab / Shift-Tab     move focus between [ OK ] and [ Cancel ]
  Enter               accept (or activate the focused button)
  Esc                 cancel / clear filter
  y / n               Yes / No in confirmation dialogs
  Ctrl-U              clear an input field
  Ctrl-S              save in an edit box

Mouse
  Wheel up / down     scroll or move the selection
  Single-click a row  select it; double-click opens it
  Click [ OK ]        accept the dialog
  Click [ Cancel ]    dismiss the dialog
  Click [ Yes ]/[ No ] answer a confirmation

All menus and widgets are rendered by systui_dialog.py in Python/curses.
Set SYSTUI_PYTHON_USE_DIALOG=1 to use the system dialog binary instead.
"""

# tag, title, description, Bash menu function
SECTIONS = (
    ("health", "System Health", "Check status, run reports and repair issues", "menu_health"),
    ("ish_aok", "iSH-AOK Tools", "Background services, device tools and quick setup", "menu_ish_aok_tools"),
    ("rootfs", "Root Filesystems", "Build, manage, enter or pack a guest Linux", "menu_rootfs"),
    ("config", "System Configuration", "Network, packages, services, users and storage", "menu_sysconfig"),
    ("touch", "Touch Screens", "Detect, calibrate and configure touch input", "menu_touch_screen"),
    ("main", "All Menus (Classic)", "Open the complete classic main menu", "main_menu"),
)



def version() -> str:
    try:
        return VERSION_FILE.read_text().strip() or "dev"
    except OSError:
        return "dev"


@dataclass
class Bridge:
    """Persistent Bash child holding the loaded systui feature stack."""

    process: subprocess.Popen | None = None
    replies = None
    commands = None
    status: dict[str, str] | None = None

    def start(self) -> None:
        if self.process is not None:
            return
        if not BRIDGE.is_file():
            raise RuntimeError(f"missing bridge: {BRIDGE}")
        read_fd, write_fd = os.pipe()
        cmd_r, cmd_w = os.pipe()
        os.set_inheritable(write_fd, True)
        os.set_inheritable(cmd_r, True)

        env = os.environ.copy()
        env["SYSTUI_LIBDIR"] = str(LIBDIR)
        env["SYSTUI_PYTHON_REPLY_FD"] = str(write_fd)
        env["SYSTUI_PYTHON_CMD_FD"] = str(cmd_r)
        # Render every widget in the project with the Python dialog shim.
        if os.environ.get("SYSTUI_PYTHON_USE_DIALOG") != "1":
            env["DIALOG"] = str(LIBDIR / "src" / "python" / "systui_dialog.py")
        self.process = subprocess.Popen(
            ["bash", str(BRIDGE)],
            stdin=None,
            stdout=None,
            stderr=None,
            env=env,
            pass_fds=(write_fd, cmd_r),
        )
        os.close(write_fd)
        os.close(cmd_r)
        self.commands = os.fdopen(cmd_w, "w", encoding="utf-8", buffering=1)
        self.replies = os.fdopen(read_fd, "r", encoding="utf-8", buffering=1)
        line = self.replies.readline().strip()
        if line == "READY":
            self.refresh()
        else:
            raise RuntimeError(f"bridge failed to start: {line or 'unexpected exit'}")
        if self.process.poll() is not None:
            raise RuntimeError("bridge exited during startup")

    def _request(self, text: str) -> str:
        if self.commands is None:
            raise RuntimeError("bridge is not running")
        try:
            self.commands.write(text + "\n")
            self.commands.flush()
            line = self.replies.readline().strip()
        except OSError as exc:  # BrokenPipeError when the Bash side has gone
            raise RuntimeError(f"bridge is gone: {exc}") from exc
        if not line:
            raise RuntimeError("bridge closed its reply channel")
        return line

    def refresh(self) -> dict[str, str]:
        line = self._request("status")
        if not line.startswith("STATUS "):
            raise RuntimeError(f"unexpected status reply: {line}")
        fields = shlex.split(line[len("STATUS "):])
        self.status = dict(item.split("=", 1) for item in fields if "=" in item)
        return self.status

    def doctor(self) -> list[str]:
        """Rootfs build preflight report from the loaded engine."""
        lines = self._request_group("doctor", "DOCTOR", "DOCTOR_END")
        return lines

    def _request_group(self, command: str, begin: str, end: str) -> list[str]:
        if self.process is None:
            raise RuntimeError("bridge not started")
        self.commands.write(command + "\n")
        self.commands.flush()
        out: list[str] = []
        while True:
            line = self.replies.readline()
            if not line:
                raise RuntimeError("bridge closed during doctor")
            text = line.rstrip("\n")
            if text == begin:
                continue
            if text == end:
                return out
            out.append(text)

    def menus(self) -> list[str]:
        """All menu_* functions loaded by the Bash feature stack."""
        line = self._request("functions")
        if not line.startswith("FUNCTIONS "):
            raise RuntimeError(f"unexpected functions reply: {line}")
        return [name for name in line[len("FUNCTIONS "):].split() if name.isidentifier()]

    def call(self, function: str, label: str) -> int:
        if not function.isidentifier():
            raise ValueError(f"unsafe menu function: {function}")
        line = self._request(f"call:{function}:{label.replace(chr(10), ' ')}")
        if line.startswith("DONE "):
            try:
                return int(line.split(" ", 1)[1])
            except ValueError:
                return 1
        raise RuntimeError(f"unexpected call reply: {line}")

    def close(self) -> None:
        if self.process is None:
            return
        try:
            if self.commands and not self.commands.closed:
                self.commands.write("quit\n")
                self.commands.flush()
                self.process.wait(timeout=5)
        except (OSError, subprocess.TimeoutExpired):
            self.process.terminate()
        finally:
            if self.replies:
                self.replies.close()
            if self.commands:
                self.commands.close()
            self.process = None
            self.replies = None
            self.commands = None


def status_lines(status: dict[str, str] | None) -> list[str]:
    s = status or {}
    return [
        f"systui {s.get('version', version())}  ·  python front door",
        f"runtime : {s.get('runtime', 'unknown')}",
        f"init    : {s.get('init', 'unknown')}",
        f"packages: {s.get('pm', 'unknown')}",
        f"distro  : {s.get('distro', 'unknown')}",
        f"features: {s.get('features', '?')}",
        f"logfile : {s.get('logfile', 'unknown')}",
    ]


class FrontDoor:
    """Curses front door; suspends curses while a Bash/dialog menu runs."""

    def __init__(self, bridge: Bridge) -> None:
        self.bridge = bridge
        self.selected = 0
        self.message = ""
        self.filter = ""
        self.message = ""
        self.message_ttl = 0
        self.screen: systui_dialog.Screen | None = None
        self.row_map: dict[int, int] = {}

    def shown(self) -> list[int]:
        if not self.filter:
            return list(range(len(SECTIONS)))
        needle = self.filter.lower()
        return [i for i, sec in enumerate(SECTIONS)
                if needle in sec[1].lower() or needle in sec[2].lower() or needle in sec[0].lower()]

    def enter(self) -> None:
        self.screen = systui_dialog.Screen()

    def leave(self) -> None:
        if self.screen is not None:
            self.screen.close()
            self.screen = None

    def draw(self) -> None:
        assert self.screen is not None
        scr = self.screen
        h, w = scr.size
        scr.scr.erase()
        if h < 12 or w < 54:
            scr.put(0, 0, "Terminal too small (min 54x12)")
            scr.refresh()
            return

        scr.put(0, 0, " " * w, scr.accent())
        scr.put(0, 1, f" ◆  SYSTUI  {version()}  ·  Python menu", scr.accent())
        scr.put(1, 0, " " * w)
        scr.put(1, 1, "─" * (w - 2), scr.border())

        sidebar_w = 30 if w >= 88 else 0
        main_w = w - sidebar_w - 4
        inner_w = main_w - 8
        scr.box(2, 1, h - 5, main_w, " Choose a section ")
        if sidebar_w:
            scr.box(2, 1 + main_w + 1, h - 5, sidebar_w, " This device ")

        shown = self.shown()
        if self.selected >= len(shown):
            self.selected = max(0, len(shown) - 1)
        self.row_map = {}
        scr.put(3, 4, "What would you like to do?", scr.good())
        title_y = 5
        if self.filter:
            scr.put(4, 4, f"Filter: {self.filter}  ({len(shown)} matches)", scr.accent())
        max_rows = h - 7 - title_y
        for n, idx in enumerate(shown[:max_rows]):
            _tag, title, desc, _fn = SECTIONS[idx]
            y = title_y + n
            num = f"[{idx + 1}]"
            text = f" {num:<4} {title:<21} {desc}"[:inner_w]
            if n == self.selected:
                scr.put(y, 3, "▸ ", scr.good())
                scr.put(y, 5, " " * (main_w - 7), scr.highlight())
                scr.put(y, 6, text, scr.highlight())
            else:
                scr.put(y, 3, "  ", 0)
                scr.put(y, 5, text)
            self.row_map[y] = n

        if sidebar_w:
            sx = 1 + main_w + 3
            status = self.bridge.status or {}
            rows = [
                f"OS      : {status.get('distro', 'unknown')}",
                f"Runtime : {status.get('runtime', 'unknown')}",
                f"Init    : {status.get('init', 'unknown')}",
                f"Packages: {status.get('pm', 'unknown')}",
                f"Features: {status.get('features', '?')}",
                "",
                "Quick keys",
                " [1-6]   open section",
                " [:]     jump to any menu",
                " [?]     help",
                " [q]     quit",
            ]
            for n, line in enumerate(rows[: h - 8]):
                scr.put(3 + n, sx, line[: sidebar_w - 3],
                        scr.good() if n in (0, 6) else scr.muted())

        if self.message:
            scr.put(h - 3, 2, " " * (w - 4))
            scr.put(h - 3, 2, " " + self.message[: w - 4], scr.warn())
        scr.put(h - 2, 0, " " * w)
        scr.put(h - 2, 1,
                " [1-6] open  [/] filter  [:] jump  [?] help  [r] refresh  [q] quit",
                scr.muted())
        scr.refresh()

    def palette(self) -> str | None:
        """Searchable quick-jump across every menu_* function in the stack.

        Uses the same menu widget as the dialog renderer so mouse, keyboard,
        filter and scrolling behaviour match every other menu in the project.
        """
        names = self.bridge.menus()
        args = ["Quick Jump", "24", "80", "14"]
        for name in names:
            args += [name, name[len("menu_"):].replace("_", " ").title()]
        self._jump_target = None
        original_result = systui_dialog.result
        try:
            systui_dialog.result = lambda text: setattr(self, "_jump_target", text.strip())
            rc = systui_dialog.list_widget(
                systui_dialog.Screen(),
                {"title": f"systui {version()} · Quick Jump", "backtitle": "", "no_tags": False},
                "menu", args,
            )
        finally:
            systui_dialog.result = original_result
        return None if rc == 255 else self._jump_target

    def show_help(self) -> None:
        self.leave()
        scr = systui_dialog.Screen()
        try:
            systui_dialog.text_widget(
                scr, {"title": "systui-python — Help", "backtitle": f"systui {version()} · Python menu"},
                "msgbox", [HELP_TEXT, "24", "80"],
            )
        finally:
            scr.close()
        self.enter()

    def open_section(self, index: int) -> None:
        _tag, title, _desc, function = SECTIONS[index]
        self.leave()
        try:
            rc = self.bridge.call(function, title)
            self.message = "" if rc == 0 else f"{title} returned status {rc}"
        except RuntimeError as exc:
            self.message = str(exc)
        self.message_ttl = 1
        self.enter()

    def run(self) -> int:
        self.enter()
        try:
            assert self.screen is not None
            while True:
                self.draw()
                key = self.screen.getch()
                shown = self.shown()
                if self.message_ttl > 0:
                    self.message_ttl -= 1
                    if self.message_ttl == 0:
                        self.message = ""
                if key == curses.KEY_MOUSE:
                    ev = self.screen.mouse()
                    if ev is None:
                        continue
                    mx, my, bstate = ev
                    if self.screen.wheel_up(bstate):
                        self.selected = max(0, self.selected - 1)
                    elif self.screen.wheel_down(bstate):
                        self.selected = min(max(0, len(shown) - 1), self.selected + 1)
                    elif my in self.row_map and bstate & curses.BUTTON1_PRESSED:
                        already = self.selected == self.row_map[my]
                        self.selected = self.row_map[my]
                        # Entering the full classic menu is a bigger step; let
                        # one click select it and a second click or Enter open.
                        if already or SECTIONS[shown[self.selected]][0] != "main":
                            key = 10
                if key in (ord("/"),):
                    height, width = self.screen.size
                    new_filter = self.screen.filter_prompt(1, 1, width - 2, self.filter)
                    self.filter = "" if new_filter is None else new_filter
                    self.selected = 0
                elif key in (ord("q"), 27):
                    if self.filter:
                        self.filter = ""
                        self.selected = 0
                    else:
                        return 0
                elif key in (curses.KEY_UP, ord("k")):
                    self.selected = (self.selected - 1) % max(1, len(shown))
                elif key in (curses.KEY_DOWN, ord("j")):
                    self.selected = (self.selected + 1) % max(1, len(shown))
                elif ord("1") <= key <= ord("9"):
                    idx = key - ord("1")
                    if idx < len(SECTIONS):
                        self.selected = idx
                        self.open_section(idx)
                elif key in (ord(":"), 16):  # ':' or Ctrl-P
                    target = self.palette()
                    if target:
                        self.leave()
                        try:
                            rc = self.bridge.call(target, target[len("menu_"):].replace("_", " ").title())
                            self.message = "" if rc == 0 else f"{target} returned status {rc}"
                        except RuntimeError as exc:
                            self.message = str(exc)
                        self.message_ttl = 1
                        self.enter()
                elif key in (ord("?"), ord("h")):
                    self.show_help()
                elif key in (ord("r"), ord("R")):
                    try:
                        self.bridge.refresh()
                        self.message = "Status refreshed."
                        self.message_ttl = 1
                    except RuntimeError as exc:
                        self.message = str(exc)
                        self.message_ttl = 1
                elif key in (10, 13, curses.KEY_ENTER):
                    if shown:
                        self.open_section(shown[self.selected])
                elif key == curses.KEY_RESIZE:
                    self.message = ""
        finally:
            self.leave()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="systui-python", description="systui Python front door")
    parser.add_argument("--list", action="store_true", help="print the section list and exit")
    parser.add_argument("--status", action="store_true", help="print detected runtime state and exit")
    parser.add_argument("--doctor", action="store_true", help="print rootfs build preflight and exit")
    parser.add_argument("--version", action="store_true", help="print the version and exit")
    args = parser.parse_args(argv)

    if args.version:
        print(version())
        return 0
    if args.list:
        for tag, title, desc, function in SECTIONS:
            print(f"{tag}\t{title}\t{desc}\t{function}")
        return 0
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        print("systui-python needs an interactive terminal.", file=sys.stderr)
        return 1

    bridge = Bridge()
    try:
        bridge.start()
        if args.status:
            for text in status_lines(bridge.status):
                print(text)
            print("rootfs preflight:")
            for text in bridge.doctor():
                print("  " + text)
            return 0
        if args.doctor:
            for text in bridge.doctor():
                print(text)
            return 0
        return FrontDoor(bridge).run()
    except (OSError, RuntimeError, curses.error) as exc:
        print(f"systui-python: {exc}", file=sys.stderr)
        return 1
    finally:
        bridge.close()


if __name__ == "__main__":
    sys.exit(main())
