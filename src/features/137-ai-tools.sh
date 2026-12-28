# shellcheck shell=bash
###############################################################################
# System Configuration — AI software and tools
#
# Manages local inference runtimes (Ollama, llama.cpp, vLLM), web/notebook UIs
# (Open WebUI, JupyterLab), Python AI stacks (PyTorch, Transformers) and terminal
# coding agents (Claude Code, Codex, OpenCode, Aider, Gemini CLI), with in-depth
# configuration, hardware detection, model management and service controls.
#
# Settings persist in /etc/systui/ai-tools.conf and export to login shells via
# /etc/profile.d/systui-ai-tools.sh. Secrets are never stored: AI_API_KEY_ENV
# holds only the *name* of an environment variable supplying a key.
###############################################################################

SYSTUI_AI_CONF="${SYSTUI_AI_CONF:-/etc/systui/ai-tools.conf}"
SYSTUI_AI_PROFILE="${SYSTUI_AI_PROFILE:-/etc/profile.d/systui-ai-tools.sh}"

# tag|title|description|apt|apk|pacman|dnf|zypper|xbps|bin|deps|config-keys
SYSTUI_AI_CATALOG='
ollama|Ollama|Local LLM runtime and model server|*|*|ollama|*|*|*|ollama|curl,git|AI_DEFAULT_PROVIDER AI_DEFAULT_MODEL AI_OLLAMA_HOST AI_OLLAMA_MODELS_DIR AI_OLLAMA_CONTEXT AI_OLLAMA_GPU_LAYERS AI_OLLAMA_KEEP_ALIVE AI_OLLAMA_FLASH_ATTENTION AI_HARDWARE_BACKEND AI_AUTO_START
llamacpp|llama.cpp|GGUF inference and OpenAI-compatible server|llama-cpp|llama.cpp|llama.cpp|llama.cpp|*|llama.cpp|llama-server|cmake,gcc,git,python3|AI_LLAMACPP_HOST AI_LLAMACPP_PORT AI_LLAMACPP_MODEL AI_LLAMACPP_CTX AI_LLAMACPP_THREADS AI_LLAMACPP_NGPU AI_AUTO_START
vllm|vLLM|High-throughput GPU LLM serving|*|*|*|*|*|*|vllm|python3,pip,clang|AI_HARDWARE_BACKEND AI_VLLM_PORT AI_DEFAULT_MODEL
openwebui|Open WebUI|Self-hosted web UI for local LLMs|*|*|*|*|*|*|open-webui|python3,pip,venv|AI_OPENWEBUI_HOST AI_OPENWEBUI_PORT AI_OPENWEBUI_DATA_DIR AI_OPENWEBUI_MODEL AI_AUTO_START
jupyter|JupyterLab|Notebook workspace for ML and AI|jupyter-lab jupyter-notebook|jupyterlab|jupyterlab|jupyterlab|jupyterlab|jupyterlab|jupyter-lab|python3,pip,venv|AI_JUPYTER_PORT AI_JUPYTER_ROOT AI_PYTHON_VENV
pytorch|PyTorch|Python tensor and deep learning framework|python3-torch|py3-torch|pytorch|pytorch|python3-torch|python3-torch|python3|python3,pip,venv|AI_PYTHON_VENV AI_HARDWARE_BACKEND
transformers|Hugging Face Transformers|Model hub and inference pipelines|*|*|*|*|*|*|python3|python3,pip,venv|AI_PYTHON_VENV AI_HF_CACHE_DIR
claude-code|Claude Code|Anthropic terminal coding agent|*|*|*|*|*|*|claude|nodejs,npm|AI_DEFAULT_PROVIDER AI_API_BASE_URL AI_API_KEY_ENV
codex|Codex CLI|OpenAI terminal coding agent|*|*|*|*|*|*|codex|nodejs,npm|AI_DEFAULT_PROVIDER AI_API_BASE_URL AI_API_KEY_ENV
opencode|OpenCode|Open-source terminal coding agent|*|*|*|*|*|*|opencode|nodejs,npm|AI_API_BASE_URL AI_API_KEY_ENV
aider|Aider|AI pair programming in the terminal|*|*|*|*|*|*|aider|python3,pip,venv|AI_API_BASE_URL AI_API_KEY_ENV
gemini-cli|Gemini CLI|Google Gemini terminal assistant|*|*|*|*|*|*|gemini|nodejs,npm|AI_API_BASE_URL AI_API_KEY_ENV
'

