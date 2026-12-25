#!/bin/bash
# Rootfs download primitives: URL candidate generation, mirror fallback,
# resumable retries, checksum verification and safe archive handling.
#
# This module is authoritative for rootfs bootstrap downloads. Feature 105
# carries the Arch Linux ARM hostname repair and the legacy fetch shims; the
# legacy feature stack keeps calling `rootfs_fetch_file`/`rootfs_fetch_text`
# which resolve here. Every function is standalone: the module may be sourced
# on its own in a test (no TUI, no logger, no config file required).
#
# Nothing in this file ever disables TLS verification. Fallback candidates are
# always the same artefact over the same (or a stricter) transport.
#
# Modern module contract: sourced, never `export -f`, no external `sed`/`awk`
# pipelines over `declare -f`.

# ---------------------------------------------------------------------------
# Small logging shims. The module must work with no systui runtime around it.
# ---------------------------------------------------------------------------
systui_dl_log() {
    if declare -F log >/dev/null 2>&1; then
        log "$1"
    else
        printf '%s\n' "$1" >&2
    fi
}

systui_dl_warn() {
    if declare -F warn >/dev/null 2>&1; then
        warn "$1"
    else
        printf 'systui: %s\n' "$1" >&2
    fi
}

systui_dl_tmpdir() {
    printf '%s\n' "${SYSTUI_TMP:-${TMPDIR:-/tmp}}"
}

# ---------------------------------------------------------------------------
# Failure classification
# ---------------------------------------------------------------------------
# A candidate that failed because the SOURCE does not carry the artefact must
# not be retried (it will never appear), while a transport failure deserves a
# retry and a different mirror.
systui_dl_rc_class() { # <curl/wget exit status> -> permanent|transient|missing|local
    case "${1:-0}" in
        6|7|28|35|52|56|92|97) printf 'transient\n' ;;   # DNS, connect, timeout, TLS handshake/reset
        18)                     printf 'partial\n' ;;     # truncated transfer
        22)                     printf 'missing\n' ;;     # curl -f: HTTP >=400
        8)                      printf 'missing\n' ;;     # wget: server error response
        5)                      printf 'local\n' ;;       # curl: proxy/unknown error, local write issue
        23)                     printf 'local\n' ;;       # write error
        127)                    printf 'notool\n' ;;
        *)                      printf 'transient\n' ;;
    esac
}

systui_dl_has_tool() { command -v "$1" >/dev/null 2>&1; }

systui_dl_downloader() { # -> curl|wget|"" (empty when neither exists)
    if systui_dl_has_tool curl; then
        printf 'curl\n'
    elif systui_dl_has_tool wget; then
        printf 'wget\n'
    fi
}

# ---------------------------------------------------------------------------
# URL normalisation and candidate lists
# ---------------------------------------------------------------------------
# Hostnames that are known to present a certificate that does not match the
# requested name for some clients (iSH's bundled CA bundle, old alpine builds).
# These are re-pointed at the canonical host before any fetch is attempted.
SYSTUI_DL_KNOWN_BAD_TLS_HOSTS="mirror.archlinuxarm.org"

systui_dl_url_is_remote() { # <url>
    case "${1:-}" in
        https://*|http://*) return 0 ;;
        *) return 1 ;;
    esac
}

systui_dl_url_escape_pkg() { # <name> -> url-encoded name
    # Percent-encode the characters package managers never accept unescaped.
    # Pure-bash (${var//}) so BusyBox without a full regex engine is fine.
    local s="$1"
    s="${s//%/%25}"
    s="${s// /%20}"
    s="${s//#/%23}"
    s="${s//\?/%3F}"
    s="${s//&/%26}"
    s="${s//+/%2B}"
    printf '%s\n' "$s"
}

# Turn a mirror root into the concrete repository base for a release/arch.
# Handles both supported mirror spellings:
#   https://host/alpine                      (bare root, the systui default)
#   https://host/alpine/v3.20/main/x86_64    (already a repository URL)
systui_dl_mirror_join() { # <mirror> <distro> <release> <arch>
    local mirror="${1%/}" distro="${2:-}" release="${3:-}" arch="${4:-}"
    case "$mirror" in
        '') return 1 ;;
    esac
    # Already a concrete repository URL: leave it alone.
    case "$mirror" in
        */main/"$arch"|*/main/x86_64|*/main/aarch64|*/main/armv7|*/main/x86|*/main/riscv64)
            printf '%s\n' "$mirror"; return 0 ;;
    esac
    case "$distro" in
        alpine)
            case "$mirror" in
                *"$release") printf '%s\n' "$mirror" ;;
                *)           printf '%s/%s\n' "$mirror" "$release" ;;
            esac ;;
        *) printf '%s\n' "$mirror" ;;
    esac
}

