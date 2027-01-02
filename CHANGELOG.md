Changelog
=========

## 1.43.0 — 2027-01-02

### Menu simplification

- Removed the Touch screens entry from System Configuration and added it as
  section 5 of the `systui-python` front door; the `139-touch-screen.sh`
  module and its desktop utility bundle remain loaded.

### Automatic PATH integration for package-manager installs

- New `share/systui-pm-path.sh` helper (`/usr/local/bin/systui-pm-path`) mirrors
  executables from manager directories (`~/.cargo/bin`, `~/.local/bin`,
  `/usr/local/go/bin`, `/nix/var/nix/profiles/default/bin`, `/snap/bin`, npm,
  gem, pnpm, fnm, nvm, Composer, Flatpak, Homebrew keg-only `opt/*`) into
  `/usr/local/bin` and `/usr/local/sbin`, and writes a guarded
  `/etc/profile.d/systui-pm-path.sh` plus rc hooks.
- Every unattended manager installer and every individual manager install menu
  refreshes the system PATH automatically, so newly installed binaries resolve
  immediately without a re-login. System commands keep priority by default;
  `--prefer-manager`, `--prefer-system`, `--status` and `--remove` are available.
- Added `tests/test-package-manager-path.sh`.

### Touch screen capabilities

- New System Configuration → Touch screens module (`139-touch-screen.sh`):
  detects touch hardware via libinput and `/proc/bus/input/devices`, installs
  per-distro libinput / Xorg / Wayland / calibration / gesture bundles, writes
  persistent Xorg `30-systui-touch.conf` and udev `LIBINPUT_CALIBRATION_MATRIX`
  rules, manages tap-to-click, natural scrolling, palm rejection, display
  rotation and touchegg gestures, and offers interactive calibration.
- Added a `touch` desktop utility bundle for rootfs smart-desktop integration
  and `tests/test-touch-screen.sh`.

## 1.42.0 — 2026-12-27

### Full TUI progress panel for commands

- `run_cmd` no longer clears the screen and drops to a standard shell CLI.
  Interactive commands now run behind a curses progress panel with a visual
  progress bar, status, elapsed time, line count, scrolling verbose output and
  a full-log view.
- Esc hides the panel while the command continues; the panel closes
  automatically two seconds after completion. Failure and timeout messages use
  TUI dialogs instead of shell prompts.
- Non-interactive runs, CI and `SYSTUI_TUI_PROGRESS=0` keep the plain tee
  output; exit codes are preserved in both modes.
- Added `tests/test-tui-progress.sh`.

## 1.41.2 — 2026-12-27

Build utilities — complete per-tool management:

- Every individual tool menu now offers install/update, remove, configure,
  reset settings, dependency check/install, binary verification, tool-specific
  management and detailed status.
- Tool-specific actions: ccache stats/clear, sccache stats/clear, xcross SDK
  check and PyPI upgrade, xtool host check and path configuration.
- Global menu gained verify-all and reset-all settings.
- Regression checks added to `tests/test-build-utilities.sh`.

## 1.41.1 — 2026-12-27

System Configuration broken-command fixes:

- Xonsh installation uses `python3 -m pip` and installs `python3-pip` when needed.
- Btrfs subvolume creation checks/installs `btrfs-progs` or reports N/A.
- snapd service enable requires systemd and `systemctl`; otherwise reports why.
- SysVinit enable/disable checks both `update-rc.d` and `chkconfig` before calling them.

## 1.41.0 — 2026-12-27

Deep audit of every tool in systui, with reproducible fixes:

- **Python dialog renderer** now matches `dialog` on yesno defaults, radio and
  checklist status/quoting, UTF-8 input, literal `\n`, long scrolling, and
  `--default-item`. The container config editor no longer saves curses escape
  sequences into the config file.
- **Rootfs safety:** delete refuses `ROOTFS_BASE` and paths outside it; `brl
  import` validates names and stages inside the guest; `/sbin/init` links are
  resolved relative to the real directory on merged-`/usr` systems; downloads
  no longer fail on a terminal; Bedrock imports escape paths are rejected.
- **Package managers:** desktop package selection splits argv; software
  removal checks whether the tool actually disappeared; OCI image imports
  apply whiteouts and opaque directories before unpacking each layer.
- APT custom repository lines require a valid URI and suite; invalid shell
  entries and unconfigured login.defs keys are handled honestly.

## 1.40.0 — 2026-12-27

- **Ultimate Provision rebuilt.** It now builds and configures a separate rootfs through the shared rootfs engine: bootstrap when the target is empty, then packages, hostname, timezone, account, sudo and SSH.
- New `systui-provision plan|apply` command. `plan` changes nothing; `apply` needs `--yes`.
- Interrupted builds resume from their last checkpoint; repeat runs on a finished guest are safe.
- Supports Alpine, Debian, Ubuntu, Devuan and Kali on the host's own architecture.
- The previous script, which provisions the running system, is kept as `provision-legacy.sh` under the Legacy menu entry.

## 1.39.5 — 2026-12-27

- Report failed desktop preference saves and restore the previous preference if the LightDM write fails.
- Report partial toolchain preset failures; declining optional tools remains successful.
- Save static IP settings with an explicitly chosen backend and distinguish saved from active settings.
- Report failed and partial hostname and timezone changes instead of unconditional success.

## 1.39.4 — 2026-12-26

- **Package installer left `/proc`, `/sys` and `/dev` mounted in the target.**
  The mount list was lost in a command substitution; it is now kept and released.
- Updated outdated menu and init-manager assertions; the launcher test now drains
  its terminal while waiting for exit. All test files pass.

## 1.39.3 — 2026-12-26

### Configuration tools — audit fixes

- mmdebstrap mode entry now runs its handler; multiline values are rejected.
- Provision and bootstrap settings are saved atomically; hand-edited values are validated.
- DNS and static IP require numeric addresses; IPv6 is written as `inet6`.
- UMASK and password aging keys are added when missing.
- Build tools: multi-package removal, xcross dependencies, multiline settings.
- Desktop: LightDM drop-in is created; SDDM no longer writes an autologin section.
- Literal config key lookup; zero iOS build jobs is treated as one.

## 1.39.2 — 2026-12-26

### Build utilities — production loader fixes

- **Association maps now survive the production feature loader.** Top-level
  `declare -A` inside a sourced feature becomes function-local to
  `systui_load_features`, so the build-utilities, desktop and package
  catalogues disappeared in the real launcher while standalone tests passed.
  All eight maps now use `declare -gA`.
- **Manifest ordinal corrected:** the ARG_MAX cleanup file was named `137-`
  while `.load-order` listed `138-`, causing a stale-entry recovery on every
  startup. Renamed to `138-rootfs-ish-argmax-cleanup.sh`.
- **Regression test** loads the full feature stack through
  `systui_load_features` and asserts all catalogues exist.

## 1.39.1 — 2026-12-26

### Build utilities — fixes

- **Per-tool config keys now split correctly.** A `local IFS='|'` used for
  catalogue parsing leaked into `for key in $keys`, so CMake settings were
  offered as one invalid key instead of three.
- **Preset and multi-select installs pass package arrays to `local_pkg_map`**
  as separate arguments instead of one space-joined argument, so package
  mapping works on APK, Pacman, DNF, Zypper and XBPS.
- Removed a redundant preset dependency scan on every menu redraw.
- Regression checks added to `tests/test-build-utilities.sh`.

All notable changes to systui. The version shown in the TUI, `install.sh
--version`, the man page and the iOS companion app all come from
`src/VERSION` + `project.yml`; a release tag must match it.

## 1.39.0 — 2026-12-26

### Build utilities — toolchain presets

- **New Presets option** in System Configuration → Build utilities with five
  stacks: Standard C/C++, Clang/LLVM, Minimal, iOS cross-build, and Compiler
  caches. Each preset shows its tools, native packages, missing packages and
  config defaults, and supports "Install missing packages only" or
  "Install / verify all packages".
- Preset installation applies associated defaults (e.g. `CC=clang` for LLVM,
  `BT_JOBS=1` for C/C++) and offers optional pip/host-only tools.
- **Tests:** preset package collection, missing-only install and config
  defaults added to `tests/test-build-utilities.sh`; menu audit clean.

## 1.38.0 — 2026-12-26

### System Configuration — Build utilities

- **New tool: System Configuration → Build utilities** (`137-build-utilities.sh`).
  Manages GNU Make, CMake, Ninja, Meson, GCC, Clang, pkg-config, Autotools,
  source/archive tools, ccache, sccache, xcross and xtool with native package
  lists for all six package-manager families.
- **Full configuration:** 28 settings in `/etc/systui/build-tools.conf`,
  exported through `/etc/profile.d/systui-build-tools.sh`, with validation of
  keys and shell metacharacters, and per-tool configuration screens.
- **Dependency management:** per-tool dependency resolution, missing-dependency
  reports and targeted installation; `xcross` via pip and `xtool` documented
  as macOS-hosted.
- **Tests:** `tests/test-build-utilities.sh`; menu audit clean.

## 1.37.0 — 2026-12-26

### Rootfs builder — engine overhaul

- **Bootstrap implementations moved out of `003-rootfs.sh`** into
  `src/rootfs/bootstrap.sh` (1,061 lines): all eight distribution backends are
  now a standalone, testable module; `003` is the menu layer on top.
- **New shared engine facade** `src/rootfs/engine.sh` with
  `rootfs_engine_doctor`, `rootfs_engine_status`, `rootfs_engine_build` and
  `rootfs_engine_resume`, loaded by feature `000` for both frontends.
- **New host preflight** `src/rootfs/doctor.sh` validates core tools, release
  and architecture compatibility, backend availability and QEMU support.
- **`systui-python --doctor`** prints the rootfs preflight; `--status` now
  includes it.
- **Tests:** `tests/test-rootfs-engine.sh` covers the engine facade, doctor and
  resume; source-inspection tests updated for the new module path.

## 1.36.0 — 2026-12-26

### System Configuration — Desktop environments

- **New tool: System Configuration → Desktop environments** (`137-desktop-environments.sh`).
  Installs, configures and manages GNOME, KDE Plasma, Xfce, LXQt, Cinnamon,
  MATE, Budgie, Deepin, COSMIC, i3 and Sway with native package lists for all
  six package-manager families.
- **Display servers and login managers:** Xorg/Wayland settings, GDM, SDDM,
  LightDM and Ly selection via `svc`, default session written to
  `/etc/systui/desktop.conf` plus LightDM/SDDM session config.
- **Desktop utilities:** NetworkManager, BlueZ, PipeWire, CUPS, fonts,
  graphical file managers, terminals, screenshots and power management.
- **Tests:** `tests/test-desktop-environments.sh` covers the catalogue,
  mapping across all families, installation, session config, display-manager
  selection and menu wiring. Menu audit clean.

## 1.35.0 — 2026-12-26

### Rootfs sources — verified download hosts

- **Arch Linux ARM now uses HTTPS hosts with valid certificates.**
  `os.archlinuxarm.org` and `mirror.archlinuxarm.org` fail TLS hostname
  verification; `https://archlinuxarm.org` and
  `https://ca.us.mirror.archlinuxarm.org` both work. Updated the default
  mirror, URL candidate lists, legacy URL rewrites and all hardcoded download
  sources across the feature stack.
- **openSUSE Tumbleweed ARM64 repository corrected.** The `/ports/<arch>/`
  rewrite was being applied to Tumbleweed, where that path does not exist;
  it now applies only to Leap.
- Tests cover the new Arch Linux ARM candidates and all pass.

## 1.34.0 — 2026-12-26

### Python GUI — friendlier

- A plain-language welcome prompt ("What would you like to do?"), numbered
  sections and `1`–`5` shortcuts to open them directly.
- Clearer section titles and descriptions, a compact "This device" quick-key
  panel, and a one-line action bar at the bottom.
