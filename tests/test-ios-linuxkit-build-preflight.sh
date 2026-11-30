#!/usr/bin/env bash
# shellcheck shell=bash
# The build preflight, and why each part exists:
#
#   * A compiler whose assembler silently drops `.req` aliases beginning with
#     an underscore cannot build this tree's gadget sources. This host's GCC
#     does exactly that ("expected a base register" on every gadget file), so
#     the check must assemble a probe, not ask for a version.
#   * Ninja defaults to one clang per core. On a memory-starved host that is an
#     OOM kill, not a slow build, so the job count is derived from what the
#     host can afford — and overridable when the guess is wrong.
#   * Two builds sharing one build directory corrupt it. The damage surfaces
#     later as a missing build.ninja, so the second build is refused up front.
set -eu
cd "$(dirname "$0")/.."
M=src/features/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-ios-linuxkit-manager.sh
bash -n "$M"
. "$M"

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
SYSTUI_TMP="$T"
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok: %s\n' "$1"; }

###############################################################################
# Compiler probe
###############################################################################
# A fake "good" compiler: accepts -c -o, writes the object.
mkdir -p "$T/bin"
cat > "$T/bin/goodcc" <<'EOF'
#!/bin/sh
out=""; prev=""
for a in "$@"; do
    [ "$prev" = "-o" ] && out="$a"
    prev="$a"
done
printf 'obj' > "$out"
exit 0
EOF
# A fake "broken" compiler: mimics an assembler that drops `.req` aliases.
cat > "$T/bin/badas" <<'EOF'
#!/bin/sh
echo "probe.S:4: Error: expected a base register at operand 2 -- \`ldr x8,[_pc],#8'" >&2
exit 1
EOF
chmod +x "$T/bin/goodcc" "$T/bin/badas"

systui_ioskit_compiler_ok "$T/bin/goodcc" || fail 'a working compiler was rejected'
ok 'compiler that assembles the gadget aliases is accepted'
systui_ioskit_compiler_ok "$T/bin/badas" && fail 'a compiler that drops _aliases was accepted'
ok 'compiler that drops _aliases is rejected'
systui_ioskit_compiler_ok "$T/bin/does-not-exist" && fail 'a missing compiler was accepted'
ok 'missing compiler is rejected'
[ -z "$(ls -d "$T"/systui-cc-probe.* 2>/dev/null)" ] || fail 'probe left its workspace behind'
ok 'probe cleans up after itself'

# The real compilers on this host, when present: clang must pass, and a GCC
# whose `as` drops the aliases must fail. Skipped where gcc is absent.
# The probe must agree with a direct attempt, on whatever host this is.
# Do not assume what a cross host can do: clang's integrated assembler on
# x86_64 Ubuntu does assemble these AArch64 sources, and this container's
# AArch64 GCC does not. The contract is the agreement, not the verdict.
if command -v clang >/dev/null 2>&1; then
    direct="$T/direct.S"
    printf '_cpu .req x1\n.text\n.macro systui_direct\n add x0, _cpu, #8\n.endm\nf:\n systui_direct\n' > "$direct"
    if clang -c -o /dev/null "$direct" 2>/dev/null; then
        systui_ioskit_compiler_ok clang \
            || fail 'clang assembles the probe directly, but the probe rejected it'
        ok "probe agrees with a direct clang attempt ($(uname -m)): accepted"
    else
        systui_ioskit_compiler_ok clang \
            && fail 'clang cannot assemble the probe directly, but the probe accepted it'
        ok "probe agrees with a direct clang attempt ($(uname -m)): rejected"
    fi
fi

# Selection order: an explicit override wins, otherwise the first compiler that
# passes wins — never blindly clang.
IOSKIT_BUILD_CC="$T/bin/goodcc"
[ "$(systui_ioskit_build_cc)" = "$T/bin/goodcc" ] || fail 'IOSKIT_BUILD_CC was ignored'
ok 'IOSKIT_BUILD_CC overrides detection'
unset IOSKIT_BUILD_CC
# chosen, when one is chosen, must be one that passes with the same target the
# selector used -- re-probing without the target would test a different thing.
chosen=$(systui_ioskit_build_cc) || chosen=""
if [ -n "$chosen" ]; then
    systui_ioskit_compiler_ok "$chosen" "$(systui_ioskit_build_target_triple)" \
        || fail "chosen compiler does not pass its own probe: $chosen"
    ok "chosen compiler passes the probe ($chosen)"
else
    # No usable compiler here: then no compiler may pass either.
    if systui_ioskit_compiler_ok clang "$(systui_ioskit_build_target_triple)"; then
        fail 'no compiler was chosen although clang passes the probe'
    fi
    ok 'no compiler chosen, and none passes — consistent'
fi

