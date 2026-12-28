#!/usr/bin/env bash
# AI software and tools: catalogue, in-depth configuration, hardware detection,
# install/remove flows, models, services, presets and System Configuration wiring.
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export tmp
export SYSTUI_LIBDIR="$ROOT" SYSTUI_TMP="$tmp" SYSTUI_LOGFILE="$tmp/log"
export SYSTUI_AI_CONF="$tmp/ai-tools.conf" SYSTUI_AI_PROFILE="$tmp/ai-profile.sh"
export SYSTUI_AI_UNIT_DIR="$tmp/units" INIT=systemd
mkdir -p "$tmp/bin" "$tmp/venv/bin" "$tmp/units"
export PATH="$tmp/bin:$PATH"
: > "$SYSTUI_LOGFILE"

log() { :; }
warn() { :; }
tui_msg() { :; }
tui_text() { cat -- "$2" > "$tmp/last-text"; }
tui_yesno() { return "${YESNO_RC:-0}"; }
tui_input() { printf '%s\n' "${INPUT_RC:-$3}"; }
tui_hint_line() { :; }
tui_capture_menu() { local -n _c=$1; _c=$(queue_next "$tmp/menu-queue"); }
tui_menu_no_tags() { queue_next "$tmp/menu-queue"; }
tui_check() { printf '"%s"\n' "${CHECK_RC:-claude-code}"; }
queue_next() {
    local file="$1" line=''
    [ -f "$file" ] || { printf 'back\n'; return 0; }
    IFS= read -r line < "$file" || line='back'
    tail -n +2 "$file" > "$file.next" 2>/dev/null || : > "$file.next"
    mv -f "$file.next" "$file"
    printf '%s\n' "$line"
}
queue_set() { local name="$1"; shift; printf '%s\n' "$@" > "$tmp/$name-queue"; }
run_cmd() { printf '%s\n' "$*" >> "$tmp/runs"; return 0; }
pm_install() { printf 'PM %s\n' "$*" >> "$tmp/runs"; }
pm_remove() { printf 'RM %s\n' "$*" >> "$tmp/runs"; }
svc() { printf 'SVC %s %s\n' "$1" "$2" >> "$tmp/runs"; }
systemctl() { return 0; }
is_pkg_installed() { return 0; }
ollama() { printf 'ollama %s\n' "$*" >> "$tmp/runs"; }
: > "$tmp/runs"

export -f log warn tui_msg tui_text tui_yesno tui_input tui_hint_line \
    tui_capture_menu tui_menu_no_tags tui_check queue_next queue_set \
    run_cmd pm_install pm_remove svc systemctl is_pkg_installed ollama

# shellcheck disable=SC1090
. "$ROOT/src/features/137-ai-tools.sh"

check() { # <name> <condition...>
    local name="$1"; shift
    if "$@"; then printf 'ok - %s\n' "$name"
    else printf 'FAIL - %s\n' "$name" >&2; exit 1; fi
}

check 'catalogue has 12 well-formed AI tools' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    n=0
    while IFS="|" read -r tag title desc _rest; do
        [ -n "$tag" ] || continue
        [ "$(systui_ai_row "$tag" | awk -F"|" "{print NF}")" -eq 12 ] || exit 1
        n=$((n + 1))
    done <<EOF
$SYSTUI_AI_CATALOG
EOF
    [ "$n" -eq 12 ]
' _ "$ROOT"

check 'native AI packages map across all package manager families' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    for fam in apt apk pacman dnf zypper xbps; do
        PM=$fam
        for tag in jupyter pytorch; do
            pkgs=""
            systui_ai_pkgs_of "$tag" pkgs || { echo "$fam/$tag unavailable" >&2; exit 1; }
            [ -n "$pkgs" ] || exit 1
        done
    done
' _ "$ROOT"

check 'in-depth settings persist and reject shell metacharacters or literal keys' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    systui_ai_config_set AI_OLLAMA_CONTEXT 8192
    [ "$(systui_ai_config_get AI_OLLAMA_CONTEXT 4096)" = 8192 ] || exit 1
    grep -Fq "export AI_OLLAMA_CONTEXT='\''8192'\''" "$SYSTUI_AI_PROFILE" || exit 1
    systui_ai_config_set AI_API_KEY_ENV ANTHROPIC_API_KEY
    ! systui_ai_config_set AI_API_KEY_ENV "sk-ant-secret" || exit 1
    ! systui_ai_config_set AI_OLLAMA_HOST "\$(touch /pwned)" || exit 1
    ! systui_ai_config_set BAD_KEY value || exit 1