- Single-click selects a row, double-click opens it; clicking *All Menus*
  requires a second click or Enter.
- Status messages survive one redraw so feedback is readable after a menu
  returns. The help screen now starts with a short welcome and quick-start.
- Tests cover the welcome line and number shortcuts.

## 1.33.0 — 2026-12-26

### Rootfs builder — correctness and recovery

- **Alpine builds no longer hang.** Finding `apk-tools-static` started a process
  for every word of the repository index. The index is now filtered once.
- **The chosen init is checked against the real `/sbin/init`.** Saved metadata
  can no longer make a systemd image pass as OpenRC. OpenRC is accepted under
  SysV init, or under BusyBox when `inittab` starts it, as Alpine does.
- **Existing APT sources are kept.** Only Ubuntu's own entries are changed, and
  they are restored if writing fails. Custom repositories and PPAs stay.
- **Ubuntu 25.10 and 26.04 get their `-updates` pocket.** It was left out.
- **Certificates are required.** A Debian-family build stops if the image has no
  CA bundle of its own.
- **Missing packages stop the build** instead of being skipped with a warning.
- **Stricter final checks:** guest shell and package manager must run, release
  must match, `dpkg --audit` must print nothing and `apt-get check` must pass.
- **QEMU setup failures stop the build** instead of being ignored.
- **Retry resumes package setup** without repeating a finished bootstrap.
- **Archives are verified before they replace an older one,** and always get a
  `.sha256` file. A failed attempt leaves the previous archive in place.
- **Workbench: Build checkpoints** shows build state, resumes, or re-checks.

## 1.32.0 — 2026-12-25

### Python front door — visual polish

- **Framed panels and a colour palette** in `systui_dialog.py` and the Python
  front door: banner header, unicode frame borders, a `▸` selection marker,
  highlighted active row, muted footer hints, and styled `[ OK ]`/`[ Cancel ]`
  buttons (primary button filled, focused button highlighted).
- **Runtime sidebar** on the front door for terminals 88 columns or wider,
  showing detected runtime, init, package manager, distro, feature count,
  log file and a compact key legend.
- Narrow terminals keep the single-column layout; all colour pairs fall back
  to attributes when the terminal has fewer than eight colours.
- **Tests:** updated header assertion and all existing interaction checks.

## 1.31.0 — 2026-12-25

### Python front door — quick-jump palette

- **`:` or Ctrl-P opens a quick-jump palette** that searches all 142 loaded
  `menu_*` functions from the Bash feature stack and opens the selected menu
  directly. It uses the same Python menu widget as the dialog renderer, with
  `/` filtering, mouse and keyboard navigation.
- The bridge gains a `functions` request to expose loaded menu functions;
  Python menu results are captured without writing to stderr.
- **Tests:** `tests/test-systui-python.py` checks the function list;
  `tests/test-systui-python.sh` searches for `menu_health` and opens it.

## 1.30.0 — 2026-12-25

### Python front door — help/legend screen

- **`?` or `h` opens a scrollable help screen** listing every front-door key,
  dialog key and mouse control. It uses the Python dialog renderer's text
  widget, so it supports wheel scrolling, PageUp/PageDown and an OK button.
- Footer hints now include `[?] help`.
- **Tests:** a pty check opens the help screen, verifies the legend text and
  returns cleanly.

## 1.29.0 — 2026-12-25

### Python dialogs — keyboard button focus

- **Tab / Shift-Tab** move focus between the footer buttons; the focused button
  is highlighted and Enter activates it (Cancel/No cancels, OK/Yes accepts).
- Footer hints show `[Tab] button` alongside the existing keys.
- **Tests:** Tab, Shift-Tab, Enter-on-Cancel, Enter-on-No and single-button
  focus checks added to `tests/test-systui-python-dialog.py`.

## 1.28.0 — 2026-12-25

### Python dialogs — clickable footer buttons

- **Explicit `[ OK ]` and `[ Cancel ]` buttons** in the footer of list and
  input dialogs, and `[ Yes ]`/`[ No ]` for confirmations; message boxes get
  an `[ OK ]` button. Clicking a button accepts or dismisses the widget.
- The footer hint is truncated on narrow terminals so it never overlaps the
  buttons.
- **Tests:** OK/Cancel/Yes/No button clicks added to
  `tests/test-systui-python-dialog.py`.

## 1.27.0 — 2026-12-25

### Python front door — mouse and filtering

- **Mouse support** in `systui_dialog.py` and the Python front door: wheel up/down
  scrolls or moves the selection, clicking a row selects it, and double-clicking
  a menu row opens it. Mouse reporting is enabled per curses screen.
- **`/` search/filter bar** in every list widget (`menu`, `--no-tags`,
  `--radiolist`, `--checklist`) and the front door: filters by tag or
  description, shows the match count, Esc clears the filter, and an empty
  result cancels cleanly.
- **Key handling:** a lone Esc no longer swallows the next key when followed
  by input; ANSI arrow sequences still work.
- **Tests:** filter, Esc-clear, empty-result, mouse wheel and mouse click
  checks in `tests/test-systui-python-dialog.py`, plus a front-door filter
  and mouse check in `tests/test-systui-python.sh`.

## 1.26.0 — 2026-12-25

### Python front door — full project coverage

- **Every menu in the project now renders in Python/curses.** New
  `src/python/systui_dialog.py` implements the dialog CLI used by
  `systui_tui_run`: `--menu`, `--no-tags`, `--radiolist`, `--checklist`,
  `--inputbox`, `--passwordbox`, `--yesno`, `--msgbox`, `--textbox`, `--gauge`
  and `--editbox`. All 137 features and every `menu_*` function are covered
  without duplicating Bash logic.
- **The front door gains a Full systui Main Menu entry**, so the complete
  original menu graph is reachable directly from the Python screen.
- **Terminal stdio is separated from the bridge command channel** (fd 4),
  letting dialog widgets inherit a real terminal even on iSH-AOK;
  `SYSTUI_PYTHON_USE_DIALOG=1` falls back to the system `dialog` binary.
- **Tests:** `tests/test-systui-python-dialog.py` checks all 13 widget
  behaviours; `tests/test-systui-python-integration.py` proves a real Bash
  menu renders through the Python dialog shim. CI compiles all Python files.
  The Ubuntu systemd test stub now creates an executable binary like the real
  package does.

## 1.25.0 — 2026-12-25

### Alternative Python front door

- **New `systui-python` command**, a Python 3/curses front door installed
  alongside `systui`. It loads the same Bash core modules and feature stack
  through a persistent Bash bridge (`src/python/systui_python_bridge.sh`) and
  calls the same `menu_*` functions with `tui_call_menu`, so the existing
  dialog menus remain authoritative.
- **Curses is suspended while a Bash/dialog menu runs** and restored on return.
  Up/Down or j/k move between sections, Enter opens, `r` refreshes status, and
  `q`/Esc quits. Non-interactive flags: `--list`, `--status`, `--version`.
- **Installed as a libdir-aware wrapper** so it always uses its own
  installation's tree, not another systui on the host. Python 3 is now part of
  the core dependency manifest.
- **Tests:** `tests/test-systui-python.sh` and `tests/test-systui-python.py`
  cover the CLI, bridge protocol, curses drawing/quit and installer wiring. CI
  checks Python syntax.

## 1.24.0 — 2026-12-25

### Icons

- **The iOS app picks up its release list from the packaged distribution
  registry** (`share/rootfs-distributions.tsv`); Ubuntu Resolute (26.04) is now
  offered alongside 24.04 and 22.04.


### Rootfs — init installation

- **A missing systemd is now installed.** The iSH launcher check ran before any
  package recovery, so a tree without systemd failed instead of being repaired.
  The three `rootfs_postconfig` wrappers are gone; `src/rootfs/pipeline.sh` runs
  one order: bootstrap, install init, configure, finalize, verify, archive.
- **The chosen init is respected**, including in automatic builds and packing.
- **Detection stays inside the image.** Absolute `/sbin/init` links are resolved
  in the guest, never on the host.
- **Units can be enabled without `systemctl` on the host** (Alpine, iSH).
- **Init repair works where `/sys` or `/dev` cannot be mounted**, provided the
  image has a working `/dev/null`.

### Rootfs — sources, downloads and recovery

- **One distribution list**, `share/rootfs-distributions.tsv`, for the local
  builder, the recipe builder and the iOS app.
- Devuan defaults to `devuan.bio.lmu.de`: `deb.devuan.org` fails HTTPS hostname
  checks. The openSUSE Leap 16 ARM64 path, which returned 404, is corrected.
- **Arch, Void and Gentoo archives need a matching publisher SHA256.** The list
  comes from the same mirror, so this proves integrity, not authorship. Arch
  Linux ARM and Arch RISC-V archives get a readability check only.
- Fedora and openSUSE builds pin and then verify the target architecture.
- A failed build resumes at the failed step. Repair reports package failures.
- A request where no package exists now fails instead of reporting success.

### Rootfs — shared Debian-family repository, trust and package handling

- **New `src/rootfs/repositories.sh`.** The Debian-family helpers that lived in
  the middle of `003-rootfs.sh` (`rootfs_probe_deb_mirror`,
  `rootfs_select_ubuntu_mirror`, `rootfs_ipv4_wgetrc`, `rootfs_apt_force_ipv4`,
  `rootfs_prepare_ubuntu_apt`, `rootfs_install_deb_packages`,
  `rootfs_backend_require_ca_include`) are extracted there so the builder, the
  systemd installer, the reliability layer and the keyring helper share one
  definition. The file is standalone (no logger/TUI/config needed).
- **New `src/rootfs/packages.sh`.** One `rootfs_install_deb_packages` for every
  debfamily backend (debootstrap, qemu-debootstrap, mmdebstrap, bdebstrap,
  cdebootstrap, multistrap) instead of three competing implementations in
  003/053/077. It keeps the phase-73 contract (original apt status preserved
  across one bounded repair pass, script written inside the target, host /tmp
  untouched), the iSH guard (policy-rc.d only when the tree has none, only a
  guard it created is removed), a strict refresh (`APT::Update::Error-Mode=any`
  plus a read of the output) and skips/report unavailable packages.
- **CA trust bootstrap for existing and new trees.** `rootfs_apt_prepare_trust
  <target>` installs `ca-certificates` when the tree has no native bundle, using
  a dedicated temporary bundle inside the tree (`/tmp/systui-ca-XXXXXX.crt`,
  created with mktemp) passed to apt as `Acquire::https::CaInfo` for the
  bootstrap commands only. It never writes into `/etc/ssl/certs`, never disables
  verification, and fails strictly when no native bundle arrives. The temporary
  file is removed on every outcome. The systemd install (063) now goes through
  `rootfs_apt_install_required` (codes 10/11/12) with the refresh output in
  the build log.
- **Ubuntu deb822 pockets.** `rootfs_prepare_ubuntu_apt` writes a deb822
  `*.sources` file with base, `-updates` (not for development series) and
  `-security`, carries `Signed-By` only when the keyring is in the tree, and
  keeps a native `ubuntu.sources` (retargeting its URIs) instead of replacing
  it with a legacy one-line `sources.list`.
- **Devuan and openSUSE source defaults.** `deb.devuan.org` fails HTTPS
  hostname checks, so Devuan defaults to `devuan.bio.lmu.de`. The openSUSE
  Leap 16 ARM64 path, which returned 404, is corrected.
- **Forced IPv4 is no longer imposed on every build.** `SYSTUI_APT_FORCE_IPV4=1`
  opts back in where needed.
- **Network auto is the default. `rootfs_apt_force_ipv4` no longer forces
  `Acquire::ForceIPv4` on every tree; the default leaves apt's address-family
  selection alone (and removes the old file systui wrote). `SYSTUI_APT_FORCE_IPV4=1`
  opts back in. The forced `-o Acquire::ForceIPv4=true` apt option is gone from
  the package installer script.