# key|title|default
SYSTUI_AI_KEYS='
AI_PROFILE|Configuration profile (local, hybrid, cloud)|local
AI_DEFAULT_PROVIDER|Default model provider (ollama, openai, anthropic, gemini, custom)|ollama
AI_DEFAULT_MODEL|Default model identifier|
AI_API_BASE_URL|OpenAI-compatible API base URL|
AI_API_KEY_ENV|Name of the env var holding an API key (never the key itself)|
AI_HARDWARE_BACKEND|Inference backend (auto, cpu, cuda, rocm, vulkan)|auto
AI_OLLAMA_HOST|Ollama server URL|http://127.0.0.1:11434
AI_OLLAMA_MODELS_DIR|Ollama model storage directory|
AI_OLLAMA_CONTEXT|Ollama context window|4096
AI_OLLAMA_GPU_LAYERS|Ollama GPU layers (-1 = all)|-1
AI_OLLAMA_KEEP_ALIVE|Ollama model keep-alive duration|5m
AI_OLLAMA_FLASH_ATTENTION|Enable Ollama flash attention (0 or 1)|1
AI_LLAMACPP_HOST|llama.cpp server bind address|127.0.0.1
AI_LLAMACPP_PORT|llama.cpp server port|8080
AI_LLAMACPP_MODEL|GGUF model path|
AI_LLAMACPP_CTX|llama.cpp context size|4096
AI_LLAMACPP_THREADS|llama.cpp CPU threads|
AI_LLAMACPP_NGPU|llama.cpp GPU layers|0
AI_OPENWEBUI_HOST|Open WebUI bind host|127.0.0.1
AI_OPENWEBUI_PORT|Open WebUI port|3000
AI_OPENWEBUI_DATA_DIR|Open WebUI data directory|
AI_OPENWEBUI_MODEL|Open WebUI default model|
AI_JUPYTER_PORT|JupyterLab port|8888
AI_JUPYTER_ROOT|JupyterLab notebook root|
AI_PYTHON_VENV|Python virtualenv path for AI packages|
AI_HF_CACHE_DIR|Hugging Face model cache directory|
AI_VLLM_PORT|vLLM server port|8000
AI_CACHE_DIR|Systui AI cache directory|/var/cache/systui-ai
AI_AUTO_START|Enable local AI services at boot (0 or 1)|0
AI_LOG_LEVEL|AI tool log level (info, debug, warn)|info
'

declare -gA SYSTUI_AI_ROWS=()
systui_ai_index() {
    local line tag
    while IFS= read -r line; do
        tag=${line%%|*}
        [ -n "$tag" ] || continue
        SYSTUI_AI_ROWS["$tag"]=$line
    done <<EOF
$SYSTUI_AI_CATALOG
EOF
}
systui_ai_index

systui_ai_row() { # <tag> -> prints row
    local row=${SYSTUI_AI_ROWS[$1]:-}
    [ -n "$row" ] || return 1
    printf '%s\n' "$row"
}

systui_ai_field() { # <tag> <1-based-column> <outvar>
    local -n _out="$3"
    local row fields=() IFS='|'
    row=${SYSTUI_AI_ROWS[$1]:-} || return 1
    read -ra fields <<< "$row"
    _out=${fields[$(( $2 - 1 ))]:-}
}

systui_ai_family() {
    case "${PM:-}" in
        apk) printf 'apk' ;; pacman) printf 'pacman' ;;
        dnf|yum) printf 'dnf' ;; zypper) printf 'zypper' ;;
        xbps) printf 'xbps' ;; *) printf 'apt' ;;
    esac
}

systui_ai_pkgs_of() { # <tag> <outvar>
    local -n _out="$2"
    local row col
    row=${SYSTUI_AI_ROWS[$1]:-} || return 1
    case "$(systui_ai_family)" in
        apt) col=4 ;; apk) col=5 ;; pacman) col=6 ;;
        dnf) col=7 ;; zypper) col=8 ;; xbps) col=9 ;;
    esac
    local -a f=(); local IFS='|'
    read -ra f <<< "$row"
    _out=${f[col - 1]:-* }
    [ "$_out" != '*' ] && [ -n "${_out// }" ]
}

systui_ai_bin_of() { # <tag> <outvar>
    local -n _out="$2"
    local result=''
    systui_ai_field "$1" 10 result || return 1
    _out="$result"
    [ -n "$_out" ]
}

systui_ai_installed() {
    local bin=''
    systui_ai_bin_of "$1" bin || return 1
    command -v "$bin" >/dev/null 2>&1
}

systui_ai_status() { systui_ai_installed "$1" && printf '[installed]' || printf '[missing]'; }

# --- configuration -----------------------------------------------------------

