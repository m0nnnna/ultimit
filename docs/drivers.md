# Drivers

Settings › Drivers is the one place Ultimit changes the NVIDIA graphics driver. Updates, the
installers' re-runs and `ultimit-update --edge` leave the driver alone (see
[`updates.md`](updates.md)); this page changes it only when you press the button.

## What it shows

- The graphics card (for example *NVIDIA GeForce RTX 4070*).
- **Running** (the kernel module that is loaded) and **Installed** (the driver packages on disk).
  When they differ, a **Restart** banner appears: a switch is only finished after a restart, and
  until then new graphics programs may not start (`nvidia-smi` says "Driver/library version
  mismatch").
- The desktop drivers Ubuntu offers for this card (`ubuntu-drivers devices`): the open and
  proprietary kinds of each branch, with Ubuntu's recommended one marked. `-server` drivers are
  compute-only and are never listed. The driver you had before the last switch is marked
  *switch back*.
- **Sleep/wake workaround**: the modprobe option `NVreg_UseKernelSuspendNotifiers=1` (the kernel
  drives NVIDIA's suspend and resume) plus the `nvidia-suspend`, `nvidia-resume` and
  `nvidia-hibernate` services turned off. Some PCs freeze when they wake without it. It is only
  offered when the installed driver has the option. A switch keeps it only if the new driver also
  has it; otherwise it is removed and the services come back, and the result line says so.

## Switching

**Switch** (or **Install**, when none is installed) asks you to press twice, then for your
password, then runs `drivers-helper install PACKAGE`. Only one NVIDIA branch can be installed at a
time, so apt removes the old one in the same step. After it succeeds, restart. If it fails, the
message ends with the recovery command: `sudo ubuntu-drivers install`.

## The pieces

| File | Role |
|---|---|
| `shell/apps/settings/DriversPage.qml` | the page |
| `shell/apps/settings/drivers.py` | read-only status as JSON (no root) |
| `distro/system/usr/libexec/ultimit/drivers-helper` | the root helper: `install PACKAGE`, `workaround on\|off` |
| `distro/system/usr/share/polkit-1/actions/org.ultimit.drivers.policy` | every command asks for a password; there is deliberately no password-free rule |

The helper installs only a package that `ubuntu-drivers devices` offers for this PC at that moment
(never `-server`, never an arbitrary name), takes a lock so two changes can't overlap, and remembers
the driver it replaces in `/var/lib/ultimit/drivers-previous` (put back if apt fails).

**A switch always finishes, even if you leave the page.** Settings kills its helper process when the
page is left or Settings is closed, and apt cut off halfway can leave a PC without a driver. So the
helper does the work in a separate process in its own session (it only relays progress to the page),
holds the lock until it is done, and writes everything to `/var/log/ultimit-drivers.log`. A page opened
while a change runs says so, disables the buttons (the Restart button too) and follows it. After a
failed apt run the helper finishes what apt left half-done (`dpkg --configure -a`, without prompts).

What is *installed* comes from dpkg and the card from `/proc` and `/sys`, not only from
`ubuntu-drivers`, so the page still shows the truth (an installed `-server` driver, a restart that is
needed) when that tool is missing; it then says the driver list is unavailable.

## Trying it without a GPU

- `DRIVERS_FAKE_DIR=<dir>` makes `drivers.py` read captured output instead of the machine:
  `devices.txt`, `proc-version.txt`, `dpkg.txt`, `policy.txt`, `modprobe.conf`, `module-params.txt`,
  `previous`, and `changing` (a file whose presence means a change is running)
  (see `shell/apps/settings/fixtures/drivers/` for a real RTX 4070 capture).
- `ULTIMIT_DRY_RUN=1` makes the page log what it would run and change nothing.
- Tests: `python3 shell/apps/settings/test_drivers.py` and `test_drivers_helper.py` (the helper runs
  against stub `apt-get`, `ubuntu-drivers`, `systemctl` and `dpkg`; nothing is installed).

## Not covered

AMD and Intel graphics (Mesa; nothing to choose), hybrid/PRIME laptop switching, firmware (Settings ›
Updates), Secure Boot key enrolment (Ubuntu's signed `linux-modules-nvidia-*` packages are used).
