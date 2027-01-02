# Systui Architecture

Systui is migrating from a historical feature-override stack to explicit core modules and phase-based integrations. New code should follow this document even while transition override modules remain during the migration.

## Runtime layers

The installed wrapper loads:

1. `src/core/config.sh` — workspace, logging, basic detection, legacy compatibility.
2. `src/core/tui-widgets.sh` — responsive dialog/TUI primitives.
3. `src/core/common.sh` — package mapping and common utilities.
4. `src/core/loader.sh` — the single feature-manifest loader.
5. `src/features/.load-order` — compatibility/features in an explicit order.

`000-platform-bootstrap.sh` loads the modern internal modules:

- `src/core/platform.sh`
- `src/core/loader.sh`
- `src/core/strict-exec.sh`
- `src/core/package-map-data.sh`
- `src/rootfs/metadata.sh`
- `src/rootfs/api.sh`
- `src/rootfs/verification.sh` — target architecture checks
- `src/rootfs/downloads.sh` — downloads, checksums, archive checks
- `src/rootfs/repositories.sh` — APT sources and certificate trust
- `src/rootfs/keyrings.sh` — repository signing keys
- `src/rootfs/packages.sh` — Debian-family package installation
- `src/rootfs/init.sh` — init install, wiring, readiness, unit enabling

`003-rootfs.sh` loads `distributions.sh`, `releases.sh`, `bootstrap.sh` and `pipeline.sh`;
`pipeline.sh` loads `readiness.sh` (guest checks), `checkpoints.sh` (resume and
report) and `archive.sh` (verified archives);
`118-rootfs-repair-hardening.sh` loads `recovery.sh`. `engine.sh` provides
the shared facade (`rootfs_engine_*`) and `doctor.sh` the host preflight. The build order lives only
in `pipeline.sh`: bootstrap, install init, configure, finalize init, verify,
archive. Do not wrap `rootfs_postconfig`.

`share/rootfs-distributions.tsv` is the one list of distributions, architectures
and releases for the local builder, `scripts/build_rootfs.py` and the iOS app.

## Naming

Public internal APIs use the `systui_` prefix:

```bash
systui_runtime_profile
systui_capability
systui_rootfs_exec
systui_rootfs_metadata_get
```

Private helpers should use `_systui_` where practical.

Legacy names remain callable while features migrate, but new code should not add additional generic names or redefine an existing function solely to patch one edge case.

## Feature filenames

Every feature module is named `NNN-slug.sh`: a three-digit load ordinal and a
readable slug. The number is the module's position in `.load-order` (000 is
loaded first), so a sorted listing reads in load order. Slugs describe what the
module does; historical spellings (`z`-padding, `-final`, `-overhaul`) are gone.

- `001-health.sh` — the System Health scanner
- `045-rootfs-init-manager.sh` — transactional init manager
- `095-install-guard.sh` — install guard
- `138-rootfs-ish-argmax-cleanup.sh` — ARG_MAX cleanup, loaded last

The manifest, not lexical filename sorting, is authoritative. When you insert,
move or remove a module, update `.load-order`; renaming every later file is not
required. The loader's recovery path resolves an entry by its slug suffix if a
stale manifest and a newer tree meet after an update.

The transition override modules (the remaining non-graduated files) exist to
override earlier definitions; a later manifest entry wins. Do not add another
override layer when behavior belongs in a stable module.

## Function exports and iSH ARG_MAX

Modern core/rootfs modules must not use `export -f`.

Feature files are sourced into one Bash process and normally do not need function inheritance. Serialized `BASH_FUNC_*` definitions consume a large portion of iSH-AOK's constrained process argument/environment space.

Legacy exports still exist for compatibility. On iSH, `src/core/loader.sh`
removes exported-function attributes in batches of four features by default and
performs a final scrub, limiting environment growth during startup. Set
`SYSTUI_SCRUB_INTERVAL` to change the batch size or
`SYSTUI_SCRUB_FUNCTION_EXPORTS` to control the automatic policy.

Any child process that needs Systui functions should source the required modules or use `run_strict`; it should not depend on exported Bash function bodies.