declare -gA SYSTUI_AI_CFG=()
systui_ai_config_load() {
    local line key value
    SYSTUI_AI_CFG=()
    [ -r "$SYSTUI_AI_CONF" ] || return 0
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|'#'*|*=*) ;; *) continue ;; esac
        key=${line%%=*}; value=${line#*=}
        value=${value#\"}; value=${value%\"}
        SYSTUI_AI_CFG["$key"]=$value
    done < "$SYSTUI_AI_CONF"
}
systui_ai_config_load

systui_ai_config_get() { printf '%s\n' "${SYSTUI_AI_CFG[$1]:-$2}"; }

systui_ai_config_set() { # <key> <value>
    local key="$1" value="$2" line found=0 tmp profile_tmp k title def
    case "$key" in *[!A-Za-z0-9_]*|'') return 2 ;; esac
    while IFS='|' read -r k title def; do
        [ "$k" = "$key" ] && found=1
    done <<EOF
$SYSTUI_AI_KEYS
EOF
    [ "$found" -eq 1 ] || return 2
    case "$value" in
        *'$'*|*'`'*|*'\'*|*'"'*|*"'"*|*';'*|*'|'*|*'&'*|*'<'*|*'>'*|*'('*|*')'*|*$'\n'*|*$'\r'*) return 2 ;;
    esac
    # Never store a literal API key even by accident.
    if [ "$key" = AI_API_KEY_ENV ] && [ -n "$value" ] && \
       ! [[ "$value" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
        return 2
    fi
    mkdir -p "${SYSTUI_AI_CONF%/*}" "${SYSTUI_AI_PROFILE%/*}" || return 1
    tmp="$SYSTUI_AI_CONF.tmp.$$"
    {
        if [ -r "$SYSTUI_AI_CONF" ]; then
            while IFS= read -r line || [ -n "$line" ]; do
                case "$line" in "$key="*) continue ;; esac
                printf '%s\n' "$line"
            done < "$SYSTUI_AI_CONF"
        fi
        printf '%s=%s\n' "$key" "$value"
    } > "$tmp" || return 1
    mv -fT -- "$tmp" "$SYSTUI_AI_CONF" || { rm -f -- "$tmp"; return 1; }
    SYSTUI_AI_CFG["$key"]=$value
    profile_tmp="$SYSTUI_AI_PROFILE.tmp.$$"
    {
        printf '# Generated by systui — AI software and tools\n'
        while IFS='|' read -r k title def; do
            [ -n "$k" ] || continue
            [ -n "${SYSTUI_AI_CFG[$k]:-}" ] || continue
            printf "export %s='%s'\n" "$k" "${SYSTUI_AI_CFG[$k]}"
        done <<EOF
$SYSTUI_AI_KEYS
EOF
    } > "$profile_tmp" || return 1
    if chmod 0644 "$profile_tmp" && mv -fT -- "$profile_tmp" "$SYSTUI_AI_PROFILE"; then return 0; fi
    rm -f -- "$profile_tmp"
    return 1
}

systui_ai_venv_path() {
    local venv
    venv=$(systui_ai_config_get AI_PYTHON_VENV '')
    printf '%s\n' "${venv:-/opt/systui-ai/venv}"
}

systui_ai_ensure_venv() {
    local venv
    venv=$(systui_ai_venv_path)
    command -v python3 >/dev/null 2>&1 || { tui_msg "Missing Python" "python3 is required for Python AI tools."; return 1; }
    [ -x "$venv/bin/python" ] || [ -x "$venv/bin/pip" ] || \
        run_cmd "Create AI Python virtualenv" python3 -m venv "$venv" || return 1
    printf '%s\n' "$venv"
}

# --- hardware detection ------------------------------------------------------

systui_ai_hardware_backend() {
    local configured
    configured=$(systui_ai_config_get AI_HARDWARE_BACKEND auto)
    case "$configured" in cpu|cuda|rocm|vulkan) printf '%s\n' "$configured"; return 0 ;; esac
    if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
        printf 'cuda\n'
    elif command -v rocminfo >/dev/null 2>&1; then
        printf 'rocm\n'
    elif command -v vulkaninfo >/dev/null 2>&1 && [ -d /dev/dri ]; then
        printf 'vulkan\n'
    else
        printf 'cpu\n'
    fi
}

systui_ai_hardware_report() { # <output-file>
    local mem_total mem_avail cores backend venv
    cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo unknown)
    mem_total=$(awk '/MemTotal:/{printf "%d MiB", $2/1024}' /proc/meminfo 2>/dev/null || echo unknown)
    mem_avail=$(awk '/MemAvailable:/{printf "%d MiB", $2/1024}' /proc/meminfo 2>/dev/null || echo unknown)
    backend=$(systui_ai_hardware_backend)
    venv=$(systui_ai_venv_path)
    {
        printf 'AI HARDWARE & RUNTIME PROFILE\n'
        printf 'Generated: %s\n\n' "$(date '+%F %T')"
        printf 'CPU cores    : %s\n' "$cores"
        printf 'Memory       : %s total / %s available\n' "$mem_total" "$mem_avail"
        printf 'DRM devices  : %s\n' "$(ls /dev/dri 2>/dev/null | tr '\n' ' ' || true)"
        printf 'NVIDIA       : %s\n' "$(command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L 2>/dev/null | tr '\n' ';' || echo none)"
        printf 'ROCm         : %s\n' "$(command -v rocminfo >/dev/null 2>&1 && echo available || echo none)"
        printf 'Vulkan       : %s\n' "$(command -v vulkaninfo >/dev/null 2>&1 && echo available || echo none)"
        printf 'Recommended  : %s\n' "$backend"
        printf 'Python venv  : %s\n' "$venv"
        printf 'AI cache dir : %s\n' "$(systui_ai_config_get AI_CACHE_DIR /var/cache/systui-ai)"
    } > "$1"
}

# --- dependency resolution ---------------------------------------------------

