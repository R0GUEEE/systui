# shellcheck shell=bash
###############################################################################
# iSH-AOK pre-runtime ARG_MAX cleanup
#
# Some earlier features historically export large Bash function bodies. On
# iSH-AOK those BASH_FUNC_* environment entries can exhaust execve ARG_MAX
# before the final cleanup feature is reached. Strip every function export here
# using Bash builtins only, immediately before shell-runtime features that may
# invoke external utilities.
###############################################################################

_systui_pre_runtime_unexport_all() {
    local _decl _name _tmp
    local -a _names=()
    _tmp="${SYSTUI_TMP:-/tmp}/systui-pre-runtime-functions.$$"
    declare -Fx > "$_tmp" 2>/dev/null || return 0
    while IFS= read -r _decl; do
        _name=${_decl##* }
        [ -n "$_name" ] || continue
        _names+=("$_name")
    done < "$_tmp"
    # One export -n -f call for the whole list (SC2163 applies per name; the
    # array expansion is the same dynamic naming done once).
    if [ "${#_names[@]}" -gt 0 ]; then
        # shellcheck disable=SC2163
        export -n -f "${_names[@]}" 2>/dev/null || true
    fi
    : > "$_tmp" 2>/dev/null || true
}

_systui_pre_runtime_unexport_all
export -n -f _systui_pre_runtime_unexport_all 2>/dev/null || true
