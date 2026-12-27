#!/usr/bin/env python3
"""systui_dialog — Python/curses implementation of the dialog CLI.

systui's Bash feature stack calls every widget through ``systui_tui_run``,
which executes ``$DIALOG --backtitle ... <widget> ...``. Pointing ``DIALOG``
at this script makes every menu in the project (all 137 features) render in
Python/curses without duplicating any Bash menu logic.

Widget layout follows dialog: results are printed to stderr (systui's widgets
redirect fd 2 to their command-substitution capture), --editbox included.
Exit status: 0 OK/Yes, 1 Cancel/No, 255 Esc.
"""
from __future__ import annotations

import curses
import os
import re
import shlex
import sys
import time
from pathlib import Path

WIDGETS = (
    "menu", "radiolist", "checklist", "msgbox", "yesno", "inputbox",
    "passwordbox", "textbox", "gauge", "editbox",
)


# getch() returns typed characters outside ASCII as CHAR_BASE + code point, so
# they can never be mistaken for a curses KEY_* constant.
CHAR_BASE = 1 << 24


class ParseError(Exception):
    pass


def typed(key: int) -> str:
    """The character a key press inserts, or '' when it is not text."""
    if 32 <= key < 127:
        return chr(key)
    return chr(key - CHAR_BASE) if key >= CHAR_BASE else ""


def quote_tag(tag: str) -> str:
    """Quote a checklist tag only when dialog does: most callers word-split."""
    if tag and not re.search(r'[\s"\\]', tag):
        return tag
    return '"' + tag.replace("\\", "\\\\").replace('"', '\\"') + '"'


def message(text: str) -> str:
    """dialog turns a literal backslash-n in message text into a line break."""
    return text.replace("\\n", "\n")


def parse_args(argv: list[str]) -> dict:
    opts: dict = {"backtitle": "", "title": "", "no_tags": False, "widget": "",
                  "defaultno": False}
    try:
        opts["defaultno"] = "--defaultno" in shlex.split(os.environ.get("DIALOGOPTS", ""))
    except ValueError:
        pass
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg in ("--backtitle", "--title"):
            if i + 1 >= len(argv):
                raise ParseError(f"missing value for {arg}")
            opts[arg[2:]] = argv[i + 1]
            i += 2
            continue
        if arg == "--defaultno":
            opts["defaultno"] = True
            i += 1
            continue
        if arg == "--no-tags":
            opts["no_tags"] = True
            i += 1
            continue
        if arg in ("--theme", "--default-item"):
            i += 2
            continue
        if arg.startswith("--"):
            name = arg[2:]
            if name in WIDGETS and not opts["widget"]:
                opts["widget"] = name
                i += 1
                continue
            raise ParseError(f"unsupported dialog option: {arg}")
        break
    rest = argv[i:]
    return opts, rest


def result(text: str) -> None:
    sys.stderr.write(text + "\n")
    sys.stderr.flush()


