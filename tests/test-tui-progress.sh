#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "${BASH_SOURCE[0]%/*}/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_TMP_ROOT="$tmp" SYSTUI_LOGFILE="$tmp/build.log"
: > "$SYSTUI_LOGFILE"

# Fallback when not a TTY: output goes to the log and stdout, exit code preserved.
run_cmd() { :; }
log() { :; }
. "$ROOT/src/core/tui-widgets.sh"
systui_tui_progress_run "non-tty" "$tmp/plain.log" bash -c 'printf "line one\nline two\n"; exit 0'
grep -q 'line two' "$tmp/plain.log"
if systui_tui_progress_run "failing" "$tmp/fail.log" bash -c 'exit 7'; then
    echo 'FAIL: exit status lost' >&2; exit 1
fi
echo 'ok: non-tty fallback and status propagation'

# Interactive pty: progress panel, verbose output, visual bar and scrolling.
python3 - "$ROOT" "$tmp" <<'PY'
import os, pty, select, subprocess, sys, time
root, tmp = sys.argv[1], sys.argv[2]
code = f'''
export SYSTUI_LIBDIR={root!r} SYSTUI_TMP={tmp!r} SYSTUI_LOGFILE={tmp!r}/pty.log
. {root!r}/src/core/tui-widgets.sh
run_cmd() {{ :; }}; log() {{ :; }}
systui_tui_progress_run "Demo install" "{tmp}/pty.log" bash -c '
    for i in $(seq 1 20); do printf "(%d/20) Installing package %d\\n" "$i" "$i"; sleep 0.08; done
    echo "Done: Demo install"
'
echo "PTY_RC=$?"
'''
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm"
    os.execvp("bash", ["bash", "-c", code])
seen = b""
end = time.time() + 30
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]:
        try:
            d = os.read(fd, 65536)
            if not d: break
            seen += d
        except OSError:
            break
    if b"PTY_RC=" in seen:
        time.sleep(0.5)
        if select.select([fd], [], [], 0)[0]:
            try: seen += os.read(fd, 65536)
            except OSError: pass
        break
os.waitpid(pid, 0)
s = seen.decode(errors="replace")
for want in ("Demo install", "Progress", "Verbose output", "COMPLETE", "%"):
    if want not in s:
        print("PTY missing:", want, file=sys.stderr)
        print(s[-1200:], file=sys.stderr)
        sys.exit(1)
if "(20/20)" not in open(tmp + "/pty.log").read():
    print("log missing final step", file=sys.stderr); sys.exit(1)
if "PTY_RC=0" not in s:
    print("PTY_RC not 0", file=sys.stderr); sys.exit(1)
print("  ok: curses progress panel, verbose output and progress bar")
PY