systui_ai_requirement_pkgs() { # <requirement> -> native packages
    local req="$1" fam; fam=$(systui_ai_family)
    case "$req:$fam" in
        python3:*) printf 'python3\n' ;;
        pip:apt|pip:dnf|pip:zypper|pip:xbps) printf 'python3-pip python3-venv\n' ;;
        pip:apk) printf 'py3-pip py3-virtualenv\n' ;;
        pip:pacman) printf 'python-pip python-virtualenv\n' ;;
        venv:apt) printf 'python3-venv\n' ;;
        venv:apk) printf 'py3-virtualenv\n' ;;
        venv:pacman) printf 'python-virtualenv\n' ;;
        venv:*) printf 'python3-venv\n' ;;
        nodejs:*) printf 'nodejs\n' ;;
        npm:*) printf 'npm\n' ;;
        curl:*) printf 'curl\n' ;;
        git:*) printf 'git\n' ;;
        cmake:*) printf 'cmake\n' ;;
        gcc:apt|gcc:apk) printf 'build-base\n' ;;
        gcc:pacman) printf 'base-devel\n' ;;
        gcc:*) printf 'gcc\n' ;;
        clang:*) printf 'clang\n' ;;
    esac
}

systui_ai_install_deps() { # <tag> -> install missing native dependencies
    local req deps='' p='' missing=''
    local -a args=()
    systui_ai_field "$1" 11 deps
    deps=${deps//,/ }
    for req in $deps; do
        [ "$req" != '*' ] || continue
        for p in $(systui_ai_requirement_pkgs "$req"); do
            case " $missing " in *" $p "*) ;; *) missing+="${missing:+ }$p" ;; esac
        done
    done
    if [ -n "$missing" ]; then
        read -ra args <<< "$missing"
        pm_install "${args[@]}"
    fi
    return 0
}

# --- managed systemd units ---------------------------------------------------

systui_ai_write_unit() { # <name> <description> <ExecStart> [Environment lines]
    local name="$1" desc="$2" exec_start="$3" extra="${4:-}"
    local file="${SYSTUI_AI_UNIT_DIR:-/etc/systemd/system}/systui-$name.service" tmp
    [ "$INIT" = systemd ] || { tui_msg "Service unit" "systemd is not the active init system."; return 1; }
    mkdir -p "$(dirname "$file")" || return 1
    tmp=$(mktemp "${file}.tmp.XXXXXX") || return 1
    {
        printf '[Unit]\nDescription=%s\nAfter=network.target\n\n[Service]\nType=simple\n' "$desc"
        [ -z "$extra" ] || printf '%s\n' "$extra"
        printf 'ExecStart=%s\nRestart=on-failure\nRestartSec=5\n\n[Install]\nWantedBy=multi-user.target\n' "$exec_start"
    } > "$tmp" || { rm -f -- "$tmp"; return 1; }
    if ! chmod 0644 "$tmp" || ! mv -fT -- "$tmp" "$file"; then
        rm -f -- "$tmp"; return 1
    fi
    systemctl daemon-reload >/dev/null 2>&1 || true
    printf '%s\n' "$file"
}

systui_ai_services_list() {
    printf 'ollama\n'
    printf 'systui-openwebui\n'
    printf 'systui-llamacpp\n'
    printf 'systui-vllm\n'
}

# --- install / remove --------------------------------------------------------