class Screen:
    def __init__(self) -> None:
        self.saved_stdout: int | None = None
        # --editbox redirects stdout to a file; curses still needs a tty.
        if not sys.stdout.isatty():
            self.saved_stdout = os.dup(1)
            tty = os.open("/dev/tty", os.O_RDWR)
            os.dup2(tty, 1)
            os.close(tty)
        self.scr = curses.initscr()
        curses.noecho()
        curses.cbreak()
        try:
            curses.meta(True)  # keep the high bit, or UTF-8 input is mangled
        except curses.error:
            pass
        self.scr.keypad(True)
        self.layout: dict = {}
        self.pending: int | None = None
        self.button_focus: str | None = None
        try:
            curses.mousemask(curses.ALL_MOUSE_EVENTS | curses.REPORT_MOUSE_POSITION)
            curses.mouseinterval(0)
        except curses.error:
            pass
        try:
            curses.start_color()
            curses.use_default_colors()
            curses.init_pair(1, curses.COLOR_CYAN, -1)     # accent
            curses.init_pair(2, curses.COLOR_BLACK, curses.COLOR_CYAN)   # highlight
            curses.init_pair(3, curses.COLOR_GREEN, -1)    # ok / good
            curses.init_pair(4, curses.COLOR_YELLOW, -1)   # warn / focus
            curses.init_pair(5, curses.COLOR_BLACK, curses.COLOR_WHITE)  # primary button
            curses.init_pair(6, curses.COLOR_MAGENTA, -1)  # border
            curses.init_pair(7, curses.COLOR_BLUE, -1)           # muted
        except curses.error:
            pass

    def close(self) -> None:
        self.scr.keypad(False)
        curses.nocbreak()
        curses.echo()
        curses.endwin()
        if self.saved_stdout is not None:
            os.dup2(self.saved_stdout, 1)
            os.close(self.saved_stdout)

    @property
    def size(self) -> tuple[int, int]:
        return self.scr.getmaxyx()

    def put(self, y: int, x: int, text: str, attr: int = 0) -> None:
        h, w = self.size
        if y < 0 or y >= h or x >= w:
            return
        try:
            self.scr.addstr(y, x, text[: max(0, w - x - 1)], attr)
        except curses.error:
            pass

    def accent(self) -> int:
        return curses.color_pair(1) if curses.has_colors() else curses.A_BOLD

    def highlight(self) -> int:
        return curses.color_pair(2) if curses.has_colors() else curses.A_REVERSE

    def good(self) -> int:
        return curses.color_pair(3) if curses.has_colors() else curses.A_BOLD

    def warn(self) -> int:
        return curses.color_pair(4) if curses.has_colors() else curses.A_BOLD

    def muted(self) -> int:
        return curses.color_pair(7) if curses.has_colors() else curses.A_DIM

    def border(self) -> int:
        return curses.color_pair(6) if curses.has_colors() else 0

    def primary_button(self) -> int:
        return curses.color_pair(5) if curses.has_colors() else curses.A_REVERSE

    def box(self, y: int, x: int, h: int, w: int, title: str = "") -> None:
        """Draw a rounded/unicode framed panel; safe on small terminals."""
        if h < 2 or w < 4:
            return
        attr = self.border()
        self.put(y, x, "┌" + "─" * (w - 2) + "┐", attr)
        for row in range(y + 1, y + h - 1):
            self.put(row, x, "│", attr)
            self.put(row, x + w - 1, "│", attr)
        self.put(y + h - 1, x, "└" + "─" * (w - 2) + "┘", attr)
        if title:
            label = f" {title} "
            self.put(y, x + 2, label[: max(0, w - 4)], self.accent())

    def frame(self, title: str, backtitle: str, footer: str,
              buttons: tuple[str | None, str | None] | None = None) -> tuple[int, int, int, int]:
        self.scr.erase()
        h, w = self.size
        if backtitle:
            self.put(0, 0, " " * w, self.accent())
            self.put(0, 1, f" ◆ {backtitle}", self.accent())
        if title:
            self.put(1, 2, title, self.good())
        top = 2 if backtitle else 1
        if title:
            top += 1
        bottom = h - 3 if (footer or buttons) else h - 2
        self.box(top, 1, bottom - top + 1, max(0, w - 2))
        y = h - 2
        self.layout["buttons"] = {"y": y}
        if buttons:
            ok_label, cancel_label = buttons
            cancel_text = f" [ {cancel_label} ] " if cancel_label else ""
            ok_text = f" [ {ok_label} ] " if ok_label else ""
            right = w - 2
            if cancel_text:
                cx = max(1, right - len(cancel_text))
                self.put(y, cx, cancel_text,
                         self.warn() if self.button_focus == "cancel" else self.accent())
                self.layout["buttons"]["cancel"] = (cx, cx + len(cancel_text))
                right = cx - 1
            if ok_text:
                ox = max(1, right - len(ok_text))
                self.put(y, ox, ok_text,
                         self.primary_button() if self.button_focus in ("ok", None)
                         else self.accent())
                self.layout["buttons"]["ok"] = (ox, ox + len(ok_text))
            if footer:
                left = min(v[0] for k, v in self.layout["buttons"].items() if k != "y")
                self.put(y, 1, " " * max(0, left - 2))
                self.put(y, 1, footer[: max(0, left - 3)], self.muted())
        elif footer:
            self.put(y, 1, footer[: w - 2], self.muted())
        return top + 2, bottom - 1, 4, max(1, w - 8)

    def cycle_button_focus(self, reverse: bool = False) -> None:
        """Tab / Shift-Tab between the available footer buttons."""
        names = [n for n in ("ok", "cancel") if n in self.layout.get("buttons", {})]
        if len(names) < 2:
            return
        current = self.button_focus if self.button_focus in names else names[0]
        index = names.index(current)
        self.button_focus = names[(index + (-1 if reverse else 1)) % len(names)]

    def button_at(self, mx: int, my: int) -> str | None:
        """Return 'ok', 'cancel' or None for a mouse position in the footer."""
        info = self.layout.get("buttons", {})
        if info.get("y") != my:
            return None
        for name in ("ok", "cancel"):
            span = info.get(name)
            if span and span[0] <= mx < span[1]:
                return name
        return None

    def hit_button(self, bstate: int, mx: int, my: int) -> str | None:
        if not bstate & (curses.BUTTON1_PRESSED | getattr(curses, "BUTTON1_DOUBLE_CLICKED", 0)):
            return None
        return self.button_at(mx, my)

    def refresh(self) -> None:
        self.scr.refresh()

    def mouse(self) -> tuple[int, int, int] | None:
        """Return (x, y, button-state) when the pending key was a mouse event."""
        try:
            _, mx, my, _, bstate = curses.getmouse()
        except curses.error:
            return None
        return mx, my, bstate

    @staticmethod
    def wheel_up(bstate: int) -> bool:
        return bool(bstate & getattr(curses, "BUTTON4_PRESSED", curses.BUTTON4_CLICKED | 0))

    @staticmethod
    def wheel_down(bstate: int) -> bool:
        return bool(bstate & getattr(curses, "BUTTON5_PRESSED", curses.BUTTON5_CLICKED | 0))

    def filter_prompt(self, y: int, x: int, width: int, initial: str) -> str | None:
        """Inline one-line filter editor. Returns text, or None on Esc."""
        buf = list(initial)
        cursor = len(buf)
        while True:
            self.put(y, x - 1, " " * width)
            self.put(y, x - 1, f" /{''.join(buf)}"[: max(0, width - 1)], self.good())
            try:
                self.scr.move(y, x + min(width - 2, cursor + 1))
            except curses.error:
                pass
            self.refresh()
            key = self.getch()
            if key == 27:
                return None
            if key in (10, 13, curses.KEY_ENTER):
                return "".join(buf)
            if key in (curses.KEY_BACKSPACE, 127, 8):
                if cursor > 0:
                    del buf[cursor - 1]
                    cursor -= 1
            elif key == 21:  # Ctrl-U
                buf, cursor = [], 0
            elif key == curses.KEY_LEFT:
                cursor = max(0, cursor - 1)
            elif key == curses.KEY_RIGHT:
                cursor = min(len(buf), cursor + 1)
            elif typed(key):
                buf.insert(cursor, typed(key))
                cursor += 1
            elif key == curses.KEY_MOUSE:
                continue



    def _next(self, delay: float = 0.01) -> int:
        """The next byte if it is already on its way, else -1."""
        self.scr.nodelay(True)
        try:
            key = self.scr.getch()
            if key == -1 and delay:
                time.sleep(delay)
                key = self.scr.getch()
            return key
        finally:
            self.scr.nodelay(False)

    def getch(self) -> int:
        if self.pending is not None:
            key, self.pending = self.pending, None
            return key
        key = self.scr.getch()
        if 0xC2 <= key <= 0xF4:
            raw = [key]
            for _ in range(1 if key < 0xE0 else 2 if key < 0xF0 else 3):
                raw.append(self._next())
            try:
                return CHAR_BASE + ord(bytes(raw).decode("utf-8"))
            except (UnicodeDecodeError, ValueError):
                return -1
        if key != 27:
            return key
        # Distinguish a lone Esc from an arrow/PageUp sequence curses missed.
        nxt = self._next(0.03)
        if nxt not in (ord("["), ord("O")):
            if nxt != -1:
                self.pending = nxt
            return 27
        # Consume the whole sequence: leftovers would be typed as text, and an
        # unknown key must be ignored rather than cancel the dialog.
        seq = ""
        while True:
            code = self._next()
            if not 0x20 <= code < 0x7F:
                break
            seq += chr(code)
            if code >= 0x40:
                break
        return {
            "A": curses.KEY_UP, "B": curses.KEY_DOWN,
            "C": curses.KEY_RIGHT, "D": curses.KEY_LEFT,
            "H": curses.KEY_HOME, "F": curses.KEY_END,
            "1~": curses.KEY_HOME, "4~": curses.KEY_END,
            "3~": curses.KEY_DC, "Z": curses.KEY_BTAB,
            "5~": curses.KEY_PPAGE, "6~": curses.KEY_NPAGE,
        }.get(seq, -1)


