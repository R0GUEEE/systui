#!/usr/bin/env bash
# shellcheck shell=bash
###############################################################################
# TOUCH SCREEN CAPABILITIES
#
# Detects touchscreens and touchpads, installs the libinput/Xorg/Wayland driver
# stack, manages tap-to-click / natural scrolling / palm rejection / multi-touch
# gestures, writes persistent libinput configuration for both Xorg and Wayland,
# and provides interactive calibration. Configuration lives in
# /etc/systui/touch.conf; target roots are supported through SYSTUI_TOUCH_ROOT
# (or SYSTUI_DESKTOP_ROOT).
###############################################################################

# tag|title|apt|apk|pacman|dnf|zypper|xbps
# '*' means the bundle is not offered for that package manager family.
SYSTUI_TOUCH_CATALOG='
core|Touch input core (libinput + diagnostics)|libinput-tools evtest xinput|libinput libinput-tools evtest xinput|libinput evtest xorg-xinput|libinput evtest xorg-x11-utils|libinput evtest xinput|libinput evtest xinput
x11|Xorg touchscreen + touchpad drivers|xserver-xorg-input-libinput xinput xinput-calibrator|xf86-input-libinput xinput xinput-calibrator|xf86-input-libinput xorg-xinput xinput-calibrator|xorg-x11-drv-libinput xorg-x11-utils xinput-calibrator|xorg-x11-driver-input xinput xinput-calibrator|xf86-input-libinput xinput xinput-calibrator
wayland|Wayland touch stack (libinput + Weston)|libinput-tools weston|libinput libinput-tools weston|libinput weston|libinput weston|libinput weston|libinput weston
calibrator|Calibration tools (xinput-calibrator, tslib)|xinput-calibrator tslib|xf86-input-libinput xinput-calibrator tslib|xinput-calibrator tslib|xinput-calibrator tslib|xinput-calibrator tslib|xinput-calibrator tslib
gestures|Multi-touch gestures (touchegg)|touchegg|touchegg|touchegg|touchegg|touchegg|*
'

# key|title|default
SYSTUI_TOUCH_KEYS='
TAPPING|Tap to click|1
TAPPING_DRAG|Tap and drag|1
NATURAL_SCROLL|Natural scrolling|1
PALM_REJECT|Palm rejection|1
DISABLE_WHILE_TYPING|Disable touchpad while typing|1
PRESSURE|Enable pressure-based touch|0
CALIBRATION_MATRIX|Xorg / libinput calibration matrix|
'

declare -gA SYSTUI_TOUCH_ROWS=()
declare -gA SYSTUI_TOUCH_OPTS=()
systui_touch_index_catalog() {
    local line tag
    while IFS= read -r line; do
        tag=${line%%|*}
        [ -n "$tag" ] || continue
        SYSTUI_TOUCH_ROWS["$tag"]=$line
    done <<EOF
$SYSTUI_TOUCH_CATALOG
EOF
}
systui_touch_index_catalog

systui_touch_family() {
    case "${PM:-}" in
        apk) printf 'apk' ;;
        pacman) printf 'pacman' ;;
        dnf|yum) printf 'dnf' ;;
        zypper) printf 'zypper' ;;
        xbps) printf 'xbps' ;;
        *) printf 'apt' ;;
    esac
}

systui_touch_pkgs_of() { # <tag> <outvar>
    local row="${SYSTUI_TOUCH_ROWS[$1]:-}" col _pkgs=''
    [ -n "$row" ] || return 1
    case "$(systui_touch_family)" in
        apt)    col=3 ;;
        apk)    col=4 ;;
        pacman) col=5 ;;
        dnf)    col=6 ;;
        zypper) col=7 ;;
        xbps)   col=8 ;;
    esac
    local IFS='|'
    local -a fields=()
    read -ra fields <<< "$row"
    _pkgs=${fields[col - 1]:-*}
    [ "$_pkgs" != '*' ] || return 1
    printf -v "$2" '%s' "$_pkgs"
}