## Smart adjustable tools

`137-smart-autofix.sh` wraps the final `run_cmd` definition, so every tool's
command execution goes through one failure-classification and repair layer.
On a non-zero exit it captures the new log output since the command started,
matches it against an ordered rule table (`lock`, `index`, `missing_cmd`,
`network`, `perms`, `timeout`, `disk`, `dpkg`, `broken_pkg`, `service`, `tls`,
`git`, `mirror`, `archive`, `devnodes`, `locale`, `pkgkey`, `pmdb`, `ishmount`,
`transient`), applies the matching conservative fix, and retries. Fixes run
with `SYSTUI_SMART_INTERNAL=1` so they cannot recurse; the original exit status
is preserved when no fix applies or the retry still fails. The core and install
guard `run_cmd` definitions honor `SYSTUI_SMART_QUIET_FAIL=1` to suppress the
premature failure dialog while a repair is in progress.

Settings live in `$(systui_config_dir)/config` (`smart_mode`, `smart_retries`,
`smart_scope`, `smart_rules`, `smart_notify`, `smart_log`, `smart_backoff`,
`smart_mirrors`, `smart_key_import`) and can be overridden by `SYSTUI_SMART_*`
environment variables. Each tool is
individually adjustable through `smart_tool.<slug>` and
`smart_tool_retries.<slug>`, where `<slug>` is derived from the `run_cmd`
description or set explicitly with `SYSTUI_SMART_TAG`. Use the **Smart Tools**
main-menu section to inspect status, diagnose the last failure, and change
settings. Recent repairs are recorded in `$(systui_config_dir)/smart-fix.log`.

`mirror` consults operator-configured prefix pairs first, then the rootfs
download candidate policy, then a built-in per-distro catalogue (Alpine CDN,
Arch Linux ARM, Debian and Ubuntu security/ports mirrors), rotating through
candidates on repeated failures and never downgrading https to http.

`137-rootfs-smart-desktop.sh` wraps `rootfs_cfg_menu` to expose the same smart
desktop profile, session switching, display mode and autologin options against
a managed rootfs via `SYSTUI_DESKTOP_ROOT`, with host DM switching and live
restarts forced off.

`137-apple-ios-build-tools.sh` expands `137-build-utilities.sh` with full
`xcross` (2.x) and `xtool` (2.x) support: official Linux installers
(`install.sh` / architecture-specific AppImage), `usbmuxd` /
`libimobiledevice` / Swift 6.4+ prerequisite checks, Darwin Swift SDK setup
from `Xcode.xip`, Apple authentication, config/cache management, device
inspection and RSD tunnels, and Flutter / DartNative / Compose / SwiftPM
workflows. All commands go through `run_cmd`.

`137-ai-tools.sh` adds an **AI Software & Tools** section under System
Configuration for local inference runtimes (Ollama, llama.cpp, vLLM), web and
notebook UIs (Open WebUI, JupyterLab), Python AI stacks (PyTorch, Transformers)
and terminal coding agents (Claude Code, Codex, OpenCode, Aider, Gemini CLI).
It includes hardware/backend detection, 30 in-depth settings in
`/etc/systui/ai-tools.conf`, Ollama/llama.cpp model management, systemd service
management, stack presets, uninstall and a report. API key *variable names*
(`AI_API_KEY_ENV`) are stored; secrets are never written to config or profile.

`139-touch-screen.sh` provides touch screen capabilities (no System
Configuration menu entry): libinput/procfs touch device detection, per-PM touch driver bundles, persistent
Xorg `InputClass` and udev `LIBINPUT_CALIBRATION_MATRIX` configuration in
`/etc/systui/touch.conf`, interactive calibration, and touchegg gestures.
`SYSTUI_TOUCH_ROOT` / `SYSTUI_DESKTOP_ROOT` target a rootfs.

`share/systui-pm-path.sh` (`systui-pm-path`) mirrors binaries installed by
package managers into `/usr/local/bin` and `/usr/local/sbin` and writes a
guarded `/etc/profile.d` + rc hooks, called automatically by the unattended and
individual manager installers.

