# shellcheck shell=bash
# PHASE 100 — Arch Linux ARM rootfs download endpoint repair.
# mirror.archlinuxarm.org currently has a TLS hostname mismatch for some clients.
# Normalize legacy/default URLs to the official rootfs host and fall back to a
# known HTTPS Arch Linux ARM mirror without ever disabling certificate checks.
#
# The transport, retry, checksum and archive logic lives in
# src/rootfs/downloads.sh (loaded through feature 000). This file owns only the
# Arch Linux ARM URL policy and the wrappers the rest of the feature stack
# calls, so it stays loadable (and testable) on its own.

systui_archlinuxarm_rewrite_url() { # <url> <base>
    local url="$1" base="$2" path
    case "$url" in
        *://mirror.archlinuxarm.org/*|*://os.archlinuxarm.org/*)
            path=/${url#*archlinuxarm.org/}
            printf '%s%s\n' "$base" "$path"
            ;;
        *) printf '%s\n' "$url" ;;
    esac
}

# The full candidate list for an Arch Linux ARM URL: the official HTTPS host
# first, then the regional HTTPS mirror. Both verify cleanly; os.archlinuxarm.org
# and mirror.archlinuxarm.org have a certificate hostname mismatch.
systui_archlinuxarm_url_candidates() { # <url>
    local url="$1"
    case "$url" in
        http://mirror.archlinuxarm.org/*|https://mirror.archlinuxarm.org/*|\
        http://os.archlinuxarm.org/*|https://os.archlinuxarm.org/*)
            systui_archlinuxarm_rewrite_url "$url" 'https://archlinuxarm.org'
            systui_archlinuxarm_rewrite_url "$url" 'https://ca.us.mirror.archlinuxarm.org'
            ;;
        *)
            printf '%s\n' "$url"
            ;;
    esac
}

# The generic resolver lives in src/rootfs/downloads.sh and delegates the Arch
# Linux ARM case back to this file (systui_archlinuxarm_url_candidates), so the
# hostname repair applies to every caller and not just the ALARM screens.

# Text fetch over the candidate list. Uses the download module when present and
# falls back to a minimal curl/wget read so this file works standalone.
systui_dl_fetch_text_any() { # <url>
    local original="${1:-}" url rc=1
    if declare -F systui_dl_fetch_text >/dev/null 2>&1 && declare -F systui_dl_url_candidates_generic >/dev/null 2>&1; then
        while IFS= read -r url; do
            [ -n "$url" ] || continue
            systui_dl_fetch_text "$url" && return 0
            rc=$?
        done <<EOF
$(systui_dl_url_candidates "$original")
EOF
        return "$rc"
    fi
    while IFS= read -r url; do
        [ -n "$url" ] || continue
        if command -v curl >/dev/null 2>&1; then
            curl -LfsS --retry 2 --retry-all-errors --connect-timeout 10 --max-time 120 "$url" && return 0
            rc=$?
        elif command -v wget >/dev/null 2>&1; then
            wget -qO- -T 120 "$url" && return 0
            rc=$?
        else
            return 127
        fi
    done <<EOF
$(systui_dl_url_candidates "$original")
EOF
    return "$rc"
}

# Legacy shims. When src/rootfs/downloads.sh is loaded these are already
# defined with the full retry/verify behavior; redefine only if it is not.
if ! declare -F systui_dl_fetch_any >/dev/null 2>&1; then
    # Minimal standalone fallback: the downloads module is not loaded.
    rootfs_fetch_file() { # <url> <destination>
        local original="$1" dest="$2" url rc=1
        while IFS= read -r url; do
            [ -n "$url" ] || continue
            rm -f -- "$dest" 2>/dev/null || true
            if command -v curl >/dev/null 2>&1; then
                if curl -fL --retry 3 --retry-all-errors --connect-timeout 10 --max-time 900 -o "$dest" "$url"; then
                    return 0
                fi
                rc=$?
            elif command -v wget >/dev/null 2>&1; then
                if wget -q -T 900 -O "$dest" "$url"; then
                    return 0
                fi
                rc=$?
            else
                return 127
            fi
            warn "Rootfs download failed from $url; trying the next source."
        done <<< "$(systui_archlinuxarm_url_candidates "$original")"
        rm -f -- "$dest" 2>/dev/null || true
        return "$rc"
    }
fi

return 0 2>/dev/null || true
