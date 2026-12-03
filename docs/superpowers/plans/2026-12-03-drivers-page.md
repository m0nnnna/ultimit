# Settings > Drivers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Drivers page in Settings that shows the NVIDIA driver state and installs or switches drivers (and the sleep/wake workaround) on demand, through a root helper behind polkit.

**Architecture:** Same shape as Settings > Updates: `drivers.py` (no root) prints the status as JSON, `drivers-helper` (root, via `pkexec`) does the changes and prints JSON progress lines, `DriversPage.qml` shows it all and runs the helper. Pure functions are separated from command running so everything but the apt call is unit-tested.

**Tech Stack:** Python 3 (`unittest`, stdlib only, run as `python3 -I`), QML (Quickshell), polkit, apt-get, `ubuntu-drivers`.

**Spec:** `docs/superpowers/specs/2026-12-03-drivers-page-design.md`

## Global Constraints

- Python scripts start `#!/usr/bin/python3 -I`, use only the standard library, and never trust arguments in the root helper.
- Test hooks work for a normal user only (`os.getuid() != 0`), as in `updates.py` / `updates-helper`.
- Polkit action `org.ultimit.drivers`, `auth_admin_keep` for every command, **no password-free rule**.
- Only `nvidia-driver-<n>` and `nvidia-driver-<n>-open` packages are ever offered or installed; `-server` variants are hidden and refused.
- Workaround files, exactly: `/etc/modprobe.d/ultimit-nvidia-suspend.conf` containing `options nvidia NVreg_UseKernelSuspendNotifiers=1`; services `nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service`.
- The previous driver is recorded in `/var/lib/ultimit/drivers-previous` (package name, one line).
- Nothing calls the helper except the page; no installer, update or session script may.
- CI runs every `shell/**/test_*.py` automatically: new tests go next to the reader as `shell/apps/settings/test_drivers.py` and `test_drivers_helper.py`.

## Review Focus

1. No NVIDIA GPU, or `ubuntu-drivers` missing: the page says so and nothing crashes (status JSON still valid).
2. Driver installed but no module loaded (nouveau running, or fresh install): `needsReboot` is true; no driver installed and none loaded: false.
3. A hostile or stale package argument (`nvidia-driver-620-open; rm -rf /`, `-server`, a driver not offered for this PC): the helper refuses before touching apt.
4. apt fails midway: error reported with the recovery line `sudo ubuntu-drivers install`; `drivers-previous` is not overwritten by a failed run.
5. Workaround on a module that lacks the parameter is refused; a switch to a driver that lacks it removes the file and re-enables the services.
6. A second run while apt (or another switch) holds the lock: a clear error, not a hang past 5 minutes.
7. Settings closed during a switch: the helper ignores SIGHUP and finishes, as `updates-helper ultimit` does.

---

### Task 1: Status reader `drivers.py`

**Files:**
- Create: `shell/apps/settings/drivers.py`, `shell/apps/settings/test_drivers.py`
- Create: `shell/apps/settings/fixtures/drivers/` with `devices.txt` (captured on this PC with `ubuntu-drivers devices > devices.txt`: the real 4070 list), `proc-version.txt` (`cat /proc/driver/nvidia/version`), `policy.txt` (`apt-cache policy` of the offered packages)

**Interfaces:**
- Produces (used by Tasks 2 and 3):
  - `parse_devices(text: str) -> dict` returning `{"gpu": str, "drivers": [{"package": str, "recommended": bool}]}` (first NVIDIA device only; `""` and `[]` when none)
  - `driver_info(package: str) -> dict | None`: `{"branch": int, "open": bool}` for `nvidia-driver-<n>` / `nvidia-driver-<n>-open`, else `None` (so `-server` and non-NVIDIA are `None`)
  - `parse_running(text: str) -> str`: version from `/proc/driver/nvidia/version` (`"595.99.02"`), `""` if unparsable
  - `needs_reboot(running: str, installed_version: str) -> bool`: `True` when an installed version exists and differs from `running` (including `running == ""`); `False` when nothing is installed
  - `status() -> dict` with keys `hasNvidia, gpu, running, installed ({"package","version"} or null), offered ([{"package","branch","open","recommended","installed","candidate"}], hidden `-server`, newest branch first, open before proprietary), needsReboot, workaround ({"on","supported"}), previous, helper`
  - `setup() -> {"argv": [...], "display": str}` like `updates.setup()`, installing the helper and polkit policy
  - env `DRIVERS_FAKE_DIR` (non-root only): `devices.txt`, `proc-version.txt`, `policy.txt` (output of `apt-cache policy` for the offered packages), `modprobe.conf` (absent = workaround off), `previous`, `module-params.txt` (absent = parameter unsupported)

