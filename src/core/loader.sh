#!/bin/bash
# Central feature-manifest loader.

systui_unexport_all_functions() {
    local line fn export_dump
    local -a names=()
    export_dump="${SYSTUI_TMP:-${TMPDIR:-/tmp}}/.systui-exported-functions.$$"
    # Avoid process substitution here. On iSH, spawning a helper Bash for every
    # feature is expensive and works against the ARG_MAX cleanup this function
    # is meant to provide. "declare" and the loop below are Bash builtins.
    declare -Fx > "$export_dump" 2>/dev/null || return 0
    while IFS= read -r line; do
        fn=${line##* }
        [ -n "${fn:-}" ] || continue
        names+=("$fn")
    done < "$export_dump"
    # One `export -n -f` call for every name. A per-name call is one builtin
    # invocation per exported function; measured on iSH-AOK with 1500 exported
    # functions the batched form takes ~0.4 s against ~0.7 s.
    if [ "${#names[@]}" -gt 0 ]; then
        export -n -f "${names[@]}" 2>/dev/null || true
    fi
    : > "$export_dump"
}

# How many features to load between export scrubs. Scrubbing after every one
# re-enumerates the whole function table (tens of milliseconds once thousands of
# functions exist) for no benefit, because features unexport themselves.
# Measured on an iSH-AOK host (ARG_MAX 128 KiB, 1542 functions):
#   interval 1 -> 8.7 s startup,  peak environment 1%
#   interval 4 -> 5.8 s startup,  peak environment 32%
#   interval 8 -> 5.2 s startup,  peak environment ~50%
# 4 keeps a three-fold ARG_MAX margin; raise it for speed, set 1 for the
# historical after-every-feature behaviour.
systui_scrub_interval() {
    local n="${SYSTUI_SCRUB_INTERVAL:-4}"
    # A malformed value falls back to the documented default (4), not to 8:
    # 8 would silently double the peak environment size on the one host that
    # must stay under ARG_MAX.
    case "$n" in ''|*[!0-9]*) n=4 ;; esac
    [ "$n" -ge 1 ] || n=1
    printf '%s\n' "$n"
}

systui_should_scrub_function_exports() {
    case "${SYSTUI_SCRUB_FUNCTION_EXPORTS:-auto}" in
        1|yes|true|always) return 0 ;;
        0|no|false|never) return 1 ;;
    esac
    if declare -F systui_is_ish >/dev/null 2>&1; then
        systui_is_ish
    else
        return 1
    fi
}

# Feature filenames carry a numeric load-order prefix (NNN-name.sh); the
# historical scheme used growing z-prefixes, and some modules carried a
# trailing -final or -overhaul suffix. If an update leaves a manifest from one
# revision beside feature files from another revision, resolve a missing entry
# by its normalised slug (prefix and those historic suffixes dropped), so old
# and new spellings meet. Only accept a unique match so genuinely
# missing/ambiguous features still fail.
systui_feature_slug() { # <feature filename>
    local name="$1"
    case "$name" in
        z*-*.sh|[0-9]-*.sh|[0-9][0-9]-*.sh|[0-9][0-9][0-9]-*.sh) name="${name#*-}" ;;
    esac
    case "$name" in *-final.sh) name="${name%-final.sh}.sh" ;; esac
    case "$name" in *-final-*.sh) name="${name/-final-/-}" ;; esac
    case "$name" in *-overhaul.sh) name="${name%-overhaul.sh}.sh" ;; esac
    printf '%s\n' "$name"
}

systui_resolve_feature_path() { # <manifest entry>
    local rel="$1" feature slug candidate found=""
    feature="$SYSTUI_LIBDIR/src/features/$rel"

    if [ -f "$feature" ]; then
        printf '%s\n' "$feature"
        return 0
    fi

    case "$rel" in *.sh) ;; *) return 1 ;; esac
    slug=$(systui_feature_slug "${rel##*/}")

    for candidate in "$SYSTUI_LIBDIR"/src/features/[0-9]*-*.sh; do
        [ -f "$candidate" ] || continue
        [ "$(systui_feature_slug "${candidate##*/}")" = "$slug" ] || continue
        if [ -n "$found" ]; then
            return 1
        fi
        found="$candidate"
    done

    [ -n "$found" ] || return 1
    printf '%s\n' "$found"
}

systui_load_features() { # [manifest]
    local manifest="${1:-$SYSTUI_LIBDIR/src/features/.load-order}" rel feature resolved
    local scrub_exports=-1 scrub_interval='' loaded=0
    [ -r "$manifest" ] || {
        echo "systui: missing feature load manifest: $manifest" >&2
        return 1
    }
    while IFS= read -r rel || [ -n "$rel" ]; do
        case "$rel" in ''|'#'*) continue ;; esac
        feature="$SYSTUI_LIBDIR/src/features/$rel"
        if [ ! -f "$feature" ]; then
            resolved=$(systui_resolve_feature_path "$rel") || {
                echo "systui: feature manifest references missing file: $rel" >&2
                return 1
            }
            echo "systui: recovered stale feature manifest entry: $rel -> ${resolved##*/}" >&2
            feature="$resolved"
        fi
        # shellcheck disable=SC1090
        . "$feature" || {
            echo "systui: failed to load $feature" >&2
            return 1
        }
        # 000-platform-bootstrap.sh defines the authoritative runtime helpers.
        # Resolve the expensive auto/iSH decision once, after the first feature
        # has made those helpers available, instead of probing after all ~125
        # features.
        if [ "$scrub_exports" = -1 ]; then
            if systui_should_scrub_function_exports; then
                scrub_exports=1
            else
                scrub_exports=0
            fi
        fi
        # Batch the scrub: each call re-enumerates the whole function table, so
        # doing it after every feature costs seconds on constrained hosts.
        # Do not let a deliberate "no scrub needed" result become the loader's
        # return status on native Linux. A completed feature load is success.
        loaded=$((loaded + 1))
        if [ "$scrub_exports" = 1 ]; then
            [ -n "$scrub_interval" ] || scrub_interval=$(systui_scrub_interval)
            if [ $((loaded % scrub_interval)) -eq 0 ]; then
                systui_unexport_all_functions
            fi
        fi
    done < "$manifest"
    # Final scrub so the environment is clean even when the count does not land
    # on the interval boundary (skip it when the last feature already scrubbed).
    if [ "$scrub_exports" = 1 ] && [ -n "$scrub_interval" ] \
        && [ $((loaded % scrub_interval)) -ne 0 ]; then
        systui_unexport_all_functions
    fi
    return 0
}

export -n -f systui_unexport_all_functions systui_should_scrub_function_exports systui_scrub_interval systui_feature_slug systui_resolve_feature_path systui_load_features 2>/dev/null || true
