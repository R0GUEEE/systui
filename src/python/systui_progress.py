#!/usr/bin/env python3
"""systui — curses progress viewer with verbose output and a visual bar.

Invoked by systui_tui_progress_run while a command runs in the background.
Watches a log file and a status file, renders a framed progress panel, and
lets the user scroll verbose output. Exiting the viewer never kills the
underlying command.
"""
from __future__ import annotations

import argparse
import curses
import os
import re
import time
from pathlib import Path

STEP = re.compile(r"\((\d+)/(\d+)\)|\[(\d+)/(\d+)\]|Step\s+(\d+)/(\d+)", re.I)


class Screen:
    def __init__(self) -> None:
        self.scr = curses.initscr()
        curses.noecho()
        curses.cbreak()
        self.scr.keypad(True)
        self.scr.nodelay(True)
        self.pending: int | None = None
        try:
            curses.mousemask(curses.ALL_MOUSE_EVENTS | curses.REPORT_MOUSE_POSITION)
            curses.mouseinterval(0)
        except curses.error:
            pass
        try:
            curses.start_color()
            curses.use_default_colors()
            curses.init_pair(1, curses.COLOR_CYAN, -1)
            curses.init_pair(2, curses.COLOR_BLACK, curses.COLOR_CYAN)
            curses.init_pair(3, curses.COLOR_GREEN, -1)
            curses.init_pair(4, curses.COLOR_RED, -1)
            curses.init_pair(5, curses.COLOR_YELLOW, -1)
        except curses.error:
            pass

    def close(self) -> None:
        self.scr.keypad(False)
        curses.nocbreak()
        curses.echo()
        curses.endwin()

    def getch(self) -> int:
        if self.pending is not None:
            key, self.pending = self.pending, None
            return key
        key = self.scr.getch()
        if key != 27:
            return key
        self.scr.nodelay(True)
        time.sleep(0.03)
        nxt = self.scr.getch()
        self.scr.nodelay(False)
        if nxt != ord("["):
            if nxt != -1:
                self.pending = nxt
            return 27
        time.sleep(0.01)
        code = self.scr.getch()
        return {
            ord("A"): curses.KEY_UP,
            ord("B"): curses.KEY_DOWN,
            ord("C"): curses.KEY_RIGHT,
            ord("D"): curses.KEY_LEFT,
            ord("5"): curses.KEY_PPAGE,
            ord("6"): curses.KEY_NPAGE,
        }.get(code, 27)

    def put(self, y: int, x: int, text: str, attr: int = 0) -> None:
        h, w = self.scr.getmaxyx()
        if y < 0 or y >= h - 1 or x < 0 or x >= w - 1:
            return
        text = text.replace("\r", "").replace("\x1b", "")
        self.scr.addnstr(y, x, text, w - 1 - x, attr)

    def frame(self, y: int, x: int, h: int, w: int, title: str = "") -> None:
        if h < 3 or w < 5:
            return
        self.put(y, x, "┌" + "─" * (w - 2) + "┐")
        for r in range(y + 1, y + h - 1):
            self.put(r, x, "│")
            self.put(r, x + w - 1, "│")
        self.put(y + h - 1, x, "└" + "─" * (w - 2) + "┘")
        if title:
            self.put(y, x + 2, " " + title + " ", curses.color_pair(1))

def read_lines(path: Path, offset: int) -> tuple[list[str], int]:
    if not path.is_file():
        return [], offset
    with path.open("rb") as fh:
        fh.seek(offset)
        chunk = fh.read(2 * 1024 * 1024)
        new_offset = fh.tell()
    text = chunk.decode("utf-8", errors="replace").replace("\r", "")
    return text.splitlines(), new_offset