systui_touch_conf_path() {
    printf '%s\n' "${SYSTUI_TOUCH_CONF:-${SYSTUI_TOUCH_ROOT:-${SYSTUI_DESKTOP_ROOT:-/}}/etc/systui/touch.conf}"
}

systui_touch_conf_load() {
    local file key title default line val
    SYSTUI_TOUCH_OPTS=()
    while IFS='|' read -r key title default; do
        [ -n "$key" ] || continue
        SYSTUI_TOUCH_OPTS["$key"]=$default
    done <<EOF
$SYSTUI_TOUCH_KEYS
EOF
    file=$(systui_touch_conf_path)
    [ -r "$file" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            ''|\#*) continue ;;
            *=*)
                key=${line%%=*}
                val=${line#*=}
                val=${val#\"}; val=${val%\"}
                [ -n "${SYSTUI_TOUCH_OPTS[$key]+x}" ] && SYSTUI_TOUCH_OPTS["$key"]=$val ;;
        esac
    done < "$file"
}

systui_touch_opt() { # <key> [fallback]
    [ -n "${SYSTUI_TOUCH_OPTS[$1]+x}" ] || systui_touch_conf_load
    printf '%s\n' "${SYSTUI_TOUCH_OPTS[$1]:-${2:-}}"
}

systui_touch_conf_write() { # <file> <assoc-array-name>
    local file="$1" tmp dir key title default val
    local -n _opts="$2"
    dir=$(dirname "$file")
    install -d -m 0755 "$dir" 2>/dev/null || return 1
    tmp=$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null) || return 1
    {
        printf '# Managed by systui — Touch screen configuration\n'
        while IFS='|' read -r key title default; do
            [ -n "$key" ] || continue
            val=${_opts[$key]:-$default}
            printf '%s="%s"\n' "$key" "$val"
        done <<EOF
$SYSTUI_TOUCH_KEYS
EOF
    } > "$tmp" && chmod 0644 "$tmp" && mv -fT -- "$tmp" "$file" || {
        rm -f -- "$tmp"
        return 1
    }
}

systui_touch_set_opt() { # <key> <value>
    systui_touch_conf_load
    local key="$1" val="$2" file
    [ -n "${SYSTUI_TOUCH_OPTS[$key]+x}" ] || return 1
    SYSTUI_TOUCH_OPTS["$key"]=$val
    file=$(systui_touch_conf_path)
    systui_touch_conf_write "$file" SYSTUI_TOUCH_OPTS
    systui_touch_apply_config || true
}

# Validate an Xorg/libinput calibration matrix: six or nine decimal numbers
# separated by spaces or commas.
systui_touch_valid_matrix() { # <matrix>
    local cleaned count
    cleaned=$(printf '%s' "$1" | tr ',' ' ')
    printf '%s\n' "$cleaned" | grep -Eq '^[[:space:]]*[0-9.+-]+([[:space:]]+[0-9.+-]+)*[[:space:]]*$' || return 1
    count=$(printf '%s\n' $cleaned | wc -w | tr -d ' ')
    [ "$count" -eq 6 ] || [ "$count" -eq 9 ]
}

# Detect touch hardware. libinput is authoritative; /proc/bus/input/devices is
# the dependency-free fallback used before any driver stack is installed.
systui_touch_devices() {
    local line name='' abs='' hands='' found=0
    if command -v libinput >/dev/null 2>&1; then
        local caps=0
        while IFS= read -r line; do
            case "$line" in
                Device:*)
                    [ "$caps" = 1 ] && { printf '%s\n' "$name"; found=$((found + 1)); }
                    name=${line#Device: }; name=${name#"${name%%[![:space:]]*}"}
                    caps=0 ;;
                Capabilities:*)
                    case "$line" in
                        *touch*|*tablet*) caps=1 ;;
                    esac ;;
            esac
        done < <(libinput list-devices 2>/dev/null || true)
        [ "$caps" = 1 ] && { printf '%s\n' "$name"; found=$((found + 1)); }
    fi
    [ "$found" -gt 0 ] && return 0
    local proc="${SYSTUI_TOUCH_INPUT_DEVICES:-/proc/bus/input/devices}"
    [ -r "$proc" ] || return 0
    while IFS= read -r line; do
        case "$line" in
            'N: Name='*)
                name=${line#N: Name=}; name=${name#\"}; name=${name%\"}
                abs=''; hands='' ;;
            'B: ABS='*)   abs=${line#B: ABS=} ;;
            'H: Handlers='*) hands=${line#H: Handlers=} ;;
            '')
                if [ -n "$name" ] && [ -n "${abs//0}" ] && [ "${hands#*event}" != "$hands" ]; then
                    case "$name" in
                        *[Tt]ouch*|*[Tt]sc*|*HID*|*Digitizer*|*Stylus*)
                            printf '%s\n' "$name"
                            found=$((found + 1)) ;;
                    esac
                fi
                name=''; abs=''; hands='' ;;
        esac
    done < "$proc"
    if [ -n "$name" ] && [ -n "${abs//0}" ] && [ "${hands#*event}" != "$hands" ]; then
        case "$name" in
            *[Tt]ouch*|*[Tt]sc*|*HID*|*Digitizer*|*Stylus*)
                printf '%s\n' "$name"
                found=$((found + 1)) ;;
        esac
    fi
    [ "$found" -gt 0 ]
}

