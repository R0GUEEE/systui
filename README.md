# systui — Modular Linux System Administration TUI 

## Overview

systui is a comprehensive Linux system administration tool with:
- **Modular architecture** — Clean separation of concerns
- **Dialog-based TUI** — Terminal UI for easy navigation
- **Multi-distro support** — Alpine, Arch, Debian, Devuan
- **Easy installation** — Single `install.sh` script
- **Extensible design** — Add features by creating modules

## Quick Start

### Installation

```bash
# Clone or download the project
git clone https://github.com/R0GUEEE/systui.git systui
cd systui

# Run installation (requires root)
sudo ./install.sh

# Use systui
sudo systui
```

The installer and updater are plain POSIX sh — they run unchanged under
`sh`, `dash`, `ash`/BusyBox, `bash`, `zsh`, `ksh` and `mksh`, with no Bash
installed and no re-exec. (`zsh` is switched to sh semantics at the top of the
script, because it does not word-split an unquoted expansion by default.)
systui itself still runs on Bash; it is part of the installer's core
dependency set and is installed for you.

```sh
sh install.sh          # works
zsh install.sh         # works
dash install.sh        # works

### Alternative Python front door

The installer also creates `systui-python`, a second front door built with
Python 3 and curses. It covers the **entire project**: all 137 features and
every menu, because `src/python/systui_dialog.py` implements the dialog CLI
used by `systui_tui_run` (`--menu`, `--no-tags`, `--radiolist`, `--checklist`,
`--inputbox`, `--passwordbox`, `--yesno`, `--msgbox`, `--textbox`, `--gauge`
and `--editbox`). No Bash menu logic is duplicated: the Python/curses front door
loads the same Bash core modules and feature stack through a persistent bridge
and calls the same `menu_*` functions, while every widget is rendered by Python
instead of `dialog`. Set `SYSTUI_PYTHON_USE_DIALOG=1` to use the system `dialog`
binary instead. Commands run from the menus display a curses progress panel
with a visual bar and scrolling verbose output; set SYSTUI_TUI_PROGRESS=0
to keep plain terminal output. Both the front door and the dialog renderer use framed panels,
a colour palette, a highlighted selection bar, styled `[ OK ]`/`[ Cancel ]`
buttons and a runtime sidebar on wider terminals.

```sh
sudo systui-python              # interactive Python/curses front door
systui-python --list            # print the sections and their Bash menu functions
systui-python --status          # print detected runtime state (no curses)
systui-python --version         # print the version
```

The front door opens with a plain-language prompt and a numbered menu;
press `1`–`6` to jump straight to a section (System Health, iSH-AOK Tools,
Root Filesystems, System Configuration, Touch Screens, All Menus), or use
Up/Down (or j/k) and Enter.
Single-click selects a row and double-click opens it. `/` filters menus and
lists by name or description, `:` or Ctrl-P opens a
quick-jump palette that searches all 142 loaded `menu_*` functions and opens
any of them directly, `?` or `h` opens a scrollable help/legend screen listing
every key and mouse control, `r` refreshes status, and `q` or Esc quits. The
front door also has a **Full systui Main Menu** entry for the complete original
menu graph. Mouse wheel scrolls and clicking a row selects it;
double-clicking a row opens it. Dialog screens also show clickable `[ OK ]`
and `[ Cancel ]` (or `[ Yes ]`/`[ No ]`) buttons in the footer. Clicking a
button accepts or dismisses it; Tab and Shift-Tab move keyboard focus between
buttons and Enter activates the focused one. The same `/` filter and mouse
controls work in every dialog menu rendered by the Python shim. Curses is suspended while a
Bash/dialog menu runs and resumed when it returns. Both front ends use the same
installed tree, log file and feature manifest; `systui-python` is installed as
a libdir-aware wrapper so it cannot pick up a different systui on the host.
Python 3 is part of the core dependency set.

### First Run

```bash
sudo systui
→ Main Menu
→ iSH-AOK Tools
→ Ultimate Provision
→ Configure quick-setup settings
→ Quick setup (install/update, review, and run)
→ Re-login to activate the new shell environment
```

## Project Structure

```
systui/
│
├── install.sh                # Installation script (dependencies + setup)
├── update.sh                 # Update from Git and reinstall
├── README.md                 # This file
│
├── src/                      # Source code (modules)
│   ├── python/               # Alternative Python/curses front door
│   │   ├── systui_python.py          # `systui-python` command
│   │   ├── systui_python_bridge.sh   # Bash feature-stack bridge
│   │   └── systui_dialog.py          # Python/curses dialog CLI for all menus
│   ├── core/                 # Core utilities and framework
│   │   ├── config.sh         # System detection, logging, config, run_strict
│   │   ├── tui-widgets.sh    # TUI widget functions
│   │   └── common.sh         # Common utilities & package mapping
│   │
│   ├── provision/            # Multi-distro quick-setup provisioning
│   │   ├── runtime.sh        # Shared distro adapters, sshd + config helpers
│   │   ├── provision-ultimate.sh # Build and configure a rootfs (systui-provision)
│   │   └── provision-legacy.sh # Provision the running system
│   │
│   └── features/             # Feature modules, NNN- prefix = load order
│       ├── .load-order       # Authoritative load manifest
│       ├── 001-health.sh     # System health scanner
│       ├── 003-rootfs.sh     # Rootfs builder and manager
│       ├── 006-sysconfig.sh  # System configuration (shells, repos, packages,
│       │                     #   services, users, storage, Awesome Linux)
│       └── 007-ultimate-provision.sh # Quick-setup lifecycle menu
│
├── share/                    # Non-code resources
│   └── homebrew/             # Root-compatible Homebrew compatibility layer
│       ├── install-homebrew-root.sh
│       └── systui-brew-path.sh   # Mirrors every formula (incl. keg-only)
│                                 #   into /usr/local/bin
│
└── tests/                    # Test suite
    └── test-*.sh             # Test files

The `systui` executable is generated by install.sh into $INSTALL_PREFIX/bin;
it is not checked into the repository.
```

## Module System

### Core Modules

#### `src/core/config.sh`
- System detection (PM, init, distro)
- Logging and error handling
- Configuration management

**Key Functions:**
```bash
detect_pm()           # Detect package manager  -> $PM
detect_init()         # Detect init system      -> $INIT
detect_distro()       # Detect distribution     -> $DISTRO, $DISTRO_ID_LIKE,
                      #                            $DISTRO_VERSION,
                      #                            $DISTRO_PRETTY_NAME
require_root()        # Ensure root access (calls die, which exits)
log <message>         # Append to $LOGFILE (/var/log/systui.log when writable,
                      #   else ~/.local/state/systui.log; override with
                      #   $SYSTUI_LOGFILE)