def progress_of(lines: list[str]) -> int | None:
    last = None
    for line in lines[-80:]:
        m = STEP.search(line)
        if m:
            groups = [g for g in m.groups() if g is not None]
            if len(groups) >= 2 and groups[1].isdigit() and int(groups[1]) > 0:
                last = min(99, max(1, int(groups[0]) * 100 // int(groups[1])))
    return last


def bar(percent: int, width: int) -> str:
    filled = max(0, min(width, width * percent // 100))
    return "█" * filled + "░" * (width - filled)


def main() -> int:
    ap = argparse.ArgumentParser(prog="systui-progress")
    ap.add_argument("--title", required=True)
    ap.add_argument("--log", required=True)
    ap.add_argument("--status-file", required=True)
    ap.add_argument("--total", type=int, default=0)
    args = ap.parse_args()

    log_path = Path(args.log)
    status_path = Path(args.status_file)
    offset = 0
    lines: list[str] = []
    started = time.monotonic()
    scroll = 0
    full_log = False
    detaching = False
    finished_at = None

    def status() -> str:
        try:
            return status_path.read_text().strip()
        except OSError:
            return "running"

    scr = Screen()
    try:
        while True:
            st = status()
            fresh, offset = read_lines(log_path, offset)
            if fresh:
                lines.extend(fresh)
                if len(lines) > 4000:
                    lines = lines[-4000:]
            done = st != "running"
            if done and finished_at is None:
                finished_at = time.monotonic()
            elif not done:
                finished_at = None
            elapsed = int(time.monotonic() - started)
            if done:
                pct = 100 if st == "done" else (progress_of(lines) or 0)
            elif args.total > 0:
                pct = min(99, len(lines) * 100 // args.total)
            else:
                pct = progress_of(lines)
                if pct is None:
                    pct = 5 + int((time.monotonic() - started) * 12) % 90

            h, w = scr.scr.getmaxyx()
            scr.scr.erase()
            scr.put(0, 1, f"◆  SYSTUI  ·  {args.title}"[: w - 3], curses.color_pair(1))
            scr.scr.addnstr(0, w - 13, "─" * 11, 11, curses.color_pair(1))

            panel_y = 2 if h >= 12 else 1
            panel_h = 6 if h >= 12 else 4
            panel_w = max(30, w - 4)
            scr.frame(panel_y, 2, panel_h, panel_w, " Progress ")
            state_text = {
                "running": "RUNNING",
                "done": "COMPLETE",
                "failed": "FAILED",
            }.get(st, st.upper())
            attr = curses.color_pair(3) if st == "done" else (
                curses.color_pair(4) if st == "failed" else curses.color_pair(5)
            )
            scr.put(panel_y + 1, 4, f"Status  : {state_text}", attr)
            scr.put(panel_y + 1, 26, f"Elapsed : {elapsed // 60:02d}:{elapsed % 60:02d}", 0)
            scr.put(panel_y + 1, 48, f"Lines   : {len(lines)}")
            bar_w = max(10, panel_w - 16)
            scr.put(panel_y + 2, 4, "[", 0)
            scr.put(panel_y + 2, 5, bar(100 if done and st == "done" else (
                5 + int((time.monotonic() - started) * 12) % 90 if pct is None else pct
            ), bar_w), attr)
            scr.put(panel_y + 2, 5 + bar_w, f"] {pct:3d}%", 0)

            body_y = panel_y + panel_h
            body_h = h - body_y - 1
            scr.frame(body_y, 2, body_h, panel_w, " Verbose output ")
            view = lines if full_log else lines[-max(1, body_h - 2) :]
            top = max(0, len(view) - (body_h - 2) - scroll)
            visible = view[top : top + body_h - 2]
            for idx, line in enumerate(visible):
                scr.put(body_y + 1 + idx, 4, line[: max(10, panel_w - 4)])
            hint = (
                "[↑/↓/PgUp/PgDn] scroll  [v] full log  [Esc] hide (continues)  "
                "[Enter] close" if done else
                "[↑/↓/PgUp/PgDn] scroll  [v] full log  [Esc] hide (continues)"
            )
            scr.put(h - 1, 1, hint[: w - 2], curses.color_pair(1))
            scr.scr.refresh()

            key = scr.getch()
            if key == -1:
                if done and finished_at is not None and not detaching and (time.monotonic() - finished_at) > 2.0:
                    break
                time.sleep(0.12)
                continue
            if key in (curses.KEY_UP, ord("k")):
                scroll = min(max(0, len(view) - 1), scroll + 1)
            elif key in (curses.KEY_DOWN, ord("j")):
                scroll = max(0, scroll - 1)
            elif key == curses.KEY_PPAGE:
                scroll = min(max(0, len(view) - 1), scroll + max(1, body_h - 2))
            elif key == curses.KEY_NPAGE:
                scroll = max(0, scroll - max(1, body_h - 2))
            elif key == curses.KEY_MOUSE:
                try:
                    _, _, _, _, bstate = curses.getmouse()
                    if bstate & curses.BUTTON4_PRESSED:
                        scroll += 3
                    elif bstate & curses.BUTTON5_PRESSED:
                        scroll = max(0, scroll - 3)
                except curses.error:
                    pass
            elif key == ord("v"):
                full_log = not full_log
                scroll = 0
            elif key == 27 or key == ord("q"):
                detaching = True
                break
            elif key in (10, 13) and done:
                break
            elif key == curses.KEY_RESIZE:
                scr.scr.erase()
            if done and finished_at is not None and not detaching and (time.monotonic() - finished_at) > 2.0:
                break
    finally:
        scr.close()
    if detaching:
        print(f"Command continues in the background. Output: {log_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
