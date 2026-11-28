#!/usr/bin/env bash
# Guest rootfs catalogue: index parsing, release resolution and the single
# download path every distribution goes through.
#
# No network: systui_ioskit_http_text is replaced with a fixture reader, so the
# checks are about the logic that turns an index into a URL for this device's
# architecture -- not about a mirror being up.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MODULE="$ROOT/src/features/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz-ios-linuxkit-manager.sh"
T=$(mktemp -d)
trap 'rm -rf -- "$T"' EXIT

checks=0
failures=0
check() {
    local desc="$1"; shift
    checks=$((checks + 1))
    if "$@"; then
        printf 'ok %d - %s\n' "$checks" "$desc"
    else
        printf 'not ok %d - %s\n' "$checks" "$desc"
        failures=$((failures + 1))
    fi
}
equals() { [ "$1" = "$2" ] || { printf '    expected: %s\n    actual  : %s\n' "$2" "$1"; return 1; }; }
contains() { case "$1" in *"$2"*) return 0 ;; *) printf '    missing: %s\n    in: %s\n' "$2" "$1"; return 1 ;; esac; }

export SYSTUI_IOSKIT_CONF="$T/ioskit.conf"
export SYSTUI_TMP="$T/tmp"
mkdir -p "$SYSTUI_TMP"
# shellcheck source=/dev/null
. "$MODULE"

log() { :; }
tui_msg() { :; }
tui_yesno() { return 0; }
tui_input() { return 1; }
tui_text() { :; }
run_cmd() { local _d="$1"; shift; "$@"; }

export IOSKIT_IMAGES_DIR="$T/images"
export IOSKIT_DOWNLOAD_DIR="$T/dl"
mkdir -p "$IOSKIT_IMAGES_DIR" "$IOSKIT_DOWNLOAD_DIR"

###############################################################################
# Fixtures: an Alpine mirror and a Linux Containers tree
###############################################################################
FX="$T/fx"; mkdir -p "$FX"

cat > "$FX/alpine.index" <<'HTML'
<HTML><HEAD><TITLE>Index of /alpine/</TITLE></HEAD><BODY>
<H1>Index of /alpine/</H1><PRE><A HREF="../">../</A>
<A HREF="latest-stable/">latest-stable/</A>
<A HREF="edge/">edge/</A>
<A HREF="v3.21/">v3.21/</A>
<A HREF="v3.22/">v3.22/</A>
<A HREF="v3.24/">v3.24/</A>
<A HREF="v3.4/">v3.4/</A>
</PRE></BODY></HTML>
HTML

cat > "$FX/alpine-v324.index" <<'HTML'
<PRE>
<A HREF="../">../</A>
<A HREF="alpine-minirootfs-3.24.0_rc1-aarch64.tar.gz">alpine-minirootfs-3.24.0_rc1-aarch64.tar.gz</A>
<A HREF="alpine-minirootfs-3.24.3-aarch64.tar.gz">alpine-minirootfs-3.24.3-aarch64.tar.gz</A>
<A HREF="alpine-minirootfs-3.24.4-aarch64.tar.gz">alpine-minirootfs-3.24.4-aarch64.tar.gz</A>
<A HREF="alpine-minirootfs-3.24.4-x86_64.tar.gz">alpine-minirootfs-3.24.4-x86_64.tar.gz</A>
<A HREF="alpine-minirootfs-3.24.4-aarch64.tar.gz.sha256">alpine-minirootfs-3.24.4-aarch64.tar.gz.sha256</A>
<A HREF="sha256sums.txt?C=N;O=D">sha256sums.txt</A>
</PRE>
HTML

mkdir -p "$FX/alpine_v3.24_releases_aarch64"
printf '%s  alpine-minirootfs-3.24.4-aarch64.tar.gz\n' \
    '4b14c18f7e90a063b61462ea1462a5732c154bf6adad594974fe6487cd98a8de' \
    > "$FX/alpine_v3.24_releases_aarch64/alpine-minirootfs-3.24.4-aarch64.tar.gz.sha256"

mkdir -p "$FX/lxc"
cat > "$FX/lxc.index" <<'HTML'
<PRE>
<A HREF="../">../</A>
<A HREF="almalinux/">almalinux/</A>
<A HREF="debian/">debian/</A>
<A HREF="ubuntu/">ubuntu/</A>
</PRE>
HTML

cat > "$FX/lxc-debian.index" <<'HTML'
<PRE><A HREF="../">../</A>
<A HREF="bookworm/">bookworm/</A>
<A HREF="trixie/">trixie/</A>
</PRE>
HTML

cat > "$FX/lxc-debian-bookworm-arm64.index" <<'HTML'
<PRE><A HREF="../">../</A>
<A HREF="default/">default/</A>
<A HREF="cloud/">cloud/</A>
</PRE>
HTML

cat > "$FX/lxc-debian-bookworm-arm64-default.index" <<'HTML'
<PRE><A HREF="../">../</A>
<A HREF="20260101_00%3A00/">20260101_00%3A00/</A>
<A HREF="20260202_05%3A24/">20260202_05%3A24/</A>
</PRE>
HTML