warn <message>        # Record a warning and log it
die <message>         # Fatal error and exit
get_config <key> [default]   # Read a value from $(systui_config_file)
set_config <key> <value>     # Write a value to $(systui_config_file)
run_strict <desc> <fn> [args...]  # Run one routine fail-fast in a subshell
```

#### `src/core/tui-widgets.sh`
- Dialog wrapper functions
- TUI components (menu, input, checkbox, etc.)
- Command execution with output

**Key Functions:**
```bash
tui_msg <title> <message>              # Message dialog
tui_yesno <title> <question>           # Yes/no dialog
tui_input <title> <prompt> [default]   # Input dialog
tui_menu <title> <text> <tag> <desc>   # Menu selection
tui_check <title> <text> <tag> <desc>  # Checkbox list
tui_radio <title> <text> <tag> <desc>  # Radio list
tui_text <title> <file>                # Text viewer
tui_menu_no_tags <title> <text> ...    # Menu showing descriptions only
run_cmd <description> <cmd...>         # Run command with output
```

#### `src/core/common.sh`
- Package mapping (Debian → Alpine/Arch/Fedora/Void)
- Package manager operations
- Common utilities

**Key Functions:**
```bash
map_packages <family> <pkgs...>  # Map package names
pm_install <pkgs...>            # Install packages
pm_remove <pkgs...>             # Remove packages
pm_update                        # Update package lists
cmd_exists <command>            # Check if command exists
```

### Rootfs build engine

The builder's authoritative implementation lives in `src/rootfs/`: `distributions.sh`,
`releases.sh`, `bootstrap.sh` (all per-distribution backends), `downloads.sh`,
`repositories.sh`, `packages.sh`, `init.sh`, `pipeline.sh`, `readiness.sh`,
`archive.sh`, `checkpoints.sh`, `recovery.sh`, `doctor.sh` and `engine.sh`.
Feature `003-rootfs.sh` supplies the interactive menus on top of that engine.
Both frontends can call the same facade:

```sh
systui-python --doctor          # rootfs build preflight
systui-python --status          # runtime state + rootfs preflight
```

`rootfs_engine_doctor`, `rootfs_engine_status`, `rootfs_engine_build` and
`rootfs_engine_resume` are the stable entry points for scripts and menus.

### Build utilities

System Configuration → Build utilities installs, configures and manages 13
build tools: GNU Make, CMake, Ninja, Meson, GCC, Clang, pkg-config, Autotools,
source/archive tools, ccache, sccache, xcross and xtool. Each tool has status,
install/update/remove, dependency checks and installation (resolved per
package-manager family), and persistent settings stored in
`/etc/systui/build-tools.conf` and exported by
`/etc/profile.d/systui-build-tools.sh` (jobs, `MAKEFLAGS`, `CMAKE_GENERATOR`,
`CC`/`CXX`, `PKG_CONFIG_PATH`, `XCROSS_*`, `XTOOL_*`, cache sizes).
`xtool` is macOS-hosted and `xcross` installs via `python3 -m pip`. The
**Presets** option installs ready-made stacks (Standard C/C++, Clang/LLVM,
Minimal, iOS cross-build, Compiler caches) with "install missing only" or
"install/verify all" plus preset config defaults.

### Desktop environments

System Configuration → Desktop environments installs, configures and manages
desktop environments and their utilities. Eleven environments are available
(GNOME, KDE Plasma, Xfce, LXQt, Cinnamon, MATE, Budgie, Deepin, COSMIC, i3 and
Sway), with native package lists for APT, APK, Pacman, DNF, Zypper and XBPS.
The menu also manages display servers (Xorg/Wayland), display managers
(GDM, SDDM, LightDM, Ly), default sessions, and utility stacks (NetworkManager,
BlueZ, PipeWire, CUPS, fonts, terminals, file managers, screenshots and power).
Display-manager enable/disable uses the active init system via `svc`.

### Touch screens

The touch screen module (`139-touch-screen.sh`, not listed under System
Configuration) detects touchscreens and touchpads
(through `libinput` or `/proc/bus/input/devices`) and installs libinput, Xorg
and Wayland driver stacks, `xinput-calibrator`/`tslib` calibration tools and
`touchegg` multi-touch gestures with native package lists for APT, APK, Pacman,
DNF, Zypper and XBPS. Tap-to-click, tap-and-drag, natural scrolling, palm
rejection, disable-while-typing and a calibration matrix are stored in
`/etc/systui/touch.conf` and written to `/etc/X11/xorg.conf.d/30-systui-touch.conf`
and `/etc/udev/rules.d/99-systui-touch.rules` (so libinput picks up the same
calibration under Wayland). `SYSTUI_TOUCH_ROOT` or `SYSTUI_DESKTOP_ROOT` targets
a rootfs instead of the host. A `touch` utility bundle is also available under
Desktop environments and rootfs smart desktop utilities.

### iSH-AOK Tools

The main menu’s **iSH-AOK Tools** entry contains Ultimate Provision, Background
services and discovers runnable top-level files in `/AOK/tools` each time the
menu opens or redraws.
Tools are grouped into task-based submenus with descriptive names; unrecognized
new tools appear under Other. Provision scripts, data files, directories and
symbolic links are excluded. Selecting a tool lets you supply literal arguments
and review the command before
running it interactively; tools can make system changes with your current
privileges. If `/AOK/tools` is unavailable, Ultimate Provision and Background
services remain accessible.
`SYSTUI_AOK_TOOLS_DIR` overrides the directory, including for tests.

#### Background services

**iSH-AOK Tools → Background services** keeps the app running while it is in the
background; iOS suspends an app that has no background mode running. Two methods
are offered, each reached through a device node the app creates
(`UIBackgroundModes`: `location` and `audio`):

- **Location services** holds `/dev/location` open. An open read is what runs
  background location updates — AOK ships the same idea as its `runbg` service.
  iOS asks for location access the first time the node is read: allow it and
  choose *Always Allow* so updates continue while the app is off screen. The
  last fix is recorded in `/run/systui-aok-keepalive.fix`.
- **Silent audio** (best effort) writes zeros into `/dev/dsp`; nothing is
  audible, other audio keeps playing and no location access is needed. The
  app's suspend guard only counts location updates and its own Music player as
  keep-alives, so with this method it may still pause the guest filesystem in
  the background. Prefer location services for long-running jobs.

**Enable** installs the worker `/usr/local/lib/systui/ish-aok-keepalive.sh`,
writes the service definition for the detected init — an OpenRC script, a
systemd unit, a runit service directory, a SysVinit script, or (for the iSH
systemd compatibility launcher) an init script hooked into `/etc/rc.local` —
registers it for boot and starts it now. **Disable** stops the worker and
removes the autostart entry and service definition. Without a recognised init
system the worker still starts now and the menu says autostart is unavailable.
The method and state live in `/etc/systui/ish-aok-background.conf`; `status`
shows the worker, the device node, the last fix and the notes for the chosen
method.

[AOK-iSH build 566](https://github.com/emkey1/ish-AOK/releases/tag/builds/iSH-AOK_566)
(2026-11-24, source `d28604d0c40873f98f18a452df718878073aedf9`) renamed the app;
its tools still live under `/AOK/tools`. When present, **Root Filesystems → Set Up
Native Companion** prepares the Devuan 6 arm64 companion for packages, and
**Wayland and Desktop → Install Native Wayland Desktop** adds a desktop there.
Neither installs packages into the native root. **System and Session → SSH Account
Stash** accepts `list`, `save` or `restore`; the latter two can copy private keys.
These upstream tools require root for changes; systui does not elevate privileges.
Older builds do not gain placeholder entries for tools they lack.

### Rootfs → Containers & virtualization

Container runtimes and machine virtualization live under **Rootfs → Containers
& virtualization** (`src/features/133-rootfs-container-virt.sh`): Docker,
Podman, containerd/nerdctl, LXC, LXD, Incus, libvirt + QEMU/KVM, Waydroid,
Apptainer, bubblewrap and systemd-nspawn. Each entry installs the tool for the
host's package manager (or from its upstream channel), controls its service,
and exposes the options that tool actually reads — registry mirrors, insecure
registries, data-root, storage driver, log rotation, address pools, DNS,
live-restore, iptables, userns-remap, Podman graph/run root, OCI runtime,
cgroup manager and the API socket.

Settings are stored once, in systui's own config file (`cn_*` keys), and
rendered into the tool's native file: `/etc/docker/daemon.json`,
`/etc/containers/{registries,containers,storage}.conf`, `/etc/lxc/default.conf`,
`/etc/apptainer/apptainer.conf`. `daemon.json` is validated as JSON before
Docker is restarted. Rootless Podman gets `/etc/subuid`, `/etc/subgid`, linger
and fuse-overlayfs through **Configuration → Rootless**.

The same settings back **Rootfs → Distro managers**
(`src/features/134-rootfs-distro-managers-extended.sh`). Besides proot-distro,
chroot-distro, Distrobox, Toolbx, schroot, udocker, machinectl and arch-chroot,
the catalogue now includes podman, docker, LXC and Incus; Distrobox and Toolbx
call `cn_ensure_engine`, which detects a working engine, starts an installed
one, or installs rootless Podman instead of only printing a hint. Per-manager
configuration covers the rootfs store, run-as user, install prefix, image pull
policy, extra `create` arguments, LXC/Incus bridge and autostart, and a view of
every saved setting.

### Package search across every installed manager

`Packages -> Packages -> install`, `... -> search` and the catalogue's search
all run through one search box (`src/features/130-unified-package-search.sh`).
Instead of asking only the distro's own package manager, every manager
installed on the host is consulted: the native manager (apt/apk/pacman/dnf/
zypper/xbps/portage), apt-fast/nala, Flatpak, pip/pipx, npm/pnpm/yarn, Cargo,
RubyGems, Composer, Go modules, AUR helpers, Nix and Homebrew.

1. Type a name. Each manager's own index is queried (30 s cap per manager;
   `SYSTUI_PKG_SEARCH_TIMEOUT=0` disables it).
2. A preview lists what each manager found.
3. Pick the manager that should install it. Managers that did not claim the
   name are still offered as "search <manager> for <name>", and if nothing
   matches, the native install path is offered anyway.

Native results are filtered to exact-name hits (a full `apk search` dump would
bury the ecosystem matches) and ranked exact-first; on apt with `apt-file`,
hits show the program a package provides. The `Search managers` checklist
(`Packages -> search`) narrows the set of managers for the rest of the session.

### Provisioning Modules

#### `src/provision/provision-ultimate.sh`
Builds and configures a separate rootfs, installed as `systui-provision`:

```sh
systui-provision plan  --target /opt/rootfs/dev --distro debian
systui-provision apply --target /opt/rootfs/dev --distro debian \
    --hostname dev --user me --admin --ssh --yes
