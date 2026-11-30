#!/bin/bash
# Shared build environment for the ios-linuxkit feature files.
#
# The guided build, the AOT/recorder builds and the gate runners all need the
# same two decisions (which compiler, how many jobs), and `make` and `env`
# want them as separate words. A function that prints "CC=x NINJA=y" cannot
# set both: an unquoted $(...) is split before the command runs, so NINJA never
# reaches make. Build the words as an array instead.
#
# Sourced by every module that launches a build; defining it twice is
# harmless, so the files stay usable on their own.

systui_ioskit_build_vars() { # -> sets SYSTUI_IOSKIT_BUILD_VARS array
    local cc jobs
    if declare -F systui_ioskit_build_cc >/dev/null 2>&1; then
        cc=$(systui_ioskit_build_cc) || cc=clang
        jobs=$(systui_ioskit_build_jobs)
    else
        cc=clang
        jobs=${IOSKIT_BUILD_JOBS:-1}
    fi
    # shellcheck disable=SC2034  # read by the caller, by design
    SYSTUI_IOSKIT_BUILD_VARS=( "CC=$cc" "NINJA=ninja -j$jobs" )
}
