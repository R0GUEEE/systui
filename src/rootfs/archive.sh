#!/bin/bash
# Verified rootfs archive publication.
#
#   rootfs_publish_archive <target> <gz|xz|zst> <archive>
#
# Pipeline: stage the archive in a private work directory on the same
# filesystem as <archive>, verify the staged file (compression integrity, tar
# listing, excluded runtime paths, required paths, init presence and init
# metadata), then publish it with atomic renames together with a SHA-256
# sidecar "<archive>.sha256". A failed run never leaves a partial file at the
# final name and restores the previously published archive and sidecar.
#
# Return codes: 0 ok; 64 usage; 66 bad target; 2 bad format; 127 missing tool;
# 3 verification failed; 1 other I/O failure.

SYSTUI_ROOTFS_ARCHIVE_EXCLUDES="./proc ./sys ./dev ./run ./tmp ./mnt ./media ./var/run ./var/lock ./var/tmp"
SYSTUI_ROOTFS_ARCHIVE_REQUIRED="etc"
SYSTUI_ROOTFS_ARCHIVE_INIT_CANDIDATES="sbin/init usr/sbin/init bin/init usr/bin/init init lib/systemd/systemd usr/lib/systemd/systemd sbin/openrc-init"

systui_rootfs_archive_sha256() { # <file> -> hex digest
    local h
    if command -v sha256sum >/dev/null; then h=$(sha256sum < "$1") || return 1
    else h=$(shasum -a 256 < "$1") || return 1; fi
    printf '%s\n' "${h%% *}"
}

systui_rootfs_archive_decompress() { # <gz|xz|zst> <file> -> stdout
    case "$1" in
        gz)  gzip -dc -- "$2" ;;
        xz)  xz -dc -- "$2" ;;
        zst) zstd -dc -- "$2" ;;
        *)   return 2 ;;
    esac
}

systui_rootfs_archive_test() { # <gz|xz|zst> <file>
    case "$1" in
        gz)  gzip -t -- "$2" ;;
        xz)  xz -t -- "$2" ;;
        zst) zstd -t -q -- "$2" ;;
        *)   return 2 ;;
    esac
}