cat > "$FX/sha256sums.debian" <<'SUMS'
63009f7550f4a2a978b37e5160a37c524847fd46041ecf251d1f56f835df344e  rootfs.tar.xz
2571ddd4ae8e464dc1448e6c29de4481603d80dc4772d699e62c81ba2898354e  rootfs.squashfs
SUMS

# Index reader: a URL maps to a fixture file, anything else is a failure.
systui_ioskit_http_text() {
    local u=$1
    case "$u" in
        https://dl-cdn.alpinelinux.org/alpine/) printf '%s\n' "$(cat "$FX/alpine.index")" ;;
        https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/)
            cat "$FX/alpine-v324.index" ;;
        *.tar.gz.sha256) cat "$FX/alpine_v3.24_releases_aarch64/alpine-minirootfs-3.24.4-aarch64.tar.gz.sha256" ;;
        https://images.linuxcontainers.org/images/) cat "$FX/lxc.index" ;;
        https://images.linuxcontainers.org/images/debian/) cat "$FX/lxc-debian.index" ;;
        https://images.linuxcontainers.org/images/debian/bookworm/arm64/) cat "$FX/lxc-debian-bookworm-arm64.index" ;;
        https://images.linuxcontainers.org/images/debian/bookworm/arm64/default/) cat "$FX/lxc-debian-bookworm-arm64-default.index" ;;
        */20260202_05%3A24/SHA256SUMS) cat "$FX/sha256sums.debian" ;;
        *) return 1 ;;
    esac
}

###############################################################################
# Index parsing
###############################################################################
names=$(systui_ioskit_index_names "https://dl-cdn.alpinelinux.org/alpine/" '^v[0-9][0-9]*[.][0-9][0-9]*$' | tr '\n' ' ')
check "release directories are read from the index" contains "$names" "v3.24 "
no_dotdot_links() {
    systui_ioskit_index_names "https://dl-cdn.alpinelinux.org/alpine/" '.*' |
        grep -qE '^([.][.]|\?)' && return 1
    return 0
}
check "index parsing drops ../ and query links" no_dotdot_links

check "newest Alpine release is version-sorted" equals \
    "$(systui_ioskit_alpine_releases | tail -n1)" "v3.24"

check "newest minirootfs ignores release candidates and other arches" equals \
    "$(systui_ioskit_index_newest "https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/" \
        '^alpine-minirootfs-[0-9][0-9]*[.][0-9][0-9]*[.][0-9][0-9]*-aarch64[.]tar[.]gz$')" \
    "alpine-minirootfs-3.24.4-aarch64.tar.gz"

###############################################################################
# Sequence specs
###############################################################################
spec=$(systui_ioskit_alpine_spec v3.24)
check "alpine spec points at the aarch64 minirootfs" equals "${spec%% *}" \
    "https://dl-cdn.alpinelinux.org/alpine/v3.24/releases/aarch64/alpine-minirootfs-3.24.4-aarch64.tar.gz"
check "alpine spec takes the checksum from the .sha256 sidecar" equals \
    "$(printf '%s' "$spec" | awk '{ print $2 }')" \
    "4b14c18f7e90a063b61462ea1462a5732c154bf6adad594974fe6487cd98a8de"
check "alpine spec names the image without the archive suffix" equals \
    "$(printf '%s' "$spec" | awk '{ print $3 }')" "alpine-minirootfs-3.24.4"

spec=$(systui_ioskit_alpine_spec newest)
check "alpine newest resolves the branch from the mirror index" \
    contains "${spec%% *}" "/alpine/v3.24/releases/aarch64/alpine-minirootfs-3.24.4-aarch64.tar.gz"
unreadable_index_resolves_nothing() { ! systui_ioskit_alpine_spec v9.99 >/dev/null 2>&1; }
check "an unreadable index resolves to nothing" unreadable_index_resolves_nothing

lxc=$(systui_ioskit_lxc_spec debian bookworm default)
check "lxc spec uses the newest dated build" equals \
    "${lxc%% *}" "https://images.linuxcontainers.org/images/debian/bookworm/arm64/default/20260202_05%3A24/rootfs.tar.xz"
check "lxc spec reads the rootfs checksum from SHA256SUMS" equals \
    "$(printf '%s' "$lxc" | awk '{ print $2 }')" \
    "63009f7550f4a2a978b37e5160a37c524847fd46041ecf251d1f56f835df344e"
check "lxc spec derives the image name from distro and release" equals \
    "$(printf '%s' "$lxc" | awk '{ print $3 }')" "debian-bookworm"
check "lxc releases come from the distro index" equals \
    "$(systui_ioskit_lxc_releases debian | tr '\n' ' ')" "bookworm trixie "

###############################################################################
# Names and catalogue rows
###############################################################################
check "archive names lose their extension" equals \
    "$(systui_ioskit_name_for_url https://example.test/ubuntu-base-24.04.3-base-arm64.tar.gz)" \
    "ubuntu-base-24.04.3-base-arm64"
