from pathlib import Path as P

p = P('/root/systui/src/features/137-build-utilities.sh')
s = p.read_text()

# Preset catalogue inserted after SYSTUI_BT_KEYS
anchor = "systui_bt_family() {"
presets = '''# Presets: tag|title|description|tools|config defaults (key=value,space separated)
SYSTUI_BT_PRESETS='
c-cpp|Standard C/C++ toolchain|make, cmake, ninja, meson, GCC, pkg-config, Autotools, source tools|make cmake ninja meson gcc pkg-config autotools source-tools|BT_JOBS=1
llvm|Clang/LLVM toolchain|Clang, make, ninja, meson, CMake, pkg-config, source tools|clang make ninja meson cmake pkg-config source-tools|CC=clang CXX=clang++
minimal|Minimal build stack|make, GCC, pkg-config and source tools|make gcc pkg-config source-tools|
ios|iOS cross-build tools|xcross plus source tools and LLVM|xcross source-tools clang|XEROX_UNUSED=0
caches|Compiler caches|ccache and sccache|ccache sccache|RUSTC_WRAPPER=sccache
'

'''
assert s.count(anchor) == 1
s = s.replace(anchor, presets + anchor)
s = s.replace('XEROX_UNUSED=0\n', '')

# Preset helpers inserted before menus
anchor = '# --- menus -------------------------------------------------------------------'
helpers = '''# --- presets ------------------------------------------------------------------

# Collect native packages for a preset. Sets SYSTUI_BT_OUT and SYSTUI_BT_TOOLS.
systui_bt_preset_pkgs() { # <preset-tag>
    local row='' tag out='' p
    while IFS='|' read -r t title desc tools defaults; do
        [ "$t" = "$1" ] && { row=$1; SYSTUI_BT_TOOLS=$tools; break; }
    done <<EOF
$SYSTUI_BT_PRESETS
EOF
    [ -n "$row" ] || return 1
    for tag in $SYSTUI_BT_TOOLS; do
        case "$tag" in
            xcross|xtool) continue ;;
            *) systui_bt_pkgs_of "$tag" || continue
               out="$out $SYSTUI_BT_OUT" ;;
        esac
    done
    # Deduplicate while preserving order (pure bash).
    local -a seen=() -a uniq=()
    # shellcheck disable=SC2206
    seen=($out)
    for p in "${seen[@]}"; do
        case " ${uniq[*]} " in *" $p "*) continue ;; esac
        uniq+=("$p")
    done
    SYSTUI_BT_OUT=${uniq[*]}
    return 0
}

systui_bt_preset_missing() { # <preset-tag> -> missing native packages in SYSTUI_BT_OUT
    local all='' p='' missing=''
    systui_bt_preset_pkgs "$1" || return 1
    all=$SYSTUI_BT_OUT
    for p in $all; do
        is_pkg_installed "$p" || missing="$missing $p"
    done
    SYSTUI_BT_OUT=${missing# }
}

systui_bt_preset_install() { # <preset-tag> <missing|all>
    local mode="$2" pkgs='' -a args=() pair key val
    if [ "$mode" = missing ]; then
        systui_bt_preset_missing "$1" || return 1
        pkgs=$SYSTUI_BT_OUT
    else
        systui_bt_preset_pkgs "$1" || return 1
        pkgs=$SYSTUI_BT_OUT
    fi
    if declare -F local_pkg_map >/dev/null 2>&1; then
        pkgs=$(local_pkg_map "$pkgs")
    fi
    read -ra args <<< "$pkgs"
    if ((${#args[@]})); then
        pm_install "${args[@]}" || return 1
    else
        printf 'All packages in this preset are already installed.\\n'
    fi
    local defaults=''
    while IFS='|' read -r t title desc tools defs; do
        [ "$t" = "$1" ] && { defaults=$defs; break; }
    done <<EOF
$SYSTUI_BT_PRESETS
EOF
    if [ -n "$defaults" ]; then
        for pair in $defaults; do
            key=${pair%%=*}; val=${pair#*=}
            systui_bt_config_set "$key" "$val" || true
        done
    fi
    local tag
    for tag in $SYSTUI_BT_TOOLS; do
        case "$tag" in
            xcross|xtool)
                tui_yesno "Install $tag" "Install $tag as part of this preset?" && systui_bt_install_one "$tag" ;;
        esac
    done
}

'''
assert s.count(anchor) == 1
s = s.replace(anchor, helpers + anchor)

