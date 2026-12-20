# shellcheck shell=bash
###############################################################################
# SYSTEM CONFIGURATION > STORAGE > LOCAL FILES
# iSH/iOS host filesystem mount helpers.
###############################################################################

systui_local_files_mount() { # <icloud|iphone>
    local kind="$1" fstype mountpoint label
    case "$kind" in
        icloud)
            fstype="ios"
            mountpoint="/mnt/iCloud"
            label="iCloud"
            ;;
        iphone)
            fstype="ios-unsafe"
            mountpoint="/mnt/iPhone"
            label="iPhone"
            ;;
        *) return 1 ;;
    esac

    if ! mkdir -p "$mountpoint"; then
        tui_msg "Local Files" "Could not create $mountpoint."
        return 1
    fi

    if mountpoint -q "$mountpoint" 2>/dev/null || grep -qs " $mountpoint " /proc/mounts 2>/dev/null; then
        tui_msg "Local Files" "$label is already mounted at:\n$mountpoint"
        return 0
    fi

    if run_cmd "Mounting $label at $mountpoint" mount -t "$fstype" . "$mountpoint"; then
        tui_msg "Local Files" "$label mounted at:\n$mountpoint"
        return 0
    fi

    tui_msg "Local Files" "Could not mount $label at:\n$mountpoint\n\nCommand:\nmount -t $fstype . $mountpoint"
    return 1
}

export -f systui_local_files_mount