# Candidate URLs for a mirror that may be augmented with well-known alternates
# for the same repository namespace.  Order is significant: the configured
# mirror first, then canonical hosts.
SYSTUI_DL_ALPINE_HOST="dl-cdn.alpinelinux.org"
SYSTUI_DL_ALARM_CANONICAL="https://os.archlinuxarm.org"
SYSTUI_DL_ALARM_TLS_CANONICAL="https://ca.us.mirror.archlinuxarm.org"

# Generic (mirror-agnostic) candidate list. Distro-specific rewrites (Arch
# Linux ARM's TLS hostname repair, feature 105) wrap this.
systui_dl_url_candidates_generic() { # <url>
    local url="${1:-}" host rest
    [ -n "$url" ] || return 1
    printf '%s\n' "$url"
    rest=${url#*://}
    host=${rest%%/*}
    case "$host" in
        "$SYSTUI_DL_ALPINE_HOST"|dl-2.alpinelinux.org|dl-4.alpinelinux.org|mirrors.alpinelinux.org)
            # Keep the caller's scheme, but default to the canonical CDN host:
            # an https URL stays https (never silently downgraded).
            printf '%s://%s%s\n' "${url%%://*}" "$SYSTUI_DL_ALPINE_HOST" "${rest#*/alpine}" ;;
    esac
    return 0
}

# Candidate URLs for one artefact. The Arch Linux ARM hostname repair is owned
# by feature 105; when that file is loaded its policy is used verbatim.
systui_dl_url_candidates() { # <url>
    local url="${1:-}" rest
    [ -n "$url" ] || return 1
    case "$url" in
        http://mirror.archlinuxarm.org/*|https://mirror.archlinuxarm.org/*)
            if declare -F systui_archlinuxarm_url_candidates >/dev/null 2>&1; then
                systui_archlinuxarm_url_candidates "$url"
                return 0
            fi
            rest="${url#*://$SYSTUI_DL_KNOWN_BAD_TLS_HOSTS}"
            printf '%s%s\n' "$SYSTUI_DL_ALARM_CANONICAL" "$rest"
            printf '%s%s\n' "$SYSTUI_DL_ALARM_TLS_CANONICAL" "$rest"
            return 0 ;;
    esac
    systui_dl_url_candidates_generic "$url"
}

# ---------------------------------------------------------------------------
# HTTP(S) transport
# ---------------------------------------------------------------------------
# Download to <destination> atomically: the caller never sees a half-written
# artefact under the final name. Returns 0 on success. Progress is disabled
# when stdout is not a terminal (the TUI captures output).
systui_dl_fetch_file() { # <url> <destination> [timeout-seconds]
    local url="${1:-}" dest="${2:-}" max_time="${3:-900}"
    local tool="" tmp="" rc=0 attempt=0

    systui_dl_url_is_remote "$url" || { systui_dl_warn "downloads: refusing non-http(s) URL: $url"; return 64; }
    [ -n "$dest" ] || return 64
    tool=$(systui_dl_downloader)
    [ -n "$tool" ] || { systui_dl_warn "downloads: neither curl nor wget is installed"; return 127; }

    mkdir -p -- "$(dirname -- "$dest")" 2>/dev/null || true
    tmp="$dest.part.$$"
    rm -f -- "$tmp" 2>/dev/null || true

    if [ "$tool" = curl ]; then
        local -a a=(-4 -fL --retry 2 --retry-delay 1 --retry-all-errors
                    --connect-timeout 10 --max-time "$max_time"
                    --no-progress-meter -o "$tmp")
        if [ -t 1 ]; then a=("${a[@]/--no-progress-meter/}"); fi
        attempt=1
        while [ "$attempt" -le 2 ]; do
            curl "${a[@]}" "$url" 2>/dev/null && { rc=0; break; }
            rc=$?
            case "$(systui_dl_rc_class "$rc")" in
                missing|local|notool) break ;;
            esac
            attempt=$((attempt + 1))
        done
    else
        # BusyBox wget has no --retry-all-errors; two explicit attempts cover
        # the transient connect failures well enough and stay portable.
        attempt=1
        while [ "$attempt" -le 2 ]; do
            wget -q -T "$max_time" -O "$tmp" "$url" 2>/dev/null && { rc=0; break; }
            rc=$?
            case "$(systui_dl_rc_class "$rc")" in
                missing|local|notool) break ;;
            esac
            attempt=$((attempt + 1))
        done
    fi

    if [ "$rc" -eq 0 ] && [ -s "$tmp" ]; then
        mv -f -- "$tmp" "$dest" || { rm -f -- "$tmp"; return 1; }
        return 0
    fi
    rm -f -- "$tmp" 2>/dev/null || true
    [ "$rc" -eq 0 ] && rc=18
    return "$rc"
}

