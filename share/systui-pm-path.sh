#!/usr/bin/env bash
# systui — put binaries installed by package managers on the system PATH.
#
# Package managers install their executables in many different places:
# ~/.cargo/bin (rustup), ~/.local/bin (pipx, pip --user), /usr/local/go/bin
# (Go), /nix/var/nix/profiles/default/bin (Nix), /snap/bin (snap), npm/gem
# global prefixes, and Homebrew's bin/sbin/opt trees. Most of those directories
# are not on the default PATH, and commands installed into them are invisible
# to running shells, non-login shells, cron jobs and child processes spawned by
# the systui TUI.
#
# This utility mirrors executables from those directories into /usr/local/bin
# and /usr/local/sbin (which every mainstream distribution already has on
# PATH) and writes a guarded /etc/profile.d file plus marked rc hooks. Mirrors
# are symlinks owned by systui: a binary installed by a manager becomes
# available immediately, without a re-login, and is removed when the manager
# uninstalls it. Foreign files and links are never overwritten.
#
# A name the distribution already provides keeps priority by default, so init
# scripts and package hooks keep running the binary they were written for.
# --prefer-manager flips that, except for protected load-bearing names.
#
# Environment overrides (also used by the test suite):
#   SYSTUI_PM_PATH_LINK_DIR     bin mirror dir      (default /usr/local/bin)
#   SYSTUI_PM_PATH_SBIN_DIR     sbin mirror dir     (default /usr/local/sbin)
#   SYSTUI_PM_PATH_PROFILE      profile file        (default /etc/profile.d/systui-pm-path.sh)
#   SYSTUI_PM_PATH_CONF         policy file         (default /etc/systui/pm-path.conf)
#   SYSTUI_PM_PATH_HOOKS        0 = skip /etc rc hooks
#   SYSTUI_PM_PATH_SHADOW       1 = manager wins over a system command
#   SYSTUI_PM_PATH_KEG          0 = skip brew opt/* keg-only scan
#   SYSTUI_PM_PATH_HOME         home for user managers (default $HOME)
#   SYSTUI_PM_PATH_EXTRA_DIRS   extra colon-separated bin directories

set -uo pipefail

LINK_DIR=${SYSTUI_PM_PATH_LINK_DIR:-/usr/local/bin}
SBIN_LINK_DIR=${SYSTUI_PM_PATH_SBIN_DIR:-/usr/local/sbin}
PROFILE_FILE=${SYSTUI_PM_PATH_PROFILE:-/etc/profile.d/systui-pm-path.sh}
CONF=${SYSTUI_PM_PATH_CONF:-/etc/systui/pm-path.conf}
DIRS_FILE=${CONF%.conf}.dirs
HOOKS=${SYSTUI_PM_PATH_HOOKS:-1}
HOME_DIR=${SYSTUI_PM_PATH_HOME:-${HOME:-/root}}
KEG=${SYSTUI_PM_PATH_KEG:-1}
EXTRA=${SYSTUI_PM_PATH_EXTRA_DIRS:-}
HOOK_BEGIN='# >>> systui pm-path >>>'
HOOK_END='# <<< systui pm-path <<<'