' _ "$ROOT"

check 'hardware report detects backend and recommends CPU without GPU' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    [ "$(systui_ai_hardware_backend)" = cpu ] || exit 1
    systui_ai_hardware_report "$2/hw"
    grep -Fq "AI HARDWARE & RUNTIME PROFILE" "$2/hw" || exit 1
    grep -Fq "Recommended  : cpu" "$2/hw"
' _ "$ROOT" "$tmp"

check 'install flows use official installer, npm, pip and systemd units' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    : > "$2/runs"
    systui_ai_install_deps() { return 0; }
    systui_ai_ensure_venv() { printf "%s" "$tmp/venv"; }
    systui_ai_install_tool ollama
    grep -Fq "ollama.com/install.sh" "$2/runs" || exit 1
    grep -Fq "SVC enable ollama" "$2/runs" || exit 1
    systui_ai_config_set AI_OPENWEBUI_PORT 3100
    systui_ai_install_tool openwebui
    grep -Fq "pip install --upgrade open-webui" "$2/runs" || exit 1
    grep -Fq "ExecStart=$2/venv/bin/open-webui serve" "$2/units/systui-openwebui.service" || exit 1
    grep -Fq -- "--port 3100" "$2/units/systui-openwebui.service" || exit 1
    systui_ai_install_tool claude-code
    grep -Fq "npm install -g @anthropic-ai/claude-code" "$2/runs" || exit 1
    systui_ai_install_tool aider
    grep -Fq "pip install --upgrade aider-chat" "$2/runs" || exit 1
' _ "$ROOT" "$tmp"

check 'remove flows cover npm and Ollama launcher' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    : > "$2/runs"
    systui_ai_remove_tool claude-code
    grep -Fq "npm uninstall -g @anthropic-ai/claude-code" "$2/runs" || exit 1
    : > "$2/ollama-launcher"
    systui_ai_remove_tool ollama
    [ ! -e /usr/local/bin/ollama ]
' _ "$ROOT" "$tmp"

check 'model menu pulls models and persists the default model' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    : > "$2/runs"
    queue_set menu pull back
    INPUT_RC="llama3.2:3b"
    systui_ai_model_menu
    grep -Fq "ollama pull llama3.2:3b" "$2/runs" || exit 1
    [ "$(systui_ai_config_get AI_DEFAULT_MODEL)" = "llama3.2:3b" ]
' _ "$ROOT" "$tmp"

check 'service menu dispatches svc actions' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    : > "$2/runs"
    queue_set menu ollama start back back
    systui_ai_service_menu
    grep -Fq "SVC start ollama" "$2/runs"
' _ "$ROOT" "$tmp"

check 'local preset configures offline provider and base URL' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    systui_ai_installed() { return 0; }
    systui_ai_preset_apply local
    [ "$(systui_ai_config_get AI_PROFILE)" = local ] || exit 1
    [ "$(systui_ai_config_get AI_DEFAULT_PROVIDER)" = ollama ] || exit 1
    [ "$(systui_ai_config_get AI_API_BASE_URL)" = "http://127.0.0.1:11434" ]
' _ "$ROOT"

check 'AI report combines hardware, tools, services and settings' bash -c '
    . "$1/src/features/137-ai-tools.sh"
    systui_ai_report "$2/report"
    grep -Fq "AI HARDWARE & RUNTIME PROFILE" "$2/report" || exit 1
    grep -Fq "INSTALLED AI TOOLS" "$2/report" || exit 1
    grep -Fq "AI SERVICES" "$2/report" || exit 1
    grep -Fq "AI_OLLAMA_HOST" "$2/report"
' _ "$ROOT" "$tmp"

check 'System Configuration menu exposes AI software and tools' bash -c '
    grep -Fq "ai           \"AI software & tools" "$1/src/features/101-menu-consolidation.sh"
    grep -Fq "ai)           if declare -F menu_ai_tools" "$1/src/features/101-menu-consolidation.sh"
    declare -F menu_ai_tools >/dev/null
    grep -Fxq "137-ai-tools.sh" "$1/src/features/.load-order"
    grep -Fq "137-ai-tools.sh" "$1/.github/workflows/ci.yml"
' _ "$ROOT"

printf 'AI tools: all checks passed\n'