systui_ai_install_tool() { # <tag>
    local tag="$1" native_pkgs='' bin='' venv npm_pkg py_pkg port host model ctx unit
    local -a pkg_arr=()
    case "$tag" in
        ollama)
            systui_ai_install_deps "$tag" || return 1
            run_cmd "Install Ollama" sh -c 'curl -fsSL https://ollama.com/install.sh | sh' || return 1
            command -v ollama >/dev/null 2>&1 || { tui_msg "Ollama" "Installer finished but 'ollama' is not in PATH."; return 1; }
            if [ "$INIT" = systemd ]; then
                svc enable ollama >/dev/null 2>&1 || true
                [ "$(systui_ai_config_get AI_AUTO_START 0)" = 1 ] && svc start ollama >/dev/null 2>&1 || true
            fi ;;
        openwebui)
            systui_ai_install_deps "$tag" || return 1
            venv=$(systui_ai_ensure_venv) || return 1
            run_cmd "Install Open WebUI" "$venv/bin/pip" install --upgrade open-webui || return 1
            host=$(systui_ai_config_get AI_OPENWEBUI_HOST 127.0.0.1)
            port=$(systui_ai_config_get AI_OPENWEBUI_PORT 3000)
            model=$(systui_ai_config_get AI_OPENWEBUI_MODEL '')
            unit=$(systui_ai_write_unit openwebui "Systui Open WebUI" \
                "$venv/bin/open-webui serve --host $host --port $port" \
                "Environment=DATA_DIR=$(systui_ai_config_get AI_OPENWEBUI_DATA_DIR /var/lib/systui-openwebui)${model:+ Environment=DEFAULT_MODEL=$model}") || return 1
            tui_msg "Open WebUI" "Installed into $venv with unit $unit.\nEnable it from AI Tools › Services." ;;
        llamacpp)
            systui_ai_install_deps "$tag" || return 1
            systui_ai_pkgs_of "$tag" native_pkgs || {
                tui_msg "llama.cpp" "No native package for ${PM:-this package manager}. Build from https://github.com/ggml-org/llama.cpp and set AI_LLAMACPP_MODEL."
                return 1
            }
            read -ra pkg_arr <<< "$native_pkgs"
            pm_install "${pkg_arr[@]}" || return 1 ;;
        vllm)
            systui_ai_install_deps "$tag" || return 1
            venv=$(systui_ai_ensure_venv) || return 1
            [ "$(systui_ai_hardware_backend)" = cpu ] && \
                tui_msg "vLLM backend" "No CUDA/ROCm GPU detected; vLLM is intended for GPU serving."
            run_cmd "Install vLLM" "$venv/bin/pip" install --upgrade vllm || return 1 ;;
        claude-code)   npm_pkg=@anthropic-ai/claude-code ;;
        codex)         npm_pkg=@openai/codex ;;
        opencode)      npm_pkg=opencode-ai ;;
        gemini-cli)    npm_pkg=@google/gemini-cli ;;
        aider)         py_pkg=aider-chat ;;
        transformers)  py_pkg=transformers ;;
        jupyter)
            systui_ai_install_deps "$tag" || return 1
            systui_ai_pkgs_of "$tag" native_pkgs && {
                read -ra pkg_arr <<< "$native_pkgs"
                pm_install "${pkg_arr[@]}" || return 1
            } || {
                venv=$(systui_ai_ensure_venv) || return 1
                run_cmd "Install JupyterLab" "$venv/bin/pip" install --upgrade jupyterlab || return 1
            } ;;
        pytorch)
            systui_ai_install_deps "$tag" || return 1
            systui_ai_pkgs_of "$tag" native_pkgs && {
                read -ra pkg_arr <<< "$native_pkgs"
                pm_install "${pkg_arr[@]}" || return 1
            } || {
                venv=$(systui_ai_ensure_venv) || return 1
                run_cmd "Install PyTorch" "$venv/bin/pip" install --upgrade torch || return 1
            } ;;
        *) return 1 ;;
    esac
    if [ -n "${npm_pkg:-}" ]; then
        systui_ai_install_deps "$tag" || return 1
        run_cmd "Install $tag" npm install -g "$npm_pkg" || return 1
    fi
    if [ -n "${py_pkg:-}" ]; then
        systui_ai_install_deps "$tag" || return 1
        venv=$(systui_ai_ensure_venv) || return 1
        run_cmd "Install $tag" "$venv/bin/pip" install --upgrade "$py_pkg" || return 1
    fi
    return 0
}

systui_ai_remove_tool() { # <tag>
    local tag="$1" native_pkgs='' venv npm_pkg py_pkg
    local -a pkg_arr=()
    case "$tag" in
        ollama)
            rm -f -- /usr/local/bin/ollama /etc/systemd/system/ollama.service.d/systui-ai.conf 2>/dev/null || true
            systemctl daemon-reload >/dev/null 2>&1 || true
            tui_msg "Ollama" "Removed the Ollama launcher. Model data in OLLAMA_MODELS was kept." ;;
        openwebui)
            rm -f -- "${SYSTUI_AI_UNIT_DIR:-/etc/systemd/system}/systui-openwebui.service" 2>/dev/null || true
            systemctl daemon-reload >/dev/null 2>&1 || true
            venv=$(systui_ai_venv_path)
            [ -x "$venv/bin/pip" ] && run_cmd "Uninstall Open WebUI" "$venv/bin/pip" uninstall -y open-webui || true
            tui_msg "Open WebUI" "Removed the service unit and Python package. Data directory was kept." ;;
        vllm|transformers|aider)
            case "$tag" in vllm) py_pkg=vllm ;; transformers) py_pkg=transformers ;; aider) py_pkg=aider-chat ;; esac
            venv=$(systui_ai_venv_path)
            [ -x "$venv/bin/pip" ] && run_cmd "Uninstall $tag" "$venv/bin/pip" uninstall -y "$py_pkg" || true ;;
        claude-code)   npm_pkg=@anthropic-ai/claude-code ;;
        codex)         npm_pkg=@openai/codex ;;
        opencode)      npm_pkg=opencode-ai ;;
        gemini-cli)    npm_pkg=@google/gemini-cli ;;
        *)
            systui_ai_pkgs_of "$tag" native_pkgs && {
                read -ra pkg_arr <<< "$native_pkgs"
                pm_remove "${pkg_arr[@]}"
            } || tui_msg "Uninstall AI tool" "No native package mapping for '$tag' under ${PM:-unknown}." ;;
    esac
    if [ -n "${npm_pkg:-}" ]; then
        run_cmd "Uninstall $tag" npm uninstall -g "$npm_pkg"
    fi
    return 0
}

# --- model management --------------------------------------------------------

