#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
F="$ROOT/src/features/073-sysconfig-init-service-manager.sh"

grep -Fq 'initmgr "Init & services manager"' "$ROOT/src/features/108-tmux-shells-menu-integration.sh"
grep -Fq 'config "Configure service"' "$F"
grep -Fq 'menu_service_config' "$F"
grep -Fq 'menu_services_manage' "$F"
# The effective init manager is the later definition in the full-configuration layer.
grep -Fq 'menu_init_manager() {' "$ROOT/src/features/113-services-init-full-configuration.sh"
grep -Fq 'systemctl daemon-reload' "$F"
grep -Fq '/etc/conf.d/$s' "$F"
grep -Fq '/etc/sv/$s/run' "$F"
grep -Fq '/etc/init.d/$s' "$F"

grep -Fq 'sysconfig_systemd_mask_offline' "$F"
grep -Fq 'ln -sfn /dev/null "$path"' "$F"
grep -Fq 'target=$(readlink "$path"' "$F"
grep -Fq 'Refusing to remove non-mask symlink' "$F"
grep -Fq 'was ${action}ed offline' "$F"
! grep -Fq 'Masking requires a running systemd manager.' "$F"

bash -n "$F"
printf 'ok - init manager, service config, and offline systemd masking are wired\n'