- [ ] **Step 1: Write the failing tests** in `test_drivers.py`, loading the fixtures:
  - `test_parse_devices_4070`: `gpu == "NVIDIA GeForce RTX 4070"`-style from the `model` line (`AD104 [GeForce RTX 4070]` -> `"GeForce RTX 4070"`, prefixed with the vendor's first word `NVIDIA`); 11 packages in; `nvidia-driver-620-open` is the only `recommended`; `xserver-xorg-video-nouveau` is kept by `parse_devices` (filtering is `driver_info`'s job).
  - `test_driver_info`: `nvidia-driver-595-open -> {"branch":595,"open":True}`, `nvidia-driver-580 -> {"branch":580,"open":False}`, `nvidia-driver-620-server-open`, `xserver-xorg-video-nouveau`, `nvidia-driver-620-open; rm` all `None`.
  - `test_parse_running`: the `/proc` text from the fixture gives `"595.99.02"`; empty text gives `""`.
  - `test_needs_reboot`: `("595.99.02","620.73.04") True`, `("620.73.04","620.73.04") False`, `("","620.73.04") True`, `("","") False`, `("595.99.02","") False`.
  - `test_status_fake_dir_4070`: with `DRIVERS_FAKE_DIR` set, `hasNvidia`, offered order `[620-open, 595-open, 595, 580-open, 580]`, exactly one `recommended`, `installed` matches the fixture's policy output, `needsReboot` true for the mismatched fixture.
  - `test_status_no_nvidia`: empty `devices.txt` -> `hasNvidia False`, `offered == []`, valid JSON, no exception.
  - `test_workaround_state`: `modprobe.conf` present and `module-params.txt` present -> `{"on":True,"supported":True}`; both absent -> `{"on":False,"supported":False}`.

- [ ] **Step 2: Run** `python3 -I shell/apps/settings/test_drivers.py` -> FAIL (`drivers` not importable).

- [ ] **Step 3: Implement `drivers.py`** with the signatures above and a `main()` printing `json.dumps(status())` for `status` and `setup()` for `setup`. Read hardware only through `run()` helpers like `updates.py` (`ubuntu-drivers devices` as `/usr/bin/ubuntu-drivers`, `apt-cache policy PKGS`, `modinfo -F parm` of the installed `nvidia` module for `supported`), each falling back cleanly when missing. `helper` is whether `/usr/libexec/ultimit/drivers-helper` exists.

- [ ] **Step 4: Run** the suite -> PASS. Also run `python3 -I shell/apps/settings/drivers.py status` on this PC and check it names the RTX 4070 and `needsReboot` is a bool.

- [ ] **Step 5: Commit** `shell/apps/settings/drivers.py`, `test_drivers.py`, `fixtures/drivers/`, and `docs/superpowers/` (spec and this plan): `Drivers: status reader for Settings > Drivers (design, plan, tests)`.

### Task 2: Root helper `drivers-helper` and polkit policy

**Files:**
- Create: `distro/system/usr/libexec/ultimit/drivers-helper` (mode 755), `distro/system/usr/share/polkit-1/actions/org.ultimit.drivers.policy`
- Create: `shell/apps/settings/test_drivers_helper.py`

