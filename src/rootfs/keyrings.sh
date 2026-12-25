# shellcheck shell=bash
rootfs_active_apt_sources() {
    local f
    for f in "$1/etc/apt/sources.list" "$1"/etc/apt/sources.list.d/*.list "$1"/etc/apt/sources.list.d/*.sources; do
        [ -r "$f" ] || continue
        case $f in
            *.sources) awk 'BEGIN { RS=""; FS="\n" }
                { on=1; binary=0; uri=0; suite=0
                  for(i=1;i<=NF;i++) {
                    line=tolower($i)
                    if(line ~ /^enabled:[[:space:]]*no/) on=0
                    if(line ~ /^types:.*[[:space:]]deb([[:space:]]|$)/) binary=1
                    if(line ~ /^uris:[[:space:]]*[^[:space:]]/) uri=1
                    if(line ~ /^suites:[[:space:]]*[^[:space:]]/) suite=1
                  }
                  if(on && binary && uri && suite) found=1
                } END { exit !found }' "$f" && return 0 ;;
            *) grep -Eq '^[[:space:]]*deb[[:space:]]' "$f" && return 0 ;;
        esac
    done
    return 1
}

rootfs_fetch_ubuntu_keyring() {
    local existing=/usr/share/keyrings/ubuntu-archive-keyring.gpg tmp page deb
    [ -r "$existing" ] && { printf '%s\n' "$existing"; return 0; }
    tmp=$(mktemp -d "${SYSTUI_TMP:-${TMPDIR:-/tmp}}/systui-ukr.XXXXXX") || return 1
    if command -v apt-get >/dev/null 2>&1; then
        (cd "$tmp" && apt-get update >/dev/null 2>&1 && apt-get download ubuntu-keyring >/dev/null 2>&1) || true
    fi
    if ! find "$tmp" -name 'ubuntu-keyring_*.deb' -print -quit | grep -q .; then
        page=$(curl --proto '=https' -LfsS --connect-timeout 5 --max-time 20 \
            https://archive.ubuntu.com/ubuntu/pool/main/u/ubuntu-keyring/ 2>/dev/null || true)
        deb=$(printf '%s' "$page" | grep -Eo 'ubuntu-keyring_[0-9A-Za-z.+~-]+_all\.deb' | sort -V | tail -n1)
        [ -n "$deb" ] && curl --proto '=https' -LfsS -o "$tmp/$deb" \
            "https://archive.ubuntu.com/ubuntu/pool/main/u/ubuntu-keyring/$deb" 2>/dev/null || true
    fi
    deb=$(find "$tmp" -name 'ubuntu-keyring_*.deb' -print -quit)
    [ -n "$deb" ] && command -v dpkg-deb >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
    dpkg-deb -x "$deb" "$tmp/extract" >/dev/null 2>&1 || { rm -rf "$tmp"; return 1; }
    [ -r "$tmp/extract/usr/share/keyrings/ubuntu-archive-keyring.gpg" ] || { rm -rf "$tmp"; return 1; }
    mkdir -p /usr/share/keyrings
    cp "$tmp/extract/usr/share/keyrings/ubuntu-archive-keyring.gpg" "$existing" || { rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"
    printf '%s\n' "$existing"
}

rootfs_ensure_keyrings() { # <target> <pm>
    local t="$1" pm="$2"
    case "$pm" in
        apt)
            if ! rootfs_active_apt_sources "$t"; then
                tui_msg "No apt sources configured" "Add a binary repository in sources.list or sources.list.d (*.list or *.sources) before installing packages."
                return 1
            fi
            rootfs_apt_prepare_trust "$t" || { rootfs_apt_release_trust "$t"; return 1; }
            # Pick the right archive-keyring package for the flavor of this
            # rootfs. Falls back to debian-archive-keyring for unknown
            # derivatives since apt/dpkg tooling is shared across the family.
            local osid keyring_pkg
            osid=$(grep -m1 '^ID=' "$t/etc/os-release" 2>/dev/null | cut -d= -f2- | tr -d '"')
            case "$osid" in
                ubuntu) keyring_pkg="ubuntu-keyring" ;;
                kali)   keyring_pkg="kali-archive-keyring" ;;
                devuan) keyring_pkg="devuan-keyring" ;;
                *)      keyring_pkg="debian-archive-keyring" ;;
            esac
            # Already trusted? Nothing to do.
            if rootfs_exec_raw "$t" sh -c "dpkg -s '$keyring_pkg' >/dev/null 2>&1 && dpkg -s gnupg >/dev/null 2>&1"; then
                return 0
            fi
            rootfs_chroot_exec "$t" "Installing $keyring_pkg + gnupg (trust setup)" \
                "apt-get -o APT::Update::Error-Mode=any update && apt-get install -y $keyring_pkg gnupg ca-certificates gpgv" || return 1
            ;;
        pacman)
            # pacman refuses to install anything until its keyring is
            # initialized and populated with the archlinux (or derivative)
            # master keys.
            if [ -z "$(rootfs_exec_raw "$t" sh -c 'ls -A /etc/pacman.d/gnupg 2>/dev/null')" ]; then
                rootfs_chroot_exec "$t" "Initializing pacman keyring" \
                    "pacman-key --init && pacman-key --populate archlinux 2>/dev/null || pacman-key --populate 2>/dev/null; pacman -Syu --noconfirm archlinux-keyring 2>/dev/null || true"
            fi
            ;;
        dnf|yum)
            # dnf/yum normally prompt-import the repo's GPG key on first use;
            # in a non-interactive chroot there's no prompt, so pre-import any
            # keys already shipped in the rootfs and trust the repo metadata.
            rootfs_exec_raw "$t" sh -c 'for k in /etc/pki/rpm-gpg/RPM-GPG-KEY-*; do [ -f "$k" ] && rpm --import "$k" 2>/dev/null; done' >/dev/null 2>&1 || true
            ;;
        zypper)
            rootfs_exec_raw "$t" sh -c 'for k in /etc/pki/rpm-gpg/*; do [ -f "$k" ] && rpm --import "$k" 2>/dev/null; done' >/dev/null 2>&1 || true
            rootfs_chroot_exec "$t" "Refreshing zypper keys" "zypper --gpg-auto-import-keys refresh 2>&1 || true" ;;
        apk)
            # Alpine's apk needs /etc/apk/keys populated; if the rootfs was
            # built without them (e.g. a stripped-down tarball), seed the keys
            # so `apk add` doesn't fail signature verification on every
            # package. We reuse the same robust seed helper the build uses
            # (host keyring first, then the mirror's alpine-keys package, then
            # known individual key URLs) — the old directory-listing scrape of
            # alpinelinux.org/keys no longer works (403 on the listing).
            if [ -z "$(rootfs_exec_raw "$t" sh -c 'ls -A /etc/apk/keys 2>/dev/null')" ]; then
                local _rf_mirror _rf_rel _rf_arch
                _rf_mirror=$(rootfs_state_get "$t" MIRROR 2>/dev/null || true)
                [ -n "$_rf_mirror" ] || _rf_mirror="https://dl-cdn.alpinelinux.org/alpine"
                _rf_rel=$(rootfs_state_get "$t" RELEASE 2>/dev/null || true)
                _rf_arch=$(rootfs_target_arch "$t")
                case "$_rf_arch" in aarch64|arm64) _rf_arch=aarch64;; armhf|armv7*) _rf_arch=armv7;; x86|i386|i686) _rf_arch=x86;; amd64|x86_64) _rf_arch=x86_64;; esac
                rootfs_seed_alpine_keys "$t" "$_rf_mirror" "${_rf_rel:-edge}" "$_rf_arch" >/dev/null 2>&1 || true
                if [ -z "$(rootfs_exec_raw "$t" sh -c 'ls -A /etc/apk/keys 2>/dev/null')" ]; then
                    tui_msg "Missing Alpine keys" "No APK signing keys found in /etc/apk/keys and none\ncould be fetched — package installs inside this rootfs\nmay fail signature verification. Copy keys from the host\n(/etc/apk/keys) into $t/etc/apk/keys if this happens."
                fi
            fi
            ;;
        xbps)
            # Void's xbps-keys are normally baked into the base tarball; warn
            # if they're missing rather than silently failing installs later.
            if [ -z "$(rootfs_exec_raw "$t" sh -c 'ls -A /var/db/xbps/keys 2>/dev/null')" ]; then
                tui_msg "Missing Void keys" "No xbps signing keys found in /var/db/xbps/keys —\npackage installs may fail signature verification."
            fi
            ;;
    esac
}