usage() {
    cat <<'EOF_USAGE'
systui-pm-path [--quiet|--verbose] [--status] [--remove]
               [--prefer-manager|--prefer-system] [--no-keg]

  (default)           refresh the /usr/local mirrors from installed managers
  --quiet             refresh, print nothing
  --verbose           refresh, report every skipped, kept or removed entry
  --status            show the policy, discovered directories and mirrors
  --remove            delete every mirror, profile and hook owned by systui
  --prefer-manager    let manager binaries win over system commands
  --prefer-system     restore the default: system commands keep priority
  --no-keg            skip Homebrew keg-only opt/* directories
EOF_USAGE
}

conf_value() { # <key>
    [ -r "$CONF" ] || return 0
    sed -n "s/^$1=//p" "$CONF" 2>/dev/null | tail -n 1
}

if [ -z "${SYSTUI_PM_PATH_SHADOW:-}" ]; then
    SHADOW=$(conf_value PREFER_MANAGER)
    SHADOW=${SHADOW:-0}
else
    SHADOW=$SYSTUI_PM_PATH_SHADOW
fi

# Load-bearing for the shell, init and package managers. Never shadowed, even
# with --prefer-manager, so a stray manager binary cannot break the host.
protected_name() {
    case "$1" in
        sh|bash|dash|ash|zsh|fish|busybox|env|init|login|su|sudo|mount|umount|passwd|\
        apk|apt|apt-get|dpkg|dnf|yum|pacman|zypper|emerge|xbps-install|rpm)
            return 0 ;;
    esac
    return 1
}

write_policy() { # <0|1>
    local dir tmp
    dir=$(dirname "$CONF")
    install -d -m 0755 "$dir" 2>/dev/null || {
        printf 'systui-pm-path: cannot create %s (root required)\n' "$dir" >&2
        return 1
    }
    tmp=$(mktemp "$dir/.pm-path.XXXXXX" 2>/dev/null) || {
        printf 'systui-pm-path: cannot write %s (root required)\n' "$CONF" >&2
        return 1
    }
    {
        printf '# systui — package manager PATH policy.\n'
        printf '# PREFER_MANAGER=1 lets manager binaries win over system commands.\n'
        printf 'PREFER_MANAGER=%s\n' "$1"
    } > "$tmp" && chmod 0644 "$tmp" && mv -f "$tmp" "$CONF" || {
        rm -f "$tmp"
        printf 'systui-pm-path: cannot write %s (root required)\n' "$CONF" >&2
        return 1
    }
    return 0
}

mode=refresh
persist=
while [ $# -gt 0 ]; do
    case "$1" in
        -q|--quiet)          mode=quiet ;;
        -v|--verbose)        mode=verbose ;;
        --status)            mode=status ;;
        --remove)            mode=remove ;;
        --prefer-manager)    SHADOW=1; persist=1 ;;
        --prefer-system)     SHADOW=0; persist=0 ;;
        --no-keg)            KEG=0 ;;
        -h|--help)           usage; exit 0 ;;
        *)                   printf 'systui-pm-path: unknown option %s\n' "$1" >&2; exit 2 ;;
    esac
    shift
done

say()     { [ "$mode" = quiet ] || printf '%s\n' "$*"; }
verbose() { [ "$mode" = verbose ] && printf '%s\n' "$*"; return 0; }
policy_text() { [ "$SHADOW" = 1 ] && printf 'manager wins over system commands' || printf 'system commands keep priority'; }

if [ -n "$persist" ]; then
    write_policy "$persist" || exit 1
    say "PATH policy saved to $CONF: $(policy_text)"
fi

# --- directory discovery ----------------------------------------------------

is_standard_dir() {
    case "$1" in
        /bin|/sbin|/usr/bin|/usr/sbin|/usr/local/bin|/usr/local/sbin) return 0 ;;
    esac
    [ "$1" = "$LINK_DIR" ] || [ "$1" = "$SBIN_LINK_DIR" ]
}

# Discover every directory that holds manager-installed executables, in a
# deterministic order. Duplicate and standard system directories are dropped.
# Computed once and cached in MANAGED_DIRS for the rest of the run.
manager_dirs() {
    [ -n "${MANAGED_DIRS:-}" ] && { printf '%s\n' "$MANAGED_DIRS"; return 0; }
    local -a raw=() found=()
    local p npm_prefix gem_bindir py_base extra

    raw+=(
        "${CARGO_HOME:-$HOME_DIR/.cargo}/bin"
        "$HOME_DIR/.local/bin"
        "$HOME_DIR/.local/share/flatpak/exports/bin"
        "$HOME_DIR/.local/share/pnpm"
        "$HOME_DIR/.local/share/fnm"
        "$HOME_DIR/.rbenv/shims"
        "$HOME_DIR/.asdf/shims"
        "$HOME_DIR/.config/composer/vendor/bin"
        "$HOME_DIR/.composer/vendor/bin"
        "$HOME_DIR/.gem/bin"
        /usr/local/go/bin
        /nix/var/nix/profiles/default/bin
        /snap/bin
        /var/lib/flatpak/exports/bin
        /home/linuxbrew/.linuxbrew/bin
        /home/linuxbrew/.linuxbrew/sbin
        /opt/homebrew/bin
        /opt/homebrew/sbin
        "$HOME_DIR/.linuxbrew/bin"
        "$HOME_DIR/.linuxbrew/sbin"
    )
    for extra in "$HOME_DIR"/.nvm/versions/node/*/bin "$HOME_DIR"/.gem/ruby/*/bin; do
        [ -d "$extra" ] && raw+=("$extra")
    done

    for p in "${HOMEBREW_PREFIX:-}" /home/linuxbrew/.linuxbrew /opt/homebrew "$HOME_DIR/.linuxbrew"; do
        [ -n "$p" ] || continue
        raw+=("$p/bin" "$p/sbin")
        if [ "$KEG" != 0 ]; then
            for extra in "$p"/opt/*/bin "$p"/opt/*/sbin; do
                [ -d "$extra" ] && raw+=("$extra")
            done
        fi
    done

    if command -v npm >/dev/null 2>&1; then
        npm_prefix=$(npm prefix -g 2>/dev/null || true)
        [ -n "$npm_prefix" ] && raw+=("$npm_prefix/bin")
    fi
    if command -v gem >/dev/null 2>&1; then
        gem_bindir=$(gem env bindir 2>/dev/null || true)
        [ -n "$gem_bindir" ] && raw+=("$gem_bindir")
    fi
    if command -v python3 >/dev/null 2>&1; then
        py_base=$(python3 -m site --user-base 2>/dev/null || true)
        [ -n "$py_base" ] && raw+=("$py_base/bin")
    fi
    if [ -n "$EXTRA" ]; then
        local IFS=:
        for extra in $EXTRA; do
            [ -n "$extra" ] && raw+=("$extra")
        done
    fi

    local seen=' ' dir
    for dir in "${raw[@]}"; do
        [ -n "$dir" ] || continue
        [ -d "$dir" ] || continue
        is_standard_dir "$dir" && continue
        case "$seen" in *" $dir "*) continue ;; esac
        seen+="$dir "
        found+=("$dir")
    done
    MANAGED_DIRS=$(printf '%s\n' "${found[@]}")
    printf '%s\n' "$MANAGED_DIRS"
}

# All candidate prefixes, including directories that have since been removed.
# Used to recognize systui-owned mirrors so they can be pruned or uninstalled
# even after the manager itself is gone.
manager_prefixes() {
    local p extra
    manager_dirs
    [ ! -r "$DIRS_FILE" ] || cat "$DIRS_FILE"
    printf '%s\n' \
        "${CARGO_HOME:-$HOME_DIR/.cargo}/bin" \
        "$HOME_DIR/.local/bin" \
        "$HOME_DIR/.local/share/flatpak/exports/bin" \
        "$HOME_DIR/.local/share/pnpm" \
        "$HOME_DIR/.local/share/fnm" \
        "$HOME_DIR/.rbenv/shims" \
        "$HOME_DIR/.asdf/shims" \
        "$HOME_DIR/.config/composer/vendor/bin" \
        "$HOME_DIR/.composer/vendor/bin" \
        "$HOME_DIR/.gem/bin" \
        "$HOME_DIR"/.nvm/versions/node/*/bin \
        "$HOME_DIR"/.gem/ruby/*/bin \
        /usr/local/go/bin \
        /nix/var/nix/profiles/default/bin \
        /snap/bin \
        /var/lib/flatpak/exports/bin \
        /home/linuxbrew/.linuxbrew/bin \
        /home/linuxbrew/.linuxbrew/sbin \
        /opt/homebrew/bin \
        /opt/homebrew/sbin \
        "$HOME_DIR/.linuxbrew/bin" \
        "$HOME_DIR/.linuxbrew/sbin"
    for p in "${HOMEBREW_PREFIX:-}" /home/linuxbrew/.linuxbrew /opt/homebrew "$HOME_DIR/.linuxbrew"; do
        [ -n "$p" ] || continue
        printf '%s/bin\n%s/sbin\n' "$p" "$p"
        [ "$KEG" != 0 ] || continue
        for extra in "$p"/opt/*/bin "$p"/opt/*/sbin; do
            case "$extra" in *'/*'*) printf '%s\n' "$extra" ;; esac
        done
    done
    if [ -n "$EXTRA" ]; then
        local IFS=:
        for extra in $EXTRA; do
            [ -n "$extra" ] && printf '%s\n' "$extra"
        done
    fi
}

# A symlink in the mirror directory is systui-owned when it points into one of
# the manager directories (existing or previously installed).
owned_link() { # <link> -> prints the owning manager dir
    local link="$1" target dir
    [ -L "$link" ] || return 1
    target=$(readlink "$link" 2>/dev/null) || return 1
    while IFS= read -r dir; do
        [ -n "$dir" ] || continue
        case "$target" in
            "$dir"/*) printf '%s\n' "$dir"; return 0 ;;
        esac
    done <<EOF
$(manager_prefixes)
EOF
    return 1
}

# A command the distribution already provides keeps priority by default.
shadowed_by_system() { # <name> <mirror-dir>
    local name="$1" mirror="$2" dir abs
    protected_name "$name" && return 0
    [ "$SHADOW" = 1 ] && return 1
    local IFS=:
    for dir in $PATH; do
        [ -n "$dir" ] || continue
        abs=$(cd -P "$dir" 2>/dev/null && pwd) || continue
        [ "$abs" = "$mirror" ] && continue
        case "$abs" in "$LINK_DIR"|"$SBIN_LINK_DIR") continue ;; esac
        case ":$MANAGED_DIRS_COLON:" in *":$abs:"*) continue ;; esac
        [ -x "$abs/$name" ] && return 0
    done
    return 1
}

# link_into <src-dir> <mirror-dir>
link_into() {
    local src="$1" dst="$2" path name target dest cur
    [ -d "$src" ] || return 0
    install -d -m 0755 "$dst" 2>/dev/null || { say "cannot write $dst (root required)"; return 1; }
    for path in "$src"/*; do
        [ -e "$path" ] || continue
        [ -x "$path" ] || continue
        name=${path##*/}
        case "$name" in [!A-Za-z0-9._+-]*) continue ;; esac
        dest="$dst/$name"
        if [ -L "$dest" ]; then
            cur=$(readlink "$dest" 2>/dev/null) || continue
            if [ "$cur" != "$path" ]; then
                owned_link "$dest" >/dev/null || { verbose "skipped foreign link $dest"; continue; }
            fi
            if shadowed_by_system "$name" "$dst"; then
                rm -f -- "$dest"
                verbose "removed $dest (system priority)"
                continue
            fi
            if [ "$cur" = "$path" ]; then
                verbose "kept $dest -> $cur"
                continue
            fi
            ln -sfn -- "$path" "$dest" 2>/dev/null && verbose "updated $dest -> $path" || true
        elif [ -e "$dest" ]; then
            verbose "skipped existing file $dest"
        else
            if shadowed_by_system "$name" "$dst"; then
                verbose "skipped $name (system priority)"
                continue
            fi
            ln -s -- "$path" "$dest" 2>/dev/null && verbose "linked $dest -> $path" || \
                verbose "could not link $dest"
        fi
    done
}