systui_touch_installed() { # <tag> -> 0 when its primary binary exists
    local bin
    case "$1" in
        core)       bin=libinput-list-devices ;;
        x11)        bin=xinput ;;
        wayland)    bin=weston ;;
        calibrator) bin=xinput-calibrator ;;
        gestures)   bin=touchegg ;;
        *) return 1 ;;
    esac
    command -v "$bin" >/dev/null 2>&1
}

systui_touch_status() { # <tag>
    systui_touch_installed "$1" && printf '[installed]' || printf '[not installed]'
}

systui_touch_install_packages() { # <native package names>
    local pkgs="$1" token
    [ -n "${pkgs// }" ] || return 0
    local -a args=()
    for token in $pkgs; do
        case "$token" in
            [A-Za-z0-9]*) args+=("$token") ;;
        esac
    done
    ((${#args[@]})) || return 1
    pm_install "${args[@]}"
}

systui_touch_dropin() { # <file> <mode> ; reads content from stdin
    local file="$1" mode="$2" tmp
    install -d -m 0755 "$(dirname "$file")" 2>/dev/null || return 1
    tmp=$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null) || return 1
    {
        printf '# Managed by systui — Touch screen configuration\n'
        cat
    } > "$tmp" && chmod "$mode" "$tmp" && mv -fT -- "$tmp" "$file" || {
        rm -f -- "$tmp"
        return 1
    }
}

systui_touch_xorg_file() {
    local root="${SYSTUI_TOUCH_ROOT:-${SYSTUI_DESKTOP_ROOT:-/}}"
    printf '%s\n' "$root/etc/X11/xorg.conf.d/30-systui-touch.conf"
}

systui_touch_udev_file() {
    local root="${SYSTUI_TOUCH_ROOT:-${SYSTUI_DESKTOP_ROOT:-/}}"
    printf '%s\n' "$root/etc/udev/rules.d/99-systui-touch.rules"
}

systui_touch_write_xorg_conf() {
    systui_touch_conf_load
    local tap=${SYSTUI_TOUCH_OPTS[TAPPING]:-1}
    local drag=${SYSTUI_TOUCH_OPTS[TAPPING_DRAG]:-1}
    local natural=${SYSTUI_TOUCH_OPTS[NATURAL_SCROLL]:-1}
    local palm=${SYSTUI_TOUCH_OPTS[PALM_REJECT]:-1}
    local notype=${SYSTUI_TOUCH_OPTS[DISABLE_WHILE_TYPING]:-1}
    local pressure=${SYSTUI_TOUCH_OPTS[PRESSURE]:-0}
    local matrix=${SYSTUI_TOUCH_OPTS[CALIBRATION_MATRIX]:-}
    local matrix_line='' yn
    [ -z "$matrix" ] || matrix_line="    Option \"CalibrationMatrix\" \"$matrix\""
    for yn in tap drag natural palm notype pressure; do
        case "${!yn}" in 1|true|yes|on) printf -v "$yn" 'on' ;; *) printf -v "$yn" 'off' ;; esac
    done
    systui_touch_dropin "$(systui_touch_xorg_file)" 0644 <<EOF