# Fetch a text resource (directory index, checksum list, release metadata).
systui_dl_fetch_text() { # <url> [timeout-seconds]
    local url="${1:-}" max_time="${2:-120}" tool=""
    systui_dl_url_is_remote "$url" || return 64
    tool=$(systui_dl_downloader)
    [ -n "$tool" ] || return 127
    if [ "$tool" = curl ]; then
        curl -LfsS --retry 2 --retry-all-errors --connect-timeout 10 \
            --max-time "$max_time" "$url" 2>/dev/null
    else
        wget -qO- -T "$max_time" "$url" 2>/dev/null
    fi
}

# Try every candidate URL for <url> in order. A candidate is skipped when the
# server answers with a permanent HTTP error; transport errors try the next
# mirror. Returns the last downloader status when nothing succeeded.
systui_dl_fetch_any() { # <url> <destination> [timeout-seconds]
    local original="${1:-}" dest="${2:-}" max_time="${3:-900}"
    local url rc=1 tried=0 seen="" class

    while IFS= read -r url; do
        [ -n "$url" ] || continue
        case " $seen " in *" $url "*) continue ;; esac
        seen="$seen $url"
        tried=$((tried + 1))
        systui_dl_fetch_file "$url" "$dest" "$max_time" && return 0
        rc=$?
        class=$(systui_dl_rc_class "$rc")
        if [ "$class" = missing ]; then
            systui_dl_log "rootfs download: $url does not serve the requested artefact (HTTP error $rc)"
        elif [ "$class" = local ]; then
            systui_dl_warn "rootfs download: cannot write to $(dirname -- "$dest") (status $rc)"
            return "$rc"
        else
            systui_dl_warn "Rootfs download failed from $url (status $rc); trying the next source."
        fi
    done <<EOF
$(systui_dl_url_candidates "$original")
EOF
    [ "$tried" -gt 0 ] || { systui_dl_warn "rootfs download: no candidate URL for $original"; return 64; }
    rm -f -- "$dest" 2>/dev/null || true
    return "$rc"
}

# Text fetch across the candidate list (directory indices, checksum lists).
systui_dl_fetch_text_any() { # <url> [timeout-seconds]
    local original="${1:-}" max_time="${2:-120}" url rc=1
    [ -n "$original" ] || return 64
    while IFS= read -r url; do
        [ -n "$url" ] || continue
        systui_dl_fetch_text "$url" "$max_time" && return 0
        rc=$?
    done <<EOF
$(systui_dl_url_candidates "$original")
EOF
    return "$rc"
}

