# shellcheck shell=bash
###############################################################################
# iSH-AOK / constrained execve environment cleanup
###############################################################################

systui_unexport_all_functions() {
    local _decl _name _tmp
    local -a _names=()
    _tmp="${SYSTUI_TMP:-/tmp}/systui-final-functions.$$"
    declare -Fx > "$_tmp" 2>/dev/null || return 0
    while IFS= read -r _decl; do
        _name=${_decl##* }
        [ -n "$_name" ] || continue
        _names+=("$_name")
    done < "$_tmp"
    # `export -n -f` accepts a function name as data. ShellCheck's SC2163
    # assumes the argument names a variable to export; here dynamic naming is
    # intentional and required to strip BASH_FUNC_* entries generically. One
    # call with every name is measurably faster than one call per function.
    if [ "${#_names[@]}" -gt 0 ]; then
        # shellcheck disable=SC2163
        export -n -f "${_names[@]}" 2>/dev/null || true
    fi
    : > "$_tmp" 2>/dev/null || true
}

systui_unexport_all_functions
export -n -f systui_unexport_all_functions 2>/dev/null || true