def wrap(text: str, width: int, max_lines: int | None = None) -> list[str]:
    """Wrap at spaces, keeping indentation; max_lines=None means no limit."""
    out: list[str] = []
    for raw in text.replace("\r", "").split("\n"):
        raw = raw.expandtabs(8)
        while len(raw) > width:
            cut = raw.rfind(" ", 1, width + 1)
            if cut <= 0 or not raw[:cut].strip():
                cut = width
            out.append(raw[:cut])
            raw = raw[cut:].lstrip(" ")
        out.append(raw)
        if max_lines is not None and len(out) >= max_lines:
            return out[:max_lines]
    return out


def list_widget(screen: Screen, opts: dict, widget: str, rest: list[str]) -> int:
    # <text> <height> <width> <list-height> [tag desc state]...
    if len(rest) < 4:
        raise ParseError("list widget needs text, height, width and list-height")
    text, items = message(rest[0]).rstrip("\n"), rest[4:]
    step = 3 if widget in ("radiolist", "checklist") else 2
    if len(items) % step:
        raise ParseError("odd number of list arguments")
    entries = []
    for i in range(0, len(items), step):
        tag, desc = items[i], items[i + 1]
        state = items[i + 2] if step == 3 else ""
        entries.append([tag, desc, state == "on"])

    selected = 0
    if widget == "radiolist":
        selected = next((i for i, e in enumerate(entries) if e[2]), 0)
    top = 0
    filter_text = ""

    def accept() -> int:
        if widget == "checklist":
            # Every checked entry counts, including ones the filter hides.
            result(" ".join(quote_tag(e[0]) for e in entries if e[2]))
            return 0
        marked = [e[0] for e in entries if e[2]] if widget == "radiolist" else []
        if not marked and not shown:
            return 1
        result(marked[0] if marked else entries[shown[selected]][0])
        return 0
    footer = " [/] filter  [Tab] button  [Up/Down] move  [Enter] select  [Esc] cancel"
    if widget == "checklist":
        footer = " [/] filter  [Tab] button  [Space] toggle  [Enter] OK  [Esc] cancel"
    elif widget in ("radiolist", "menu"):
        footer = " [/] filter  [Tab] button  [Space] select  [Enter] OK  [Esc] cancel"

    def toggle() -> None:
        entry = entries[shown[selected]]
        if widget == "radiolist":
            for e in entries:
                e[2] = False
            entry[2] = True
        else:
            entry[2] = not entry[2]

    def matches() -> list[int]:
        if not filter_text:
            return list(range(len(entries)))
        needle = filter_text.lower()
        return [i for i, e in enumerate(entries)
                if needle in e[0].lower() or needle in e[1].lower()]

    while True:
        ok_label = "OK" if widget in ("checklist", "radiolist", "menu") else None
        body_top, body_bottom, x, width = screen.frame(
            opts["title"], opts["backtitle"], footer, (ok_label, "Cancel"))
        shown = matches()
        if selected >= len(shown):
            selected = max(0, len(shown) - 1)
        # Long text must never push the entries off the screen.
        room = body_bottom - body_top - 1 - min(6, max(1, len(entries)))
        lines = wrap(text, width, max(1, room))
        for n, line in enumerate(lines):
            screen.put(body_top + n, x, line)
        list_top = body_top + len(lines) + 1
        if filter_text:
            screen.put(list_top - 1, x, f"Filter: {filter_text}  ({len(shown)} matches)")
        visible = max(1, body_bottom - list_top)
        if selected < top:
            top = selected
        if selected >= top + visible:
            top = selected - visible + 1
        row_map: dict[int, int] = {}
        for n, idx in enumerate(shown[top: top + visible]):
            row = list_top + n
            entry = entries[idx]
            row_map[row] = top + n
            mark = ""
            if widget == "checklist":
                mark = "[*] " if entry[2] else "[ ] "
            elif widget == "radiolist":
                mark = "(o) " if entry[2] else "( ) "
            label = entry[1] if opts["no_tags"] and widget == "menu" else f"{entry[0]:<14} {entry[1]}"
            row_attr = screen.highlight() if top + n == selected else 0
            screen.put(row, x - 1, "▸ " if top + n == selected else "  ", screen.good())
            screen.put(row, x + 1, mark + label[: max(0, width - len(mark) - 2)], row_attr)
        buttons = screen.layout.get("buttons", {})
        screen.layout.update({"kind": "list", "rows": row_map, "x": x, "width": width,
                              "footer_y": screen.size[0] - 2, "list_top": list_top,
                              "visible": visible})
        screen.layout["buttons"] = buttons
        screen.refresh()
        key = screen.getch()
        if key in (9, curses.KEY_BTAB):
            screen.cycle_button_focus(key == curses.KEY_BTAB)
            continue
        if key == curses.KEY_MOUSE:
            ev = screen.mouse()
            if ev is None:
                continue
            mx, my, bstate = ev
            hit = screen.hit_button(bstate, mx, my)
            if hit == "cancel":
                return 255
            if hit == "ok":
                return accept()
            if screen.wheel_up(bstate):
                selected = max(0, selected - 1)
                continue
            if screen.wheel_down(bstate):
                selected = max(0, min(len(shown) - 1, selected + 1))
                continue
            if bstate & (getattr(curses, "BUTTON1_DOUBLE_CLICKED", 0) | curses.BUTTON1_PRESSED):
                if my in row_map:
                    selected = row_map[my]
                    if widget == "menu":
                        return accept()
                    toggle()
                elif my == screen.layout["footer_y"] and mx < 10:
                    # Clicking the left side of the footer opens the filter bar.
                    key = ord("/")
            continue
        if key == ord("/"):
            new_filter = screen.filter_prompt(list_top - 1, x, width, filter_text)
            if new_filter is None:
                filter_text = ""
            else:
                filter_text = new_filter
            selected = 0
            top = 0
            continue
        if key in (27, ord("q")):
            if filter_text:
                filter_text = ""
                selected = 0
                top = 0
                continue
            return 255
        if key in (curses.KEY_UP, ord("k")):
            selected = (selected - 1) % max(1, len(shown))
        elif key in (curses.KEY_DOWN, ord("j")):
            selected = (selected + 1) % max(1, len(shown))
        elif key in (curses.KEY_PPAGE,):
            selected = max(0, selected - visible)
        elif key in (curses.KEY_NPAGE,):
            selected = max(0, min(len(shown) - 1, selected + visible))
        elif key == ord(" ") and widget in ("checklist", "radiolist"):
            if shown:
                toggle()
        elif key in (10, 13, curses.KEY_ENTER):
            if screen.button_focus == "cancel":
                return 255
            if not shown:
                return 1
            return accept()
        elif key == curses.KEY_RESIZE:
            screen.scr.erase()