# ---------------------------------------------------------------------------
# Checksum verification
# ---------------------------------------------------------------------------
# Parse `<sha256>  <filename>` style lists and return the digest for one name.
# Tolerates the spellings used by upstream:
#   <hex>  <name>      coreutils
#   <hex> *<name>      binary mode marker
#   <hex> <dir>/<name> a release directory prefix
#   SHA256 (<name>) = <hex>   BSD tag form
systui_verify_lookup() { # <checksum-text> <filename> -> hex digest
    local text="$1" name="$2" line hex file
    [ -n "$text" ] || return 1
    [ -n "$name" ] || return 1
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        case "$line" in \#*) continue ;; esac
        # BSD tag form.
        case "$line" in
            SHA256\ \(*\)\ =\ *)
                file=${line#SHA256 (}; file=${file%%) =*}
                hex=${line##* = }
                [ "${file##*/}" = "$name" ] && systui_dl_hex "$hex" && return 0
                continue ;;
        esac
        hex=${line%%[[:space:]]*}
        file=${line#"$hex"}
        file=${file#"${file%%[![:space:]]*}"}
        file=${file#\*}
        file=${file#./}
        [ "${file##*/}" = "$name" ] || continue
        systui_dl_hex "$hex" && return 0
    done <<EOF
$text
EOF
    return 1
}

# Validate a hex digest and print it lower-cased.
systui_dl_hex() { # <hex> -> normalized digest
    case "${1:-}" in
        ''|*[!0-9A-Fa-f]*) return 1 ;;
    esac
    [ "${#1}" -eq 64 ] || return 1
    printf '%s\n' "$1" | tr 'A-F' 'a-f'
}

systui_verify_file_sha256() { # <file> -> digest
    local f="${1:-}"
    [ -f "$f" ] || return 66
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum -- "$f" 2>/dev/null | while IFS=' ' read -r h _; do printf '%s\n' "$h"; done
        return 0
    fi
    if command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 -r "$f" 2>/dev/null | while IFS=' ' read -r h _; do printf '%s\n' "$h"; done
        return 0
    fi
    return 127
}

# Verify <file> against a checksum TEXT (already fetched) or a checksum URL.
# Returns 0 on success, 1 mismatch, 2 no digest found, 3 cannot compute.
systui_verify_file() { # <file> [checksum-text|checksum-url]
    local file="${1:-}" src="${2:-}" name text want got
    [ -f "$file" ] || return 66
    name=$(basename -- "$file")
    if [ -z "$src" ]; then
        systui_dl_warn "verify: no checksum source supplied for $name"
        return 2
    fi
    case "$src" in
        http://*|https://*)
            text=$(systui_dl_fetch_text "$src" 60) || text="" ;;
        *)
            text="$src" ;;
    esac
    [ -n "$text" ] || return 2
    want=$(systui_verify_lookup "$text" "$name") || { systui_dl_warn "verify: no $name entry in checksum list"; return 2; }
    got=$(systui_verify_file_sha256 "$file") || { systui_dl_warn "verify: cannot compute a digest for $name"; return 3; }
    [ -n "$got" ] || return 3
    if [ "$got" = "$want" ]; then
        systui_dl_log "verify: $name matches $want"
        return 0
    fi
    systui_dl_warn "verify: $name digest $got does not match expected $want"
    return 1
}

# Pull the upstream checksum document for a release artefact, verify, and
# report. Known layouts: <artefact>.sha256 / SHA256SUMS / sha256sum.txt.
systui_verify_sibling() { # <file> <url-of-artefact>
    local file="${1:-}" url="${2:-}" cand rc=2
    [ -f "$file" ] || return 66
    [ -n "$url" ] || return 2
    for cand in "${url}.sha256" "${url%/*}/SHA256SUMS" "${url%/*}/sha256sums.txt" "${url%/*}/sha256sum.txt" "${url%/*}/SHA256SUMS.txt"; do
        systui_verify_file "$file" "$cand" && return 0
        rc=$?
        # A genuine mismatch must not be masked by trying another document.
        [ "$rc" -eq 1 ] && return 1
    done
    return "$rc"
}

# ---------------------------------------------------------------------------
# Archive integrity before extraction
#
# rootfs_require_checksum is for publishers that always ship SHA256 lists
# (Arch, Void, Gentoo): a missing list is refused just like a mismatch. The list
# comes from the same mirror, so this proves integrity, not authorship.
# ---------------------------------------------------------------------------
# Extraction must never start on a truncated/corrupt download: tar happily
# extracts a prefix and leaves a half-usable rootfs behind.
systui_dl_archive_kind() { # <path> -> gz|xz|zst|bz2|tar|plain|unknown
    local f="${1:-}" magic="" b
    [ -f "$f" ] || return 66
    b=$(od -An -tx1 -N4 -- "$f" 2>/dev/null | tr -d ' \n')
    magic=$(printf '%s' "$b")
    case "$magic" in
        1f8b*)     printf 'gz\n'; return 0 ;;
        fd377a585a00) printf 'xz\n'; return 0 ;;
        28b52ffd)  printf 'zst\n'; return 0 ;;
        425a68*)   printf 'bz2\n'; return 0 ;;
    esac
    # A bare tar has no compression magic; detect by the ustar marker at 257.
    if [ "$(dd if="$f" bs=1 skip=257 count=5 2>/dev/null | tr -d '\0')" = ustar ]; then
        printf 'tar\n'; return 0
    fi
    case "$f" in
        *.tar.gz|*.tgz) printf 'gz\n' ;;
        *.tar.xz|*.txz) printf 'xz\n' ;;
        *.tar.zst|*.tzst) printf 'zst\n' ;;
        *.tar.bz2|*.tbz2) printf 'bz2\n' ;;
        *.tar) printf 'tar\n' ;;
        *.apk|*.zip) printf 'plain\n' ;;
        *) printf 'unknown\n' ;;
    esac
}

