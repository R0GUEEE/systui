#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

base="$ROOT/src/features/074-sysconfig-systemd-manager.sh"
route="$ROOT/src/features/076-sysconfig-init-routing.sh"
final="$ROOT/src/features/079-sysconfig-root-systemd-online.sh"

bash -n "$base"
bash -n "$route"
bash -n "$final"

! grep -q '^menu_systemd_manager()' "$base"
grep -q '^menu_systemd_manager()' "$final"
for tag in enable disable mask unmask preset; do
    grep -q "$tag \"" "$final" || { echo "missing $tag entry in final manager" >&2; exit 1; }
done
grep -q 'daemonreload \"Daemon reload\"' "$final"
grep -q 'analyze \"Boot analysis\"' "$final"


grep -q 'Systemd Manager — root system' "$final"
grep -q 'SYSTEMD_OFFLINE=1 systemctl' "$final"
grep -q 'Bring manager online / recheck' "$final"

printf 'ok - systemd manager is routed by phase 72 and finalized by phase 75\n'