prune_stale() {
    local dst="$1" path
    [ -d "$dst" ] || return 0
    for path in "$dst"/*; do
        [ -L "$path" ] || continue
        owned_link "$path" >/dev/null || continue
        target=$(readlink "$path" 2>/dev/null) || continue
        if [ ! -e "$target" ]; then
            rm -f -- "$path"
            verbose "pruned stale mirror $path"
        fi
    done
}

# Replace a marked block in an rc file without disturbing anything else in it.
write_hook_block() { # <file>
    local file="$1" tmp perms=""
    [ -f "$file" ] || return 0
    [ -w "$file" ] || return 0
    tmp=$(mktemp "$(dirname "$file")/.systui-pm-path.XXXXXX" 2>/dev/null) || return 0
    awk -v b="$HOOK_BEGIN" -v e="$HOOK_END" '
        $0 == b { skip = 1; next }
        skip && $0 == e { skip = 0; next }
        !skip { print }
    ' "$file" > "$tmp"
    {
        printf '%s\n' "$HOOK_BEGIN"
        printf '[ -r %s ] && . %s\n' "$PROFILE_FILE" "$PROFILE_FILE"
        printf '%s\n' "$HOOK_END"
    } >> "$tmp"
    if cmp -s "$tmp" "$file"; then
        rm -f -- "$tmp"
        return 0
    fi
    perms=$(stat -c '%a' "$file" 2>/dev/null || true)
    chmod "${perms:-0644}" "$tmp" 2>/dev/null || chmod 0644 "$tmp"
    mv -f -- "$tmp" "$file"
}

write_profile() {
    local dir tmp
    dir=$(dirname "$PROFILE_FILE")
    install -d -m 0755 "$dir" 2>/dev/null || { say "cannot write $PROFILE_FILE (root required)"; return 1; }
    tmp=$(mktemp "$dir/.systui-pm-path.XXXXXX" 2>/dev/null) || return 1
    {
        printf '# systui-managed package-manager PATH.\n'
        printf '# Sourced by /etc/profile.d and by the marked rc hooks.\n'
        printf 'if [ -z "${SYSTUI_PM_PATH_ENV:-}" ]; then\n'
        printf '    SYSTUI_PM_PATH_ENV=1\n'
        printf '    export SYSTUI_PM_PATH_ENV\n'
        printf '    for _systui_pm_dir in'
        while IFS= read -r dir; do printf ' %q' "$dir"; done <<EOF
$(manager_dirs)
EOF
        printf '; do\n'
        printf '        [ -d "$_systui_pm_dir" ] || continue\n'
        printf '        case ":$PATH:" in\n'
        printf '            *":$_systui_pm_dir:"*) ;;\n'
        if [ "$SHADOW" = 1 ]; then
            printf '            *) PATH="$_systui_pm_dir:$PATH" ;;\n'
        else
            printf '            *) PATH="$PATH:$_systui_pm_dir" ;;\n'
        fi
        printf '        esac\n'
        printf '    done\n'
        printf '    unset _systui_pm_dir\n'
        printf '    export PATH\n'
        printf 'fi\n'
    } > "$tmp" && chmod 0644 "$tmp" && mv -f "$tmp" "$PROFILE_FILE" || {
        rm -f "$tmp"
        say "cannot write $PROFILE_FILE (root required)"
        return 1
    }
    return 0
}

write_hooks() {
    [ "$HOOKS" != 0 ] || return 0
    write_hook_block /etc/profile
    write_hook_block /etc/bash.bashrc
    write_hook_block /etc/bash/bashrc
    write_hook_block /etc/bashrc
    write_hook_block /etc/zsh/zshrc
    write_hook_block /etc/zshrc
    if [ -d /etc/fish ]; then
        install -d -m 0755 /etc/fish/conf.d 2>/dev/null || return 0
        # Fish reads the same guarded directory list from a plain data file so
        # the two shells cannot drift apart.
        {
            printf '# systui-managed package-manager directories\n'
            manager_dirs
        } > /etc/fish/conf.d/systui-pm-path.dirs 2>/dev/null || true
        cat > /etc/fish/conf.d/systui-pm-path.fish <<'EOF_FISH'
# systui-managed package-manager PATH.
if not set -q SYSTUI_PM_PATH_ENV
    set -gx SYSTUI_PM_PATH_ENV 1
    if test -r /etc/fish/conf.d/systui-pm-path.dirs
        for _systui_pm_dir in (cat /etc/fish/conf.d/systui-pm-path.dirs)
            if test -d "$_systui_pm_dir"
                if not contains "$_systui_pm_dir" $PATH
                    set -gx PATH $PATH "$_systui_pm_dir"
                end
            end
        end
    end
end
EOF_FISH
    fi
    return 0
}

remove_hook_blocks() {
    [ "$HOOKS" != 0 ] || return 0
    local file tmp
    for file in /etc/profile /etc/bash.bashrc /etc/bash/bashrc /etc/bashrc /etc/zsh/zshrc /etc/zshrc; do
        [ -f "$file" ] && [ -w "$file" ] || continue
        tmp=$(mktemp "$(dirname "$file")/.systui-pm-path.XXXXXX" 2>/dev/null) || continue
        awk -v b="$HOOK_BEGIN" -v e="$HOOK_END" '
            $0 == b { skip = 1; next }
            skip && $0 == e { skip = 0; next }
            !skip { print }
        ' "$file" > "$tmp" && mv -f -- "$tmp" "$file" || rm -f -- "$tmp"
    done
    rm -f /etc/fish/conf.d/systui-pm-path.fish /etc/fish/conf.d/systui-pm-path.dirs 2>/dev/null || true
}

refresh() {
    local dir
    MANAGED_DIRS=$(manager_dirs)
    MANAGED_DIRS_COLON=$(printf '%s' "$MANAGED_DIRS" | paste -sd: -)
    export MANAGED_DIRS_COLON
    while IFS= read -r dir; do
        [ -n "$dir" ] || continue
        case "$dir" in
            */sbin) link_into "$dir" "$SBIN_LINK_DIR" ;;
            *)      link_into "$dir" "$LINK_DIR" ;;
        esac
    done <<EOF