```

An empty target is bootstrapped first, an interrupted build is resumed, and an
existing guest is only configured. Alpine, Debian, Ubuntu, Devuan and Kali are
supported on the host's own architecture. Run it with `--help` for all options.

#### `src/provision/provision-legacy.sh`
Portable, single quick-setup path for Alpine, Arch, Debian, Devuan, and other
package-manager families (apt/apk/pacman/dnf/yum/zypper/xbps/portage), driven
by the package-manager family detected at runtime rather than a dedicated
script per distro. Installs the shared package set, sets timezone and locale,
creates the user account, configures sudo access, enables services, and
writes the MOTD/shell environment — with a skip-and-continue installer so one
unavailable package doesn't abort the whole run.

#### `src/provision/runtime.sh`
Shared, distro-agnostic helpers used by the provisioning path above: sshd
configuration with `sshd -t` validation, and a config-file loader
(`provision_load_config`) that snapshots and restores internal variables
(`LOGFILE`, `PM`, `DISTRO`, `PATH`, ...) so a sourced config file can never
override them.

## Installation Details

### What `install.sh` Does

1. **Detects package manager** (APT, APK, pacman, DNF, Zypper, XBPS, or Portage)
2. **Pre-installs the core dependencies declared in `share/systui-deps.tsv`**,
   without recommended/weak packages:

   | Tier | Contents |
   |------|----------|
   | `core` | bash, dialog, coreutils, grep, sed, gawk, findutils, diffutils, tar, gzip, bzip2, xz, unzip, ca-certificates, curl, procps, util-linux, less, ncurses |

   The extra and build tiers were removed: optional tooling, compilers and
   language managers are installed on demand from the menus (Packages →
   Managers) instead of up front. Packages a distribution cannot provide are
   located first and then **skipped with a report** — a missing package never
   aborts the install, and neither does a failed package-index refresh. Each run
   ends with a summary of what was skipped; set `SYSTUI_DEPS_STRICT=1` to make
   unavailable packages a hard error instead.

3. **Replaces managed project files** in `/usr/local/lib/systui/` with the latest copy
4. **Creates or replaces the executable** at `/usr/local/bin/systui`
5. **Creates man page** for documentation
6. **Verifies installation**

#### Dependency options

```bash
sudo ./install.sh                 # core dependencies + install
sudo ./install.sh --deps-only     # install dependencies, then exit
sudo ./install.sh --print-deps    # print the exact install command, change nothing
sudo ./install.sh --dry-run       # print the dependency plan, change nothing
sudo ./install.sh --no-deps       # skip dependency installation
```

`--print-deps` needs no root and no network: it detects the distribution and
prints the command you would otherwise type, e.g.

```sh
sudo apk add bash dialog coreutils grep sed gawk findutils diffutils tar gzip bzip2 xz unzip ca-certificates curl procps-ng util-linux util-linux-misc less ncurses
```

Environment overrides: `SYSTUI_DEPS_TIERS=core`, `SYSTUI_DEPS_DRY_RUN=1`,
`SYSTUI_PM_OVERRIDE=<pm>` to force a package-manager backend, and
`SYSTUI_DEPS_STRICT=1` to fail instead of skipping unavailable packages.

### Dependencies

Two files answer "what does systui need on this machine", and both are
generated/checked from the same source:

- **[`docs/DEPENDENCIES.md`](docs/DEPENDENCIES.md)** — the package map for every
  distribution, one-line install commands, and the commands each package must
  provide.
- **[`share/systui-deps.tsv`](share/systui-deps.tsv)** — the machine-readable
  manifest `install.sh` installs from.

```sh
sh tools/deps-verify.sh apt     # check the declared commands exist on this host
python3 tools/deps-audit.py     # audit the manifest, or --check in CI
```

A family cell may list several packages separated by `+` (Alpine ships
`util-linux` in `util-linux` + `util-linux-misc`); those are installed as
separate packages. Commands after a `|` in the `commands` column are advisory:
reported, never fatal.

`.github/workflows/deps.yml` installs the manifest set inside Debian, Ubuntu,
Alpine, Arch, Fedora, openSUSE and Void containers and runs
`tools/deps-verify.sh` in each, so a wrong package name fails CI instead of a
user's install.

Everything installed automatically from `share/systui-deps.tsv`:

**Core (required to start):**
- bash 4.0+, dialog
- coreutils, grep, sed, gawk, findutils, diffutils
- tar, gzip, bzip2, xz, unzip
- procps, util-linux (+ `util-linux-misc` on Alpine), less, ncurses
- curl, ca-certificates

**Installed on demand (menus install these when an action needs them):**
- git, wget, rsync, jq, openssh-client, iproute2, iputils, dnsutils, netcat, socat
- lsof, pv, tree, ncdu, tmux, nano, vim, neovim, micro, htop, ripgrep, fd, fzf, bat, eza
- w3m, lynx, most, zip, p7zip, zstd, strace, mtr, nmap, tcpdump, fastfetch, figlet
- python3, gnupg, file, which
- make, gcc, cmake, ninja, pip, python3-venv

## Usage Examples

### Basic Usage

```bash
# Run systui
sudo systui

# Navigate with arrow keys, Enter to select
Main Menu
  → iSH-AOK Tools
    → Ultimate Provision
      → Quick setup (install/update, review, and run)
      → Install or update Ultimate Provision
      → Configure quick-setup settings
      → Show status and current settings
      → Run Ultimate Provision now
      → Remove installed Ultimate Provision
```

### Quick System Setup

```bash
# On a supported Linux distribution
sudo systui
→ iSH-AOK Tools → Ultimate Provision → Configure quick-setup settings
→ Quick setup (install/update, review, and run)
```

Ultimate Provision configures the timezone, primary user, hostname, sudo policy,
terminal package set, services, Bash environment, Neovim, and tmux. It selects
distribution-specific packages and service names for APT, Alpine APK, Arch
pacman, Fedora/RHEL DNF or YUM, openSUSE zypper, Void XBPS, and Gentoo Portage.
Unavailable packages are reported and skipped without stopping the run.

## Configuration

### User Configuration

Configuration stored in `~/.systui/config`:

```bash
# Set timezone preference
systui-config-set "timezone" "America/New_York"

# Set preferred shell
systui-config-set "shell" "bash"
```

### System-Wide Configuration

Location: `/etc/systui/config`

```bash
# Default distro preferences
default_timezone=America/Los_Angeles
enable_services=true
install_docs=true
```

## Adding Features

### Create a New Feature Module

1. Create the file in `src/features/` named `NNN-slug.sh`, where `NNN` is the
   load-order number (the next free ordinal, three digits) and `slug` says what
   the module does — e.g. `137-battery-status.sh`.
2. Define its functions. Do not `export -f` them: features share one Bash
   process and exported function bodies consume iSH-AOK's small ARG_MAX.
3. Add the filename to `src/features/.load-order` at the position it must load
   in. The manifest, not the filename sort, is authoritative — a later entry
   overrides an earlier definition of the same function.

```bash
#!/bin/bash
# systui — My Feature

menu_myfeature() {
    local choice
    choice=$(tui_menu "My Feature" "Description:" \
        option1 "First option" \
        option2 "Second option" \
        back    "Back") || return

    case "$choice" in
        option1) do_something_1 ;;
        option2) do_something_2 ;;
        back)    return ;;
    esac
}
```

4. Call it from the menu that owns the entry (e.g. `tui_call_menu
   menu_myfeature "My Feature"` in the section's menu function).

### Adding a New Distro

`provision-legacy.sh` provisions by detected package-manager family, not by
a per-distro script, so a new distro usually needs no new provisioning code —
only:

1. Update `detect_distro()` / `detect_pm()` in `src/core/config.sh` if the
   distro isn't already recognized.
2. Extend the package-name map in `src/core/common.sh` if it needs
   distro-specific package names.
3. Add any distro-specific package-manager branch to
   `src/provision/provision-legacy.sh` if its family isn't already handled
   (apt/apk/pacman/dnf/yum/zypper/xbps/portage).

## Troubleshooting

### "Command not found: dialog"

```bash
# Install dialog
sudo apt install dialog        # Debian
sudo apk add dialog            # Alpine
sudo pacman -S dialog          # Arch
sudo dnf install dialog        # Fedora
```

### "Must run as root"

```bash
# Run with sudo
sudo systui
```

### "Package not found"

- Check `/tmp/systui.log` for details
- Package mapping in `src/core/common.sh` may need updates
- Some packages have distro-specific names

### Provisioning failed

1. Check log file: `cat /tmp/systui.log`
2. Check internet connectivity
3. Verify distro is supported
4. Try again (scripts are idempotent)

## Development

### Project Structure Rationale

- **Modular design** → Easy to test, extend, maintain
- **Function-based** → No class complexity, pure bash
- **Logging everywhere** → Debug issues easily
- **Consistent patterns** → Similar code style throughout

### Code Style

- Use `#!/bin/bash` (bash-specific features OK)
- Export functions: `export -f function_name`
- Log important operations: `log "message"`
- Validate input in functions
- Use `set -e` to catch errors
- Comment complex logic

### Testing

```bash
# Syntax check
bash -n src/core/config.sh
bash -n src/core/tui-widgets.sh
bash -n src/core/common.sh
bash -n src/features/003-rootfs.sh

# Rootfs backend tests
bash tests/test-rootfs-backends.sh

# Full test
sudo ./install.sh
sudo systui
# Test menu navigation and features
```

## Performance

- **Startup:** < 1 second
- **Menu navigation:** Instant
- **Provisioning:** 5-15 minutes (depends on distro and internet)
- **Memory:** < 10 MB
- **Disk:** < 5 MB (project files)

## Supported Distributions

| Distro | Version | Init | PM | Status |
|--------|---------|------|----|----|
| Alpine | 3.23+ | OpenRC | apk | ✓ Supported |
| Arch | Current | systemd | pacman | ✓ Supported |
| Debian | 12+ | systemd | apt | ✓ Supported |
| Devuan | 6+ | sysvinit | apt | ✓ Supported |
| Ubuntu | 22.04+ | systemd | apt | ✓ Compatible |
| Fedora | 38+ | systemd | dnf | ✓ Partial |

## Known Limitations

1. **Feature modules not yet implemented** — Shells, repos, rootfs planned
2. **Offline provisioning** — Requires internet for package downloads
3. **Non-interactive provisioning** — TUI always shown (but scriptable via env vars)
4. **Limited customization** — Edit scripts for fine-grained control