Section "InputClass"
    Identifier "systui-touchscreen"
    MatchIsTouchscreen "on"
    Driver "libinput"
    Option "Tapping" "$tap"
    Option "ClickMethod" "clickfinger"
    Option "NaturalScrolling" "$natural"
    Option "IgnoreThumbPress" "$palm"
    Option "PressureThreshold" "$pressure"
$matrix_line
EndSection

Section "InputClass"
    Identifier "systui-touchpad"
    MatchIsTouchpad "on"
    Driver "libinput"
    Option "Tapping" "$tap"
    Option "TappingDrag" "$drag"
    Option "NaturalScrolling" "$natural"
    Option "DisableWhileTyping" "$notype"
EndSection
EOF
}

systui_touch_write_udev_rules() {
    systui_touch_conf_load
    local file matrix
    file=$(systui_touch_udev_file)
    matrix=${SYSTUI_TOUCH_OPTS[CALIBRATION_MATRIX]:-}
    if [ -z "$matrix" ]; then
        if [ -f "$file" ] && grep -Fq 'systui — Touch screen' "$file"; then
            rm -f -- "$file"
        fi
        return 0
    fi
    systui_touch_valid_matrix "$matrix" || return 1
    local flat=${matrix//,/ }
    systui_touch_dropin "$file" 0644 <<EOF
ACTION=="add|change", ENV{ID_INPUT_TOUCHSCREEN}=="1", ENV{LIBINPUT_CALIBRATION_MATRIX}="$flat"
EOF
}

systui_touch_apply_config() {
    systui_touch_conf_load
    systui_touch_write_xorg_conf || return 1
    systui_touch_write_udev_rules || return 1
    return 0
}

systui_touch_remove_config() {
    local file
    for file in "$(systui_touch_xorg_file)" "$(systui_touch_udev_file)"; do
        if [ -f "$file" ] && grep -Fq 'systui — Touch screen' "$file"; then
            rm -f -- "$file"
        fi
    done
}

systui_touch_install_bundle() { # <tag>
    local tag="$1" pkgs='' title
    systui_touch_pkgs_of "$tag" pkgs || {
        tui_msg "Unavailable" "Touch bundle '$tag' is not available for ${PM:-this package manager}."
        return 1
    }
    title=$(printf '%s\n' "${SYSTUI_TOUCH_ROWS[$tag]}" | cut -d'|' -f2)
    run_cmd "Install $title" systui_touch_install_packages "$pkgs" || return 1
    systui_touch_apply_config || true
    tui_msg "Touch input" "$title installed.\n\nPackages: $pkgs"
    return 0
}

systui_touch_gestures_enable() {
    systui_touch_install_bundle gestures || return 1
    if declare -F svc >/dev/null 2>&1; then
        svc enable touchegg >/dev/null 2>&1 || true
    fi
}

systui_touch_gestures_disable() {
    if declare -F svc >/dev/null 2>&1; then
        svc disable touchegg >/dev/null 2>&1 || true
    fi
}

# Rotate the primary X11 output when xrandr is available.
systui_touch_rotate() { # <normal|left|right|inverted>
    case "$1" in normal|left|right|inverted) ;; *) return 1 ;; esac
    command -v xrandr >/dev/null 2>&1 || {
        tui_msg "Rotation" "xrandr is not installed; rotation is available on X11 only."
        return 1
    }
    local output
    output=$(xrandr --query 2>/dev/null | sed -n 's/^\([^ ]*\) connected primary.*/\1/p' | head -1)
    [ -n "$output" ] || output=$(xrandr --query 2>/dev/null | sed -n 's/^\([^ ]*\) connected .*/\1/p' | head -1)
    [ -n "$output" ] || { tui_msg "Rotation" "No connected X11 output was detected."; return 1; }
    run_cmd "Rotate $output to $1" xrandr --output "$output" --rotate "$1"
}