systui_ai_model_menu() {
    local c model path ctx threads ngpu port host
    while true; do
        c=$(tui_menu_no_tags "AI Models" "Local model management:" \
            list     "List installed Ollama models" \
            pull     "Pull an Ollama model by name" \
            show     "Inspect an Ollama model" \
            remove   "Remove an Ollama model" \
            serve    "Start Ollama model server" \
            llamacpp "Run llama.cpp server with configured GGUF model" \
            back     "Back") || return 0
        case "$c" in
            list)
                if command -v ollama >/dev/null 2>&1; then run_cmd "List Ollama models" ollama list
                else tui_msg "AI Models" "Ollama is not installed."; fi ;;
            pull|show|remove)
                model=$(tui_input "Ollama model" "Model name (e.g. llama3.2:3b):" \
                    "$(systui_ai_config_get AI_DEFAULT_MODEL '')") || continue
                [ -n "$model" ] || continue
                [ "$c" = pull ] && systui_ai_config_set AI_DEFAULT_MODEL "$model"
                run_cmd "Ollama $c" ollama "$c" "$model" ;;
            serve)
                if command -v ollama >/dev/null 2>&1; then
                    run_cmd "Ollama serve" ollama serve
                else tui_msg "AI Models" "Ollama is not installed."; fi ;;
            llamacpp)
                if ! command -v llama-server >/dev/null 2>&1; then
                    tui_msg "llama.cpp" "llama-server is not installed."
                    continue
                fi
                path=$(systui_ai_config_get AI_LLAMACPP_MODEL '')
                path=$(tui_input "llama.cpp server" "Path to GGUF model:" "$path") || continue
                [ -n "$path" ] && [ -f "$path" ] || { tui_msg "llama.cpp" "Model file not found: $path"; continue; }
                systui_ai_config_set AI_LLAMACPP_MODEL "$path"
                host=$(systui_ai_config_get AI_LLAMACPP_HOST 127.0.0.1)
                port=$(systui_ai_config_get AI_LLAMACPP_PORT 8080)
                ctx=$(systui_ai_config_get AI_LLAMACPP_CTX 4096)
                threads=$(systui_ai_config_get AI_LLAMACPP_THREADS '')
                ngpu=$(systui_ai_config_get AI_LLAMACPP_NGPU 0)
                run_cmd "llama.cpp server" llama-server --host "$host" --port "$port" \
                    --model "$path" --ctx-size "$ctx" --n-gpu-layers "$ngpu" \
                    ${threads:+--threads "$threads"} ;;
            back|'') return 0 ;;
        esac
    done
}

# --- services ----------------------------------------------------------------

systui_ai_services_list() {
    printf 'ollama\n'
    printf 'systui-openwebui\n'
    printf 'systui-llamacpp\n'
    printf 'systui-vllm\n'
}

systui_ai_service_state() {
    local name="$1"
    if [ "$INIT" != systemd ]; then printf 'init not systemd'; return 0; fi
    local enabled='' active=''
    systemctl is-enabled "$name" >/dev/null 2>&1 && enabled='enabled' || enabled='disabled'
    systemctl is-active "$name" >/dev/null 2>&1 && active='running' || active='stopped'
    printf '%s / %s' "$enabled" "$active"
}

systui_ai_service_menu() {
    local c svc_name action
    while true; do
        local -a opts=()
        while IFS= read -r svc_name; do
            opts+=("$svc_name" "$(systui_ai_service_state "$svc_name")")
        done < <(systui_ai_services_list)
        c=$(tui_menu_no_tags "AI Services" "Manage local AI service units (systemd):" \
            "${opts[@]}" back "Back") || return 0
        [ "$c" = back ] && return 0
        action=$(tui_menu_no_tags "Service: $c" "Action:" \
            start   "Start now" \
            stop    "Stop now" \
            restart "Restart now" \
            enable  "Enable at boot" \
            disable "Disable at boot" \
            status  "Show detailed status" \
            back    "Back") || continue
        [ "$action" = back ] && continue
        case "$action" in
            status) run_cmd "AI service status" systemctl status "$c" --no-pager ;;
            *) svc "$action" "$c" ;;
        esac
    done
}

# --- presets and in-depth configuration --------------------------------------

systui_ai_preset_apply() { # <local|cli|full>
    local preset="$1" tag tools=''
    case "$preset" in
        local) tools='ollama llamacpp openwebui' ;;
        cli)   tools='claude-code codex opencode aider gemini-cli' ;;
        full)  tools='ollama llamacpp openwebui jupyter pytorch transformers claude-code codex opencode aider gemini-cli' ;;
        *) return 1 ;;
    esac
    for tag in $tools; do
        systui_ai_installed "$tag" || systui_ai_install_tool "$tag" || \
            tui_msg "AI preset" "Could not install $tag; continuing with remaining tools."
    done
    case "$preset" in
        local)
            systui_ai_config_set AI_PROFILE local
            systui_ai_config_set AI_DEFAULT_PROVIDER ollama
            systui_ai_config_set AI_API_BASE_URL "$(systui_ai_config_get AI_OLLAMA_HOST http://127.0.0.1:11434)"
            systui_ai_config_set AI_DEFAULT_MODEL "$(systui_ai_config_get AI_DEFAULT_MODEL llama3.2:3b)" ;;
        cli)
            systui_ai_config_set AI_PROFILE cloud
            systui_ai_config_set AI_DEFAULT_PROVIDER anthropic ;;
        full)
            systui_ai_config_set AI_PROFILE hybrid
            systui_ai_config_set AI_DEFAULT_PROVIDER ollama ;;
    esac
    tui_msg "AI preset" "Applied '$preset' profile.\nSet AI_API_KEY_ENV to the name of an environment variable holding your API key for cloud agents."
}

