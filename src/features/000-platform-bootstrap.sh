# shellcheck shell=bash
# Load authoritative core modules before legacy feature code. Legacy feature
# files may still override behavior during migration, but new code should use
# these stable APIs instead of creating additional wrapper layers.

for _systui_core_module in \
    "$SYSTUI_LIBDIR/src/core/platform.sh" \
    "$SYSTUI_LIBDIR/src/core/loader.sh" \
    "$SYSTUI_LIBDIR/src/core/strict-exec.sh" \
    "$SYSTUI_LIBDIR/src/core/package-map-data.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/metadata.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/api.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/verification.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/downloads.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/repositories.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/keyrings.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/packages.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/init.sh" \
    "$SYSTUI_LIBDIR/src/rootfs/engine.sh"
do
    [ -r "$_systui_core_module" ] || {
        echo "systui: missing core module: $_systui_core_module" >&2
        return 1
    }
    # shellcheck disable=SC1090
    . "$_systui_core_module"
done
unset _systui_core_module

detect_pm() {
    systui_detect_pm
    log "Detected package manager: ${PM:-unknown}"
}

detect_init() {
    systui_detect_init
    log "Detected init: ${INIT:-unknown} (provider=${SYSTUI_INIT_PROVIDER:-unknown}, runtime=${SYSTUI_SERVICE_RUNTIME:-unknown}, env=${SYSTUI_ENVIRONMENT:-unknown})"
}

detect_distro() {
    systui_detect_distro
    log "Detected distro: ${DISTRO_PRETTY_NAME:-unknown} (id=${DISTRO:-unknown}, like=${DISTRO_ID_LIKE:-none}, version=${DISTRO_VERSION:-unknown})"
}

# Startup performs one authoritative detection pass after every feature has
# loaded. Running it here would duplicate package/init/distro probes before
# later compatibility layers have finished overriding detection behavior.