## Future Enhancements

- [ ] Feature modules (shells, repos, rootfs)
- [ ] Fedora/RHEL/CentOS support
- [ ] Configuration file support
- [ ] Package version pinning
- [ ] Automated testing suite
- [ ] Plugin system
- [ ] Cloud-init integration
- [ ] Backup/restore functionality

## License

Free and open for use, modification, and distribution.

## Support

- **Documentation:** See `/usr/local/lib/systui/docs/`
- **Log file:** `/tmp/systui.log`
- **Man page:** `man systui`

## Version History

- **1.0.0** (2026-07-29) — Initial release
  - Modular architecture
  - Multi-distro provisioning
  - TUI framework
  - Alpine, Arch, Debian, Devuan support

---

**Happy provisioning!** 🚀

For detailed architecture, see `docs/ARCHITECTURE.md`  
For the feature-module workflow, see [Adding Features](#adding-features).

## Expanded Software Catalogue

The package catalogue now includes:

- 17 software categories covering terminal tools, development, networking,
  security, monitoring, servers, containers, backups, multimedia and more.
- Curated one-click collections for iSH-AOK essentials, development stacks,
  servers, networking, security and backup environments.
- Bulk package-list export/import and bulk removal.
- Package health checks, orphan detection, cache cleanup and integrity checks.
- Rich package pages with install, remove, reinstall, metadata, installed-file,
  version-hold and package-integrity actions.
- Package-name translation for APT, APK, Pacman and DNF environments.

## Expanded rootfs and package management

- Guided backend selection with Automatic or explicit choices: mmdebstrap,
  debootstrap, cdebootstrap, qemu-debootstrap, and multistrap for Debian-family
  roots; pacstrap or the official bootstrap tarball for Arch; and the native
  APK, DNF, Zypper, stage3, or Void tarball backend for other distributions.
- The backend menu is driven by `rootfs_backend_catalog`, the single source of
  truth for which tool can bootstrap which distribution. Target architecture is
  chosen first (step 2), so the menu lists only backends that are compatible
  with the selected distro *and* architecture *and* installed on this host.
  Anything compatible but missing is reported as a "what to install" hint
  rather than offered as a choice that fails after selection. `qemu-debootstrap`
  therefore appears only for foreign-architecture targets on hosts that still
  ship it; Arch x86_64 gets pacstrap, ARM goes through Arch Linux ARM, and
  RISC-V (riscv64) through the archriscv port's rootfs tarball.
- Backend-specific configuration menus cover variants/flavours, components,
  bootstrap include/exclude lists, keyrings, merged `/usr`, execution modes,
  documentation/locale pruning, cdebootstrap configuration directories and
  authentication, and generated or custom multistrap configurations.
- Backend settings are persisted in `.systui-backend.conf` inside the build so
  interrupted rootfs generation resumes with the same tool configuration. They
  can be edited later through Rootfs → Manage → Configure bootstrap backend.
- Repository-backed, SPACE-selectable release discovery with offline fallbacks.
- Expanded minimal, workstation, development, server, web, and security presets.
- Profile-based custom package installation and additional individual packages.
- In-rootfs locale, timezone, shell, editor, SSH, services, package update/upgrade, cleanup, machine-id, and mount-helper configuration.
- Rootfs management exposes the same post-build configuration controls.
- **System Configuration → System basics** covers the host settings that have
  no section of their own — hostname, timezone and the full system scan. Each
  top-level section (Packages, Shells, Editors, File managers, Network,
  Services, Users, Storage) is reached directly from the System Configuration
  menu.
- Midnight Commander is available under System Configuration → File managers,
  with a sectioned configuration editor, skin management and an `mcd` shell
  wrapper that returns the shell to the directory you were browsing. mc has no
  plugin API in the lf/yazi sense, so the add-on manager handles what the
  ecosystem actually ships — skins from upstream and community repositories —
  and links cloned `.ini` files into `~/.local/share/mc/skins` where mc looks
  for them.
- **Rootfs → Ahead-of-time JIT** provides the AArch64 Linux-host AOT pipeline
  for [rcarmo/ios-linuxkit](https://github.com/rcarmo/ios-linuxkit) — the iSH fork
  that runs an AArch64 Linux userland as a command-line process on an AArch64
  Linux host. The AOT CLI workflow is distinct from the iOS app: the upstream
  Xcode bridge disables the native JIT/AOT backend. The manager covers:
  check out the source with submodules, check and install the build
  dependencies against the detected package manager, build the release or debug
  runtime, download a guest root filesystem, import it with `fakefsify`, **export
  it back to a portable tarball with `unfakefsify`** (with the quiescence and
  `meta.db`/WAL/SHM caveats stated up front), and run guest shells or commands.
  - **Guest root filesystems — any distribution.** *Add an image* offers
    Alpine (the pinned release, the newest stable branch or edge), a catalogue
    of official archives (Alpine, Arch Linux ARM, Void, Gentoo stage3, openSUSE
    Tumbleweed), the whole arm64 **Linux Containers** catalogue (Debian, Ubuntu,
    Fedora, Rocky, Alma, Kali, Arch, … release → variant → newest build), a
    local tarball, or any URL. Every entry ends in the same path: download,
    SHA-256 check against the published checksum, ELF-header architecture probe
    (busybox, `usr/bin/env` or `/bin/sh`, so a Debian image without busybox is
    still read correctly), then an atomic import. Because `fakefsify` reads a
    gzip'd tar only, an `.xz`/`.zst`/`.bz2`/plain-tar archive is converted once
    beside the download; and an archive whose PAX headers mark names as UTF-8
    (Debian and Ubuntu ship a Hungarian CA certificate that libarchive refuses
    to convert) is re-packed losslessly to GNU/ustar first. Nothing is
    downloaded from a URL the index did not actually list, and a pinned archive
    the mirror no longer serves resolves to the newest release instead of
    dead-ending.
  - **Host integration** — `ISH_BIND_MOUNTS` with per-entry validation (both
    paths absolute, host path must exist, `:ro`/`:rw` shown), and explainer
    pages for the native-offload contracts and the opt-in route-netlink switch
    (`ISH_NETLINK_STUB=1`), including what netlink deliberately does not do.
  - **Validation** — the focused gate list taken from the checkout's own
    `Makefile`, runnable in one pass with the release/debug runtime coverage
    gates, plus the failure rules and cold-cache timeout trap.
  - **Diagnostics** — every documented `ISH_*` tracing/statistics variable and
    the guest compatibility defaults (`GODEBUG`, `GOMAXPROCS`, the JSC/Node
    settings), the known-limits summary, and a full host report.
  - **Application bundle and releases** — version and Apple build-number fields
    read from `app/AppARM64.xcconfig` and the project file, the bundle
    identifier, the effective packaging rootfs pin, tag provenance, the Xcode
    build path with its requirements, and the gadget-guard gate.
  - **AOT JIT** — its own front-door entry, guided first: one wizard runs
    source setup → gadget build → recorder build → training guest → guest
    packages → record → link → validate, and stops at the first failure with the
    stage named. *Stages* runs any single step to resume, *Toolchain* holds the
    workspace paths, the Bun workspace, the recorder build and the gates, and
    *About* carries the pipeline description and the honest limits (images are
    not executable on iOS today; no scheme enables the backend).
  Settings — repository, branch, directories, default image, root filesystem
  pin, bind mounts, the netlink switch and the preferred runtime — live in
  `/etc/systui/ios-linuxkit.conf`, and the checkout's own
  `app/GuestARM64.xcconfig` is used as the pin when present. The manager states
  its limits instead of offering dead actions: the Linux-host build targets
  AArch64, Xcode and signing cannot run here, and the runtime cannot be executed
  from the iOS sandbox because a sideloaded app cannot spawn processes.
- **Rootfs → Bedrock-AOK** opens the Bedrock-AOK management menu; it is no
  longer injected into the main menu. Rootfs → Ahead-of-time JIT provides
  source/dependency setup, persistent path configuration, gadget and recorder
  builds, guest preparation, recording, linking and upstream validation. It
  requires a compatible AArch64 Linux host and a supported checkout; generated
  artifacts alone do not prove validation, and it does not enable iOS-app JIT.
- **Rootfs → Chroot workbench** works on *any* rootfs directory, not just builds
  under `$ROOTFS_BASE`, including trees unpacked from a third-party tarball:
  - Selectable execution engine — `chroot`, `proot` (no root required),
    `systemd-nspawn`, or `unshare` — with foreign-architecture targets routed
    through `qemu-user-static` automatically. The engine determines the mount
    strategy: only `chroot` gets real kernel mounts, because proot binds in
    userspace and nspawn/unshare own their namespaces.
  - Persistent bind mounts stored in the rootfs's own
    `/etc/systui-chroot.conf`, so they travel with the tree. Sources must be
    absolute and existing, and targets may not contain `..`.
  - Mount management driven by `/proc/mounts` rather than session bookkeeping,
    so mounts left behind by a crash or made by hand are still found. Detach
    runs deepest-first and falls back to a lazy unmount for busy paths.
  - Packing verifies the tree is fully unmounted first. Archiving a rootfs with
    `/proc` or `/dev` still bound captures the *host's* virtual filesystems —
    in testing, 113 host `/dev` entries versus 2 for a clean tree. Optional
    excludes cover package caches, logs, `/tmp`, systui state and shell
    history, with an optional SHA-256 checksum alongside the archive.
  - Unpack a tarball into a new directory to start the modify/repack cycle.
  - Menus use `tui_menu_no_tags`, so internal selection tags are never shown.
- **Rootfs → Distro managers** integrates `proot-distro`, `chroot-distro`,
  `distrobox`, Toolbx, `schroot`, `udocker`, `machinectl` and `arch-chroot`.
  These are *not* bootstrap backends: they own their own rootfs store and ship
  one pinned version per distribution, so the builder's target, release, mirror
  and architecture steps do not apply to them.
  - Each manager can be **installed from systui** — via its native package
    where one exists, or from upstream (`termux/proot-distro`, the distrobox
    installer, `pip` for udocker). `chroot-distro` is a Magisk/KernelSU module
    for rooted Android and cannot be installed non-interactively, so systui
    shows what to flash instead of pretending otherwise.
  - **Available distributions are parsed from each tool's own output** rather
    than hardcoded: `proot-distro`'s `Alias:` blocks and `chroot-distro`'s bare
    identifier list are handled separately, with a generic fallback and a
    manual-entry escape hatch.
  - **Configurable per manager**: rootfs store location (auto-detected, with a
    manual override for relocated stores), the unprivileged user to run as, and
    the prefix used for upstream installs.
  - "Open in workbench" hands the resulting tree to the chroot workbench for
    modification and packing. `proot-distro`, distrobox, Toolbx and udocker
    refuse to run as uid 0, so systui drops to a normal user when invoking them.
- Additional bootstrap backends: `bdebstrap` (YAML-driven mmdebstrap wrapper,
  Debian family), `rinse` (bootstraps RPM distributions *from* a Debian host,
  covering the case `dnf --installroot` cannot), `alpine-chroot-install`
  (upstream's own installer; native architecture only, so cross-architecture
  Alpine roots stay on the `apk.static` backend), and `archriscv-tarball`
  (the Arch Linux RISC-V port, for riscv64 Arch targets).
- **riscv64 (RISC-V 64-bit) targets** are supported wherever an upstream
  repository actually exists: Debian (trixie+), Ubuntu (ports), Alpine
  (v3.21+), Gentoo, Devuan (ceres only), openSUSE Tumbleweed (ports), and
  Arch via the archriscv port. Fedora, Kali, Void and Bedrock do not publish
  riscv64 packages/installers, so riscv64 is not offered for them. Foreign
  riscv64 builds route chroot steps through `qemu-riscv64-static`
  automatically, like the other foreign architectures.
- `tar.gz` is the default build and management compression format.
- System Configuration → Packages begins with Package Managers, followed by Repositories and Catalogue.
- System Configuration → System basics → System scan provides full system reports, hardware/software inventories and the package/file query menu.
- Package-manager configuration covers APT, apt-fast, Nala, pip, pipx, Flatpak, Snap, Cargo, npm, pnpm, and Yarn.
- Additional iSH-AOK, memory, writeback, tmpfs, and DNS-cache performance controls.
  Each persisted `sysctl` key is written by exactly one file under
  `/etc/sysctl.d/`, so no two Performance entries can override each other.
- Rootfs backend prerequisites remain optional; the minimal `install.sh` does
  not install them. They are checked *before* the backend menu is drawn, so an
  unavailable tool is never offered.
- Menu cancellation paths return to their parent menu instead of propagating a fatal status.

## Additional rootfs distributions

Kali Linux, openSUSE Leap, openSUSE Tumbleweed, and Gentoo stage3 are available from the Rootfs Builder.

## System Health

The main-menu **System Health** section replaces the former log viewer and provides:

- Quick health dashboard
- Full exportable health reports
- Package integrity and dependency checks
- Storage, filesystem, inode, and mount checks
- Failed/crashed service detection
- Network, route, resolver, and listening-port checks
- Security configuration audit
- CPU, memory, process, zombie, and kernel-warning checks
- Conservative package repair, cleanup, SSH validation, and fstab validation

The internal operation log remains available at `/tmp/systui.log` for command diagnostics.

## Awesome Linux catalogue

The Awesome Linux menu synchronizes the upstream software list and rebuilds it
as a 26-group catalogue. All 1,235 current software entries are retained under
stable categories such as Audio & Music, Development, Gaming & Emulation,
Security, System Utilities, and Terminal & CLI. Documentation-only sections,
including “Unsure how to contribute?”, contribution guidelines, news, Reddit,
contributors, and licensing, are excluded and cannot appear as installable
categories. Existing caches are automatically reparsed when the taxonomy
version changes. Nested category menus use independent state, so returning from
a subcategory cannot corrupt its parent menu. Project installer scripts are
generated only after a project is selected, keeping first launch and catalogue
refresh responsive.

## Package and shell menu organization

System Configuration > Packages now contains Package Managers, Repos, Catalogue, Packages, and Advanced. Native install, remove, search, information, installed-package listing, hold, update, and cleanup actions are grouped under the Packages submenu.

APT repository management covers `/etc/apt/sources.list` and
`/etc/apt/sources.list.d/`. Three add paths sit behind
*Repositories* → sources:

- **Distro Repos** writes the *official* repositories in the format the host
  actually uses, so it is no longer an APT-only feature:
  - APT (Debian, Devuan, Ubuntu, Kali) — isolated
    `systui-distro-<distro>-<release>.list` files, after a SPACE-to-select pass
    over release, components, pockets/suites and package types (`deb`,
    `deb-src`). Cross-distribution entries are allowed but ask first. Each line
    carries `[signed-by=...]` when the matching archive keyring is installed.
  - Alpine (`apk`) — a managed block in `/etc/apk/repositories` for
    `main`/`community` on the host's own branch plus `edge/testing`,
    `edge/main`, `edge/community` when asked for. The mirror already configured
    is reused instead of being replaced.
  - Arch (`pacman`) — sections in `/etc/pacman.conf` are enabled by
    uncommenting them and disabled by commenting them, never appended: pacman
    refuses two sections with the same name.
  - Fedora/RHEL (`dnf`) — official repo IDs are toggled through
    `dnf config-manager --set-enabled/--set-disabled`, so nothing is duplicated
    in `/etc/yum.repos.d`.
  - openSUSE (`zypper`) — repos toggled with `zypper modifyrepo --enable/--disable`.
  - Void (`xbps`) — a drop-in `/etc/xbps.d/00-systui-distro.conf` for
    `base`, `nonfree` and `multilib` on the libc the host runs.
  - Gentoo (`portage`) — `/etc/portage/repos.conf/systui-gentoo.conf` with an
    rsync or git sync-uri for `[gentoo]`.

  Managed blocks are rewritten wholesale between `# >>> systui distro repos >>>`
  markers, so re-running an option never stacks entries and hand-written lines
  elsewhere in the file are left alone.
- **Popular repositories** is a category-first checklist (development,
  infrastructure, databases, browsers, desktop, media, cloud) over 40 curated
  third-party repositories — Docker, VS Code, nginx, PostgreSQL, MariaDB/MySQL,
  MongoDB, Redis, NodeSource, Sury PHP, Kubernetes, Grafana, Jellyfin,
  Tailscale, ZeroTier, Steam, Wine, GitLab CE, Temurin JDK, LibreWolf, Microsoft
  Edge and more. Keys are downloaded to
  `/etc/apt/keyrings/systui-<name>.gpg`, validated, and the entry is
  written to `/etc/apt/sources.list.d/systui-<name>.list`; a repository whose key
  cannot be fetched is skipped rather than written unsigned. The same menu has
  native lists for `dnf`, `zypper`, `pacman` (multilib, Chaotic-AUR, BlackArch,
  CachyOS, EndeavourOS, archlinuxcn, ArcoLinux) and `apk`.
- **PPAs** (Ubuntu-family) is SPACE-to-select and grouped by category
  (development, servers & networking, browsers, desktop & drivers, media &
  gaming, security) over 37 well-known Launchpad archives, with an *All* entry
  for one flat list. *Search Launchpad* parses
  `launchpad.net/ubuntu/+ppas?name_filter=…` (cached for a day), decodes the
  HTML entities Launchpad emits, ranks matches by their published binary count
  (its only popularity signal), lists up to 40, and adds every selected PPA in
  one pass. `add-apt-repository` is used when present; otherwise the sources
  entry and the signing key (fetched by fingerprint from
  `keyserver.ubuntu.com`) are written directly, so PPAs also work without
  `software-properties-common`.

*Signing keys* is requirement-driven rather than a flat list of distros. It
reads the sources actually configured on the machine
(`/etc/apt/sources.list`, `/etc/apt/sources.list.d/*.list`, `*.sources`), maps
each official URL to its distribution, and lists **REQUIRED** first,
pre-selected — those are the entries whose missing keyring makes
`apt-get update` fail with `NO_PUBKEY`. Everything else stays available for
preparing a future repository. Keyrings are fetched from the distribution's own
repository (never a mirror or third party) and their URL plus SHA-256 are
recorded next to the keyring. After an install, existing systui-written entries
gain the matching `[signed-by=...]`, merging into an option group they already
have (`[arch=amd64]` becomes `[arch=amd64 signed-by=...]`) instead of adding a
second bracket group; entries that already pin a keyring and hand-written files
are left untouched. `Distro Repos` runs the same check before writing a file:
if the archive keyring is missing it is installed first, and an entry is never
written unverifiable. A *status* entry in the same menu prints, per distro,
whether the keyring your sources need is present.

System Configuration > Shells separates Managers from Plugins. The manager list
contains **every shell systui knows** — Bash, Zsh, Fish, Nushell, POSIX sh
(dash/ash/yash), Korn shell (ksh/mksh), tcsh/csh, Elvish, Xonsh, PowerShell and
Niu (niubash) — and each entry opens the **same manager surface**:
install/reinstall (with per-distro package names, pip for xonsh, a GitHub-release
installer for PowerShell, and the niubash release/bundle installer for niu),
uninstall, set as the default login shell, that shell's
configuration files, its plugin integration, its alias dialect, plus its own
plugin framework when it has one (oh-my-bash, Bash-it, ble.sh, oh-my-zsh, zinit,
awesome-zsh-plugins, Fisher, nushell plugins, oh-my-niu). There is no separate
"More shells" install-only list any more. Cross-shell plugins include Starship,
fzf, completion packages, zoxide, Atuin, direnv, Carapace, syntax highlighting,
and autosuggestions.

### niubash (niu)

[niubash](https://github.com/unixwin/niubash) is a Bash-compatible shell that is
native on Windows (rubash engine + winuxcmd, no WSL and no MSYS emulation). systui
manages it exactly like the other Bash-family shells: `~/.niubashrc` (and the
legacy `~/.winshrc`) in the config-file menu, validated with `niu -n` when niu is
installed and `bash -n` otherwise, the POSIX alias dialect, and the Bash-form
integration lines for Starship, zoxide, direnv and fzf.

Install (Shells ▸ Niu (niubash) ▸ Install) offers the GitHub release payload for
Windows x64 or ARM64 (unpacked into `~/.niubash/niubash`), a Cargo build from
source, and the framework bundle. The payload is Windows-only — on a non-Windows
host systui says so instead of pretending otherwise, and still configures the rc
file and the plugins.

**oh-my-niu / oh-my-winuxsh** ([unixwin/oh-my-winuxsh](https://github.com/unixwin/oh-my-winuxsh))
is the plugin framework, and Shells ▸ Niu ▸ Plugins ▸ framework (or ▸ Plugins ▸
GitHub catalogue) is where it is installed from: the released bundle is
downloaded, its published `sha256` is verified, it is unpacked into
`~/.niubash/oh-my-niu`, and the loader line is written into `~/.niubashrc` inside
a removable systui block. The plugin choices are **parsed from GitHub**: the
bundle repository's git tree lists every `plugins/<name>/plugin.toml` (plugins,
prompt packs and themes) and its `index.toml` supplies the kind, category and
summary. The selection is written back as one managed block

```bash
# >>> systui niu plugins >>>
NIU_PLUGINS=(prompt-core git docker zoxide)
NIU_THEME=minimal
NIU_THEME_PLUGIN=theme-minimal
# <<< systui niu plugins <<<
```

so the framework keeps loading the same plugins the menu shows. With no network
and no bundle the built-in pack list from `index.toml` is used, so the menu never
depends on GitHub being reachable.


### Shell plugin configuration managers
System Configuration > Shells > Plugins now opens a per-user manager for each plugin. Starship, fzf, completions, zoxide, Atuin, direnv, Carapace, Zsh syntax highlighting, and Zsh autosuggestions include install/remove actions, shell integration, editable configuration, status inspection, and cleanup controls.

The **awesome-zsh-plugins catalogue** (Plugins ▸ awesome-zsh-plugins catalogue) exposes a curated subset of [unixorn/awesome-zsh-plugins](https://github.com/unixorn/awesome-zsh-plugins) — about 75 plugins grouped by category (navigation, history, git, completion, vi-mode, aliases, prompt widgets, language tooling, misc). Plugins can be installed into oh-my-zsh (`custom/plugins` + `plugins=()`), zinit (`zinit light` lines), or plain Zsh (`~/.local/share/zsh-plugins` + auto-detected `source` lines). The oh-my-zsh external and zinit popular catalogues were also enriched with top picks from the list.

## Terminal file managers

`System Configuration > File Managers` manages terminal file managers and their user configuration:

- lf
- tere
- Yazi
- Ranger
- nnn
- Vifm
- Broot
- xplr

Each entry supports installation/removal, a recommended starter configuration, direct configuration editing, launching, and a GitHub-backed add-on manager. Add-ons are installed per user under the applicable `~/.config` directory; custom Git repositories are also supported.

## Updating

From a Git checkout:

```bash
sudo ./update.sh
```

After installation, the same updater is available globally:

```bash
sudo systui-update
```

The updater replaces the local tree with a fresh `main` clone (fixed root-owned checkout at `/var/lib/systui/source`) and then reruns `install.sh`, which pre-installs the full dependency manifest before the new tree is used.

Options: `--minimal` (core dependency tier only), `--dry-run` (print the clone/install/dependency plan and exit without touching anything), `--no-deps` (skip dependency installation), `--force` (accepted for compatibility; updates are always full replacements).

## RootFS additional package catalogue

The RootFS Builder now opens a categorized package catalogue after preset selection. It supports space-to-select package lists, reusable rescue/developer/server/network/container/diagnostic presets, catalogue search, manual native package names, selection review, and de-duplication. Canonical package names are translated through the existing Alpine, Arch, Fedora, and Void package maps where available.

### Shell configuration and aliases

`System Configuration → Shells` opens the shell menu directly — no wrapper
screen in front of it:

- **Shell managers** — one list of every shell systui knows (Bash, Zsh, Fish,
  Nushell, POSIX sh, Korn shell, tcsh/csh, Elvish, Xonsh, PowerShell, niubash)
  with per-shell managers for configuration files, plugins, aliases, install,
  default shell, framework and advanced settings. The same menu leads to
  **Shell Managers** (shells, tmux, shell runtime commands, login accounts and
  the Init manager).
- **tmux** — opens the consolidated tmux manager (install/update, catalogue
  with themes/tools/status bar, TPM, config, sessions).
- **Readline / `/etc/inputrc`** — opens the system Readline layer of the key
  mapping manager (preset mappings, add a mapping, edit, view), the same
  actions offered for the per-user Bash/Zsh/Fish layers.
- **Set default shell** — one setter for every entry point: it lists the shells
  present in PATH plus executable shells registered in `/etc/shells`, offers to
  register the chosen shell in `/etc/shells`, and applies it with `usermod -s`
  (or `chsh -s`).
- **Shell config files** — every file of every shell systui knows, chosen from a
  shell-then-file menu: Bash (`.bashrc`, `.bash_profile`, `.bash_login`,
  `.bash_logout`), Zsh (`.zshrc`, `.zprofile`, `.zshenv`, `.zlogin`, `.zlogout`),
  Fish (`config.fish`, `conf.d/systui.fish`), Nushell (`config.nu`, `env.nu`,
  `login.nu`), POSIX sh (`.profile`), Korn shell (`.kshrc`, `.mkshrc`),
  tcsh/csh (`.tcshrc`, `.cshrc`, `.login`, `.logout`), Elvish (`rc.elv`), Xonsh
  (`rc.xsh`), PowerShell (`profile.ps1`, `Microsoft.PowerShell_profile.ps1`),
  niubash (`.niubashrc`, `.winshrc`) and
  Readline (`.inputrc`). Common settings are selected with SPACE and written into
  a removable systui-managed block **in that shell's own syntax** (tcsh `setenv`,
  Elvish `set E:…`, Xonsh `$VAR`, PowerShell `$env:VAR`, ksh `HISTSIZE`, POSIX
  exports), and syntax validation uses the shell's own parser — `bash -n`,
  `sh -n`, `ksh -n`, `zsh -n`, `fish -n`, `tcsh -n`, `nu -n`, `niu -n` (niubash
  rc files, falling back to `bash -n`), or the PowerShell
  AST parser. Custom entries, backups, direct editing and viewing are available
  for every file.
- **Alias dialects** — the alias manager keeps one POSIX master file and
  regenerates a dialect for every shell family: POSIX/Bash/Zsh/ksh, Fish, tcsh
  (`alias x "cmd"`), Nushell (`alias x = cmd`), Xonsh (`aliases['x']`), Elvish
  (`fn x {|@a| e:cmd $@a }`) and PowerShell (`function x { cmd @args }`), each
  sourced from the rc file of the shells that are actually installed.
- **Plugin integration for every shell** — the plugin managers resolve the right
  rc file and use the right "load this file" syntax per shell instead of writing
  POSIX `. file` lines everywhere, the status view reports across all of them,
  and an **All-shell integration** action writes one tool's init line (Starship,
  zoxide, Atuin, direnv, Carapace, fzf) into every selected shell — including
  tcsh, Nushell, Elvish, Xonsh and PowerShell. A **Custom plugin source** action
  integrates any file or GitHub project into any shell, resolving the project's
  entry file (or explaining that it has none) rather than adding a broken line.
- **Alias manager** — installs aliases from a catalog, adds or replaces custom aliases, removes aliases, imports existing alias definitions, validates syntax, and generates Fish-compatible aliases. Managed aliases are stored under `~/.config/systui/` and sourced from supported shell files.



## Expanded system configuration

- Shell plugin catalogue for Bash, Zsh, and Fish GitHub projects with installation, updates, and shell integration, plus per-shell integration lines for the cross-shell tools on every shell the tool manages (the catalogue also accepts any other shell id, cloning into a per-shell directory and using that shell's own source syntax; for niu it also installs the oh-my-niu bundle and enables its plugins from the bundle repository's `index.toml` and `plugins/` tree).
- Expanded GitHub add-on catalogues and update/status management for terminal file managers.
- Full OpenSSH server configuration for authentication, access controls, keys, forwarding, keepalives, SFTP, banners, host keys, logs, and validation.
- Additional iSH-AOK compatibility, storage, cache, logging, shell, APT, and capability-report tuning.

## Ultimate Provision

Beyond install/configure/run, the Ultimate Provision menu exposes the parts of
the run that were previously fixed in the script:

* **Package set** — *extra packages* are added to the distribution's list and
  *excluded packages* are dropped from it, using the host's own package names
  (`EXTRA_PKGS`, `SKIP_PKGS` are passed to the script).
* **Service configuration** — the enable/start pass (rsyslog, ssh, cron, chrony)
  can be skipped, which is what containers and emulated hosts usually want
  (`SKIP_SERVICES=1`). Configuration files are still written.
* **Preview** — runs the tool with `PROVISION_DRY_RUN=1`, printing the package
  list and the settings it would use, and changing nothing.

### Why provisioning no longer gets stuck

Every step that can block goes through one bounded runner, so a single wedged
child can no longer freeze the whole run:

* **stdin is detached** (`/dev/null`) for every package and service command, so a
  maintainer script, a licence/GPG prompt or a compatibility launcher asking a
  question gets EOF instead of waiting for input that will never arrive.
* **every step has a wall-clock limit**, enforced by a watchdog subshell rather
  than by coreutils `timeout`, so it also works on hosts where `timeout` is
  missing or cannot kill a wedged child. A step that reaches its limit is
  terminated, reported, and the run continues (exit status 124, the same
  convention as `timeout`).
* **long steps print a heartbeat** (`... still running (120s): apk add ...`), so
  slow-but-alive is visibly different from hung.
* **the init system is detected by inspection only.** The old SysVinit probe ran
  `/sbin/init --version`; on iSH-AOK `/sbin/init` is a live PID-1 supervisor
  (systui's systemd compatibility launcher), so the probe started a real init and
  then blocked forever — provisioning froze before printing its first status
  line.
* **the per-package fallback reports its position** (`[12/89] curl`) and stops
  after `PROVISION_MAX_CONSECUTIVE_TIMEOUTS` (default 3) timed-out operations in
  a row, instead of grinding through the whole list against a wedged package
  manager.
* **service activation is bounded too** (60–90 s per service), so a hanging
  service manager cannot freeze the final step.

Knobs, passed through the environment like the settings above:
`PROVISION_HEARTBEAT=<secs>` (0 disables the heartbeat),
`PROVISION_TIMEOUT_MAX=<secs>` (caps every limit, useful for tests),
`PROVISION_MAX_CONSECUTIVE_TIMEOUTS=<n>`, `PROVISION_SKIP_FILTER=1` (do not
pre-verify package names), `PROVISION_PACMAN_SYSUPGRADE=0` (Arch: skip the refresh
instead of upgrading the whole system), `PROVISION_TOTAL_TIMEOUT=<secs>` (whole-run cap applied
by the menu, default 21600; 0 disables), and `PROVISION_NO_TIMEOUT=1` (run steps
in the foreground and block — debugging only).

Two more things the audit fixed:

* **package names are verified before the bulk install.** The bulk transaction is
  all-or-nothing, so one name the index does not know (renamed, release-specific,
  or living in an overlay) used to throw the whole list into the per-package pass.
  Unknown names are now dropped up front and listed.
* **sshd hardening can no longer lock you out.** The in-place path keeps a
  timestamped backup and restores it when `sshd -t` rejects the result; the
  drop-in path removes its fragment on the same failure. The advertised daily
  maintenance job also exists now (package-cache trim, `/tmp` tidy, one-line
  disk record), registered with `/etc/periodic/daily` on Alpine and
  `/etc/cron.daily` elsewhere.


Settings persist with the other provision options in
`/etc/systui/provision-ultimate.conf`. Install status is compared against the
*patched* payload, so a freshly installed tool reports **installed (current)**
instead of looking perpetually out of date (the installer applies compatibility
patches, so a plain byte comparison with the bundled script could never match).

## Startup performance

systui loads ~126 feature modules at start. Three things dominated that cost on
constrained hosts, and all three are now addressed:

1. **Export scrubbing is batched.** The loader used to re-enumerate the whole
   function table after *every* feature (tens of milliseconds each once ~1500
   functions exist). It now scrubs every `SYSTUI_SCRUB_INTERVAL` features
   (default 4) plus a final pass. Measured on an iSH-AOK host with ARG_MAX
   128 KiB: interval 1 → 8.7 s startup and a 1% peak environment; interval 4 →
   4.5 s and 32%; interval 8 → 4.2 s and ~50%. Set the variable to 1 for the
   historical behaviour.
2. **Function aliasing is fork-free.** The 60 `eval "$(declare -f fn | sed ...)"`
   sites that rename a function body now use `systui_alias_function`
   (`src/core/alias.sh`), which redirects `declare -f` into a reusable file and
   reads it back with `mapfile` — no subshell and no `sed` per alias.
3. **Bedrock menu wrapping is deferred.** Wrapping ~25 `menu_*_install` entry
   points for host/stratum targeting only happens when `/bedrock` exists (or
   when `SYSTUI_BEDROCK_WRAP_INSTALL_MENUS=1` forces it); the wrappers are
   created on first confirmed Bedrock detection otherwise.

Remaining startup (~4.5 s here) is **parse-bound**: ~1.7 s is bash reading and
parsing the 42k lines of feature code, and most of the rest is bash re-parsing
function bodies while load-time wrappers copy them. Two things were measured and
deliberately *not* adopted because they do not pay off:

* stripping comments/blank lines from the features (13% fewer lines, only ~90 ms
  faster parse and ~115 ms end to end);
* lazy-loading modules on first use — 64 features have no load-time references
  from later features, but only 2 of them are safe to defer once wrappers,
  global data and cleanup passes are excluded, for ~26 ms.

Going further means removing the load-time wrapping architecture itself (menus
intercepting each other by copying bodies), not tuning it.

Measure a change with the bundled profiler:

```bash
tools/feature-profile.sh --top 20      # per-feature load times
SYSTUI_SCRUB_INTERVAL=1 tools/feature-profile.sh   # compare configurations
```

`tests/test-startup-performance.sh` guards these optimizations.

## How packages are installed by default

Package installs — single, batch and catalogue — use the **distribution's own
package manager** (`apt`, `apk`, `pacman`, `dnf`/`yum`, `zypper`, `xbps`,
`emerge`) and do not interrupt with a source chooser. The native manager is
re-detected whenever `$PM` is empty or was temporarily overridden, so it is
always present in any list of managers.

Other ecosystems are one action away rather than in the way:

* **Packages → Package operations → Install packages** opens the manager picker,
  with the native manager listed first and named (`Native system package manager
  (apk)`).
* `SYSTUI_PM_OPTION_PROMPT=1` forces the chooser for a run.
* Bootstrap and repository-recovery paths try the native route first and only
  offer the alternates when it cannot provide the package.
* `SYSTUI_PM_AUTO_<TAG>` / `SYSTUI_INSTALL_MANAGER=<manager>` still script a
  specific manager.

## Automatic PATH integration for installed managers

Installing any package manager from the checklist (or from its individual menu)
automatically refreshes the system PATH through `systui-pm-path`:
`share/systui-pm-path.sh` is installed to `/usr/local/bin/systui-pm-path` and
mirrors executables from `~/.cargo/bin`, `~/.local/bin`, `/usr/local/go/bin`,
`/nix/var/nix/profiles/default/bin`, `/snap/bin`, npm/gem/pnpm/fnm/nvm/Composer
prefixes, Flatpak exports and Homebrew `opt/*` keg-only directories into
`/usr/local/bin` and `/usr/local/sbin`. A guarded `/etc/profile.d/systui-pm-path.sh`
plus marked rc hooks export those directories for login and non-login shells,
including fish. Distributions keep priority by default; `systui-pm-path
--status`, `--prefer-manager`, `--prefer-system` and `--remove` control the
mirror policy. The Homebrew-specific `systui-brew-path` helper continues to
handle keg-only formulae.

## Expanded package-manager configuration

System Configuration > Packages > Managers opens one **Package Managers** menu —
it used to be three nested menus with the same title. The menu offers
**Install package managers** and **Uninstall package managers** (both
SPACE-to-select checklists), then one entry per manager with its installed
state: APT, apt-fast, Nala, aptitude, pacman, yay, paru, DNF, YUM, zypper, apk,
XBPS, Portage, Flatpak, Snap, Nix, Homebrew, pip, pipx, npm, pnpm, Yarn, Cargo,
RubyGems, Composer and Go tools. Bedrock strata package managers appear as one
extra entry when Bedrock is installed; each stratum's package managers — the
native ones (apt, pacman, dnf/yum, zypper, apk, XBPS, Portage, opkg), the
wrappers (apt-fast, aptitude, nala, yay, paru) and the secondary ecosystems
the scan detects (snap, nix, flatpak, pip, pipx, npm, pnpm, yarn, cargo, Go,
RubyGems, Composer, Homebrew) — have the same **Configuration options (SPACE to select)**
checklist as the host, rooted at `/bedrock/strata/<stratum>/etc/...` (or the
stratum's own `flatpak`/`snap`/`nala` through `brl`) instead of the host's
`/etc`, plus a separate entry for raw file editing. Each stratum manager's menu
is the single scan-driven one and also offers install, update, remove, search,
info, list, autoremove, clean, audit, a stratum shell and a rescan.

Each manager opens its own menu — update, cache, diagnostics, install and the
like — and its **Configuration options (SPACE to select)** entry opens a
manager-specific checklist with every setting systui knows how to write for that
manager, pre-checked from the manager's own configuration file. APT's checklist
covers recommendations, phased updates, download limits, retries, pipelining and
colour; pacman's covers colour, ILoveCandy, parallel downloads, signatures,
IgnorePkg/IgnoreGroup, HoldPkg and multilib; dnf/yum, zypper, apk, XBPS, Portage,
Nix, Homebrew, pip, pipx, npm, pnpm, Yarn, Cargo, RubyGems, Composer, Go and the
apt-fast and Nala helpers each have their own list (the apt-fast and Nala
checklists write `/etc/apt-fast.conf` and `/etc/nala/nala.conf` directly).

**Install package managers** (the SPACE-to-select checklist) installs everything
you select without a single follow-up prompt. It lists the same 26 managers as
the menu, including the distribution-native ones (APT, pacman, DNF, YUM,
zypper, apk, XBPS, Portage/emerge) with their state — installed, not installed,
or "not available for this distro". A native manager is installed through the
host's package manager when this distribution ships it (for example dnf on
Debian/Ubuntu and Arch, pacman on Debian/Ubuntu and Alpine, apt on RPM hosts
and Alpine). Each manager has an automatic strategy with fallbacks — native
package, official unattended installer, npm global, corepack, cargo, official
tarball, GitHub release binary or AUR build — and every helper runs with stdin
closed so upstream installers cannot block on a question. The run ends with a
log summary of which managers are now available. **Uninstall package managers**
lists installed managers only; distribution-native managers are never offered
there.

Automation hooks: `SYSTUI_PM_INSTALL_MODE=menu` restores the old method prompts,
`SYSTUI_PM_AUTO_<TAG>="command"` overrides one manager's install command (for
example `SYSTUI_PM_AUTO_BREW="brew update"`), and `SYSTUI_PM_AUTO_STRICT=1`
makes the tool exit non-zero when a selected manager could not be installed.

<details>
<summary>Automatic strategy per manager</summary>

| Manager | Automatic strategy |
|---|---|
| apt-fast | native package, then aria2 + upstream quick-install script |
| nala | native package, then the official PPA |
| aptitude, Flatpak, Snap | native package (Flatpak adds Flathub, Snap enables snapd.socket) |
| pip | native package, `python3 -m ensurepip`, then get-pip.py |
| pipx | native package, then `pip install --user pipx` + ensurepath |
| npm | native package, then the NodeSource LTS repository |
| pnpm, Yarn | npm global install, then corepack |
| Cargo | native package, then rustup `-y --no-modify-path` |
| RubyGems | native ruby + ruby-dev/devel |
| Composer | native package, then the signature-verified official installer |
| Go | native package, then the official go.dev tarball |
| yay, paru | GitHub release binary, then cargo, then an unattended AUR makepkg build |
| Nix | official multi-user installer, then single-user, then native package |
| Homebrew | the bundled root-compatible installer, then upstream `NONINTERACTIVE=1` |

</details>

Homebrew is managed through a permanent root-compatibility layer for iSH-AOK /
Debian arm64: a shared installer under `share/homebrew/`, a system wrapper at
`/usr/local/bin/brew`, and a managed environment file at
`/etc/systui/homebrew.env`.

Every installed formula is wired onto the default PATH. Homebrew links a
formula's executables into `$BREW_PREFIX/bin`, which a shell only reaches
through the profile snippet the installer writes — so a formula installed
inside a running session, a non-login shell, or a cron/TUI child process used
to stay invisible until the next login. Keg-only formulae are worse: Homebrew
never links them at all, their commands exist only under
`$BREW_PREFIX/opt/<formula>/`, and nothing on PATH points there.

`systui-brew-path` covers both cases. It walks `$BREW_PREFIX/bin`,
`$BREW_PREFIX/sbin` and every `$BREW_PREFIX/opt/<formula>/{bin,sbin}` and
mirrors what it finds into `/usr/local/bin` and `/usr/local/sbin`, which are
already on PATH for root, for normal accounts and for non-login shells. The
`brew` wrapper re-runs it after every command that changes what is installed,
and the logon profile plus the bash/zsh/fish rc files append the keg-only
`opt/*/bin` directories so an interactive shell sees them directly too.
Consequences worth knowing:

- A command is runnable in the shell that installed it, and in anything it
  spawns; no re-login, no PATH edit, no `eval "$(brew shellenv)"`.
- This includes keg-only packages — `openjdk`, `sqlite`, `node`,
  `postgresql@16`, `python@3.12` — whose binaries never reach `bin/`.
- Resolution order is stable: linked `bin` first, then `opt/<formula>` in
  alphabetical order. A name offered by two formulae keeps the first owner, so
  the winner does not change on every refresh.
- By default a name the distribution already provides (`git`, `curl`,
  `python3`) stays with the system, so init scripts and package-manager hooks
  keep running the binary they were written for. `systui-brew-path
  --prefer-brew` flips that (persisted in `/etc/systui/brew-path.conf`, also a
  toggle in the menu); `--prefer-system` restores the default and removes the
  mirrors that were shadowing. Shells, `apk`, `su`, `env`, `mount` and the
  other load-bearing names are never shadowed in either mode.
- Removing a formula removes its mirror; `systui-brew-path --status` lists the
  policy and the mirrors, `--verbose` reports every skipped entry, `--no-keg`
  skips the `opt/*` scan, and `--remove` drops all mirrors while leaving
  Homebrew installed.
- The System Configuration menu has a matching Homebrew → *PATH integration*
  entry for refreshing, preferring, restoring or removing the mirrors by hand.

## Releases

`src/VERSION` is the single version source: the TUI backtitle, `install.sh
--version`, the man page and the release tag all read it, and `project.yml`
carries the same value for the iOS app (`MARKETING_VERSION`) plus its build
number (`CURRENT_PROJECT_VERSION`). `CHANGELOG.md` holds the per-version notes.
CI fails when the three carriers disagree.

Tagging `v<version>` runs `.github/workflows/release.yml`, which:

- refuses to publish unless the tag, `src/VERSION`, `project.yml` and a
  changelog section agree;
- archives the tag's tree with `git archive`, then unpacks it and runs the
  repository test suites from the unpacked copy, so a broken tarball cannot
  become an asset;
- attaches the unsigned IPA. The macOS runner that compiles the app is often
  unavailable, so the release takes the newest successful IPA artifact and
  stamps the release version into its `Info.plist` with
  `tools/ipa_stamp.py` — the Mach-O is copied byte for byte and the release
  note says plainly whether the IPA was built from the tag or re-stamped from
  an earlier commit. When the iOS build does finish after a release exists,
  the `workflow_run` trigger re-runs this workflow and attaches the fresh IPA.

## Notes on behaviour

### Error handling

`config.sh` does not enable a shell-wide `set -e`. `dialog` returns 1 on Cancel
and 255 on ESC as ordinary control flow, so a global `set -e` plus an `ERR`
trap turned every stray Escape keypress into a fatal error. Routines that want
fail-fast semantics opt in:

```bash
run_strict "rootfs_builder" rootfs_builder_impl "$@"
```

`run_strict` runs the routine in a subshell with `set -eE` and an `ERR` trap, so
a failure aborts that routine and is recorded as a warning, without tearing
down the surrounding menu.

### Building software from the Awesome Linux catalogue

The catalogue is generated from a community-maintained upstream README. The
`github` install method clones the listed repository and runs its build system
— and its own `install.sh`, where one exists — with root privileges.

Because of that, it is never reached implicitly: `auto` tries the native
package, Flatpak and Snap, then stops and tells you what to run. Choosing the
GitHub method shows the resolved repository URL and requires typing `yes`
before anything is fetched. Set `SYSTUI_ASSUME_YES=1` to skip the prompt in an
unattended run.

Review the repository, and the generated installer (`GitHub: review generated
installer`), before using this method.

### Configuration file location

`get_config` / `set_config` read and write `/etc/systui/config` when running as
root and `${XDG_CONFIG_HOME:-~/.config}/systui/config` otherwise. Set
`$SYSTUI_CONFIG_DIR` to override. A bare `~` is not used, because whether sudo
resets `HOME` varies by distribution and the same install would otherwise read
two different files.

### Provisioning config files

`provision_load_config` in `src/provision/runtime.sh` sources a config file as
a shell script with root privileges. Values that systui depends on internally
(`LOGFILE`, `PM`, `DISTRO`, `PATH`, ...) are snapshotted and restored around the
`source`, and any attempt to change them is logged and reverted.