systui_touch_report() { # -> prints a text report to stdout
    local dev tag line key count=0
    printf 'systui — Touch screen capabilities\n'
    printf 'package manager: %s    target root: %s\n' "${PM:-unknown}" \
        "${SYSTUI_TOUCH_ROOT:-${SYSTUI_DESKTOP_ROOT:-/}}"
    printf 'session: %s\n' "${XDG_SESSION_TYPE:-${INIT:-unknown}}"
    printf '\nDetected touch devices:\n'
    while IFS= read -r dev; do
        [ -n "$dev" ] || continue
        printf '  - %s\n' "$dev"
        count=$((count + 1))
    done < <(systui_touch_devices)
    [ "$count" -gt 0 ] || printf '  none detected\n'
    printf '\nBundles:\n'
    while IFS='|' read -r tag title _rest; do
        [ -n "$tag" ] || continue
        printf '  %-12s %-42s %s\n' "$tag" "$title" "$(systui_touch_status "$tag")"
    done <<EOF
$SYSTUI_TOUCH_CATALOG
EOF
    printf '\nConfiguration (%s):\n' "$(systui_touch_conf_path)"
    systui_touch_conf_load
    while IFS='|' read -r line; do
        [ -n "$line" ] || continue
        key=${line%%|*}
        printf '  %s=%s\n' "$key" "${SYSTUI_TOUCH_OPTS[$key]:-}"
    done <<EOF
$SYSTUI_TOUCH_KEYS
EOF
    printf '\nManaged files:\n'
    printf '  %s\n' "$(systui_touch_xorg_file)"
    printf '  %s\n' "$(systui_touch_udev_file)"
}

# ---------------------------------------------------------------------------
# MENUS
# ---------------------------------------------------------------------------

menu_touch_install() {
    local c tag title
    while true; do
        local -a opts=()
        while IFS='|' read -r tag title _rest; do
            [ -n "$tag" ] || continue
            opts+=("$tag" "$title $(systui_touch_status "$tag")")
        done <<EOF
$SYSTUI_TOUCH_CATALOG
EOF
        opts+=(back "Back")
        tui_capture_menu c tui_menu_no_tags "Install Touch Support" \
            "Choose a touch input bundle for ${PM:-this system}:$(tui_hint_line Install)" \
            "${opts[@]}" || return $?
        case "$c" in
            core|x11|wayland|calibrator|gestures) systui_touch_install_bundle "$c" ;;
            back|'') return 0 ;;
        esac
    done
}