- **Tests:** new `tests/test-rootfs-repositories.sh`; `tests/test-rootfs-ca-bootstrap.sh`
  updated for the module; `tests/test-rootfs-ubuntu-systemd.sh` checks the
  temporary `Acquire::https::CaInfo` bundle (never `Apt::https::CaInfo`),
  no insecure option, native bundle present, temporary file removed, and the
  refresh output in the build log; `tests/test-rootfs-final-hardening.sh`
  points at the shared installer.

## 1.23.4 — 2026-12-25

### Rootfs — Ubuntu and Devuan builds had no CA certificates

- **Every debfamily bootstrap includes `ca-certificates`.** A minbase bootstrap
  ships no CA bundle, so the first HTTPS index fetch to `ports.ubuntu.com`
  failed certificate verification. apt reported "Some index files failed to
  download … old ones used instead" and the build carried on with no usable
  package lists. `rootfs_backend_require_ca_include`, called from
  `build_debfamily` after the backend config loads, adds the package to the
  include list whatever the saved configuration says, once and without
  duplicates.
- **The systemd manager and the init-replace path install the bundle first.**
  A tree switched to systemd after it was built (the Devuan case in the
  screenshot) got no CA bundle from the earlier package list. Both now install
  `ca-certificates` before the index refresh when `/etc/ssl/certs` is empty,
  and leave an existing bundle alone.
- **Tests:** `tests/test-rootfs-ca-bootstrap.sh` sources the shipped guard and
  checks the empty, populated and already-present cases. The Ubuntu suite
  checks the install order and that an existing bundle is not reinstalled.

### Not changed

- Clock and mirror reachability were not the cause on the reported device (the
  clock was correct). Existing rootfs trees built before this release still lack
  the bundle; install `ca-certificates` in them, or rebuild.

## 1.23.3 — 2026-12-25

### Rootfs — stale package indexes no longer install systemd

- **`apt-get update` exit status is not treated as a successful refresh.** apt
  exits 0 when an index fails to download (`W: Some index files failed to
  download. They have been ignored, or old ones used instead.`). The
  init-replace path chained `apt-get update && ... install --reinstall
  systemd`, so it reinstalled systemd from whatever lists were on disk. The
  systemd manager had the same gap. Both now read the refresh output and stop
  with step 10 on `Err:`, `E:`, `W: Failed to fetch` or `W: Some index files
  failed`.
- **The init-replace install has one refresh.** Its command strings were split
  so the guarded refresh is the only one; the systemd, runit, OpenRC and SysV
  commands all run after it.
- **Test coverage.** `tests/test-rootfs-ubuntu-systemd.sh` reproduces the
  exact output from the failing run: certificate verification failing for
  every index while apt exits 0. The install must not run.

### Not confirmed

- The screenshot shows TLS certificate verification failing against
  `ports.ubuntu.com`. The cause is outside systui (the rootfs CA bundle, a
  clock, or a proxy). This release makes the failure stop the install and
  name the step; it does not repair the certificate.

## 1.23.2 — 2026-12-25

### Rootfs — systemd on Ubuntu

- **A failed systemd install on Ubuntu is no longer reported as "no systemd".**
  The systemd manager ran `apt-get install systemd systemd-sysv dbus` with all
  output sent to `/dev/null` and turned every failure into "preserving the
  distro's native init". Ubuntu ships no `/sbin/init` until systemd is
  installed, so that message left the image with no init, and the apt error
  was gone from the log.
- **One systemd installer for Debian-family bases.**
  `rootfs_systemd_apt_install` refreshes the index, sets the same `policy-rc.d`
  guard the Debian package path uses (postinst scripts cannot start units in
  the build chroot), runs apt with its output in the build log, and removes
  only a guard it created. Debian, Ubuntu and Kali all use it.
- **Failures name their step.** Index refresh returns 10, a guard that cannot be
  written 11, the systemd install 12, and a successful install that leaves no
  systemd binary 12 as well. The warning says which step failed and where the
  apt output is.
- **Ubuntu detection is tested against an Ubuntu-shaped tree.** A new fixture
  (`tests/fixtures/ubuntu-rootfs.sh`) builds an Ubuntu noble layout. The test
  checks that an installed systemd reads as `systemd`, and that a tree with no
  init does not read as `systemd`.

### Tests

- `tests/test-rootfs-ubuntu-systemd.sh`: clean install, apt failure reported as
  step 12, index failure as step 10, a user-owned `policy-rc.d` left alone, and
  the two detection cases.

## 1.23.1 — 2026-12-25

### Rootfs build — systemd configuration and installation

- **The chosen init decides whether systemd is installed.** A build that
  selected OpenRC, runit, SysVinit or a custom init still ran
  `apt-get install systemd systemd-sysv dbus` on Debian-family bases and
  replaced the init the user picked. `rootfs_ensure_systemd_manager` now takes
  the requested init and does systemd work only when it is systemd.
- **os-release is read without a fragile regex.** The `sed` pattern that read
  `ID=` did not parse under every sed, so the distro was empty and every image
  took the apt branch. A plain shell reader handles quoted, single-quoted and
  unquoted values.
- **Fedora, Arch and openSUSE refresh their package index before installing
  systemd.** A bootstrap tree has no index; the install ran against empty
  metadata. Arch uses `pacman -Syu` (never `-Sy` alone, matching the pacman
  helper), Fedora `dnf makecache`, openSUSE `zypper refresh`.
- **Units are enabled with `systemctl --root`.** `systemctl enable` inside a
  chroot needs a running manager; on a fresh image and on the iSH-AOK
  compatibility launcher it did nothing, and the failure was hidden by
  `2>/dev/null || true`, so sshd and cron were never enabled. The new
  `rootfs_systemd_enable` edits the unit links offline, returns an error for a
  unit the image does not have, and reports a failed enable.
- **Build tooling.** The systemd manager's wrapper passes the init through; the
  Debian export loop and the Fedora kernel-package pattern list are ShellCheck
  clean (the shadowed `kernel-modules-core` names were already matched by
  `kernel-modules-*`, so the filtered set is unchanged).

### Tests

- `tests/test-rootfs-systemd-compat.sh` (picked up by CI's `tests/test-*.sh`
  loop): init choice, os-release parsing, index refresh order per distro,
  offline unit enable, and missing or failed units.

## 1.23.0 — 2026-12-25

### iSH-AOK Tools — Background services

- **New utility: iSH-AOK Tools → Background services.** iOS suspends an app
  that has no background mode running, so the menu configures and enables a
  keepalive worker that holds one of the app's background-mode device nodes
  open. The method is chosen once and applied now and at boot:
  - **Location services** keeps `/dev/location` open across reads (a read
    returns `lat,lon` per fix); an open read is what runs background location
    updates. AOK ships the same idea as its OpenRC `runbg` service. The last
    fix is recorded in `/run/systui-aok-keepalive.fix`. iOS asks for location
    access the first time the node is read — allow it and choose *Always
    Allow* so updates continue while the app is off screen.
  - **Silent audio** (best effort) writes zeros to `/dev/dsp`; it is inaudible
    and mixes with other audio. The app's `SuspendGuard` only treats location
    updates and its own Music player as keep-alives, so it may still pause the
    guest filesystem in the background. Not verified on a device.
- **Enable** installs the worker `/usr/local/lib/systui/ish-aok-keepalive.sh`,
  writes the service definition for the detected init — OpenRC init script,
  systemd unit, runit service directory, SysVinit script, or an init script
  plus `/etc/rc.local` hook for the iSH systemd compatibility launcher —
  registers it for boot and starts it now. **Disable** stops the worker and
  removes the autostart entry and service definition. With no recognised init
  system the worker still starts now and the menu reports that autostart is
  unavailable instead of pretending otherwise.
- **Method, autostart flag and state** live in
  `/etc/systui/ish-aok-background.conf`. Changing the method while enabled
  restarts the worker with the new mode; `status` reports the method, worker
  pid, autostart state, detected init, the device node, the last fix and the
  per-method notes.
- The worker is a POSIX `sh` script: it writes its own pidfile, exits 0 when
  the method is off or the node is absent,
  holds the location descriptor open for the whole stream, and stops its
  child cleanly on `SIGTERM`.
- New module `135-ish-aok-background.sh` (registered in `.load-order`, the CI
  graduated list and `tests/test-ish-aok-background.sh`); the ARG_MAX cleanup
  module moves from `135` to `136` to keep the ordinals contiguous and the
  cleanup last. `menu_ish_aok_tools` now offers the entry next to Ultimate
  Provision even when `/AOK/tools` is unavailable.

## 1.22.0 — 2026-12-20

### Shadowed menu implementations removed

The menu override audit found multiple definitions with no captured base; the
later implementation is the one loaded by the feature stack. The superseded
copies are gone:

- `menu_bedrock_aok`: removed from `009-bedrock-aok.sh`; `012` is the live menu.
- `menu_systemd_manager`: removed from `074-sysconfig-systemd-manager.sh`;
  `079` is the live root-systemd manager.
- `menu_init_manager`: removed from `073` and `076`; `113` is the live Init
  systems menu.
- `menu_rootfs`: removed from `003` and `028`; the iSH-AOK grouped menu in
  `129` is the live Rootfs front door.
- `menu_ios_linuxkit`: removed from `126`; `129` owns the Rootfs iOS-linuxkit
  entry and front door.
- `menu_rootfs_distro_managers`: removed from `003`; `134` owns the extended
  manager menu.

Tests now assert the final owners and source the final integration modules for
runtime menu checks.

## 1.21.1 — 2026-12-20

### Dead menu override layers removed

- **Nine shadowed copies of `menu_services` are gone** (006, 055, 056, 063,
  073, 080, 083, 084, 097); `113-services-init-full-configuration.sh` is the
  only definition. 056's dead `_systui_audited_menu_services_core` capture,
  the `menu_services` entries in 055's and 056's `export -f` lists, and 063's
  unexport loop lost the now-undefined name.
- **The unreachable Common tasks front door is gone**: `menu_sysconfig_common`
  was removed from 006 and 035 (with its `export -f`), along with 006's stale
  `menu_sysconfig` and its export; 101 owns `menu_sysconfig` and
  `menu_sysconfig_basics` alone. 054's superseded `menu_sysconfig` layer and
  its export entry are removed too.
- **Cascade orphans removed**: `systui_service_provider_label` and
  `systui_service_provider_menu` (097), `menu_init_utilities` (084) and the
  now-unused `systui_service_provider_menu` compat alias in 113 had no callers
  once the shadowed menus were gone.
- Tests updated to check the live owners: 113's provider list, 073's
  `sysconfig_valid_token` unit check, 080's provider helpers, 097 without
  `menu_services`, and the common-tasks checks now assert its removal.
- README: System basics replaces the removed Common tasks description.

## 1.21.0 — 2026-12-20

### System basics and scan menu fixes