systui_rootfs_archive_init_in_tree() { # <target> -> in-tree init path
    local t="$1" c
    for c in $SYSTUI_ROOTFS_ARCHIVE_INIT_CANDIDATES; do
        if [[ $c == */* && -L $t/${c%%/*} ]]; then continue; fi
        if [ -e "$t/$c" ] || [ -L "$t/$c" ]; then
            printf '%s\n' "$c"
            return 0
        fi
    done
    return 1
}

# Verify a staged archive. Reads only the staged file; the target is consulted
# only for the expected init metadata. 0 ok, 3 verification failure.
systui_rootfs_archive_verify() { # <target> <gz|xz|zst> <staged> <listing-file>
    local t="$1" comp="$2" staged="$3" list="$4" init name mode_src mode_arc entry r
    if ! systui_rootfs_archive_test "$comp" "$staged" >/dev/null 2>&1; then
        echo "archive verify: compression integrity check failed ($comp)" >&2
        return 3
    fi
    if ! systui_rootfs_archive_decompress "$comp" "$staged" | tar -tf - > "$list" 2>/dev/null; then
        echo "archive verify: tar cannot list archive" >&2
        return 3
    fi
    if [ ! -s "$list" ]; then
        echo "archive verify: archive is empty" >&2
        return 3
    fi
    # Runtime/mount paths must never be archived.
    while IFS= read -r entry; do
        name="${entry#./}"; name="${name%/}"
        for r in proc sys dev run tmp mnt media var/run var/lock var/tmp; do
            case "$name" in
                "$r"|"$r"/*)
                    echo "archive verify: excluded path present: $entry" >&2
                    return 3 ;;
            esac
        done
    done < "$list"
    # Required paths.
    for r in $SYSTUI_ROOTFS_ARCHIVE_REQUIRED; do
        if ! grep -qx -- "./$r/\?" "$list"; then
            echo "archive verify: required path missing: /$r" >&2
            return 3
        fi
    done
    # Init must exist in the archive and match the tree's type and mode.
    init=$(systui_rootfs_archive_init_in_tree "$t") || {
        echo "archive verify: no init found in target" >&2
        return 3
    }
    if ! grep -qx -- "./$init" "$list"; then
        echo "archive verify: init missing from archive: /$init" >&2
        return 3
    fi
    mode_src=$(ls -ld -- "$t/$init" 2>/dev/null | { read -r m _; printf '%s' "$m"; })
    mode_arc=$(systui_rootfs_archive_decompress "$comp" "$staged" \
        | tar -tvf - "./$init" 2>/dev/null | { read -r m _; printf '%s' "$m"; })
    if [ -z "$mode_arc" ] || [ "$mode_arc" != "$mode_src" ]; then
        echo "archive verify: init metadata mismatch (tree '$mode_src', archive '$mode_arc')" >&2
        return 3
    fi
    return 0
}

rootfs_publish_archive() { # <target> <gz|xz|zst> <archive>
    local target="${1:-}" comp="${2:-}" archive="${3:-}"
    local base dir work staged list digest prev_a="" prev_s="" had_a=0 had_s=0 ex
    local -a excludes=()

    [ -n "$target" ] && [ -n "$archive" ] || return 64
    case "$target" in /*) ;; *) return 64 ;; esac
    [ -d "$target" ] || return 66
    case "$comp" in gz|xz|zst) ;; *) return 2 ;; esac
    case "$archive" in /*) ;; *) return 64 ;; esac
    [[ ! -d $archive && ! -d $archive.sha256 && ! -L $archive && ! -L $archive.sha256 ]] || return 64
    shift 3
    local flag
    for flag in "$@"; do [[ $flag == --exclude=* ]] || return 64; excludes+=("$flag"); done

    # Every tool needed to create AND verify the archive must exist.
    case "$comp" in
        gz)  command -v gzip >/dev/null 2>&1 || return 127 ;;
        xz)  command -v xz >/dev/null 2>&1 || return 127 ;;
        zst) command -v zstd >/dev/null 2>&1 || return 127 ;;
    esac
    command -v tar >/dev/null 2>&1 || return 127

    dir=$(dirname -- "$archive"); base=$(basename -- "$archive")
    mkdir -p -- "$dir" || return 1
    case "$(realpath "$dir")/" in "$(realpath "$target")"/*) return 64 ;; esac
    work=$(mktemp -d "$dir/.${base}.publish.XXXXXX") || return 1

    _systui_archive_abort() { # <rc> <message>
        [ -n "$2" ] && echo "archive: $2" >&2
        rm -rf -- "$work"
        return "$1"
    }

    staged="$work/$base.partial"
    list="$work/listing"
    for ex in $SYSTUI_ROOTFS_ARCHIVE_EXCLUDES; do
        excludes+=("--exclude=$ex")
    done

    excludes+=(--exclude=./.systui-build-state --exclude=./.systui-backend.conf)
    if declare -F rootfs_tar_create >/dev/null 2>&1; then
        rootfs_tar_create "$comp" "$target" "$staged" "${excludes[@]}" >/dev/null 2>&1 \
            || { _systui_archive_abort 1 "archive creation failed"; return $?; }
    else
        systui_rootfs_tar_create "$comp" "$target" "$staged" "${excludes[@]}" >/dev/null 2>&1 \
            || { _systui_archive_abort 1 "archive creation failed"; return $?; }
    fi

    systui_rootfs_archive_verify "$target" "$comp" "$staged" "$list" \
        || { _systui_archive_abort 3 "verification failed; prior archive kept"; return $?; }

    digest=$(systui_rootfs_archive_sha256 "$staged") \
        || { _systui_archive_abort 1 "checksum failed"; return $?; }
    printf '%s  %s\n' "$digest" "$base" > "$work/sidecar" \
        || { _systui_archive_abort 1 "cannot write checksum"; return $?; }

    # Keep hard links to the prior good archive and sidecar for rollback.
    if [ -e "$archive" ]; then
        had_a=1; prev_a="$work/prev.archive"
        ln -- "$archive" "$prev_a" 2>/dev/null || cp -p -- "$archive" "$prev_a" \
            || { _systui_archive_abort 1 "cannot preserve prior archive"; return $?; }
    fi
    if [ -e "$archive.sha256" ]; then
        had_s=1; prev_s="$work/prev.sha256"
        ln -- "$archive.sha256" "$prev_s" 2>/dev/null || cp -p -- "$archive.sha256" "$prev_s" \
            || { _systui_archive_abort 1 "cannot preserve prior checksum"; return $?; }
    fi

    _systui_archive_rollback() {
        if [ "$had_a" = 1 ]; then mv -f -- "$prev_a" "$archive" 2>/dev/null; else rm -f -- "$archive"; fi
        if [ "$had_s" = 1 ]; then mv -f -- "$prev_s" "$archive.sha256" 2>/dev/null; else rm -f -- "$archive.sha256"; fi
    }

    # Publish: atomic renames within $dir. The archive is only ever visible
    # under its final name once it has passed verification.
    mv -f -- "$staged" "$archive" \
        || { _systui_archive_rollback; _systui_archive_abort 1 "cannot publish archive"; return $?; }
    mv -f -- "$work/sidecar" "$archive.sha256" \
        || { _systui_archive_rollback; _systui_archive_abort 1 "cannot publish checksum"; return $?; }

    # Post-publish check: the file at the final name must match the digest.
    if [ "$(systui_rootfs_archive_sha256 "$archive" 2>/dev/null)" != "$digest" ]; then
        _systui_archive_rollback
        _systui_archive_abort 3 "published archive checksum mismatch; prior archive restored"
        return $?
    fi
    rm -rf -- "$work"
    unset -f _systui_archive_abort _systui_archive_rollback
    return 0
}