def text_widget(screen: Screen, opts: dict, widget: str, rest: list[str]) -> int:
    if widget == "textbox":
        if not rest:
            raise ParseError("textbox needs a file")
        try:
            content = Path(rest[0]).read_text(errors="replace")
        except OSError:
            return 1
        # Logs carry colour codes and other control characters.
        content = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]|[\x00-\x08\x0b-\x1f\x7f]", "", content).rstrip("\n")
    else:
        content = message(rest[0]) if rest else ""

    footer = " [Tab] button  [Up/Down] scroll  [Enter/Esc] close"
    if widget == "yesno":
        footer = " [Tab] button  [y] Yes  [n/Esc] No"
        if opts["defaultno"]:
            screen.button_focus = "cancel"
    offset = 0
    lines: list[str] = []
    wrapped_at = 0
    while True:
        buttons = ("Yes", "No") if widget == "yesno" else ("OK", None)
        body_top, body_bottom, x, width = screen.frame(
            opts["title"], opts["backtitle"], footer, buttons)
        if width != wrapped_at:
            lines, wrapped_at = wrap(content, width), width
        visible = max(1, body_bottom - body_top + 1)
        offset = max(0, min(offset, max(0, len(lines) - visible)))
        for n, line in enumerate(lines[offset: offset + visible]):
            screen.put(body_top + n, x, line)
        screen.refresh()
        key = screen.getch()
        if key in (9, curses.KEY_BTAB):
            screen.cycle_button_focus(key == curses.KEY_BTAB)
            continue
        if key == curses.KEY_MOUSE:
            ev = screen.mouse()
            if ev is not None:
                mx, my, bstate = ev
                hit = screen.hit_button(bstate, mx, my)
                if hit == "ok":
                    return 0
                if hit == "cancel":
                    return 1
                if screen.wheel_up(bstate):
                    offset = max(0, offset - 1)
                elif screen.wheel_down(bstate):
                    offset += 1
                elif bstate & curses.BUTTON1_PRESSED and widget != "yesno":
                    return 0
            continue
        if key in (27, ord("q")):
            return 255
        if key in (10, 13, curses.KEY_ENTER):
            if screen.button_focus == "cancel":
                return 1
            return 0
        if key in (ord("y"), ord("Y")) and widget == "yesno":
            return 0
        if key in (ord("n"), ord("N")) and widget == "yesno":
            return 1
        if key in (curses.KEY_UP, ord("k")):
            offset = max(0, offset - 1)
        elif key in (curses.KEY_DOWN, ord("j")):
            offset += 1
        elif key == curses.KEY_PPAGE:
            offset = max(0, offset - visible)
        elif key in (curses.KEY_NPAGE, ord(" ")):
            offset += visible
        elif key == curses.KEY_HOME:
            offset = 0
        elif key == curses.KEY_END:
            offset = len(lines)
        elif key == curses.KEY_RESIZE:
            screen.scr.erase()