- **Package/file queries are reachable again.** The consolidation removed the
  Scanner entry but the `menu_scan_system` screen never got its queries entry,
  so the package query menu (owners, files, find a file, orphans, largest
  packages, recent package activity) could not be opened at all. The System
  scan menu now offers "Package & file queries", backed by the validated 055
  implementation, which also regains the *largest installed packages* and
  *recently installed/upgraded* queries (dropped when 055 replaced 006's menu).
  The unreachable `menu_scanner` wrapper and the superseded 006
  `menu_scan_queries` are removed.
- **Timezone names are validated before they become paths.**
  `sysconfig_set_timezone` accepted `../../etc/hostname` (it exists, so the
  check passed) and would have pointed `/etc/localtime` at it. Names must now
  be plain `Area/Location` tokens, and `timedatectl` failures fall back to the
  file-based path like `hostnamectl` does for hostname.
- **`sysconfig_set_hostname` falls back when `hostnamectl` is present but not
  usable** (no running systemd manager) instead of failing silently.
- **Saving a scan report validates the target** as an absolute single-line
  path and creates its directory.
- Tests: new `tests/test-system-basics-menu.sh` (14 checks).

## 1.20.0 — 2026-12-20

### Network menu fixes

- **One Network menu.** 056-sysconfig-audit-feature-restore.sh wrapped the
  055 Network menu behind a `settings` entry (plus fail2ban and VNC). The
  fail2ban and VNC entries are now on the Network menu itself and the wrapper
  (and its `_systui_audited_menu_network_core` capture) is gone, as are
  054's superseded `menu_network` wrapper, its `_systui_base_menu_network_audit`
  capture and the original `menu_network` in 006. The menu keeps reusing the
  cached init state instead of probing on every redraw, and `menu_network` is
  dropped from 054's `export -f` list (055 exports it).
- **Advanced network inputs are validated.** MTU requires a valid interface
  name and a value between 68 and 65535, Wake-on-LAN validates its interface
  before building the `systui-wol@<iface>` unit, and an `/etc/hosts` entry
  requires a real IPv4/IPv6 address (with 0-255 octets) plus simple
  hostnames — `not-an-ip` no longer passes as an address and `bad host$` no
  longer reaches the file.
- Tests: new `tests/test-network-menu.sh` (15 checks); test-regressions looks
  for the hostname/timezone helper reuse in 055.

## 1.19.0 — 2026-12-20

### Storage menu fixes

- **Dead Storage menu copies removed.** `033-local-files.sh` still defined its
  own two-entry `menu_storage` (and exported it), and `006-sysconfig.sh` kept
  the original menu; both were replaced by 054/103, and 054's capture of the
  base (`_systui_base_menu_storage_audit`) was never called. 103's front door
  (Storage management, iCloud, iPhone) and 054's validated Storage menu are
  now the only two.
- **`noatime` matches the fstab entry exactly.** It searched `/etc/fstab` with
  `grep -E "[[:space:]]${mp}[[:space:]]"` — an unescaped path used as a regular
  expression, so `/mnt/a.b` also matched `/mnt/axb` and a bracket broke the
  grep. Detection and the rewrite now compare the second fstab field
  (`$2 == mp`) in awk, whitespace in the mountpoint is rejected, and the file
  path honours `SYSTUI_FSTAB` for tests.
- **Destructive storage actions require a real block device** (luksFormat,
  luks open, label, format, SMART test) and the mount check for a busy device
  is a fixed-string match.
- **LUKS mapper names are validated** (letters, digits, `. _ -` only),
  btrfs subvolume paths must be absolute, and the fstab entry builder rejects
  a device/source containing whitespace and honours `SYSTUI_FSTAB`.
- Tests: new `tests/test-storage-menu.sh` (17 checks).

## 1.18.0 — 2026-12-20

### Services menu fixes

- **One provider list on the Services front door.** The Services menu repeated
  the active provider as its own entry (the provider row is already marked
  `[active]`, and its admin menu has "Manage services") and opened a nested
  "Init systems" screen listing the same five providers and diagnostics again.
  The front door now shows the five provider rows, launch/boot command
  configuration, boot analysis, diagnostics and advanced settings; the
  Init-systems picker remains the Shell Managers → initmgr destination.
- **Advanced service settings validate what they write into unit files.**
  `menu_svc_advanced` accepted any text as a service/timer name (a value like
  `../../x` escaped `/etc/systemd/system`) and wrote `RestartSec`, `CPUQuota`,
  `MemoryMax`, `ExecStart` and `OnCalendar` values as-is. Names must now be
  plain unit names (no `/`, whitespace or `..`), `RestartSec` a whole number,
  `CPUQuota` 1-100, `MemoryMax` a size such as `512M`, and the timer command
  and schedule must be one line each.
- **Service creation rejects multi-line description/command values** (they are
  written into unit files as directives) and validates a non-empty `User=`.
- **A custom default boot target is validated** as a unit name instead of
  being passed to `systemctl set-default` / `ln -sfn` unchecked.
- Tests: new `tests/test-services-menu.sh` (14 checks).

## 1.17.0 — 2026-12-20

### Users menu fixes

- **One Users menu.** `006-sysconfig.sh` still defined its own, older
  `menu_users`, fully replaced by `054-sysconfig-audit-fixes.sh`; the
  shadowed copy is removed.
- **"Advanced user settings" is one screen.** The 055 wrapper opened a second
  "Users — Advanced" menu for the policy items. It now offers new-user
  defaults, system-wide password aging, default UMASK, active sessions and
  recent logins directly, calling extracted helpers
  (`sysconfig_user_policy_aging`, `sysconfig_user_policy_umask`,
  `sysconfig_user_show_sessions`, `sysconfig_user_show_lastlog`).
- **login.defs values are validated** before they reach `sed`: a value with a
  slash or `&` used to corrupt the replacement. Max/min/warn days must be
  integers (min/warn non-negative); a backup is still taken. The file path
  honours `SYSTUI_LOGIN_DEFS` for tests.
- **Passwords containing `:` are rejected** in "Add a user" and "Change
  password" — chpasswd splits `user:password` at the first colon.
- **SSH keys are not appended twice**: an existing identical line is reported
  instead of duplicated.
- **Adding to groups checks the names** first and reports unknown groups
  instead of letting usermod fail.
- Tests: new `tests/test-users-menu.sh` (13 checks).

## 1.16.1 — 2026-12-20

### File managers menu fixes

- **Install custom Git repository validates and quotes its input.**
  `fm_plugins_custom` pasted the typed URL into a single-quoted command handed
  to `fm_as_user`, so a value like
  `https://github.com/ok/repo'; touch /tmp/x/PWNED #` executed the injected
  command. It now accepts `owner/repo` or a GitHub URL, requires the result to
  pass `fm_plugin_valid_repo`, rejects `.`/`..` names, checks the destination
  with `fm_plugin_valid_dest` and builds the command through the new
  `fm_sh_quote` single-quote helper.
- **Plugin search is a literal substring match.** It passed the query to awk
  as a regex (`~ q`), so `[` produced `bad regex` and found nothing; it now
  uses `index(tolower(...), q)`.
- **"Write recommended default configuration" backs up first.** It overwrote
  lfrc, `mc/ini`, `yazi.toml` + `keymap.toml` and `vifmrc` with `cat >` and
  never called `fm_backup_config`; the four branches now create the same
  `.systui.bak.<stamp>` backup the configure menus do.
- **`fm_home` returns failure for an unknown user** (it was another
  `getent | cut` pipeline whose status was always 0).
- **`fm_remove` reports truthfully.** It falls back to the binary name when the
  package-name map has no entry (yazi/tere on xbps/zypper/emerge), removes a
  cargo-installed binary found in `PATH`, and says so when the tool is still
  installed after the package manager ran.
- Tests: new `tests/test-file-managers-menu.sh` (16 checks).

## 1.16.0 — 2026-12-20

### Editors menu fixes

- **`menu_micro_plugins` accepts only real users again.** It tested
  `user_home "$u" >/dev/null || …`, but `user_home` is `getent passwd | cut`
  whose status is `cut`'s (0) even for an unknown user, so the error never
  fired. It now captures the home directory and rejects an empty result, like
  `menu_vim_plugins`.
- **`vimcfg` keeps the rest of the file.** It rewrote `/etc/vim/vimrc.local`
  (or `/etc/vimrc.local`) wholesale; it now updates a marked block only. The
  block markers use vim's comment character (`"` – a leading `#` is an Ex
  command in vim, not a comment). `write_marked_block` takes an optional
  comment prefix for that, and drops a legacy `#`-marked block of the same
  name. `menu_vim_plugins` now writes `~/.vimrc` blocks with quote markers too
  (the old `# >>> systui vim plugins >>>` line made vim print E488).
  A `vimrc.local` written by an older release (whole file, known header) is
  reset before the new block is written. The path is overridable with
  `SYSTUI_VIMRC_LOCAL` for tests.
- **`microcfg` merges `settings.json`.** Only `tabsize`, `tabstospaces` and
  `autoindent` are set now; every other key (colorscheme, truecolor, …) is kept
  by `micro_settings_write`. A non-flat file is backed up to
  `.systui.bak` before replacement, and the tab size input must be numeric.
- **Edit config paths that tests can redirect**: `/etc/nanorc` honours
  `SYSTUI_NANORC`.
- **Helix is offered everywhere the editor lists are**: the Editors install
  checklist, the default-editor radio and the package catalogue's Editors
  checklist (which also defaults every entry to off like the Editors menu).
- Tests: new `tests/test-editors-menu.sh` (14 checks).

## 1.15.1 — 2026-12-20

### Shadowed shell copies removed from 006

`006-sysconfig.sh` still carried its own copies of the shell configuration,
plugin and alias menus that `124-shellconfig-all-shells.sh` replaces later in
the load order. Thirteen shadowed copies (about 370 lines) were removed:
`menu_shell_config`, `menu_shell_plugins`, `menu_shell_github_plugins`,
`menu_plain_shell`, `shellcfg_file_for`, `shellcfg_choose_file`,
`shellcfg_validate`, `shellcfg_write_managed`, `shellcfg_populated_entries`,
`plugin_rc_file`, `plugin_choose_shells`, `plugin_show_status` and the
superseded `menu_shell_hierarchy` (which only 108's hierarchy was used in
practice). `aliases_enable` and `aliases_write_fish` stay in 006 because 124
captures them as its base implementations.

With the 006 hierarchy gone, `menu_more_shells` and `menu_nushell` had no
remaining caller and were dropped as well; 124's all-shell list and per-shell
managers replace them.

- Tests: `test-shells-azp.sh`, `test-regressions.sh` and `test-tmux-omz.sh`
  point their checks at the live definitions in 124 / 108.

## 1.15.0 — 2026-12-20

### Shells menu follow-ups

- **One default-shell setter.** `menu_set_default_shell` (006) and
  `sysconfig_shell_set_user` (058) were two different implementations;
  `sysconfig_shell_set_user` now delegates to `menu_set_default_shell`, which
  also lists executable shells registered in `/etc/shells` (not only the short
  names found in PATH), accepts those by path, offers to add the chosen shell
  to `/etc/shells`, and applies it with `usermod -s` (falling back to
  `chsh -s`). The unused `sysconfig_shell_for_user` helper is removed.
- **Purpose-aware user prompts.** `shell_plugin_target` took a fixed "Plugin
  user — Configure shell plugins for which user?" prompt even when reached from
  the config or alias manager. It now takes the purpose ("shell plugins",
  "shell configuration", "aliases") and `shellcfg_target` passes it through, so
  each entry asks for the user it is actually configuring.
- **Readline entry routed through the mappings view.** The Shells menu's
  `readline` entry opened `/etc/inputrc` straight in an editor; it now opens
  the system Readline layer of `menu_shell_mappings` (presets, add, edit,
  view), which accepts a pre-selected layer. Appending a mapping to a file
  outside the target user's home (`/etc/inputrc`) no longer changes its
  ownership.
- Tests: new `tests/test-shells-menu.sh` (single front door, single default
  shell setter, prompt wording, readline routing, static and runtime walks).

## 1.14.0 — 2026-12-20

### One Shells front door

`System Configuration → Shells` was a two-screen wrapper: `Shells` offered
"Shells, frameworks, prompts & plugins" and "Login shell & init system
management", the first re-opening the real nine-item menu, the second
duplicating the login accounts and init actions the Shell Managers hierarchy
already had. Flattened:

- **`menu_shells` is the nine-item shell menu itself** — managers, config
  files, aliases, mappings, plugins, tmux, readline, default shell, advanced —
  and `058-sysconfig-shell-init-login.sh` no longer wraps it. Its
  `menu_shell_init_login` menu (user, newuser, accounts, shellsfile, shprovider,
  initstatus, initswap, services) is removed: login accounts live under
  Shell Managers → Login shells, and init work under Shell Managers → Init &
  services manager (the authoritative `menu_init_manager`).