**Interfaces:**
- Consumes: the `parse_devices` / `driver_info` behaviour from Task 1 (the helper carries its own copy: it runs isolated and cannot import `drivers.py`; the test asserts both parse the Task 1 fixture identically).
- Produces (used by Task 3), as JSON lines on stdout like `updates-helper`:
  - `drivers-helper install PACKAGE` -> `{"stage":"install","pct":n,"msg":s}` lines then `{"ok":true}` or `{"ok":false,"error":s}`
  - `drivers-helper workaround on|off` -> same final line, no progress needed
  - Functions in the module (for tests): `validate(package: str, offered: list[str]) -> str | None` (error text or `None`); `modules_for(package: str) -> str` (`"linux-modules-nvidia-620-open-generic"`, `"...-595-generic"` for proprietary); `apply_workaround(on: bool, supported: bool, root: str = "") -> str` (returns the sentence for the result line); `carry_workaround(root: str, new_supported: bool) -> str`
  - Dev hooks, non-root only: `DRIVERS_APT_GET`, `DRIVERS_UBUNTU_DRIVERS`, `DRIVERS_SYSTEMCTL`, `DRIVERS_ROOT` (prefix for `/etc` and `/var/lib`), `DRIVERS_MODULE_PARAMS` (file listing the new module's parameters)

- [ ] **Step 1: Write failing tests** (load the helper with `importlib.machinery.SourceFileLoader`):
  - `test_validate`: accepts `nvidia-driver-620-open` when offered; rejects (non-None) `nvidia-driver-620-open; rm -rf /`, `--help`, `nvidia-driver-620-server-open`, `nvidia-driver-580-open` when it is not in `offered`, and an empty string.
  - `test_modules_for`: `nvidia-driver-620-open -> linux-modules-nvidia-620-open-generic`, `nvidia-driver-595 -> linux-modules-nvidia-595-generic`.
  - `test_workaround_on_off`: with a temp `root` and a recording `DRIVERS_SYSTEMCTL` stub, `on` writes the exact conf line and disables the three services; `off` removes the file and enables them; `on` with `supported=False` writes nothing and returns text containing "doesn't support".
  - `test_carry_workaround`: conf present + new driver supports -> file kept; conf present + new driver lacks parameter -> file removed, services re-enabled, returned sentence names the removal.
  - `test_install_failure_keeps_previous`: stub apt exits 100 -> final line `ok:false`, `error` contains `sudo ubuntu-drivers install`, `drivers-previous` unchanged.
  - `test_install_records_previous_and_builds_plan`: stub apt succeeds -> the stub's recorded argv is `install -y PACKAGE linux-modules-nvidia-...-generic` with `DEBIAN_FRONTEND=noninteractive`; `drivers-previous` holds the package that was installed before.
  - `test_unknown_command`: usage error, exit 2.
  - `test_parsers_agree`: helper `parse_devices` and `drivers.parse_devices` give the same packages for `fixtures/drivers/devices.txt`.

- [ ] **Step 2: Run** `python3 -I shell/apps/settings/test_drivers_helper.py` -> FAIL.

- [ ] **Step 3: Implement the helper** with the functions above. `install`: ask `ubuntu-drivers devices` for the offered set, `validate`, take `/run/ultimit-drivers.lock` (`flock`, non-blocking, error "A driver change is already running."), ignore SIGHUP, write `drivers-previous` only after validation and before apt, run `apt-get` with `-q -o APT::Status-Fd=1 -o DPkg::Lock::Timeout=300 -y --force-confold`, stdin `DEVNULL`, mapping apt's `pmstatus`/`dlstatus` lines to `pct` (reuse the parsing approach in `updates-helper`'s `apt()`); on failure run `dpkg --configure -a` once, restore `drivers-previous`, report apt's last error plus `Recover with: sudo ubuntu-drivers install`; on success run `carry_workaround`. `workaround`: `apply_workaround` using the installed module's parameter list.

- [ ] **Step 4: Write the polkit policy** modelled on `org.ultimit.updates.policy`: action `org.ultimit.drivers`, message "Authentication is required to change the graphics driver", `auth_admin` for `allow_any`/`allow_inactive`, `auth_admin_keep` for `allow_active`, `exec.path` `/usr/libexec/ultimit/drivers-helper`. No `rules.d` file.

- [ ] **Step 5: Run** the helper tests -> PASS; `xmllint --noout` the policy; `python3 -I -m py_compile` the helper.

- [ ] **Step 6: Commit** the helper, policy and test: `Drivers: root helper and polkit policy for installing and switching drivers`.

### Task 3: The page `DriversPage.qml`