check "an -aarch64 suffix is dropped" equals \
    "$(systui_ioskit_name_for_url https://example.test/alpine-minirootfs-3.24.4-aarch64.tar.gz)" \
    "alpine-minirootfs-3.24.4"
safe_name_has_no_slash() {
    case "$(systui_ioskit_name_for_url "https://x.test/a/b c/d e.tar.xz")" in */*) return 1 ;; esac
    return 0
}
check "a name never contains a path separator" safe_name_has_no_slash

for entry in alpine debian ubuntu archarm void gentoo opensuse; do
    row_complete() { [ -n "$(systui_ioskit_distro_field "$1" 2)" ] && [ -n "$(systui_ioskit_distro_field "$1" 3)" ]; }
    check "catalogue row $entry resolves" row_complete "$entry"
done
unknown_id_rejected() { ! systui_ioskit_distro_field nosuchdistro 2 >/dev/null 2>&1; }
check "an unknown catalogue id is rejected" unknown_id_rejected
check "lxc rows name their distro directory" equals \
    "$(systui_ioskit_distro_field debian 4)" "debian"
check "index rows carry a filename pattern" \
    contains "$(systui_ioskit_distro_field gentoo 5)" "stage3-arm64"

###############################################################################
# The single download path
###############################################################################
systui_ioskit_have() { case "$1" in curl|tar|file) return 0 ;; *) return 1 ;; esac; }
downloaded=""
systui_ioskit_download_verified() { downloaded="$1|$2|$3"; return 0; }
imported=""
systui_ioskit_import_tarball() { imported="$1|$2"; return 0; }
arch_verdict=aarch64
systui_ioskit_archive_arch() { printf '%s\n' "$arch_verdict"; }
SHA=1111111111111111111111111111111111111111111111111111111111111111

systui_ioskit_fetch_and_import "https://example.test/a/rootfs-arm.tar.xz" "debian-bookworm" "$SHA" 0
check "the requested checksum reaches the downloader" \
    contains "$downloaded" "https://example.test/a/rootfs-arm.tar.xz|$SHA|"
check "an aarch64 archive is imported under the requested name" equals "$imported" \
    "$IOSKIT_DOWNLOAD_DIR/rootfs-arm.tar.xz|debian-bookworm"

imported=""; arch_verdict=x86_64; downloaded=""
tui_yesno() { return 1; }
systui_ioskit_fetch_and_import "https://example.test/a/rootfs-x86.tar.xz" "wrong-arch" "$SHA" 0 >/dev/null
check "an archive for another architecture is not imported" equals "$imported" ""

tui_yesno() { return 0; }
imported=""; arch_verdict=unknown
systui_ioskit_fetch_and_import "https://example.test/a/rootfs-unknown.tar.xz" "unknown-arch" "$SHA" 0 >/dev/null
check "an undetermined archive is imported only after confirmation" equals "$imported" \
    "$IOSKIT_DOWNLOAD_DIR/rootfs-unknown.tar.xz|unknown-arch"

# The pinned Alpine URL is probed, not assumed: when the mirror no longer serves
# it, the newest release is downloaded instead of dead-ending.
url_ok=1
systui_ioskit_url_ok() { return "$url_ok"; }
systui_ioskit_rootfs_pin() {
    printf '%s %s %s\n' "https://dl-cdn.alpinelinux.org/alpine/v3.99/releases/aarch64/alpine-minirootfs-3.99.9-aarch64.tar.gz" \
        "0000000000000000000000000000000000000000000000000000000000000000" \
        "alpine-minirootfs-3.99.9-aarch64.tar.gz"
}
imported=""; downloaded=""; arch_verdict=aarch64
systui_ioskit_download_pinned >/dev/null
check "a missing pinned archive falls back to a served release" \
    contains "$downloaded" "alpine-minirootfs-3.24.4-aarch64.tar.gz"

FXAIL=1
systui_ioskit_http_text() { return 1; }
downloaded=""
systui_ioskit_download_pinned >/dev/null
check "an unresolvable fallback downloads nothing and says why" equals "$downloaded" ""
FXAIL=0

###############################################################################
# Menus render offline
###############################################################################
SYSTUI_IOSKIT_NO_NET=1
export SYSTUI_IOSKIT_NO_NET
MENU=""
tui_capture_menu() { local dest=$1; shift; printf '%s\n' "$@" > "$T/menu.tags"; printf -v "$dest" '%s' back; }
systui_ioskit_alpine_menu
check "the Alpine menu renders without a mirror probe" \
    contains "$(cat "$T/menu.tags")" "pinned"
systui_ioskit_image_add_menu
check "the add-image menu offers Alpine, any distro, local and URL" \
    contains "$(cat "$T/menu.tags")" "distro"
systui_ioskit_images_menu
check "the images menu still renders" contains "$(cat "$T/menu.tags")" "add"

printf '%s checks, %s failures\n' "$checks" "$failures"
[ "$failures" -eq 0 ]