- **The `tmux` entry opens the consolidated tmux manager** (`menu_tmux_manager`,
  catalogue/sessions/TPM/config) instead of prompting for a user and opening
  the older `menu_tmux` (still the fallback when the manager is unavailable).
- **Dead wrapper layers removed**: 107's `menu_shells` ("Shells & terminal
  environment") and its `_systui_shells_before_tmux_overhaul` capture, 108's
  restore wrapper and `_systui_shell_hierarchy_before_tmux_final` capture, and
  the superseded `menu_shell_hierarchy` definitions in 060, 073 and 076. 108's
  Shell Managers hierarchy is the only `menu_shell_hierarchy`.
- 061's export-cleanup list drops the removed `menu_shell_init_login`.
- Tests: `test-sysconfig-init-service-manager.sh` points its init-manager
  entry assertion at the Shell Managers hierarchy; README's Shells section
  describes the direct menu.

## 1.13.0 — 2026-12-20

### Feature ordinals are contiguous again

- **The gap left when `097-runtime-menu-cleanup.sh` was retired is closed.**
  The 39 modules that held ordinals 098–136 shifted down by one
  (`098-runtime-routing-cleanup.sh` → `097-…`, …, `137-rootfs-ish-argmax-cleanup.sh`
  → `135-…`), so the 136 feature files are numbered 000–135 with no holes and
  `.load-order` keeps the same relative order. The manifest stays
  authoritative; the loader's stale-manifest resolver still maps an old
  numbered name to its file by slug.
- All references — tests, `ci.yml`'s graduated-module lists, `README.md`,
  `docs/ARCHITECTURE.md` — were updated with the names; the next free ordinal
  in the README's authoring example is 136.

### Unused local variables (shellcheck SC2034) removed

Nine module changes clear the remaining SC2034 warnings from the feature
modules that are not in the graduated (warning-clean) list:

- `021-multi-install-optimizer.sh` — unused `bin` in the managers read loop.
- `026-mmdebstrap-no-unshare.sh` — unused `skip_next` in the mmdebstrap wrapper.
- `031-rootfs-oci-sources.sh` — unused `layer` (skopeo branch) and the unused
  `source` parameter of `rootfs_download_oci_image`.
- `043-rootfs-ish-readiness-repair.sh` — unused `line`.
- `116-final-init-provider-switch.sh` — unused `pm`.
- `117-rootfs-source-adapters.sh` — unused `init` (Gentoo stage3 menu).
- `120-package-install-options.sh` — unused `line`.
- `124-shellconfig-all-shells.sh` — unused `general` assignment.
- `003-rootfs.sh` and `006-sysconfig.sh` have no SC2034 warnings.

## 1.12.1 — 2026-12-20

### Dead configuration guard removed

- **A heredoc-aware audit found no dead top-level variables** in `src/` — the
  candidates that looked unreferenced were generated file content inside
  `cat > file <<EOF` blocks (`/etc/systui-build.conf`, the systemd/OpenRC unit
  and config files) and `export`s consumed by external tools
  (`http_proxy`/`HTTP_PROXY`, `NNN_PLUG`), which are intentional.
- **`103-software-catalogue-collections.sh` no longer guards a function that
  does not exist**: `catalogue_collections` called
  `declare -F systui_catalogue_registry_ensure && systui_catalogue_registry_ensure`
  but `systui_catalogue_registry_ensure` is defined nowhere in the tree (the
  registry ensures itself through `systui_catalogue_registry_count` in 101).
  The no-op guard is removed.

## 1.12.0 — 2026-12-20

### Orphaned feature functions swept

A zero-reference audit of every function defined in `src/features/` (no caller
in any source, test or script) removed 23 orphaned functions across eight
modules:

- `003-rootfs.sh`: `rootfs_brl_run` (superseded by the Bedrock strata manager).
- `006-sysconfig.sh`: `valid_username`, `keyring_is_installed`,
  `brew_set_root_bypass`, `_brew_root_profile`, `_brew_root_reinstall_wrapper`,
  `fm_plugin_registry_count`, `awesome_linux_github_build`.
- `107-unified-package-installation.sh`: `systui_install_collection_packages`.
- `112-tmux-catalogue-multiselect.sh`: `systui_tmux_plugin_selector`.
- `121-package-install-options.sh`: `systui_pm_install_with_choice`.
- `127-ios-linuxkit-manager.sh`: `systui_ioskit_ish_bin_for`,
  `systui_ioskit_require_tool`, `systui_ioskit_src_parent`,
  `systui_ioskit_image_path`, `systui_ioskit_tags_text`,
  `systui_ioskit_diagnostics`, `systui_ioskit_diagnostics_text`,
  `systui_ioskit_build_env` (defined twice, dead; `systui_ioskit_build_vars`
  in `126-build-env.sh` is the live helper).
- `128-ios-linuxkit-autoconfig-aot.sh`: `systui_ioskit_complete_setup`.
- `134-rootfs-container-virt.sh`: `cn_require_dialog`, `cn_valid_bool`,
  `cn_valid_host_port`.

## 1.11.2 — 2026-12-20

### Dead Bedrock helpers removed

An audit of the Bedrock modules for helpers nothing calls (and for wrappers of
functions that no longer exist) removed five orphaned functions:

- `bedrock_stratum_pm_edit_config` (016) — superseded by 091's raw file
  editor (`bedrock_systui_edit_config`) when the 016 menu was removed.
- `bedrock_aok_compat_summary` (018).
- `bedrock_aok_catalog_arch_note` (072).
- `bedrock_aok_oci_sources_edit` (089) — the `BEDROCK_AOK_OCI_SOURCES` file is
  still read by the OCI fallback rows; only the unused editor was dropped.
- `bedrock_systui_quote` (091) — the quoting helper outlived its call sites
  (the stratum executor quotes its arguments itself).

Every remaining `declare -F` guard in the Bedrock modules resolves to a defined
function or an external command, and `resolve_url` in 072 is part of the
heredoc patch written into `brl`, not module code.

- Tests: `test-bedrock-full-strata-integration.sh` asserts the removed names
  stay gone.

## 1.11.1 — 2026-12-20

### Dead host+Bedrock front door swept from 091

- **Removed `bedrock_systui_integrated_packages_menu()` and its
  `menu_packages` override** (with the
  `_systui_packages_before_bedrock_full_integration` alias) from
  `091-bedrock-full-strata-integration.sh`. `102-menu-consolidation.sh` owns
  the Package Configuration front door, so the override was unreachable, and
  the helper was `unset` again at the end of the module.
- The `unset -f` line went with it; `menu_packages` now has just the original
  006 definition and the final 102 one.
- The `bedrock_aok_compat_finalize` wrapper stays — `bedrock_aok_install()`
  resolves it at run time.
- Tests: `tests/test-bedrock-full-strata-integration.sh` asserts the removed
  names are gone and keeps the compat wrapper check.

## 1.11.0 — 2026-12-20

### One Bedrock strata module (097 retired)

- **`097-runtime-menu-cleanup.sh` is gone; everything it held now lives in
  `091-bedrock-full-strata-integration.sh`**, so the whole Bedrock strata
  surface is one module: the capability scan, the strata manager list
  (`bedrock_systui_package_managers_menu`), the per-stratum manager menu
  (`bedrock_systui_manager_menu`), the install-target picker
  (`systui_bedrock_install_target_menu`, the version that skips strata without
  a usable package manager), the stratum multi-install helper
  (`systui_bedrock_stratum_multi_pm_install`) and the `unset -f` of the
  obsolete host+Bedrock front door.
- **`093-bedrock-global-install-targets.sh` loses its older, superseded
  `systui_bedrock_install_target_menu`** (it offered strata with an `[unknown]`
  manager). 091's version replaces it and still loads before 093's wrappers,
  which call it by name at run time.
- The feature manifest and CI's graduated-module list no longer name 097.
- Tests: `test-runtime-menu-cleanup.sh` folded into
  `test-bedrock-full-strata-integration.sh` (install-target filtering, helper
  presence, 093 no longer defines a second picker);
  `test-bedrock-packages-native-nesting.sh` and
  `test-runtime-routing-cleanup.sh` order checks updated.

## 1.10.1 — 2026-12-20

### One module owns the Bedrock strata menus

- **`091-bedrock-full-strata-integration.sh` now defines both the Bedrock
  strata manager list (`bedrock_systui_package_managers_menu`) and the
  per-stratum manager menu (`bedrock_systui_manager_menu`) it opens.** The list
  moved out of `097-runtime-menu-cleanup.sh`, which keeps the install-target
  menu, the stratum multi-install helper and the obsolete-helper cleanup.
- Tests updated: `test-runtime-menu-cleanup.sh` and
  `test-bedrock-packages-native-nesting.sh` point at 091 for the list menu,
  and `test-bedrock-strata-pm-menu.sh` asserts 091 owns both menus.

## 1.10.0 — 2026-12-20

### One Bedrock stratum menu

- **The two per-stratum Bedrock menus are now one.** `016-bedrock-strata-pm-menu.sh`
  defined its own per-stratum menu (`bedrock_stratum_pm_menu`), its own stratum
  picker and its own Package Configuration front door (`menu_packages`, which
  the later menu layers overrode, so it was unreachable). That menu, the
  picker and the front-door override are gone; 016 is now the helper library
  only (in-stratum command mapping, package-name validation, install helper,
  view/edit and the query helper below).
- **The scan-driven stratum manager menu** (`bedrock_systui_manager_menu` in
  `091-bedrock-full-strata-integration.sh`, reached from Package Managers →
  Bedrock strata package managers) now carries the operations the old menu
  had: update, remove, search, info, list, autoremove, clean and audit, beside
  the configuration checklist, install, raw file editor, stratum shell and
  rescan.
- New `bedrock_stratum_pm_query <pm> <search|info|list> [term]` builds the
  in-stratum query command (apt, apk, pacman, dnf, yum, zypper, xbps, emerge,
  opkg) with the term quoted for the stratum shell.
- Tests: `tests/test-bedrock-strata-pm-menu.sh` checks that 016 defines no
  second menu, that the scan-driven menu carries the merged operations and
  that the query helper builds the in-stratum command.

## 1.9.0 — 2026-12-19

### Bedrock strata: Homebrew, pipx and Go

- **The Bedrock capability scan now detects brew, pipx and go in strata**,
  alongside the managers scanned before, with config paths for the raw file
  editor (`/root/.config/homebrew/brew.env`, `/root/.config/pipx/config`,
  `/root/.config/go/env`) and install commands (`brew install`,
  `pipx install`, `go install`).
- **Their checklists are root-aware**: the Homebrew checklist writes the
  stratum's `/root/.config/homebrew/brew.env` (host: the root-compat env file
  as before); the pipx and Go checklists write
  `/root/.config/pipx/config` and `/root/.config/go/env` under the stratum
  root, with `$HOME` values inside the file rewritten to the stratum's
  `/root` (as for the other language managers).
- `PM_STRATUM_TAGS` lists brew, pipx and go too.
- Tests updated (`tests/test-bedrock-stratum-config-checklists.sh`,
  `tests/test-bedrock-full-strata-integration.sh`).

## 1.8.0 — 2026-12-19

### Bedrock strata: apt-fast, aptitude, yay, paru and snap

- **The Bedrock capability scan now detects apt-fast, aptitude, yay, paru and
  snap in strata**, so they appear in the per-stratum manager menu next to the
  managers already scanned, with the same *Configuration options (SPACE to
  select)* checklist as the host.
- **The apt-fast, aptitude, yay and paru checklists are root-aware**:
  `/etc/apt-fast.conf`, `/etc/apt/apt.conf.d/90systui-aptitude`,
  `/root/.config/yay/config.json` and `/etc/paru.conf` under the stratum root.
  `aptfast_get`/`aptfast_set` now read and write the scoped
  `/etc/apt-fast.conf` (through `PM_ADV_ROOT`), and the `apt-config dump`
  validation of the aptitude file is skipped for a stratum.
