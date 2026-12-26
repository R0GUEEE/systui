from pathlib import Path as P

p = P('/root/systui/src/python/systui_python.py')
s = p.read_text()

# 1. Friendlier section labels and descriptions
a = '''SECTIONS: tuple[tuple[str, str, str, str], ...] = (
    ("health", "System Health", "Diagnostics, reports, repairs and cleanup", "menu_health"),
    ("ish_aok", "iSH-AOK Tools", "App tools, background services and provisioning", "menu_ish_aok_tools"),
    ("rootfs", "Root Filesystems", "Build, download, enter and manage guest roots", "menu_rootfs"),
    ("config", "System Configuration", "Network, services, users, packages and storage", "menu_sysconfig"),
    ("main", "Full systui Main Menu", "The complete original menu graph, rendered in Python", "main_menu"),
)
'''
b = '''SECTIONS: tuple[tuple[str, str, str, str], ...] = (
    ("health", "System Health", "Check status, run reports and repair issues", "menu_health"),
    ("ish_aok", "iSH-AOK Tools", "Background services, device tools and quick setup", "menu_ish_aok_tools"),
    ("rootfs", "Root Filesystems", "Build, manage, enter or pack a guest Linux", "menu_rootfs"),
    ("config", "System Configuration", "Network, packages, services, users and storage", "menu_sysconfig"),
    ("main", "All Menus (Classic)", "Open the complete classic main menu", "main_menu"),
)
'''
if a in s:
    s = s.replace(a, b)
else:
    import re
    m = re.search(r'^SECTIONS[^=]*= \(\n.*?^\)', s, re.M | re.S)
    assert m, 'SECTIONS not found'
    labels = {
        'health': 'Check status, run reports and repair issues',
        'ish_aok': 'Background services, device tools and quick setup',
        'rootfs': 'Build, manage, enter or pack a guest Linux',
        'config': 'Network, packages, services, users and storage',
        'main': 'Open the complete classic main menu',
    }
    def fix(mo):
        tag = mo.group(1)
        return mo.group(0).replace(mo.group(2), labels[tag]) if tag in labels else mo.group(0)
    s = s[:m.start()] + re.sub(r'\("(\w+)", "([^"]+)", "[^"]+", "[^"]+"\)', fix, m.group(0)) + '\n' + s[m.end():]
    s = s.replace('"Full systui Main Menu"', '"All Menus (Classic)"')

# 2. Help text: friendlier intro, numbers, single-click
s = s.replace('''HELP_TEXT = """systui-python — keys and mouse
==============================
''', '''HELP_TEXT = """Welcome to systui-python
========================
Choose a section below to open its menus. Everything is rendered in Python,
while the commands and menus come from the same systui feature stack.

Front door (this screen)
  1 - 5               open a section directly by number
''')
s = s.replace('''  Enter               open the selected section
''', '''  Enter or double-click  open the selected section
  Single-click        select a row
''')
s = s.replace('''  Double-click a row  open that menu entry
''', '''  Single-click a row  select it; double-click opens it
''')

# 3. FrontDoor state: navigation stack and durable message
a = '''        self.filter = ""
        self.screen: systui_dialog.Screen | None = None
        self.row_map: dict[int, int] = {}
'''
b = '''        self.filter = ""
        self.message = ""
        self.message_ttl = 0
        self.screen: systui_dialog.Screen | None = None
        self.row_map: dict[int, int] = {}
'''
assert s.count(a) == 1
s = s.replace(a, b)

# 4. Friendlier drawing: welcome line, numbered rows, quick tips, clear status
start = s.index('    def draw(self) -> None:')
end = s.index('    def palette(self) -> str | None:')
new_draw = '''    def draw(self) -> None:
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
            text = f" {num:<4} {title:<20} {desc}"[:inner_w]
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
                " [1-5]   open section",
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
                " [1-5] open  [/] filter  [:] jump  [?] help  [r] refresh  [q] quit",
                scr.muted())
        scr.refresh()

'''
s = s[:start] + new_draw + s[end:]

# 5. Event loop: number keys, single-click select, Enter/double-click to open,
#    clear message when it expires, confirmation for the classic menu.
old_run = s[s.index('    def run(self) -> int:'):s.index('\ndef main(')]
new_run = '''    def open_section(self, index: int) -> None:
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
                        self.selected = self.row_map[my]
                        # Entering the full classic menu is a bigger step; let
                        # one click select it and a second click or Enter open.
                        if bstate & getattr(curses, "BUTTON1_DOUBLE_CLICKED", 0) or (
                            SECTIONS[shown[self.selected]][0] != "main"
                        ):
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

'''
s = s[:s.index('    def run(self) -> int:')] + new_run + s[s.index('\ndef main('):]
p.write_text(s)
print('front door updated')
