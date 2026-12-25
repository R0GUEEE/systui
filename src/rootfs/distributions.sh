# shellcheck shell=bash
# Shared with scripts/build_rootfs.py. Read once, including in strict children.
rootfs_load_registry() {
    local file=$1 key label arches releases images
    declare -gA ROOTFS_ARCHES=() ROOTFS_RELEASES=()
    while IFS='|' read -r key label arches releases images; do
        case $key in ''|'#'*) continue ;; esac
        [[ $key =~ ^[a-z]+$ && -n $label && -n $arches && -n $releases && -n $images ]] || return 1
        ROOTFS_ARCHES[$key]=$arches
        # Consumed by releases.sh.
        # shellcheck disable=SC2034
        ROOTFS_RELEASES[$key]=$releases
    done < "$file"
}
rootfs_load_registry "${BASH_SOURCE[0]%/*}/../../share/rootfs-distributions.tsv" || return 1

rootfs_distro_archs() {
    local a label
    local -a arches
    read -ra arches <<< "${ROOTFS_ARCHES[$1]:-}"
    ((${#arches[@]})) || return 1
    for a in "${arches[@]}"; do
        case $a in
            amd64) label=x86_64 ;; arm64) label=aarch64 ;; armhf) label='ARM hard float' ;;
            riscv64) label='RISC-V 64-bit' ;; i386) label='32-bit x86' ;; *) return 1 ;;
        esac
        printf '%s|%s / %s\n' "$a" "$label" "$a"
    done
}

rootfs_release_compatible() {
    [[ " ${ROOTFS_ARCHES[$1]:-} " == *" $2 "* ]] || return 1
    case "$1:$2:$3" in
        devuan:riscv64:*) [[ $3 == ceres ]] ;;
        alpine:riscv64:*) rootfs_alpine_release_supports_arch "$3" "$2" ;;
        debian:riscv64:bookworm|debian:riscv64:bullseye|debian:i386:trixie|debian:i386:forky|debian:i386:sid) return 1 ;;
        gentoo:*:*) [[ $3 == systemd || $3 == openrc ]] ;;
        *) return 0 ;;
    esac
}
