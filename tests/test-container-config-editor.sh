#!/usr/bin/env bash
# The container config editor must save what was typed, not dialog's screen
# drawing. Runs with the Python renderer and, when installed, real dialog.
set -euo pipefail
ROOT=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf -- "$tmp"' EXIT
{
    printf 'SYSTUI_TMP=%q\nBACKTITLE=test\n' "$tmp"
    printf 'tui_dialog_status() { return 0; }\ntui_msg() { :; }\n'
    sed -n '/^cn_edit_raw_file()/,/^}/p' "$ROOT/src/features/133-rootfs-container-virt.sh"
    printf 'cn_edit_raw_file Test "$1"\n'
} > "$tmp/edit.sh"

for renderer in "$ROOT/src/python/systui_dialog.py" dialog; do
    command -v "$renderer" >/dev/null 2>&1 || { echo "  skip: $renderer"; continue; }
    printf 'key=1\nlast=2\n' > "$tmp/conf"
    DIALOG=$renderer python3 - "$tmp" <<'PY'
import fcntl, os, pty, select, struct, sys, termios, time
tmp = sys.argv[1]
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp("bash", ["bash", tmp + "/edit.sh", tmp + "/conf"])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 100, 0, 0))
seen = b""
def drain(seconds, want=None):
    global seen
    end = time.time() + seconds
    while time.time() < end and not (want and want in seen):
        if select.select([fd], [], [], 0.1)[0]:
            try: seen += os.read(fd, 9999)
            except OSError: return
drain(30, b"last=2"); drain(0.5)
save = [b"\x13"] if "systui_dialog" in os.environ["DIALOG"] else [b"\t", b"\r"]
for key in [b"Z"] + save:
    os.write(fd, key); drain(0.7)
end = time.time() + 15
while time.time() < end and os.waitpid(pid, os.WNOHANG)[0] == 0:
    drain(0.2)
PY
    printf 'Zkey=1\nlast=2\n' > "$tmp/want"
    cmp -s "$tmp/want" "$tmp/conf" || { echo "FAIL: ${renderer##*/} saved the wrong text"; od -c "$tmp/conf" | head -n 4; exit 1; }
    echo "  ok: ${renderer##*/} saves the edited text"
done
echo "config editor: all checks passed"
