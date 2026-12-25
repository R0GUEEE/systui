# shellcheck shell=bash
rootfs_release_candidates() { # <distro> <arch>
    local distro="$1" arch="$2" url="" html="" names=""
    case "$distro" in
        debian) url="https://deb.debian.org/debian/dists/" ;;
        devuan) url="https://devuan.bio.lmu.de/merged/dists/" ;;
        ubuntu)
            case "$arch" in arm64|armhf|riscv64) url="https://ports.ubuntu.com/ubuntu-ports/dists/" ;; *) url="https://archive.ubuntu.com/ubuntu/dists/" ;; esac ;;
        alpine) url="https://dl-cdn.alpinelinux.org/alpine/" ;;
        fedora) url="https://download.fedoraproject.org/pub/fedora/linux/releases/" ;;
        kali) printf '%s\n' kali-rolling kali-last-snapshot; return 0 ;;
        opensuse) url="https://download.opensuse.org/distribution/leap/" ;;
        tumbleweed) printf '%s\n' current; return 0 ;;
        gentoo) printf '%s\n' openrc systemd; return 0 ;;
        arch) printf '%s\n' rolling; return 0 ;;
        void) printf '%s\n' current; return 0 ;;
        bedrock) printf '%s\n' current 0.7.31 0.7.30; return 0 ;;
    esac
    if command -v curl >/dev/null 2>&1; then
        html=$(curl -LfsS --connect-timeout 4 --max-time 10 "$url" 2>/dev/null || true)
    elif command -v wget >/dev/null 2>&1; then
        html=$(wget -qO- -T 10 "$url" 2>/dev/null || true)
    fi
    # One line may hold multiple links; accept both href cases and ./ prefixes.
    names=$(printf '%s\n' "$html" | grep -Eio 'href="(\./)?[a-z0-9._+-]+/?"' |
        cut -d '"' -f2 | sed -e 's:^\./::' -e 's:/$::' | sort -Vu) || return 1
    case "$distro" in
        debian) printf '%s\n' "$names" | grep -E '^(stable|testing|unstable|oldstable|bookworm|trixie|forky|sid)$' ;;
        devuan)
            if [ "$arch" = riscv64 ]; then
                # Devuan ships riscv64 binaries only in ceres (unstable).
                printf '%s\n' "$names" | grep -E '^ceres$'
            else
                printf '%s\n' "$names" | grep -E '^(daedalus|excalibur|freia|ceres|stable|testing|unstable)$'
            fi
            ;;
        ubuntu) printf '%s\n' "$names" | grep -E '^[a-z]+$' | grep -Ev '(backports|updates|security|proposed)$' ;;
        alpine)
            if [ "$arch" = riscv64 ]; then
                # riscv64 only became an Alpine architecture in v3.21.
                printf '%s\n' "$names" | grep -E '^(v[0-9]+\.[0-9]+|edge)$' \
                    | while IFS= read -r r; do rootfs_alpine_release_supports_arch "$r" riscv64 && printf '%s\n' "$r"; done
            else
                printf '%s\n' "$names" | grep -E '^(v[0-9]+\.[0-9]+|edge)$'
            fi
            ;;
        fedora) printf '%s\n' "$names" | grep -E '^[0-9]+$' ;;
        opensuse) printf '%s\n' "$names" | grep -E '^[0-9]+\.[0-9]+$' ;;
    esac
}

rootfs_release_menu() { # <distro> <arch>
    local distro="$1" arch="$2" candidates="" discovered="" tags=() r def release_retries=0
    # Keep the interactive path offline-safe. Repository discovery used to run
    # synchronously before this dialog appeared; on iSH a stalled downloader or
    # an incompatible BusyBox parser made the wizard look broken immediately
    # after architecture selection. Maintained defaults render instantly, while
    # an explicit refresh below still provides live repository data on demand.
    local suggestions=${ROOTFS_RELEASES[$distro]:-}
    candidates=${suggestions// /$'\n'}
    def=${suggestions%% *}
    case "$distro:$arch" in devuan:riscv64) def=ceres ;; debian:i386) def=bookworm ;; esac
    while true; do
        tags=()
        while IFS= read -r r; do
            [ -n "$r" ] || continue
            rootfs_release_compatible "$distro" "$arch" "$r" || continue
            tags+=("$r" "$distro $r")
        done <<< "$candidates"
        # Use a plain menu here instead of a dynamically-built radiolist. Some
        # iSH dialog/whiptail builds mishandle radiolists when control entries
        # are appended, which leaves the wizard stuck after architecture.
        # A menu also needs no synthetic on/off state and always returns one
        # tag, including for the refresh/custom actions below.
        tags+=(refresh "Refresh releases from the repository (network)" \
               custom "Enter a release manually")
        # A menu returns the selected tag, or nothing when dismissed. Dialog
        # builds on iSH can also return an empty result with status 0, or an
        # unexpected status, after a perfectly good key press because the
        # 3>&1 1>&2 2>&3 capture lost the answer. Do not turn that into "the
        # user cancelled": a misread yes/no prompt used to answer itself and
        # drop the whole wizard back to the Rootfs menu right after the user
        # picked a release. Retry the menu first for capture hiccups, and only
        # honour a genuine Cancel (status 1/255).
        local menu_rc=0
        r=$(tui_menu "Rootfs Builder 3/13" "Release (ENTER selects; refresh is optional):" "${tags[@]}") || menu_rc=$?
        if [ "$menu_rc" -eq 0 ] && [ -n "$r" ]; then
            : # usable selection, handled below
        elif [ "$menu_rc" -eq 1 ] || [ "$menu_rc" -eq 255 ]; then
            return 1
        else
            release_retries=$((release_retries + 1))
            if [ "$release_retries" -le 2 ]; then
                tui_msg "Release menu needs another try" \
                    "The release chooser did not return a selection (dialog exit $menu_rc).\n\nReopening it with the same list. Nothing was created."
                continue
            fi
            tui_msg "Release selection failed" \
                "The release chooser kept returning no selection (dialog exit $menu_rc).\n\nNo rootfs was created. Check that 'dialog' works in this terminal, or pick the release again from the local rootfs builder."
            return 1
        fi
        case "$r" in
            refresh)
                discovered=$(rootfs_release_candidates "$distro" "$arch" 2>>"${LOGFILE:-/dev/null}" | tail -n 12)
                if [ -n "$discovered" ]; then
                    candidates="$discovered"
                else
                    tui_msg "Release refresh failed" "Could not discover releases from the repository.\n\nThe maintained offline list is still available."
                fi
                continue
                ;;
            custom)
                r=$(tui_input "Custom release" "Release/branch name:" "$def") || return 1
                rootfs_valid_release "$r" || { tui_msg "Invalid release" "Use only letters, digits, and . _ + - characters."; return 1; }
                ;;
        esac
        [ -n "$r" ] || return 1
        rootfs_valid_release "$r" || return 1
        if ! rootfs_release_compatible "$distro" "$arch" "$r"; then
            tui_msg "Unsupported release" "$distro $r is not supported on $arch."
            return 1
        fi
        printf '%s\n' "$r"
        return 0
    done
}