menu_touch_configure() {
    local c val
    while true; do
        tui_capture_menu c tui_menu_no_tags "Touch Configuration" \
            "Persistent libinput settings for Xorg and Wayland:$(tui_hint_line Set)" \
            tapping        "Tap to click ($(systui_touch_opt TAPPING 1))" \
            natural        "Natural scrolling ($(systui_touch_opt NATURAL_SCROLL 1))" \
            palm           "Palm rejection ($(systui_touch_opt PALM_REJECT 1))" \
            matrix         "Calibration matrix ($(systui_touch_opt CALIBRATION_MATRIX none))" \
            rotation       "Rotate primary display (X11)" \
            apply          "Write Xorg and udev configuration" \
            back           "Back" || return $?
        case "$c" in
            tapping|natural|palm)
                local key question
                case "$c" in
                    tapping) key=TAPPING ;;
                    natural) key=NATURAL_SCROLL ;;
                    palm)    key=PALM_REJECT ;;
                esac
                question="Enable $key?\n\nCurrent value: $(systui_touch_opt "$key" 1)"
                if tui_yesno "Touch behaviour" "$question"; then
                    val=on
                else
                    val=off
                fi
                systui_touch_set_opt "$key" "$val" && systui_touch_apply_config && \
                    tui_msg "Touch configuration" "$key set to $val."
                ;;
            matrix)
                val=$(tui_input "Calibration matrix" \
                    "Enter 6 or 9 comma-separated numbers (blank clears):\n\nExample: 1 0 0 0 1 0" \
                    "$(systui_touch_opt CALIBRATION_MATRIX)") || continue
                if [ -n "${val// }" ] && ! systui_touch_valid_matrix "$val"; then
                    tui_msg "Invalid matrix" "Use 6 or 9 decimal numbers separated by spaces or commas."
                    continue
                fi
                systui_touch_set_opt CALIBRATION_MATRIX "$val" && systui_touch_apply_config && \
                    tui_msg "Touch configuration" "Calibration matrix saved to Xorg and udev."
                ;;
            rotation)
                tui_capture_menu val tui_menu_no_tags "Display rotation" \
                    "Rotate the primary X11 output:" \
                    normal   "Normal" \
                    left     "90 degrees left" \
                    right    "90 degrees right" \
                    inverted "180 degrees inverted" \
                    back     "Back" || return $?
                case "$val" in
                    normal|left|right|inverted) systui_touch_rotate "$val" || true ;;
                    back|'') ;;
                esac
                ;;
            apply)
                systui_touch_apply_config && tui_msg "Touch configuration" \
                    "Wrote $(systui_touch_xorg_file) and $(systui_touch_udev_file)." || \
                    tui_msg "Touch configuration" "Could not write the touch configuration."
                ;;
            back|'') return 0 ;;
        esac
    done
}

menu_touch_gestures() {
    local c
    while true; do
        tui_capture_menu c tui_menu_no_tags "Multi-touch Gestures" \
            "touchegg gesture daemon:$(tui_hint_line Configure)" \
            enable  "Install and enable gestures (touchegg)" \
            disable "Disable the gesture daemon" \
            back    "Back" || return $?
        case "$c" in
            enable)  systui_touch_gestures_enable || true ;;
            disable) systui_touch_gestures_disable; tui_msg "Gestures" "touchegg disabled." ;;
            back|'') return 0 ;;
        esac
    done
}

menu_touch_screen() {
    local c dev='' n=0 report
    while true; do
        while IFS= read -r dev; do
            [ -n "$dev" ] || continue
            n=$((n + 1))
        done < <(systui_touch_devices)
        tui_capture_menu c tui_menu_no_tags "Touch Screen & Input" \
            "Detected touch devices: $n  ·  Session: ${XDG_SESSION_TYPE:-${INIT:-unknown}}$(tui_hint_line Open)" \
            status    "Touch devices, drivers and configuration report" \
            install   "Install a touch input bundle" \
            configure "Tap, scroll, palm rejection, rotation and calibration" \
            calibrate "Run interactive touchscreen calibration" \
            gestures  "Multi-touch gestures (touchegg)" \
            uninstall "Remove systui touch configuration files" \
            back      "Back to System Configuration" || return $?
        case "$c" in
            status)
                report=$(systui_touch_report)
                tui_text "Touch Status" "$report"
                ;;
            install)   menu_touch_install ;;
            configure) menu_touch_configure ;;
            calibrate)
                if command -v xinput-calibrator >/dev/null 2>&1; then
                    run_cmd "Calibrate touchscreen" xinput-calibrator
                    tui_msg "Calibration" \
                        "If the calibrator printed a CalibrationMatrix, set it under Configure › Calibration matrix."
                elif command -v ts_calibrate >/dev/null 2>&1; then
                    run_cmd "Calibrate tslib touchscreen" ts_calibrate
                else
                    tui_msg "Calibration" \
                        "Install the Calibrator bundle first (xinput-calibrator / tslib)."
                fi
                ;;
            gestures)  menu_touch_gestures ;;
            uninstall)
                systui_touch_remove_config
                tui_msg "Touch configuration" "Systui-managed touch configuration removed; packages were left installed."
                ;;
            back|'') return 0 ;;
        esac
    done
}

return 0 2>/dev/null || true