$MANAGED_DIRS
EOF
    prune_stale "$LINK_DIR"
    prune_stale "$SBIN_LINK_DIR"
    # Remember discovered dirs so mirrors can still be recognized and pruned
    # after a manager is uninstalled and its directory disappears.
    if [ -n "$MANAGED_DIRS" ]; then
        printf '%s\n' "$MANAGED_DIRS" > "$DIRS_FILE" 2>/dev/null || true
    else
        rm -f -- "$DIRS_FILE" 2>/dev/null || true
    fi
    write_profile || true
    write_hooks || true
}

status() {
    local dir path
    printf 'PATH policy: %s\n' "$(policy_text)"
    printf 'Mirror bin: %s\n' "$LINK_DIR"
    printf 'Mirror sbin: %s\n' "$SBIN_LINK_DIR"
    printf 'Profile: %s\n' "$PROFILE_FILE"
    printf 'Managed directories:\n'
    while IFS= read -r dir; do
        [ -n "$dir" ] && printf '  %s\n' "$dir"
    done <<EOF
$(manager_dirs)
EOF
    printf 'Mirrors:\n'
    for path in "$LINK_DIR"/* "$SBIN_LINK_DIR"/*; do
        [ -L "$path" ] || continue
        owned_link "$path" >/dev/null || continue
        printf '  %s -> %s\n' "$path" "$(readlink "$path")"
    done
}

remove() {
    local path
    for path in "$LINK_DIR"/* "$SBIN_LINK_DIR"/*; do
        [ -L "$path" ] || continue
        owned_link "$path" >/dev/null && rm -f -- "$path"
    done
    rm -f -- "$PROFILE_FILE" "$CONF" "$DIRS_FILE" 2>/dev/null || true
    remove_hook_blocks
}

case "$mode" in
    refresh|quiet|verbose) refresh ;;
    status)                status ;;
    remove)                remove ;;
esac