**Files:**
- Create: `shell/apps/settings/DriversPage.qml`
- Modify: `shell/apps/settings/qmldir` (add `DriversPage 1.0 DriversPage.qml`), `shell/apps/settings/SettingsWindow.qml` (add `{ id: "drivers", n: "Drivers", file: "DriversPage.qml" }` after the `power` entry)

**Interfaces:**
- Consumes: `python3 drivers.py status` / `setup` JSON from Task 1; `pkexec /usr/libexec/ultimit/drivers-helper install PKG | workaround on|off` and its JSON lines from Task 2.
- Produces: the page `id: "drivers"`, openable with `Config.openSettings("drivers")`.

- [ ] **Step 1: Build the page** following `UpdatesPage.qml` (same `Page`, job runner with `SetSys.dryRun`, progress bar and result line, pkexec exit codes 126/127 -> "Cancelled."). Layout per the spec sketch: header with GPU model; Running/Installed lines; a restart banner (`Theme.warn` border like Updates) with `PowerButton { text: "Restart"; confirm: true; onActivated: Quickshell.execDetached(["systemctl","reboot"]) }` shown when `needsReboot`; one `ItemRow` per offered driver (title `"620 (open)"`, subtitle `recommended` / `installed` / `switch back` when it equals `previous`, `ChamferButton` "Switch" or "Install" when nothing is installed, disabled while `busy`); a "Sleep/wake workaround" row with an on/off button, disabled with the subtitle "This driver doesn't support it" when `workaround.supported` is false; empty state "No NVIDIA graphics card found." when `hasNvidia` is false; when `helper` is false a "Set up" button running the `setup` argv through pkexec, as `UpdatesPage` does. A switch first asks a confirmation naming the package being removed and installed (`PowerButton confirm: true`).
- [ ] **Step 2: Register the page** in `qmldir` and `SettingsWindow.qml`.
- [ ] **Step 3: Check it in the devbox with fake data:** `DRIVERS_FAKE_DIR=$PWD/shell/apps/settings/fixtures/drivers scripts/devbox.sh start`, open Settings, select Drivers, and take a screenshot with `scripts/devbox.sh shot`. Expected: the 4070 header, the restart banner (fixture is mismatched), five driver rows with 620 marked recommended, the workaround row. Also check the "No NVIDIA" state with an empty `devices.txt` fixture copy, and `ULTIMIT_DRY_RUN=1` shows "Dry run: nothing installed." on Switch.
- [ ] **Step 4: Run all settings tests:** `for t in shell/apps/settings/test_*.py; do python3 -I $t; done` -> all PASS.
- [ ] **Step 5: Commit** the page and registrations: `Drivers: Settings page to install and switch the NVIDIA driver`.

### Task 4: Docs and the real-machine check

**Files:**
- Modify: `docs/updates.md` (replace the pointer sentence added in 729eaa3 with a link to the page), create `docs/drivers.md` (what the page does, the helper's commands, the recovery line, the fake-data hooks)

- [ ] **Step 1: Write `docs/drivers.md`** (about 40 lines) and link it from `docs/updates.md` and the README layout table.
- [ ] **Step 2: Real read-only check on this PC:** `python3 -I shell/apps/settings/drivers.py status` -> lists the 4070, `running` is the loaded version, `installed` the installed one, `needsReboot` correct for the machine's current state. **Do not run a switch on this PC** (the owner is rebooting first); the helper's `install` path is covered by the stubbed tests.
- [ ] **Step 3: Live look, read-only** (installing the helper needs the owner's password: the page's "Set up" button, or `sudo install -D` of the helper and policy): open Settings > Drivers on the real desktop and read it. Press nothing that changes the driver.
- [ ] **Step 4: Commit** the docs: `Drivers: documentation`. Push only when the owner says so.

---

Self-review notes: every spec section maps to a task (status and states: 1; helper, workaround, previous, validation, recovery: 2; page, banner, switch back, placement: 3; docs and "never from updates": 4). Names are consistent across tasks (`parse_devices`, `driver_info`, `needsReboot`, `modules_for`, `carry_workaround`, `drivers-previous`, `DRIVERS_FAKE_DIR`).