- **The snap checklist runs `snap` inside the stratum** through the stratum
  executor (`pm_adv_run` → `brl strat -r <stratum> snap ...`) for its state
  probes and writes, like the flatpak checklist.
- The stratum install helper gained commands for the five managers
  (`apt-fast install`, `aptitude install`, `yay -S`, `paru -S`,
  `snap install`) and config paths for the raw file editor.
- `PM_STRATUM_TAGS` lists them alongside the other stratum-capable managers.
- Tests: `tests/test-bedrock-stratum-config-checklists.sh` and
  `tests/test-bedrock-full-strata-integration.sh` updated.

## 1.7.0 — 2026-12-19

### Bedrock stratum checklists for the secondary managers

- **Bedrock stratum checklists now cover the secondary managers the capability
  scan detects as well** — nala, nix, flatpak, pip (including the `pip3` probe
  name), npm, pnpm, yarn, cargo, RubyGems and Composer, alongside the native
  managers already supported. `PM_STRATUM_TAGS` lists them and
  `pm_stratum_advanced_menu` maps `pip3` to `pip`.
- **Stratum checklists write the stratum's system-wide configuration files**,
  the same paths the capability scan reports: `/etc/pip.conf`, `/etc/npmrc`,
  `/etc/pnpmrc`, `/etc/yarnrc`, `/etc/gemrc`, `/root/.cargo/config.toml`,
  `/root/.config/composer/config.json`, `/etc/nix/nix.conf` and
  `/etc/nala/nala.conf` under the stratum root. Values that used `$HOME`
  (npm prefix, cargo target dir, pipx directories, yarn cache, go bin, …) use
  the stratum's `/root` when a stratum root is set.
- **Command-driven checklists run inside the stratum.** New `pm_adv_run`
  executes a manager command directly on the host or, for a stratum, through
  `bedrock_systui_exec` (`brl strat -r <stratum>`). The flatpak checklist
  (remotes, languages, report-os-info) and the nala version probe use it.
- Tests: `tests/test-bedrock-stratum-config-checklists.sh` covers the rooted
  secondary files, the title prefix, `$HOME` isolation and the flatpak
  stratum executor routing.

## 1.6.0 — 2026-12-19

### Bedrock strata configuration checklists

- **Each Bedrock stratum's native package manager gets the same
  space-to-select configuration checklist as the host**, evaluated against the
  stratum's own files under `/bedrock/strata/<stratum>/etc/…` instead of the
  host's `/etc`. The runtime native checklists (APT, pacman, DNF/YUM, zypper,
  apk, XBPS, Portage/emerge and the new opkg checklist) read their root from
  `PM_ADV_ROOT` and their title from `PM_ADV_PREFIX`; both are empty for the
  host, so the host menus are unchanged.
- **The Bedrock stratum manager menu** (`091-bedrock-full-strata-integration.sh`)
  opens the checklist from *Configuration options (SPACE to select)*; the raw
  configuration editor moved to its own *View/edit `<manager>` configuration
  file* entry. The per-stratum utility menu in
  `016-bedrock-strata-pm-menu.sh` has the same split (`config` = checklist,
  `edit` = raw file editor).
- **New opkg checklist** (`/etc/opkg/opkg.conf`): `check_signature`,
  `force_space`, `nodeps` — opkg is the package manager of OpenWrt/Entware
  strata and is not part of the host Package Managers list.
- `pm_stratum_advanced_menu <stratum> <manager>` refuses an unknown stratum or
  a manager without a checklist with a message, and runs the checklist in a
  subshell so `PM_ADV_ROOT` never leaks into a later host checklist.
- Tests: new `tests/test-bedrock-stratum-config-checklists.sh` (static wiring,
  rooted writes with `PM_ADV_ROOT`, title prefix, opkg options, host
  isolation).

## 1.5.1 — 2026-12-19

### Package Managers install checklist

- **The Install package managers checklist lists the distribution-native
  managers too** — APT, pacman, DNF, YUM, zypper, apk, XBPS and
  Portage/emerge — so the checklist covers the same 26 managers as the
  Package Managers menu (it previously omitted the eight native ones). Each
  row shows its state: installed, not installed, or "not available for this
  distro" when the host's package manager has no package for that manager.
- **A native manager installs through the host's package manager** where a
  mapping exists — dnf on Debian/Ubuntu and Arch, yum on Debian/Ubuntu,
  pacman on Debian/Ubuntu (`pacman-package-manager`) and Alpine, zypper on
  APT/RPM hosts, apt on RPM hosts and Alpine, XBPS on Alpine. The unattended
  installer layer gained `sysconfig_pm_auto_<manager>` functions for all
  eight (through `sysconfig_pm_auto_native_manager`), and
  `sysconfig_pm_auto_command` knows each probe command.
- **Native managers are never offered by Uninstall package managers**: removing
  the host's own package manager in bulk is not something the menu should
  offer.
- The Bedrock-aware status label (`092-bedrock-native-pm-status.sh`) uses the
  same native-manager rule as the host checklist.

## 1.5.0 — 2026-12-19

### Package Managers menu

- **One Package Managers menu instead of four nested ones.** System
  Configuration > Packages > Package managers used to open three stacked menus
  with the same title — a multi-install wrapper, a consolidation wrapper and a
  zypper wrapper — before reaching the individual managers list. The wrappers
  and their alias helpers are gone; `menu_package_managers` has a single
  definition (in `102-menu-consolidation.sh`) and offers **Install package
  managers**, **Uninstall package managers**, one entry per package manager
  with its installed state, Bedrock strata managers when Bedrock is present,
  and Back.
- **The manager list is data-driven** (`systui_pm_catalogue` /
  `systui_pm_open` in `006-sysconfig.sh`), so the menu and the dispatcher
  cannot drift apart. zypper opens the full Zypper manager
  (`menu_zypper_manager`) directly instead of appearing twice.

### Per-manager configuration checklists

- **Every package manager's `config` option is now a space-to-select checklist
  of that manager's own configuration options**, pre-checked from its
  configuration file. The duplicate `Advanced settings` entries, the separate
  `tune` entries and the standalone native tuning menu were folded into it, so
  each manager menu has one configuration entry.
- **New manager-specific checklists**:
  - **apt-fast** — `/etc/apt-fast.conf`: `_MAXNUM`, `_MAXCONPERSRV`,
    `_SPLITCON`, `_MINSPLITSZ`, `_PIECEALGO`, `DOWNLOADBEFORE`, `APTCACHE`,
    `DLDIR`, `APT_FAST_APT_AUTH`, `MIRRORS`, `_APTMGR`.
  - **Nala** — `/etc/nala/nala.conf`: `auto_update`, `auto_remove`,
    `full_upgrade`, `update_show_packages`, `assume_yes`, condensed summary and
    the size/speed units (the classic and new nala config keys are selected by
    the installed nala version).
  - **aptitude** — `/etc/apt/apt.conf.d/90systui-aptitude`:
    `Recommends-Important`, `Delete-Unused`, `Purge-Unused`,
    `Autoclean-After-Update`, `Safe-Resolver`, `Always-Use-Safe-Resolver`,
    `Auto-Install`, `Keep-Suggests`.
  - **yay** — `~/.config/yay/config.json`: 20 keys (combinedupgrade,
    batchinstall, bottomup, sudoloop, devel, cleanAfter, keepSrc, provides,
    pgpfetch, menus, useask, doubleconfirm, singlelineresults,
    separatesources, redownload, rebuild, removemake, sortby).
  - **paru** — `~/.config/paru/paru.conf`: 21 `[options]` flags (UpgradeMenu,
    CombinedUpgrade, BatchInstall, CleanAfter, KeepSrc, KeepRepoCache, Devel,
    PgpFetch, Provides, NewsOnUpgrade, UseAsk, SaveChanges, SudoLoop, BottomUp,
    RemoveMake, FailFast, AurOnly, NoCheck, Sign, InstallDebug, SortBy).
- **Expanded checklists**: APT (assume-yes, show-versions, phased updates,
  compressed indexes, download limit), pacman (LocalFileSigLevel, HoldPkg,
  IgnorePkg, IgnoreGroup), DNF/YUM (assumeyes, repo_gpgcheck,
  localpkg_gpgcheck, obsoletes, tsflags=nodocs, exclude), zypper
  (allowVendorChange, allowDowngrade, autoRefresh, autoImportKeys), apk
  (edge/main), XBPS (ignorepkg, noextract), Portage (getbinpkg,
  ACCEPT_LICENSE), Nix (accept-flake-config, require-sigs,
  keep-env-derivations, fallback), Homebrew (all feature toggles plus the
  value settings in one checklist), pip (require-virtualenv, no-input,
  progress-bar, proxy), pipx (PIPX_* variables), npm (seven more keys), pnpm
  (its own pnpm-specific checklist), Yarn (its own yarnrc syntax), Cargo
  (net.retry, http.timeout, lto, codegen-units), RubyGems (update-sources,
  bulk_threshold), Composer (secure-http, process-timeout, discard-changes,
  cache-files-maxsize), Go (GOTOOLCHAIN, GOWORK). Flatpak and Snap checklists
  now write real `flatpak config` and `snap set system` keys.

### Fixes

- **pacman's checklist no longer duplicates option lines.** Enabling an
  option that existed commented (`Color`, `VerbosePkgLists`) both uncommented
  the shipped line and inserted a second one; it now uncomments when the line
  exists and only inserts when it is absent.
- **The APT reset entry removes both generated files** (`90systui-advanced`
  and `90systui-aptitude`) and the `90systui-tune` file the old tune entry
  left behind.

### Tests

- New `tests/test-package-manager-menus.sh`: one `menu_package_managers`
  definition, no nested wrapper aliases, the menu lists every catalogue
  manager, no old nested entries, and every manager resolves to a
  space-to-select checklist with several options.
- `test-features.sh` checks the `config)` wiring and `test-package-manager-
  multiselect.sh` / `test-bedrock-packages-native-nesting.sh` point at the
  consolidated menu.

## 1.4.0 — 2026-12-19

### Main menu

- **The dashboard option is removed from the main menu.** The home dashboard
  module and its test are gone: the launcher's `main_menu()` is again the only
  definition of that menu, and it opens straight onto System Health, iSH-AOK
  Tools, Root Filesystems, System Configuration and Quit.
- The main-menu description no longer advertises the dashboard.

### Feature filenames

- **Every feature module is named `NNN-slug.sh`.** The load ordinal is a
  three-digit number matching the module's position in `src/features/.load-order`
  (000 loads first), so a sorted listing reads in load order. The old names —
  runs of `z` up to 60 characters long, `-final`, `-overhaul` and dropped
  numeric phases — are gone; the longest filename is now 41 characters instead
  of 99.
- **`.load-order` is rewritten in the same order**, so behaviour is unchanged:
  every module still loads at exactly the point it did before.
- **The loader's stale-manifest resolver understands both spellings.** An
  existing installation that updates its feature files but still carries an
  older `.load-order` entry (`zzzz…-name.sh`, `72-name.sh`, `…-final.sh`)
  resolves it by its normalised slug — load prefix, `-final` and `-overhaul`
  dropped — to the numbered file. All 137 pre-1.4 names resolve to their
  renamed file; an ambiguous or truly missing entry still fails.
- **CI's "modern" set is an explicit list.** The warning-level ShellCheck and
  the runtime-invariant checks used to select the graduated modules with the
  `[0-9]+-*.sh` filename pattern, which after this rename matched every file
  including the transition override layers. The 66 graduated modules are now
  named in the workflow, together with a comment that new modules are added
  there once they are warning-clean.
