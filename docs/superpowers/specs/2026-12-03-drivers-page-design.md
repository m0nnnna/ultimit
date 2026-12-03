# Settings > Drivers: install and swap the GPU driver on demand

Status: design, awaiting approval. Date: 2026-12-03.

## Intent and why

A page in Settings (the Accessory app) that lists the NVIDIA graphics drivers this PC can use,
shows which one is running, and lets the user **install or switch to another one whenever they
choose**.

Why: the driver is the one part of the system that can quietly make a PC unusable. One of the
developer's PCs was moved from 595 to 620 by an update script, without being asked, after 595 had
been chosen on purpose because newer branches froze on wake from sleep. Updates no longer touch the
GPU (`--setup-gpu`, commit 729eaa3), so the only way to change a driver is now by hand in a
terminal. This page is that, with the safe path made easy and the state made visible.

## Goals

- Show the GPU (e.g. "NVIDIA GeForce RTX 4070"), the driver packages offered for it, which one is
  installed, which one is **running**, and which one Ubuntu recommends.
- Install or switch to any offered driver in one action (password via polkit), with progress.
- Say plainly when a reboot is needed: after a switch the loaded kernel module and the installed
  libraries disagree until the next boot (nvidia-smi then reports "Driver/library version
  mismatch"). The page shows this state whenever it is true, however it came about.
- A **Sleep/wake workaround** switch: the modprobe option `NVreg_UseKernelSuspendNotifiers=1` plus
  disabling `nvidia-suspend`, `nvidia-resume` and `nvidia-hibernate`. It is what keeps some PCs from
  freezing on wake, and it is also how a machine installed before this fix gets it (updates no
  longer apply it).
- "Switch back to <previous>" after a switch, so trying a driver is cheap.

## Non-goals

- Wi-Fi, firmware or other `ubuntu-drivers` devices (firmware is in Settings > Updates).
- AMD and Intel GPUs (Mesa, nothing to choose), hybrid/PRIME laptop switching, DKMS or Secure Boot
  key enrolment (Ubuntu's signed `linux-modules-nvidia-*` packages are used; no MOK step).
- A "mark this driver as bad" list. Possible later; not needed now.
- Changing what the installer or `system-install.sh` does on a first install.
- Holding or pinning packages so `apt upgrade` leaves the driver alone: holding userspace while the
  kernel modules move with the kernel is how a mismatch is made. An upgrade stays inside the
  installed branch.

## Anti-goals (a failure even if it technically works)

- Any code path that changes a driver without the user pressing the button for it on this page.
- Reporting a switch as finished while the old module is still loaded.
- Leaving the PC with no graphics driver after a failed install: a failure must say so and offer the
  one-line recovery.

## Constraints (from the code and the system)

- Settings pages follow one pattern (Updates, Users, Firewall): a QML page, a Python status reader
  that needs no root, a Python root helper run as `pkexec /usr/libexec/ultimit/<name>-helper` with
  a polkit action, JSON lines on stdout (`{"stage","pct","msg"}`, then `{"ok":true}` or
  `{"ok":false,"error":...}`), and a `unittest` file next to the reader.
- Only one NVIDIA branch can be installed at a time; the packages conflict. A switch is "remove one
  branch, install the other", which apt does in one transaction.
- Ubuntu 26.04 offers for a 4070: `nvidia-driver-{580,595}[-open]`, `nvidia-driver-620-open`, and
  `-server` variants (compute only, no desktop graphics: hidden). Each pairs with
  `linux-modules-nvidia-<n>[-open]-generic`.
- `ubuntu-drivers devices` works without root and names the recommended driver. `ubuntu-drivers
  list` without root warns that its list may be incomplete: use `devices`.
- Both 595 and 620 have the `NVreg_UseKernelSuspendNotifiers` module parameter; an older driver may
  not. A modprobe option the module does not know may stop it loading, so the option is only ever
  written for a driver whose module lists it.
- The root helper must not trust its arguments: it installs only a package that `ubuntu-drivers
  devices` offers for this PC right now.

## Approaches considered

1. **Dedicated helper (chosen).** New `drivers-helper` + polkit action `org.ultimit.drivers` +
   `drivers.py` reader + `DriversPage.qml` + tests. Same pattern as Updates and Users; progress
   reporting; the helper validates what it is asked to install. Cost: about 600 lines in six files.
2. Extend `updates-helper`. Fewer files, but it mixes two jobs, and its polkit rule lets admins run
   `refresh` without a password; driver changes must not share that rule. Rejected.
3. `pkexec ubuntu-drivers install` straight from QML. Smallest, but no progress, no validation of
   the package name, and a generic polkit exec path that is hard to lock down. Rejected.

The user chose option 1 ("do your pick").

## Design

### Files

| File | Role |
|---|---|
| `shell/apps/settings/DriversPage.qml` | the page; registered in `SettingsWindow.qml` (`id: "drivers"`, after Power) and `qmldir` |
| `shell/apps/settings/drivers.py` | read-only status as JSON; no root |
| `shell/apps/settings/test_drivers.py` | parser and state tests, with fixture output |
| `distro/system/usr/libexec/ultimit/drivers-helper` | root; `install PACKAGE`, `workaround on\|off` |
| `distro/system/usr/share/polkit-1/actions/org.ultimit.drivers.policy` | `auth_admin_keep`, exec path pinned to the helper |
| `docs/updates.md` (or a short `docs/drivers.md`) | what the page does; the "updates never touch the GPU" rule |

### Status (`drivers.py`, no root)

Returns: GPU model; `running` (version from `/proc/driver/nvidia/version`, or none); `installed`
(the installed `nvidia-driver-*` package and its version from dpkg); `offered` (non-server drivers
from `ubuntu-drivers devices`, each with `package`, `branch`, `open`, `recommended`, `installed`,
`candidate` version from apt-cache); `needs_reboot` (running version differs from installed, or no
module loaded while a driver is installed); `workaround` (the modprobe file exists, the three
services are disabled) and `workaround_supported` (the module on disk lists the parameter);
`previous` (the branch before the last switch, from `/var/lib/ultimit/drivers-previous`).
A `DRIVERS_FAKE_DIR` environment variable replays captured command output, as the other readers do
(`PROBE_FAKE_DIR` style), so the page can be developed and tested without a GPU.

### The page

```
DRIVERS                      NVIDIA GeForce RTX 4070
  Running   595.99.02          Installed   620.73.04
  ! Restart to finish switching to 620.         [Restart now]

  620 (open)    recommended                      [Switch]
  595 (open)    installed earlier: switch back   [Switch]
  595           proprietary                      [Switch]
  580 (open)                                     [Switch]

  Sleep/wake workaround  [on]   keeps some PCs from freezing on wake
```
- The row for the installed driver shows "Installed"; others show **Switch** (or **Install** when
  nothing is installed). A switch asks for confirmation naming what is removed and what is installed.
- Progress and the final result use the same bar and result line as Updates.
- After a successful switch the page shows the restart banner. "Restart now" runs
  `SysState.exec(["systemctl", "reboot"])`, as the Quick Settings power menu does
  (`components/QuickSettings.qml`); the banner's look follows the Updates page's "Restart to finish
  updating" banner (`UpdatesPage.qml`).

### The helper (`drivers-helper`, root)

- `install PACKAGE`: refuse unless PACKAGE is in the current `ubuntu-drivers devices` output and not
  a `-server` package. Take apt's lock (wait up to 5 minutes, like updates-helper). Run
  `apt-get install -y PACKAGE linux-modules-nvidia-<branch>[-open]-generic` with
  `DEBIAN_FRONTEND=noninteractive`, no terminal (`stdin=DEVNULL`), `Status-Fd` for progress, and
  `--force-confold`. Record the branch being replaced in `/var/lib/ultimit/drivers-previous`
  before apt runs. If apt fails, run `dpkg --configure -a`, report apt's last error and the
  recovery line `sudo ubuntu-drivers install`.
- After a successful install, apply the workaround state the user had: if it was on and the new
  driver's module lists the parameter, keep (or rewrite) the modprobe file and keep the services
  disabled; if the new module lacks the parameter, remove the file and re-enable the services, and
  say so in the result.
- `workaround on|off`: on writes `/etc/modprobe.d/ultimit-nvidia-suspend.conf` and disables the
  three services; off removes the file and enables them. `on` is refused when the installed
  module does not list the parameter. Takes effect at the next boot.
- Polkit: `org.ultimit.drivers`, `auth_admin_keep`. No password-free rule, for any command.
- It never runs unless the user triggered it; nothing in updates, installers or sessions calls it.

### Tests

- `test_drivers.py`: parse `ubuntu-drivers devices` (the real 4070 output is the fixture), hide
  `-server`, mark recommended/installed, `needs_reboot` cases (matching, mismatched, no module),
  workaround state, fake-dir mode.
- Helper: a dev mode like `UPDATES_APT_GET` (non-root only) points apt at a stub so the argument
  validation, the plan it builds, and the workaround rules run without installing anything.
- Manual: the page in the devbox with fake data; one real switch on a spare machine before release.

## Decided in conversation (the user's)

- A Drivers page in Settings; install and swap at will; drivers are managed here, not by updates.
- The sleep/wake crash is the reason it matters (the workaround is in scope).

## My calls (to check)

- NVIDIA graphics only; `-server` variants hidden; proprietary and open variants both listed.
- "Restart now" button on the banner; "switch back" shortcut.
- Confirmation dialog before a switch; password every time (`auth_admin_keep`).
- The page lists what `ubuntu-drivers` offers for the PC, so it follows Ubuntu's list as it changes.
- Placement: after Power in the Settings list.

## Left to the builder

- Exact copy and layout within Ultimit's tokens and the Updates page's controls.
- Whether `drivers.py` shells out to `ubuntu-drivers` or reads apt metadata directly, provided the
  recommended driver still comes from `ubuntu-drivers devices`.
- Where the "previous driver" note lives if `/var/lib/ultimit` does not suit.

## Open, and not part of this feature

- Which driver a **first install** should prefer on a 4070 (today: whatever `ubuntu-drivers`
  recommends, now 620). It depends on whether 620 has the wake crash; not yet tested.
