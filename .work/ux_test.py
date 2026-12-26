from pathlib import Path as P
p = P('/root/systui/tests/test-systui-python.sh')
s = p.read_text()
a = "printf 'systui-python: all checks passed\\n'"
assert s.count(a) == 1
add = '''# Quick-start: pressing 1 opens System Health directly
python3 - "$tmp/number.out" <<'PYEOF'
import os, pty, re, select, subprocess, sys, time
out = sys.argv[1]
master, slave = pty.openpty()
p = subprocess.Popen([sys.executable, '/root/systui/src/python/systui_python.py'],
                     stdin=slave, stdout=slave, stderr=slave,
                     env={**os.environ, 'TERM': 'xterm', 'SYSTUI_LIBDIR': '/root/systui'})
os.close(slave)
data, end = b'', time.time() + 200
while time.time() < end and b'System Health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'System Health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(1)
os.write(master, b'1')
end = time.time() + 60
while time.time() < end and b'Scan system health' not in data:
    if select.select([master], [], [], 0.3)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
    if p.poll() is not None: break
if b'Scan system health' not in data:
    open(out, 'wb').write(data); p.terminate(); p.wait(); sys.exit(2)
os.write(master, b'\\x1b')
time.sleep(0.6)
os.write(master, b'q')
time.sleep(0.5)
os.write(master, b'q')
end = time.time() + 20
while time.time() < end and p.poll() is None:
    if select.select([master], [], [], 0.2)[0]:
        try: data += os.read(master, 65536)
        except OSError: break
if p.poll() is None: p.terminate()
rc = p.wait(timeout=5)
open(out, 'wb').write(data)
sys.exit(rc)
PYEOF
[ "$?" -eq 0 ] || fail 'number shortcut'
ok 'number key 1 opens System Health directly'

'''
p.write_text(s.replace(a, add + a))
print('number test added')