- Test fixtures and assertions that pinned the old filenames (including the
  escaped `\.sh` forms and the manifest ordering checks) now use the new
  names. README and `docs/ARCHITECTURE.md` describe the naming scheme as it
  actually is: an ordinal load prefix plus a readable slug.

### Performance

- **Function unexport is one call instead of one call per function.**
  `systui_unexport_all_functions` (core loader) and the two ARG_MAX cleanup
  modules collected the exported names and called `export -n -f` once per name.
  They now read the names into an array and make a single `export -n -f` call.
  With 1500 exported functions this measures ~0.4 s instead of ~0.7 s on
  iSH-AOK; the scrub runs on every fourth feature during startup.
- **The tmux-awesome catalogue directory is resolved on use, not at load.**
  The module called `systui_tmux_user_home` — a `getent | cut` pipeline — at
  source time to fill a variable every tmux menu then read. It is now the
  `systui_tmux_awesome_dir` helper, called where the directory is needed.
- **Three iOS-linuxkit features source their build-env helper with a parameter
  expansion** (`. "${BASH_SOURCE[0]%/*}/126-build-env.sh"`) instead of forking
  `dirname` at startup.
- **The mmdebstrap probes at startup run once instead of twice.** Both
  `026-mmdebstrap-no-unshare.sh` (`type -P mmdebstrap`) and
  `048-mmdebstrap-ish-exec.sh` (`command -v mmdebstrap`) ran a silent existence
  check and then repeated the probe to capture the path; the path is now
  captured once.
- **The iSH health module no longer exports `menu_health`.** The last
  `export -f` in the graduated module set is gone, so the modern-module
  invariant holds when the module is checked.

### Fixes

- **The iSH mmdebstrap shim was written to `/mmdebstrap`.** The path was built
  in a single `local dir=... shim="$dir/mmdebstrap"` statement, which expands
  `$dir` before the assignment takes effect; `dir` and `shim` are now assigned
  separately, so the shim lands in `$SYSTUI_TMP/mmdebstrap-ish-bin/mmdebstrap`
  as intended.

### Docs

- The README's "Adding Features" section now describes the real loader: name
  the file, register it in `.load-order`, no `export -f`, call it from the menu
  that owns the entry. The broken `docs/DEVELOPER_GUIDE.md` reference (the file
  does not exist) points at `docs/ARCHITECTURE.md`.

### Removed

- `src/features/dashboard.sh` and `tests/test-dashboard.sh` — unused once the
  main-menu option was removed.

## 1.3.1 — 2026-11-28

### Guest root filesystems — download any distribution

- **The guest image picker downloads distributions, not just Alpine.** *Add an
  image* now offers the pinned/newest/edge Alpine release, a catalogue of
  official arm64 archives (Alpine, Arch Linux ARM, Void, Gentoo stage3, openSUSE
  Tumbleweed), the full Linux Containers catalogue (Debian, Ubuntu, Fedora,
  Rocky, Alma, Kali, Arch, …), a local tarball and any URL. Release and variant
  lists come from the live index, and every entry ends in one path: download →
  SHA-256 → architecture probe → atomic import.
- **Checksums are taken from the publisher**, not from a constant: the Alpine
  `.sha256` sidecar and the Linux Containers `SHA256SUMS` are read at download
  time, so a new patch release needs no code change.
- **The default Alpine pin is probed before use.** When the mirror no longer
  serves the pinned archive, the newest release in the same branch (then the
  newest branch that actually publishes an aarch64 minirootfs) is offered
  instead of failing; v3.25 is empty today while v3.24 carries 3.24.4.
- **The architecture probe reads real distributions.** It checks `bin/busybox`,
  then `usr/bin/env`, `/bin/dash` and `/bin/sh`, and handles `.tar.xz`,
  `.tar.bz2` and `.tar.zst` — a Debian image without busybox no longer reads as
  "unknown".
- **Index parsing matches both `HREF` and `href`** and strips `./`,
  `../` and query strings; the previous pattern only matched lowercase `href`,
  which no Linux mirror uses.
- **Archives are converted before import.** `fakefsify` reads a gzip'd tar only
  (`archive_read_support_filter_gzip`), so a `.tar.xz`, `.tar.zst`, `.tar.bz2`
  or plain `.tar` is converted once beside the download and reused — every
  catalogue entry would otherwise fail with "Unrecognized archive format".
- **PAX archives are re-packed losslessly.** libarchive aborts with "Pathname
  can't be converted from UTF-8 to current locale" on names marked UTF-8, which
  Debian and Ubuntu both ship (`NetLock_Arany_=Class_Gold=_Főtanúsítvány`), so
  the import stopped at 1.7 MB of a 469 MB image. The archive is extracted and
  re-packed to GNU/ustar — same names, same bytes, no UTF-8 flag — verified by
  entry count. Importing Debian bookworm and Alpine 3.24.4 now completes and a
  `fakefsify` → `unfakefsify` round-trip returns the same 15 068 entries.

### Menus

- **AOT JIT is a front-door entry** instead of a child of *Validate and
  release*: guided workflow → status → stages → toolchain → about, with the
  gadget shell moved next to the stages it inspects.
- **Guided AOT asks nothing twice.** Paths derive from one workspace, so the
  seven-answer prompt is gone from the wizard; it runs setup, both builds, the
  training guest, preparation, record, link and validate, and stops at the
  first failure naming the stage.
- **The AOT toolchain screen** keeps only workspace paths, setup, recorder and
  gates — status and the pipeline description live on the index above it.
- **Setup** now leads with *Install and build* (runs the saved profile), then
  the profile, re-detection and advanced controls.
- **The AOT training guest uses the guest manager**, so the distribution
  catalogue is one menu away, and the chosen image is persisted as
  `IOSKIT_AOT_ROOT` after checking `data/` and `meta.db`.

### Tests

- `tests/test-ios-linuxkit-guest-catalogue.sh` covers index parsing, release
  resolution, checksum extraction, catalogue rows, the shared download path and
  the offline menu rendering, with no network.

## 1.3.0 — 2026-11-27

### Ahead-of-time JIT — deep-analysis fixes

- **`Link AOT executable` dead-ended after one failure.** meson/make wrote
  straight into the output directory, so a failed attempt left it behind and
  the next attempt hit "Refusing to overwrite" with no way out. The step now
  asks before replacing an existing build, and removes its own output when the
  configure, build or artifact check fails, so it can always be retried.
- **`Record images` could destroy a good recording set.** Recording now goes
  into a staging directory that is swapped in only after all six artifacts
  verify; a failed or incomplete run keeps the previous set and leaves no
  staging directory behind.
- **The linked output path is validated before anything runs.** It reaches
  meson and make unquoted, and an unvalidated path containing `;` became a
  command — now rejected up front with the same rules as every other AOT path.
- **Guest preparation distinguishes its two failures.** "python3 is not
  installed" and "python3 cannot import zlib" are reported separately (they
  need different fixes), and the probe no longer depends on the shell
  supporting `-ec` combined options.
- **Status shows each artifact once**, with its path, instead of printing
  "Recordings" and "Evidence" twice.

### Guest rootfs download — resume instead of restart

- **A dropped connection no longer throws the transfer away.** The fetcher
  resumes with `curl -C -` (or `wget -c`) from the bytes already on disk, and
  retries six times with a short backoff before giving up and keeping the
  partial file.
- **`--max-time` is gone.** It capped a healthy large transfer exactly like a
  stalled one, and the retry then started from zero. A transfer is bounded by
  progress instead: `--speed-time`/`--speed-limit` abort once the rate collapses.
- **Each attempt reports what it is doing**: the attempt number, the bytes
  already on disk, and the exit status of a failed try. A download running in a
  capture window no longer looks indistinguishable from a hang.
- A transfer that reports success without adding a byte (a server closing
  cleanly mid-file) counts as a failure and is retried.

### One setup profile for both tools

- **`Quick setup` now runs a saved profile** instead of a fixed sequence:
  `runtime` (checkout, dependencies, release build), `runtime + AOT`
  (also configures the AOT workspace and builds the recorder) or `full`
  (adds a guest rootfs import). The profile is stored in the shared config,
  shown on both setup screens, and each step reports before it runs — a step
  that cannot run (a release build on x86_64, the AOT recorder off AArch64)
  says why instead of failing the run.
- **The AOT screens share one workspace.** Rootfs → Ahead-of-time JIT derived
  it from the checkout while its Toolchain submenu used `$HOME/ios-linuxkit-aot`,
  so configuring one left the other showing a different path. The checkout's
  `…/aot` is now canonical, every derived path is persisted the first time it
  is computed, and choosing a workspace in either screen re-derives the rest.
- **Every profile can be rehearsed**: the runner takes `--dry-run` and prints
  the exact steps without touching the host.

### Guest rootfs image pin

- **The pinned Alpine image moves to `alpine-minirootfs-3.24.4-aarch64`**
  (was 3.24.2), verified against the published `.sha256`
  (`4b14c18f…`). The version now lives in one constant
  (`SYSTUI_IOSKIT_FALLBACK_ROOTFS_RELEASE`) instead of being spelled out
  twice in the URL, so the next bump is a one-line change.
- **The add-image screen says when the pin is behind the mirror**
  (`Update available: alpine-minirootfs-….tar.gz`), so a stale pin is visible
  where the choice is made rather than only in the changelog. A pin that has
  fallen behind still downloads and verifies — the failure mode of an old pin
  is an older guest, never a corrupt one.

### Guest rootfs import (Rootfs → iSH-AOK → iOS-linuxkit → Guest root filesystems)

- **"Download and import the pinned Alpine rootfs" no longer hangs at 100%.**
  The fetcher had no timeouts, so a server or proxy that stopped sending left
  `curl` waiting indefinitely with the progress bar already complete.
  Transfers now cap the connect phase (`--connect-timeout 20`), abandon a
  transfer that stops moving (`--speed-time`, `--speed-limit`), and have an
  absolute ceiling (`--max-time 1800`); all three are adjustable through
  `SYSTUI_IOSKIT_*` environment variables. `wget` gets the equivalent read
  timeout.
- **A re-run reuses the verified archive** instead of downloading again, and
  prints which archive it is using. A mismatched archive is fetched again.
- **Imports are atomic.** `fakefsify` now writes into a staging directory that
  is renamed into place only after it looks like a rootfs. A failed or
  interrupted import leaves no half-image (which previously *looked* installed,
  because any directory with `data/` or `bin/` counted), and replacing an
  existing image restores the previous one if the new import fails.
- **Both `fakefsify` argument shapes work.** The iSH-AOK build takes a flags
  directory first (`<flags dir> <tarball> <output> <flags…>`); the upstream
  tool takes `<tarball> <output>`. The importer asks the binary's usage line
  rather than guessing, and removes the flags directory afterwards.

### Ahead-of-time JIT (Rootfs → Ahead-of-time JIT)

- **`Configure paths` saved the wrong values.** The save loop iterated the
  directory *values* and then asked for `"${!p}"` by name, so all seven
  settings (`IOSKIT_AOT_DIR`, `_ROOT`, `_RECORDINGS_DIR`, `_OUTPUT_DIR`,
  `_GADGET_DIR`, `_RECORDER_DIR`, `_EVIDENCE_DIR`) ended up holding the last
  directory typed. Saving is now one explicit write per setting through
  `ios_aot_save_paths`, which updates the live variables only after the file
  is written.
- **`Install training guest packages` was inverted.** Answering *No* returned
  success and skipped the work; answering *Yes* ran it and then failed with a
  bare status 1 on any error. It now refuses on *No*, reports a real message on
  failure, and verifies `import zlib` inside the guest afterwards.
- **Builds honour the artifact path.** A target that ignores its output
  variable now has its `ish` adopted into the configured directory
  (`ios_aot_adopt_artifact`) instead of failing with "ish is missing"; an
  existing binary is never replaced.
- **Cancelling is side-effect free.** `Build`, `Record`, `Link` and `Validate`
  ask before creating their output directory instead of after.