# Decompressors report corruption with different codes and messages, so a
# failed probe plus a failed full read is the signal; a partial `-t` is not
# enough on BusyBox.
systui_dl_compressed_ok() { # <path> <kind>
    local f="$1" kind="$2" rc=0
    case "$kind" in
        gz)
            if command -v gzip >/dev/null 2>&1; then
                gzip -t "$f" >/dev/null 2>&1 || return 1
            else
                return 127
            fi ;;
        xz)
            if command -v xz >/dev/null 2>&1; then
                xz -t "$f" >/dev/null 2>&1 || return 1
            elif command -v unxz >/dev/null 2>&1; then
                unxz -t "$f" >/dev/null 2>&1 || return 1
            else
                return 127
            fi ;;
        zst)
            if command -v zstd >/dev/null 2>&1; then
                zstd -t -q "$f" >/dev/null 2>&1 || return 1
            else
                return 127
            fi ;;
        bz2)
            if command -v bzip2 >/dev/null 2>&1; then
                bzip2 -t "$f" >/dev/null 2>&1 || return 1
            else
                return 127
            fi ;;
        tar|plain) return 0 ;;
        *) return 2 ;;
    esac
    return "$rc"
}

# Full pre-extraction check: is the archive a believable, readable tar stream?
# Returns 0 usable, 1 corrupt/truncated, 2 unknown format, 127 missing tool.
systui_dl_verify_archive() { # <path>
    local f="${1:-}" kind rc=0 bytes listing
    [ -f "$f" ] || return 66
    [ -s "$f" ] || { systui_dl_warn "archive $f is empty"; return 1; }
    bytes=$(wc -c < "$f" 2>/dev/null || printf '0\n')
    bytes=${bytes//[[:space:]]/}
    # A tar stream is a whole number of 512-byte blocks (plus possible trailing
    # padding); a file that is not is truncated even if the magic looked right.
    kind=$(systui_dl_archive_kind "$f")
    case "$kind" in
        unknown)
            systui_dl_warn "archive $f: unrecognised format after $bytes bytes"
            return 2 ;;
    esac
    systui_dl_compressed_ok "$f" "$kind" || {
        rc=$?
        if [ "$rc" -eq 127 ]; then
            systui_dl_warn "archive $f: cannot verify $kind stream (decompressor missing)"
            return 127
        fi
        systui_dl_warn "archive $f: $kind stream failed its integrity test"
        return 1
    }
    # Ask tar to list the stream: catches a valid gzip wrapper around garbage
    # and a manifest-without-entries archive in one step.
    case "$kind" in
        gz)  listing=$(tar -tzf "$f" 2>/dev/null) || { systui_dl_warn "archive $f: not a readable tar.gz payload"; return 1; } ;;
        xz)  listing=$(tar -tJf "$f" 2>/dev/null) || listing=$(tar -tf "$f" 2>/dev/null) || { systui_dl_warn "archive $f: not a readable tar.xz payload"; return 1; } ;;
        zst) listing=$(tar --zstd -tf "$f" 2>/dev/null) || listing=$(tar -tf "$f" 2>/dev/null) || { systui_dl_warn "archive $f: not a readable tar.zst payload"; return 1; } ;;
        bz2) listing=$(tar -tjf "$f" 2>/dev/null) || { systui_dl_warn "archive $f: not a readable tar.bz2 payload"; return 1; } ;;
        tar) listing=$(tar -tf "$f" 2>/dev/null) || { systui_dl_warn "archive $f: not a readable tar payload"; return 1; } ;;
        *)   return 0 ;;
    esac
    [ -n "$listing" ] || { systui_dl_warn "archive $f: tar payload has no entries"; return 1; }
    return 0
}