###############################################################################
# The build variables actually reach make
###############################################################################
# NINJA is deliberately unexported by the tree's Makefile, so it only arrives
# as a command-line assignment. A function that printed "CC=x NINJA=y" and was
# called unquoted sets CC and silently loses NINJA — the build then runs with
# the default job count. Assert the array form carries both.
mkdir -p "$T/mk"
printf 'build-arm64-linux:\n\t@printf "CC=[%%s] NINJA=[%%s]\\n" "$(CC)" "$(NINJA)"\n' > "$T/mk/Makefile"
systui_ioskit_build_vars
[ "${#SYSTUI_IOSKIT_BUILD_VARS[@]}" -eq 2 ] || fail "build vars array has ${#SYSTUI_IOSKIT_BUILD_VARS[@]} entries, want 2"
ok 'build vars are two separate words'
got=$(make -s -C "$T/mk" build-arm64-linux "${SYSTUI_IOSKIT_BUILD_VARS[@]}")
case "$got" in
    'CC=[]'*|*'NINJA=[]') fail "a build variable did not reach make: $got" ;;
    CC=\[*\]*NINJA=\[ninja*) ;;
    *) fail "unexpected make environment: $got" ;;
esac
ok "both variables reach make ($got)"
got=$(env "${SYSTUI_IOSKIT_BUILD_VARS[@]}" make -s -C "$T/mk" build-arm64-linux)
case "$got" in *'NINJA=[ninja'*) ;; *) fail "env form lost NINJA: $got" ;; esac
ok 'env form carries both variables too'

###############################################################################
# Job count
###############################################################################
IOSKIT_BUILD_JOBS=3
[ "$(systui_ioskit_build_jobs)" = 3 ] || fail 'IOSKIT_BUILD_JOBS was ignored'
ok 'IOSKIT_BUILD_JOBS overrides detection'
unset IOSKIT_BUILD_JOBS
jobs=$(systui_ioskit_build_jobs)
case "$jobs" in ''|*[!0-9]*) fail "job count is not a number: $jobs" ;; esac
[ "$jobs" -ge 1 ] || fail 'job count below 1'
cores=$(nproc 2>/dev/null || echo 1)
[ "$jobs" -le "$cores" ] || fail "job count $jobs exceeds cores $cores"
ok "job count is sane ($jobs for $cores cores)"
# Same source order the product uses: MemAvailable, else MemFree. A kernel
# without MemAvailable (iSH-AOK does not publish it) must not yield 0.
memkb=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo 2>/dev/null || true)
[ -n "$memkb" ] || memkb=$(awk '/^MemFree:/{print $2}' /proc/meminfo 2>/dev/null || echo 0)
mem=$(( memkb / 1048576 ))
# Under a GiB free the honest cap is 1 job, not 0: the floor must hold.
cap=$mem; [ "$cap" -ge 1 ] || cap=1
if [ "$mem" -lt "$cores" ]; then
    [ "$jobs" -le "$cap" ] || fail "job count $jobs ignores available memory (${mem}GiB, cap $cap)"
    ok "job count respects available memory (${mem}GiB free, $jobs jobs)"
fi
# A host with no /proc/meminfo must not produce an empty or zero count.
jobs=$(sysdir=/nonexistent; systui_ioskit_build_jobs)
[ -n "$jobs" ] && [ "$jobs" -ge 1 ] || fail 'job count is empty without memory info'
ok 'job count survives a host with no memory info'

###############################################################################
# Concurrent-build detection
###############################################################################
[ -z "$(systui_ioskit_build_running "$T")" ] || fail 'phantom build reported in an idle tree'
ok 'idle tree reports no running build'

mkdir -p "$T/tree"
# Detection reads /proc/<pid>/cmdline and requires both a build-related
# program name and the tree path. Fixtures are REAL processes: a shell script
# that execs `sleep` loses its command line (exec replaces argv), so a fake
# driver cannot be stood up this way.
command -v clang >/dev/null 2>&1 || { echo '  skip: no clang for the fixture'; exit 0; }
# A FIFO as the input keeps clang resident with a known command line, so the
# probe cannot race a compile that finishes first.
mkfifo "$T/tree/in.c"
clang -c -o /dev/null "$T/tree/in.c" &
cc_pid=$!
sleep 0.5
found=$(systui_ioskit_build_running "$T/tree" || true)
[ -n "$found" ] || { kill "$cc_pid" 2>/dev/null; fail 'a compiler working in the tree was not detected'; }
ok "compiler working in the tree is detected (PID $(printf '%s' "$found" | tr '\n' ' '))"
kill "$cc_pid" 2>/dev/null || true
wait "$cc_pid" 2>/dev/null || true
[ -z "$(systui_ioskit_build_running "$T/other-tree")" ] || fail 'unrelated tree reported a build'
ok 'another tree is not confused with a running build'
[ -z "$(systui_ioskit_build_running "$T/tree")" ] || fail 'idle tree reported a build after the compile'
ok 'tree is idle once the compile ends'
# A shell that merely names the tree is never a build.
( bash -c 'sleep 0.5' "$T/tree" >/dev/null 2>&1 ) &
sh_pid=$!
sleep 0.2
[ -z "$(systui_ioskit_build_running "$T/tree")" ] || { kill "$sh_pid" 2>/dev/null; fail 'a plain shell was mistaken for a build'; }
wait "$sh_pid" 2>/dev/null || true
ok 'a shell mentioning the path is not a build'

echo 'ios-linuxkit build preflight: all checks passed'