systui_ai_config_menu() {
    local c key title def cur val
    local -a opts=()
    while IFS='|' read -r key title def; do
        [ -n "$key" ] || continue
        opts+=("$key" "$title (${SYSTUI_AI_CFG[$key]:-$def})")
    done <<EOF
$SYSTUI_AI_KEYS
EOF
    opts+=(back "Back")
    c=$(tui_menu_no_tags "AI Settings" "Saved in $SYSTUI_AI_CONF; exported by $SYSTUI_AI_PROFILE:" "${opts[@]}") || return 0
    [ "$c" = back ] && return 0
    title=''; def=''
    while IFS='|' read -r k t d; do [ "$k" = "$c" ] && { title=$t; def=$d; }; done <<EOF
$SYSTUI_AI_KEYS
EOF
    cur=${SYSTUI_AI_CFG[$c]:-$def}
    val=$(tui_input "$c" "$title\n\nDefault: $def" "$cur") || return 0
    if systui_ai_config_set "$c" "$val"; then
        tui_msg "Setting saved" "$c='$val'\n\nOpen a new shell or source $SYSTUI_AI_PROFILE."
    else
        tui_msg "Invalid value" "Rejected value for $c. Avoid shell metacharacters or literal API keys."
    fi
}

systui_ai_tool_config_menu() { # <tag>
    local tag="$1" keys='' c key title def cur val
    local -a opts=()
    systui_ai_field "$tag" 12 keys || return 1
    for key in $keys; do
        def=''; title=''
        while IFS='|' read -r k t d; do [ "$k" = "$key" ] && { def=$d; title=${t%% (*}; }; done <<EOF
$SYSTUI_AI_KEYS
EOF
        opts+=("$key" "$title (${SYSTUI_AI_CFG[$key]:-$def})")
    done
    ((${#opts[@]})) || { tui_msg "AI settings" "No settings for $tag."; return 0; }
    opts+=(back "Back")
    c=$(tui_menu_no_tags "$tag settings" "Stored in $SYSTUI_AI_CONF:" "${opts[@]}") || return 0
    [ "$c" = back ] && return 0
    def=''; title=''
    while IFS='|' read -r k t d; do [ "$k" = "$c" ] && { def=$d; title=$t; }; done <<EOF
$SYSTUI_AI_KEYS
EOF
    cur=${SYSTUI_AI_CFG[$c]:-$def}
    val=$(tui_input "$c" "$title\n\nDefault: $def" "$cur") || return 0
    systui_ai_config_set "$c" "$val" && tui_msg "Saved" "$c='$val'" || \
        tui_msg "Invalid value" "Rejected value for $c."
}

systui_ai_verify() { # <tag>
    local bin=''
    systui_ai_installed "$tag" || { tui_msg "Verify AI tool" "$tag is not installed."; return 1; }
    systui_ai_bin_of "$tag" bin
    case "$tag" in
        ollama)    run_cmd "Verify Ollama" ollama list ;;
        llamacpp)  run_cmd "Verify llama.cpp" llama-server --help ;;
        openwebui) run_cmd "Verify Open WebUI" "$(systui_ai_venv_path)/bin/open-webui" --help ;;
        *)         run_cmd "Verify $tag" "$bin" --version || run_cmd "Verify $tag" "$bin" --help ;;
    esac
}

systui_ai_tool_menu() { # <tag>
    local tag="$1" row title desc bin pkgs='' deps='' c
    row=$(systui_ai_row "$tag") || return 1
    local IFS='|'; local -a f=(); read -ra f <<< "$row"
    title=${f[1]}; desc=${f[2]}; bin=${f[9]}; deps=${f[10]}
    systui_ai_pkgs_of "$tag" pkgs || pkgs='(installer / external)'
    while true; do
        tui_capture_menu c tui_menu_no_tags "$title" \
            "$desc\nStatus: $(systui_ai_status "$tag")  ·  Binary: $bin\nPackages: $pkgs\nDependencies: $deps$(tui_hint_line Open)" \
            install      "Install / upgrade $title" \
            deps         "Install missing dependencies" \
            configure    "Configure $title settings" \
            verify       "Verify the installed tool" \
            uninstall    "Remove $title" \
            back         "Back" || return $?
        case "$c" in
            install)   systui_ai_install_tool "$tag" ;;
            deps)      systui_ai_install_deps "$tag" ;;
            configure) systui_ai_tool_config_menu "$tag" ;;
            verify)    systui_ai_verify "$tag" ;;
            uninstall) tui_yesno "Uninstall $title" "Remove $title?" && systui_ai_remove_tool "$tag" ;;
            back|'')   return 0 ;;
        esac
    done
}

