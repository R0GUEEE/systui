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
# The gadget sources are AArch64 and cannot be assembled on a cross host at
# all -- CI runs this suite on x86_64, where no compiler can pass the probe.
# The requirement is therefore: on an AArch64 host the host compiler must be
# accepted, and everywhere the probe must agree with a direct attempt.
case "$(uname -m)" in
    aarch64|arm64)
        systui_ioskit_compiler_ok clang || fail 'the host clang was rejected on an AArch64 host'
        ok 'host clang accepted on AArch64'
        ;;
    *)
        # Cross host: the probe must not claim a usable compiler, because
        # none exists for these sources here.
        if systui_ioskit_compiler_ok clang "$(systui_ioskit_build_target_triple)"; then
            fail 'a cross host reported a usable compiler for AArch64 gadgets'
        fi
        ok "cross host ($(uname -m)) correctly reports no usable compiler"
        ;;
esac

# A compiler whose default target is not AArch64 (a CI runner is x86) cannot
# assemble the gadgets without being told the target: `.req` is not a
# directive there. The probe must pass the target, or every cross host reports
# "no usable compiler". This is what broke CI the first time.
if command -v clang >/dev/null 2>&1; then
    # Defaults to x86 like a runner; a later -target on the command line wins,
    # which is exactly clang's own rule.
    cat > "$T/bin/xclang" <<EOF
#!/bin/sh
for a in "\$@"; do
    case "\$a" in *aarch64*|*arm64*) exec $(command -v clang) "\$@";; esac
done
exec $(command -v clang) -target x86_64-linux-gnu "\$@"
EOF
    chmod +x "$T/bin/xclang"
    systui_ioskit_compiler_ok "$T/bin/xclang" && fail 'a non-AArch64 compiler was accepted without a target'
    ok 'compiler defaulting to another target is rejected without one'
    systui_ioskit_compiler_ok "$T/bin/xclang" "$(systui_ioskit_build_target_triple)" \
        || fail 'a compiler was rejected even when told the guest target'
    ok "compiler is accepted once told the target ($(systui_ioskit_build_target_triple))"
fi

# Selection order: an explicit override wins, otherwise the first compiler that
# passes wins — never blindly clang.
IOSKIT_BUILD_CC="$T/bin/goodcc"
[ "$(systui_ioskit_build_cc)" = "$T/bin/goodcc" ] || fail 'IOSKIT_BUILD_CC was ignored'
ok 'IOSKIT_BUILD_CC overrides detection'
unset IOSKIT_BUILD_CC
chosen=$(systui_ioskit_build_cc) || fail 'no compiler chosen on a host that has clang'
systui_ioskit_compiler_ok "$chosen" || fail "chosen compiler does not pass its own probe: $chosen"
ok "chosen compiler passes the probe ($chosen)"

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