def input_widget(screen: Screen, opts: dict, widget: str, rest: list[str]) -> int:
    text = message(rest[0]) if rest else ""
    initial = rest[3] if widget == "inputbox" and len(rest) > 3 else ""
    buf = list(initial)
    cursor = len(buf)
    footer = " [Enter] OK  [Esc] cancel  [Ctrl-U] clear"
    while True:
        body_top, body_bottom, x, width = screen.frame(
            opts["title"], opts["backtitle"], footer, ("OK", None))
        for n, line in enumerate(wrap(text, width, max(1, body_bottom - body_top))):
            screen.put(body_top + n, x, line)
        field_y = min(body_bottom, body_top + len(wrap(text, width, max(1, body_bottom - body_top))) + 1)
        shown = "".join(buf)
        if widget == "passwordbox":
            shown = "*" * len(shown)
        screen.put(field_y, x, " " * width)
        start = max(0, cursor - width + 4)
        screen.put(field_y, x, shown[start: start + width - 2])
        try:
            screen.scr.move(field_y, x + min(width - 2, cursor - start))
        except curses.error:
            pass
        screen.refresh()
        key = screen.getch()
        if key in (9, curses.KEY_BTAB):
            screen.cycle_button_focus(key == curses.KEY_BTAB)
            continue
        if key == curses.KEY_MOUSE:
            ev = screen.mouse()
            if ev is not None:
                mx, my, bstate = ev
                hit = screen.hit_button(bstate, mx, my)
                if hit == "ok":
                    result("".join(buf))
                    return 0
                if hit == "cancel":
                    return 255
            continue
        if key == 27:
            return 255
        if key in (10, 13, curses.KEY_ENTER):
            if screen.button_focus == "cancel":
                return 255
            result("".join(buf))
            return 0
        if key in (curses.KEY_BACKSPACE, 127, 8):
            if cursor > 0:
                del buf[cursor - 1]
                cursor -= 1
        elif key == 21:  # Ctrl-U
            buf, cursor = [], 0
        elif key == curses.KEY_LEFT:
            cursor = max(0, cursor - 1)
        elif key == curses.KEY_RIGHT:
            cursor = min(len(buf), cursor + 1)
        elif key == curses.KEY_HOME:
            cursor = 0
        elif key == curses.KEY_END:
            cursor = len(buf)
        elif key == curses.KEY_DC:
            del buf[cursor:cursor + 1]
        elif typed(key):
            buf.insert(cursor, typed(key))
            cursor += 1
        elif key == curses.KEY_RESIZE:
            screen.scr.erase()