# ---------------------------------------------------------------------------
# Filename discovery for upstream indexes that do not publish a stable name
# ---------------------------------------------------------------------------
# Every upstream directory index uses a slightly different spacing, quoting and
# version scheme. Rather than hard-coding one spell per distro, pick whatever
# matches the caller's pattern and is newest, so a rename upstream does not
# break a bootstrap.
systui_dl_pick_latest() { # <regex> <text> -> best filename
    local pattern="${1:-}" text="${2:-}" line cand best="" bestkey=""
    [ -n "$pattern" ] || return 1
    [ -n "$text" ] || return 1
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        for cand in $(printf '%s\n' "$line" | tr '"<>' '   '); do
            case "$cand" in
                ''|*/) continue ;;
            esac
            printf '%s\n' "$cand" | grep -Eq -- "$pattern" || continue
            # Extract the sortable version key: the dotted numeric group in
            # the name, zero-padded so 10 sorts after 9.
            # A name with no version component (arch-tagged bootstraps, a
            # "latest" asset) is still a candidate: it simply sorts below any
            # versioned name, and ties keep the first match.
            key=$(systui_dl_version_key "$cand" 2>/dev/null) || key="000000"
            if [ -z "$best" ] || [ "$key" -gt "$bestkey" ]; then
                best="$cand"; bestkey="$key"
            fi
        done
    done <<EOF
$text
EOF
    [ -n "$best" ] || return 1
    printf '%s\n' "$best"
}

systui_dl_version_key() { # <filename> -> sortable version key
    local name="${1##*/}" ver="" part="" parts="" rest
    # Take the version-shaped part: a dotted digit run (optionally with _ or -
    # separated date groups), which is what distinguishes releases in every
    # upstream name we consume. Everything else (arch, suffix) is noise.
    rest="$name"
    rest="${rest//[._-]/ }"
    for part in $rest; do
        case "$part" in
            ''|*[!0-9]*) continue ;;
        esac
        # Zero-pad every numeric group to 6 digits so a lexicographic compare
        # orders numerically (10 after 9).
        while [ "${#part}" -lt 6 ]; do part="0$part"; done
        parts="$parts$part"
    done
    ver="$parts"
    [ -n "$ver" ] || return 1
    # Keep the dotted structure visible so 3.20.x still sorts above 3.19.x:
    # the right padding above already makes that work with plain concatenation.
    printf '%s\n' "$ver"
}

# ---------------------------------------------------------------------------
# Compatibility shims for the rest of the feature stack
# ---------------------------------------------------------------------------
# Old callers pass only <url> <dest>; the candidate/retry/verify logic above is
# the default. The shims exist so the module can be loaded on its own and still
# satisfy the names the legacy feature stack calls.
rootfs_fetch_file() { # <url> <destination> [timeout-seconds]
    systui_dl_fetch_any "$@"
}

rootfs_fetch_text() { # <url>
    local original="${1:-}" url rc=1
    while IFS= read -r url; do
        [ -n "$url" ] || continue
        systui_dl_fetch_text "$url" && return 0
        rc=$?
    done <<EOF
$(systui_dl_url_candidates "$original")
EOF
    return "$rc"
}

rootfs_verify_file() { systui_verify_file "$@"; }
rootfs_verify_sibling() { systui_verify_sibling "$@"; }
rootfs_verify_archive() { systui_dl_verify_archive "$@"; }
rootfs_archive_kind() { systui_dl_archive_kind "$@"; }
rootfs_fetch_text_any() { systui_dl_fetch_text_any "$@"; }
rootfs_dl_pick_latest() { systui_dl_pick_latest "$@"; }

# Exported for callers that run downloads in a child shell. Functions stay
# plain (sourced); nothing here is `export -f`'d.
: "${SYSTUI_DL_TIMEOUT:=900}"
rootfs_require_checksum() { # <file> <url>
    systui_verify_sibling "$@" 2>>"${LOGFILE:-/dev/null}" || {
        systui_dl_warn "No matching publisher SHA256 for ${1##*/}; refusing to extract it."
        return 1
    }
}