# Add static `presets` entry to the main menu
old = '''            install      "Install multiple build tools (SPACE to select)" \\
            tools        "Manage an individual build tool" \\'''
new = '''            presets      "Install a ready-made build toolchain preset" \\
            install      "Install multiple build tools (SPACE to select)" \\
            tools        "Manage an individual build tool" \\'''
assert s.count(old) == 1
s = s.replace(old, new)
old = '''            install) menu_build_utilities_install ;;'''
new = '''            presets) menu_build_utilities_presets ;;
            install) menu_build_utilities_install ;;'''
assert s.count(old) == 1
s = s.replace(old, new)

# Append the presets menu before final return
tail = 'return 0 2>/dev/null || true'
assert s.count(tail) == 1
menu = '''menu_build_utilities_presets() {
    local c tag title desc tools defs missing='' all=''
    while true; do
        local -a opts=()
        while IFS='|' read -r tag title desc tools defs; do
            [ -n "$tag" ] || continue
            systui_bt_preset_missing "$tag" || continue
            missing=$SYSTUI_BT_OUT
            opts+=("$tag" "$title — $desc")
            [ -z "$missing" ] && opts+=("$tag-missing" "  (all packages installed)")
        done <<EOF
$SYSTUI_BT_PRESETS
EOF
        opts+=(back "Back")
        c=$(tui_menu_no_tags "Build toolchain presets" "One-click stacks with dependency and config setup:" "${opts[@]}") || return 0
        case "$c" in
            back|'') return 0 ;;
            *-missing) continue ;;
        esac
        # Show the preset and ask which mode to run.
        title=''; desc=''; tools=''; defs=''
        while IFS='|' read -r t a b d e; do
            [ "$t" = "$c" ] && { title=$a; desc=$b; tools=$d; defs=$e; }
        done <<EOF
$SYSTUI_BT_PRESETS
EOF
        systui_bt_preset_pkgs "$c" || continue
        all=$SYSTUI_BT_OUT
        systui_bt_preset_missing "$c" || continue
        missing=$SYSTUI_BT_OUT
        c=$(tui_menu_no_tags "$title" "$desc\\n\\nTools: $tools\\nPackages: $all\\nMissing: ${missing:-none}\\nConfig defaults: ${defs:-none}" \\
            missing "Install missing packages only" \\
            all     "Install / verify all packages" \\
            back    "Back") || continue
        case "$c" in
            missing) systui_bt_preset_install "$1" missing ;;
            all)     systui_bt_preset_install "$1" all ;;
        esac
    done
}

'''
# The inner tui_menu_no_tags reassigns `c`, so capture the preset tag in `sel` first.
menu = menu.replace('        # Show the preset and ask which mode to run.', '        local sel=$c\n        # Show the preset and ask which mode to run.')
menu = menu.replace('[ "$t" = "$c" ]', '[ "$t" = "$sel" ]')
menu = menu.replace('systui_bt_preset_pkgs "$c"', 'systui_bt_preset_pkgs "$sel"')
menu = menu.replace('systui_bt_preset_missing "$c"', 'systui_bt_preset_missing "$sel"')
menu = menu.replace('"$title" "$desc\\n', '"$title" "$desc\\n')
menu = menu.replace('c=$(tui_menu_no_tags "$title"', 'c=$(tui_menu_no_tags "$title"')
menu = menu.replace('systui_bt_preset_install "$1" missing', 'systui_bt_preset_install "$sel" missing')
menu = menu.replace('systui_bt_preset_install "$1" all', 'systui_bt_preset_install "$sel" all')
# Fix variables shadowed by inner `c` assignment for the defs lookup
menu = menu.replace('[ "$t" = "$sel" ] && { title=$a; desc=$b; tools=$d; defs=$e; }', '[ "$t" = "$sel" ] && { title=$a; desc=$b; tools=$d; defs=$e; }')
s = s.replace(tail, menu + tail)
p.write_text(s)
print('presets added')