- **Validation evidence must be fresh.** The old check passed whenever the
  evidence directory existed, which it always did. Validation now fails unless
  this run wrote a new file into it.
- **The guided workflow asks for paths once.** The second `Configure paths`
  pass (seven prompts to re-point one rootfs) became `ios_aot_paths_root_only`.
- **One AOT menu instead of two competing ones.** Rootfs → Ahead-of-time JIT is
  now an index — Status / Guided workflow / Run one stage / Toolchain /
  Shell / About — with the stages in pipeline order one level down. The saved
  toolchain menu (Bun workspace, recorder build, gate checks) is reachable as
  *Toolchain* rather than being shadowed.

### Repository cleanup

- Removed `tools/rewrite-function-aliases.py`: it was a one-off migration that
  rewrote `eval "$(declare -f fn | sed …)"` into parameter expansion. No such
  call site is left, and nothing referenced the script.
- Removed a committed `__pycache__/*.pyc` build artifact and added a
  `.gitignore` (`__pycache__/`, `*.pyc`, `build/`, `dist/`, `*.ipa`, `*.log`,
  `Payload/`, `.DS_Store`).
- Merged `FEATURE-MAP.md` into `IOS-APP.md` as a "Where the app ends and systui
  begins" section — the two documents described the same boundary from two
  angles and only linked to each other.
- Deleted two feature modules whose every definition was already superseded by
  a later module in `.load-order`:
  `zz-rootfs-distro-manager-multiselect.sh` (its bulk installer and menu are
  provided by `zzzzzzzzzzzzzz-multi-install-optimizer.sh` and
  `zzz-rootfs-distro-managers-extended.sh`) and
  `zzzzzzzzzzzzzzzzzzzzzzzzz-provision-direct.sh` (its
  `menu_ultimate_provision` was replaced by the final provision module, and the
  `export -f` it carried is scrubbed by the loader on iSH anyway). The
  multiselect test went with it; the live behaviour stays covered by
  `tests/test-multi-install-optimizer.sh`.

### Dependencies

- **`docs/DEPENDENCIES.md` is generated from `share/systui-deps.tsv`** and
  checked in CI, so the documented package map, the one-line install command
  for every distribution and the manifest cannot drift apart.
- **`install.sh --print-deps`** prints the exact install command for the host
  it is run on, with no root and no network access — the thing to paste into a
  minimal image where you would rather not run the installer first.
- **`tools/deps-verify.sh <family>`** checks that every command the manifest
  promises really exists, and reports advisory ones separately.
- **`tools/deps-audit.py`** validates the manifest (field count, tiers,
  duplicate names, package/command syntax) and requires the commands systui's
  startup path needs to be provided by some row.
- **A package cell may list several packages with `+`** (Alpine ships
  `util-linux` in `util-linux` + `util-linux-misc`), and an optional tenth
  column overrides the dnf name on zypper hosts — openSUSE needs
  `ncurses-utils` and `procps` where Fedora has `ncurses` and `procps-ng`.
  `lsblk`/`findmnt` moved to advisory commands: Alpine does not ship them.
- **`.github/workflows/deps.yml`** installs the manifest set inside Debian 12,
  Ubuntu 24.04, Alpine 3.22, Arch, Fedora 41, openSUSE Tumbleweed and Void
  containers, then runs `tools/deps-verify.sh` in each. A wrong package name
  now fails CI instead of a user's install.

### Installer portability

- **`install.sh` and `update.sh` are plain POSIX sh.** `sh install.sh`,
  `dash install.sh`, `ash`/BusyBox, `bash`, `zsh`, `ksh` and `mksh` all run the
  real script — no Bash needed on the host, no re-exec trampoline, so an
  install no longer fails on a minimal image that has no bash yet (bash is
  still installed as a *runtime* dependency of systui itself).
- zsh is switched to sh semantics at the top of both scripts (`emulate -R sh`):
  without it an unquoted expansion is a single word in zsh and every package
  list would have been passed as one argument.
- Arrays became word lists, `$'\t'` became a `TAB` variable, `echo -e` became
  `printf %b`, `BASH_SOURCE` became `$0`, and the last `var+=` appends were
  spelled out. `set -Eeuo pipefail` is `set -eu`, with every pipeline already
  arranging for the status that matters to be the one tested.
- Tests now prove it instead of asserting the trampoline: a fake `bash` that
  exits 99 is first on PATH for every run, the dependency plan must be
  byte-identical across all shells, and the installer is exercised end to end
  from `dash` and `zsh` into a throw-away prefix.
- **Fixed: `install.sh: mktemp: not found` on a minimal host.** The dependency
  planner wrote its row list through `mktemp` before installing anything, so a
  system without coreutils died in the very step that was supposed to install
  coreutils. Both planner loops now read a here-document from the manifest
  command directly — no temporary file, no subshell, so the package lists
  survive the loop. `tests/test-install-dependencies.sh` covers it with a
  failing `mktemp` first on PATH.

### Containers & virtualization (new Rootfs utility)

- **Rootfs > Containers & virtualization** is a full front door for the
  runtimes the rest of systui depends on: Docker, Podman, containerd/nerdctl,
  LXC, LXD, Incus, libvirt + QEMU/KVM, Waydroid, Apptainer, bubblewrap and
  systemd-nspawn — plus a status dashboard, shared configuration and pruning.
- **Configuration is generated, not memorised**: settings live in systui's own
  config file (`cn_*` keys) and are rendered into the tool's native file —
  `daemon.json`, `registries.conf`, `containers.conf`, `storage.conf`,
  `lxc/default.conf`, `apptainer.conf`. Every value is escaped and the result
  is validated as JSON before Docker is restarted. Rendered paths honour
  `SYSTUI_*_FILE` overrides.
- **Comprehensive engine options**: registry mirrors and insecure registries,
  data-root (with an assisted migration), storage driver, log driver and
  rotation, default address pools, DNS, live-restore, iptables/ip6tables,
  userland-proxy, userns-remap, builder cache limits, Podman graph/run root,
  OCI runtime, cgroup manager, default subnet, API socket and the
  podman-docker shim.
- **Rootless Podman properly set up**: `/etc/subuid` and `/etc/subgid` ranges
  (only when absent), linger, `fuse-overlayfs`, and a status view that shows
  the mapping, the kernel namespace limits and what `podman info` reports.
- **Service control works on every init**: systemd, OpenRC, runit, SysVinit,
  and a clear message when the host has no service manager at all (iSH).
- Install paths per distribution (`apt`, `apk`, `pacman`, `dnf`, `zypper`,
  `xbps`, `emerge`) plus upstream channels (get.docker.com, nerdctl-full,
  Zabbly Incus, Waydroid repo, snap for LXD). Packages a distribution does not
  carry are skipped instead of failing the whole transaction.

### Distro managers

- **Four more managers**: `podman`, `docker`, `lxc` and `incus`, each with the
  same browse → create → enter → stop/remove workflow as the existing ones
  (static image catalogues for LXC/Incus, `docker search` for the engines).
- **Engine wiring**: Distrobox, Toolbx and the container managers now call
  `cn_ensure_engine`, which detects a working engine, tries to start an
  installed one, or installs rootless Podman — instead of only printing a hint.
  A shared `dm_engine` preference (auto/podman/docker) is honoured.
- **Configuration grew past "where is the store"**: image pull policy
  (`always`/`missing`/`never`), extra `create` arguments, LXC/Incus bridge and
  autostart, engine preference with a live check, a "show every saved setting"
  view, and direct links into the engine configuration.
- The Distro managers menu shows the detected engines and links to the new
  Containers & virtualization utility; bulk install still uses SPACE.

### Menu cleanup

- **Containers & virtualization** lists eight grouped entries instead of
  twelve peers: engines (Docker/Podman/containerd), machines (LXC/LXD/Incus/
  libvirt/nspawn/Waydroid), sandboxes (Apptainer/bubblewrap), shared
  configuration, status, cleanup and about.
- **One engine menu** now serves Docker and Podman (they differ only in the
  service unit and configuration file); the duplicate copies had started to
  drift. Registry mirrors, insecure registries, DNS and the address pool live
  once, in the shared configuration; each engine menu keeps its own storage,
  firewall and security settings plus registry login.
- **Distro managers no longer duplicate the engines**: podman, docker, LXC and
  Incus were removed from that catalogue and its four thin per-engine menus
  were deleted — `Containers & virtualization` owns them, and the Distro
  managers menu links there. Fixes a real bug in the process: "browse images"
  was a silent no-op for those four, because the browse workflow only knew
  proot-distro/chroot-distro/distrobox/toolbx/udocker.
- **Shared distro-manager defaults** (install prefix, preferred engine, image
  pull policy) moved out of every manager's configuration menu into one
  `Defaults` entry.
- **Rootfs menu**: the separate `Manage existing rootfs` entry is gone. The
  Workbench already covered it; the actions only Manage had (backend
  reconfiguration, chroot entry options, Bedrock strata, build manifest,
  clone, rename) now live under `More` in the per-rootfs Workbench menu.

### Tests

- `tests/test-container-virt.sh` (86 checks): catalogue integrity, per-PM
  package names, daemon.json/registries/storage/containers/LXC rendering
  (including empty configurations), validation helpers, the new managers'
  exact commands and the Rootfs menu wiring.

## 1.2.0 — 2026-11-27

### Homebrew

- Every installed formula is on the default PATH the moment it finishes
  installing — no re-login, no `eval "$(brew shellenv)"`. The mirror walks
  `bin/`, `sbin/` **and** `opt/<formula>/{bin,sbin}`, so keg-only packages
  (openjdk, sqlite, node, postgresql@16, python@3.12) are covered too; those
  are never linked into `bin/` and were previously invisible.
- Resolution policy is explicit and persisted in `/etc/systui/brew-path.conf`:
  a distribution command keeps priority by default, `--prefer-brew` lets
  Homebrew win, `--prefer-system` restores the default *and* removes the
  mirrors that were shadowing. Shells, `apk`, `su`, `env`, `mount` and the
  other load-bearing names are never shadowed.
- Precedence between formulae is stable (linked `bin` first, then
  `opt/<formula>` alphabetically) and an existing valid mirror is never
  repointed, so the winner does not change on every refresh.

### Repositories

- **Distro Repos works on every supported host**, not just APT ones: apk
  (managed block in `/etc/apk/repositories`), pacman (sections edited in place,
  never duplicated), dnf (`config-manager` toggles), zypper (`modifyrepo`),
  xbps (drop-in conf) and portage (`repos.conf`). APT hosts keep the
  cross-distribution browser. Managed blocks are rewritten between
  `# >>> systui distro repos >>>` markers, so options never stack.
- **Popular repositories**: 40 curated APT entries and native lists for dnf,
  zypper, pacman (Chaotic-AUR, BlackArch, CachyOS, EndeavourOS, archlinuxcn,
  ArcoLinux) and apk.
- **PPAs**: 37 catalogue entries grouped by category with an "All" view;
  Launchpad search results are HTML-decoded and ranked by published binary
  count instead of arriving alphabetically.
- **Signing keys are requirement-driven**: the menu reads the sources
  configured on the machine and lists the distros whose keyring is actually
  needed first, pre-selected. Existing sources gain `[signed-by=…]` after an
  install (merged into an existing option group), and the Distro Repos writer
  refuses to emit an entry it cannot verify.

### Fixes

- `pacman` refreshes never perform a partial upgrade.
- Native repository writers decide by directory writability instead of uid, so
  they work from a non-root shell where the target is writable.

## 1.1.0 — 2026-11-26

- ARM64 rootfs builder with recipes for Debian, Devuan, Ubuntu, Alpine, Arch
  Linux ARM, Fedora, Kali, openSUSE Leap/Tumbleweed, Gentoo and Void.
- iOS companion app (`SystuiRootfs`) with recipe import/export.
- Homebrew root-compatibility layer.