## Platform and capabilities

Do not scatter runtime probes throughout feature code. Use:

```bash
systui_runtime_profile
systui_capability <name>
systui_detect_init
```

Current profiles include:

- `native-linux`
- `ish-aok`
- `container`
- `proot`
- `wsl`

Current capability names include:

- `chroot`
- `mount`
- `namespaces`
- `proc`
- `sysfs`
- `systemd-runtime`
- `fuse`
- `binfmt`
- `qemu`
- `netlink`
- `argmax-constrained`

Menus should prefer hiding, disabling, or clearly labeling operations whose required capability is unavailable instead of letting them fail deep in execution.

## Rootfs execution

New code should call:

```bash
systui_rootfs_exec TARGET COMMAND [ARGS...]
```

or:

```bash
systui_rootfs_exec_guarded TIMEOUT TARGET COMMAND [ARGS...]
```

The legacy `rootfs_exec_raw` boundary remains during migration and is sanitized in `096-rootfs-exec.sh`. Callers should not prepend helper/function names manually or invoke `chroot` independently unless implementing the low-level backend itself.

## Rootfs metadata

Systui-managed roots use:

```text
/etc/systui/rootfs.conf
```

Schema version 1 supports:

```ini
schema=1
distro=debian
release=forky
arch=arm64
backend=mmdebstrap
init=systemd
runtime=ish-systemd-compat
created=...
updated=...
```

Use `src/rootfs/metadata.sh` rather than parsing or rewriting this file ad hoc. Metadata is authoritative when present; filesystem probing remains the fallback for older/external roots.

## Transactional mutations

Operations that can leave a rootfs unusable should follow:

1. validate
2. prepare/install
3. backup current state
4. apply the smallest atomic switch possible
5. verify/commit metadata
6. rollback on failure
7. remove backup after success

The init manager (`045-rootfs-init-manager.sh`) is the first implementation of this pattern.

## Package map data

The historical associative `PKG_MAP` in `common.sh` remains the fallback. Migrated mappings live in:

```text
share/packages.tsv
```

Column order is:

```text
canonical    alpine    arch    fedora    void
```

`src/core/package-map-data.sh` overlays TSV entries onto the legacy map. Move mappings incrementally and keep the schema test green.

## TUI layout

Do not hard-code dialog dimensions. Use the helpers in `src/core/tui-widgets.sh`:

```bash
tui_rows
tui_cols
tui_geometry
```

The UI must remain usable on narrow iSH terminals.

Every widget spawns through `systui_tui_run`, which adds the backtitle. Palette
selection is controlled by dialog's own configuration; do not pass an
unsupported `--theme` option. Do not call `$DIALOG` from a feature: a direct
call bypasses the shared spawn path and error reporter.

- `SYSTUI_TUI_THEME` and `SYSTUI_TUI_DISABLE=theme` — retained for compatibility;
  standard dialog builds do not provide a theme command-line option, so palette
  selection must be configured through dialog itself.
- `SYSTUI_TUI_HINTS=0` — hide the `tui_hint_line` footer (dialog has no footer
  field, so the hint is the last line of the menu text).

`tui_hint_line <enter-label> [extra]` appends keys that work in every dialog
build. Do not advertise keys that depend on a dialogrc or a newer dialog.

## Testing requirements

Every new module must pass:

- `bash -n`
- ShellCheck error checks
- warning-level ShellCheck when added to a critical runtime path
- relevant `tests/test-*.sh`

Portability-sensitive modules must also pass the Alpine/BusyBox CI job.

New modern modules must not:

- export Bash functions
- use fixed dialog dimensions
- use an external `declare -f | sed/awk` pipeline to preserve functions

Prefer behavioral tests over string-only assertions.

## Migration direction

The long-term target is to shrink `src/features/003-rootfs.sh` and `src/features/006-sysconfig.sh` into domain modules such as:

```text
src/rootfs/
src/sysconfig/
```

and eventually remove most transition override modules. Migration should be incremental: move one coherent subsystem, preserve its public behavior, add regression tests, then remove the superseded override.