systui_ai_report() { # <output-file>
    local tag title desc key t def svc_name
    systui_ai_hardware_report "$1"
    {
        printf '\nINSTALLED AI TOOLS\n'
        while IFS='|' read -r tag title desc _rest; do
            [ -n "$tag" ] || continue
            printf '  %-14s %-26s %s\n' "$tag" "$title" "$(systui_ai_status "$tag")"
        done <<EOF
$SYSTUI_AI_CATALOG
EOF
        printf '\nAI SERVICES\n'
        while IFS= read -r svc_name; do
            printf '  %-20s %s\n' "$svc_name" "$(systui_ai_service_state "$svc_name")"
        done < <(systui_ai_services_list)
        printf '\nCONFIGURATION (%s)\n' "$SYSTUI_AI_CONF"
        while IFS='|' read -r key t def; do
            [ -n "$key" ] || continue
            printf '  %-28s %s\n' "$key" "${SYSTUI_AI_CFG[$key]:-$def}"
        done <<EOF
$SYSTUI_AI_KEYS
EOF
    } >> "$1"
}

# --- main menu ----------------------------------------------------------------

menu_ai_tools() {
    local c tag title desc
    while true; do
        tui_capture_menu c tui_menu_no_tags "AI Software & Tools" \
            "Backend: $(systui_ai_hardware_backend)  ·  Profile: $(systui_ai_config_get AI_PROFILE local)$(tui_hint_line Open)" \
            status    "Hardware, tools, services and configuration report" \
            install   "Install multiple AI tools (SPACE to select)" \
            manage    "Manage an individual AI tool" \
            models    "Pull, list, inspect and serve local models" \
            services  "Enable, start and manage local AI services" \
            config    "In-depth AI configuration settings" \
            presets   "Apply an AI stack preset (local, cli, full)" \
            hardware  "Inspect CPU, RAM, GPU and recommended backend" \
            uninstall "Uninstall AI tools" \
            back      "Back to System Configuration" || return $?
        case "$c" in
            status)
                local report="${SYSTUI_TMP:-/tmp}/systui-ai-report"
                systui_ai_report "$report"; tui_text "AI Tools Report" "$report" ;;
            hardware)
                local hw="${SYSTUI_TMP:-/tmp}/systui-ai-hardware"
                systui_ai_hardware_report "$hw"; tui_text "AI Hardware Profile" "$hw" ;;
            install)
                local -a choices=()
                while IFS='|' read -r tag title desc _rest; do
                    [ -n "$tag" ] || continue
                    choices+=("$tag" "$title — $(systui_ai_status "$tag")" off)
                done <<EOF
$SYSTUI_AI_CATALOG
EOF
                local sel
                sel=$(tui_check "Install AI tools" "Select tools to install (SPACE toggles):" "${choices[@]}") || continue
                sel=${sel//\"/}; sel=${sel//$'\n'/ }
                [ -n "${sel// }" ] || continue
                for tag in $sel; do systui_ai_install_tool "$tag"; done ;;
            manage)
                local -a tool_opts=()
                while IFS='|' read -r tag title desc _rest; do
                    [ -n "$tag" ] || continue
                    tool_opts+=("$tag" "$title — $(systui_ai_status "$tag")")
                done <<EOF
$SYSTUI_AI_CATALOG
EOF
                tool_opts+=(back "Back")
                tag=$(tui_menu_no_tags "Manage AI tool" "Choose a tool:" "${tool_opts[@]}") || continue
                [ "$tag" = back ] && continue
                systui_ai_tool_menu "$tag" ;;
            models)    systui_ai_model_menu ;;
            services)  systui_ai_service_menu ;;
            config)    systui_ai_config_menu ;;
            presets)
                local preset
                preset=$(tui_menu_no_tags "AI Stack Presets" "One-click AI tool stacks:" \
                    local "Local offline — Ollama, llama.cpp, Open WebUI" \
                    cli   "Terminal coding agents — Claude Code, Codex, OpenCode, Aider, Gemini CLI" \
                    full  "Full local + CLI stack" \
                    back  "Back") || continue
                [ "$preset" = back ] || systui_ai_preset_apply "$preset" ;;
            uninstall)
                local -a rem_opts=()
                while IFS='|' read -r tag title desc _rest; do
                    [ -n "$tag" ] || continue
                    systui_ai_installed "$tag" || continue
                    rem_opts+=("$tag" "$title" off)
                done <<EOF
$SYSTUI_AI_CATALOG
EOF
                ((${#rem_opts[@]})) || { tui_msg "Uninstall AI tools" "No AI tools are installed."; continue; }
                local rsel
                rsel=$(tui_check "Uninstall AI tools" "Select tools to remove (SPACE toggles):" "${rem_opts[@]}") || continue
                rsel=${rsel//\"/}; rsel=${rsel//$'\n'/ }
                [ -n "${rsel// }" ] || continue
                for tag in $rsel; do systui_ai_remove_tool "$tag"; done ;;
            back|'') return 0 ;;
        esac
    done
}
