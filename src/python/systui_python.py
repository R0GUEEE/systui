#!/usr/bin/env python3
"""systui-python — alternative Python/curses front door for systui.

The Bash feature stack remains authoritative: this front door loads the same
core modules and features through a persistent Bash bridge, then calls the same
menu functions via ``tui_call_menu``. Only the front-door navigation and status
screen are written in Python.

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
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent


def resolve_libdir() -> Path:
    """Find the installed systui tree (or the checkout when run from source)."""
    env = os.environ.get("SYSTUI_LIBDIR")
    if env:
        return Path(env)
    candidates = (
        HERE.parent,                       # running from src/python in a checkout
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

# tag, title, description, Bash menu function
SECTIONS = (
    ("health", "System Health", "Diagnostics, reports, repairs and cleanup", "menu_health"),
    ("ish_aok", "iSH-AOK Tools", "App tools, background services and provisioning", "menu_ish_aok_tools"),
    ("rootfs", "Root Filesystems", "Build, download, enter and manage guest roots", "menu_rootfs"),
    ("config", "System Configuration", "Network, services, users, packages and storage", "menu_sysconfig"),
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
    status: dict[str, str] | None = None

    def start(self) -> None:
        if self.process is not None:
            return
        if not BRIDGE.is_file():
            raise RuntimeError(f"missing bridge: {BRIDGE}")
        read_fd, write_fd = os.pipe()
        os.set_inheritable(write_fd, True)

        env = os.environ.copy()
        env["SYSTUI_LIBDIR"] = str(LIBDIR)
        env["SYSTUI_PYTHON_REPLY_FD"] = str(write_fd)
        self.process = subprocess.Popen(
            ["bash", str(BRIDGE)],
            stdin=subprocess.PIPE,
            stdout=None,
            stderr=None,
            env=env,
            pass_fds=(write_fd,),
        )
        os.close(write_fd)
        self.replies = os.fdopen(read_fd, "r", encoding="utf-8", buffering=1)
        line = self.replies.readline().strip()
        if line == "READY":
            self.refresh()
        else:
            raise RuntimeError(f"bridge failed to start: {line or 'unexpected exit'}")
        if self.process.poll() is not None:
            raise RuntimeError("bridge exited during startup")

    def _request(self, text: str) -> str:
        if self.process is None or self.process.stdin is None:
            raise RuntimeError("bridge is not running")
        self.process.stdin.write((text + "\n").encode("utf-8"))
        self.process.stdin.flush()
        line = self.replies.readline().strip()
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
            if self.process.stdin and not self.process.stdin.closed:
                self.process.stdin.write(b"quit\n")
                self.process.stdin.flush()
                self.process.wait(timeout=5)
        except (OSError, subprocess.TimeoutExpired):
            self.process.terminate()
        finally:
            if self.replies:
                self.replies.close()
            self.process = None
            self.replies = None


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
        self.screen = None

    def enter(self) -> None:
        self.screen = curses.initscr()
        curses.noecho()
        curses.cbreak()
        self.screen.keypad(True)
        try:
            curses.start_color()
            curses.use_default_colors()
            curses.init_pair(1, curses.COLOR_CYAN, -1)
            curses.init_pair(2, curses.COLOR_BLACK, curses.COLOR_CYAN)
        except curses.error:
            pass

    def leave(self) -> None:
        if self.screen is not None:
            self.screen.keypad(False)
            curses.nocbreak()
            curses.echo()
            curses.endwin()
            self.screen = None

    def draw(self) -> None:
        assert self.screen is not None
        scr = self.screen
        scr.erase()
        height, width = scr.getmaxyx()
        if height < 10 or width < 40:
            scr.addstr(0, 0, "Terminal too small (min 40x10)")
            scr.refresh()
            return

        def line(y: int, text: str, attr: int = 0) -> None:
            scr.addstr(y, 0, text[: width - 1], attr)

        accent = curses.color_pair(1) if curses.has_colors() else curses.A_BOLD
        highlight = curses.color_pair(2) if curses.has_colors() else curses.A_REVERSE
        line(0, f" systui {version()} — Python menu", accent)
        line(1, " " + "─" * (width - 2))
        y = 2
        for text in status_lines(self.bridge.status):
            line(y, " " + text)
            y += 1
        y += 1
        line(y, " Sections", accent)
        y += 1
        for index, (_tag, title, desc, _fn) in enumerate(SECTIONS):
            text = f"  {title:<24} {desc}"
            line(y, text, highlight if index == self.selected else 0)
            y += 1
        if self.message:
            y += 1
            line(y, " " + self.message[: width - 2])
        line(height - 2, " " + "─" * (width - 2))
        line(height - 1, " [Up/Down] move  [Enter] open  [r] refresh  [q/Esc] quit")
        scr.refresh()

    def run(self) -> int:
        self.enter()
        try:
            while True:
                self.draw()
                key = self.screen.getch()
                if key in (ord("q"), 27):
                    return 0
                if key in (curses.KEY_UP, ord("k")):
                    self.selected = (self.selected - 1) % len(SECTIONS)
                elif key in (curses.KEY_DOWN, ord("j")):
                    self.selected = (self.selected + 1) % len(SECTIONS)
                elif key in (ord("r"), ord("R")):
                    try:
                        self.bridge.refresh()
                        self.message = "Status refreshed."
                    except RuntimeError as exc:
                        self.message = str(exc)
                elif key in (10, 13, curses.KEY_ENTER):
                    _tag, title, _desc, function = SECTIONS[self.selected]
                    self.leave()
                    try:
                        rc = self.bridge.call(function, title)
                        self.message = "" if rc == 0 else f"{title} returned status {rc}"
                    except RuntimeError as exc:
                        self.message = str(exc)
                    self.enter()
                elif key == curses.KEY_RESIZE:
                    self.message = ""
        finally:
            self.leave()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="systui-python", description="systui Python front door")
    parser.add_argument("--list", action="store_true", help="print the section list and exit")
    parser.add_argument("--status", action="store_true", help="print detected runtime state and exit")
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
            return 0
        return FrontDoor(bridge).run()
    except (OSError, RuntimeError, curses.error) as exc:
        print(f"systui-python: {exc}", file=sys.stderr)
        return 1
    finally:
        bridge.close()


if __name__ == "__main__":
    sys.exit(main())