def gauge_widget(screen: Screen, opts: dict, rest: list[str]) -> int:
    percent = rest[3] if len(rest) > 3 else "0"
    try:
        pct = max(0, min(100, int(percent)))
    except ValueError:
        pct = 0
    footer = " [Esc] cancel"
    while True:
        body_top, _bottom, x, width = screen.frame(opts["title"], opts["backtitle"], footer)
        text = rest[0] if rest else ""
        screen.put(body_top, x, text)
        bar = int(width * pct / 100)
        screen.put(body_top + 2, x, "█" * bar + "░" * max(0, width - bar))
        screen.put(body_top + 3, x, f"{pct}%")
        screen.refresh()
        key = screen.getch()
        if key == 27:
            return 255
        if key in (10, 13, curses.KEY_ENTER):
            return 0
        if key == curses.KEY_RESIZE:
            screen.scr.erase()


def editbox_widget(screen: Screen, opts: dict, rest: list[str]) -> int:
    if not rest:
        raise ParseError("editbox needs a file")
    path = Path(rest[0])
    try:
        lines = path.read_text(errors="replace").splitlines() or [""]
    except OSError:
        return 1
    row, col = 0, 0
    footer = " [Arrows] move  [Ctrl-S] save  [Esc] cancel"
    while True:
        body_top, body_bottom, x, width = screen.frame(opts["title"], opts["backtitle"], footer)
        visible = max(1, body_bottom - body_top + 1)
        if row < 0:
            row = 0
        if row >= len(lines):
            row = len(lines) - 1
        col = min(col, len(lines[row]))
        start = max(0, row - visible + 1)
        left = max(0, col - width + 1)
        for n, line in enumerate(lines[start: start + visible]):
            screen.put(body_top + n, x, line[left: left + width])
        try:
            screen.scr.move(body_top + row - start, x + col - left)
        except curses.error:
            pass
        screen.refresh()
        key = screen.getch()
        if key == 27:
            return 255
        if key == 19:  # Ctrl-S
            result("\n".join(lines))
            return 0
        cur = lines[row]
        if key == curses.KEY_UP:
            row -= 1
        elif key == curses.KEY_DOWN:
            row += 1
        elif key == curses.KEY_LEFT:
            col = max(0, col - 1)
        elif key == curses.KEY_RIGHT:
            col = min(len(cur), col + 1)
        elif key == curses.KEY_HOME:
            col = 0
        elif key == curses.KEY_END:
            col = len(cur)
        elif key in (curses.KEY_BACKSPACE, 127, 8):
            if col > 0:
                lines[row] = cur[: col - 1] + cur[col:]
                col -= 1
            elif row > 0:
                col = len(lines[row - 1])
                lines[row - 1] += lines.pop(row)
                row -= 1
        elif key == curses.KEY_DC:
            if col < len(cur):
                lines[row] = cur[:col] + cur[col + 1:]
            elif row + 1 < len(lines):
                lines[row] += lines.pop(row + 1)
        elif key == curses.KEY_PPAGE:
            row -= visible
        elif key == curses.KEY_NPAGE:
            row += visible
        elif key in (10, 13, curses.KEY_ENTER):
            lines.insert(row + 1, cur[col:])
            lines[row] = cur[:col]
            row += 1
            col = 0
        elif typed(key):
            lines[row] = cur[:col] + typed(key) + cur[col:]
            col += 1
        elif key == curses.KEY_RESIZE:
            screen.scr.erase()


def main(argv: list[str]) -> int:
    try:
        opts, rest = parse_args(argv)
        widget = opts["widget"]
        if not widget:
            raise ParseError("no widget specified")
    except ParseError as exc:
        sys.stderr.write(f"systui_dialog: {exc}\n")
        return 2

    if not sys.stdin.isatty():
        sys.stderr.write("systui_dialog needs an interactive terminal.\n")
        return 2

    screen = None
    try:
        screen = Screen()
        if widget in ("menu", "radiolist", "checklist"):
            return list_widget(screen, opts, widget, rest)
        if widget in ("msgbox", "yesno", "textbox"):
            return text_widget(screen, opts, widget, rest)
        if widget in ("inputbox", "passwordbox"):
            return input_widget(screen, opts, widget, rest)
        if widget == "gauge":
            return gauge_widget(screen, opts, rest)
        if widget == "editbox":
            return editbox_widget(screen, opts, rest)
        return 2
    except curses.error as exc:
        sys.stderr.write(f"systui_dialog: terminal error: {exc}\n")
        return 2
    finally:
        if screen is not None:
            screen.close()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
