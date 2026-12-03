#!/usr/bin/python3 -I
"""drivers.py - what Settings > Drivers shows. Unprivileged; one JSON object on stdout.

  drivers.py status     the GPU, the driver packages offered for it, which is installed and which
                        is running, whether a restart is needed, the sleep/wake workaround
  drivers.py setup      the argv that installs the root helper and its polkit policy (run with pkexec)

What is installed comes from dpkg and the card from /proc and /sys, not only from `ubuntu-drivers`, so the
page still tells the truth (restart needed, which driver is installed) when that tool is missing or
lists nothing, or when the installed driver is one Ubuntu no longer offers (a -server driver).

Changes are made by distro/system/usr/libexec/ultimit/drivers-helper (root, through pkexec); this
file only reads. NVIDIA only: Mesa (AMD, Intel) has nothing to choose, and `-server` drivers are
compute-only, so they are never offered.

Test hook (normal user only): DRIVERS_FAKE_DIR=<dir> reads devices.txt (ubuntu-drivers devices),
proc-version.txt (/proc/driver/nvidia/version), dpkg.txt (dpkg-query of nvidia-driver-*), policy.txt
(apt-cache policy of the offered drivers), modprobe.conf, module-params.txt, previous and changing
(its presence: a driver change is running) from there instead of running anything.
"""
import fcntl
import glob
import json
import os
import re
import shlex
import subprocess
import sys

FAKE = os.environ.get("DRIVERS_FAKE_DIR") if os.getuid() != 0 else None

HELPER = "/usr/libexec/ultimit/drivers-helper"
POLICY = "/usr/share/polkit-1/actions/org.ultimit.drivers.policy"
SYSTEM = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../distro/system"))
SYSTEM_FILES = [(HELPER, "755"), (POLICY, "644")]   # no rules.d file: every change asks for a password

PROC_VERSION = "/proc/driver/nvidia/version"
MODPROBE_CONF = "/etc/modprobe.d/ultimit-nvidia-suspend.conf"
PREVIOUS = "/var/lib/ultimit/drivers-previous"
LOCK = "/run/ultimit-drivers.lock"   # held by drivers-helper while a driver change runs
PARAM = "NVreg_UseKernelSuspendNotifiers"
SERVICES = ["nvidia-suspend.service", "nvidia-resume.service", "nvidia-hibernate.service"]

DRIVER_RE = re.compile(r"^nvidia-driver-(\d+)(-open)?$")
INSTALLED_RE = re.compile(r"^nvidia-driver-\d+(-server)?(-open)?$")   # whatever is installed, offered or not
VERSION_RE = re.compile(r"\d+(?:\.\d+)+")


def run(argv, timeout=60):
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=timeout,
                           stdin=subprocess.DEVNULL, env=dict(os.environ, LC_ALL="C"))
        return p.returncode, p.stdout, p.stderr
    except FileNotFoundError:
        return 127, "", argv[0] + ": not installed"
    except subprocess.TimeoutExpired:
        return 124, "", argv[0] + ": timed out"


def read(path):
    try:
        with open(path) as f:
            return f.read()
    except OSError:
        return None


def source(fake_name, real_path=None, real_argv=None):
    """The text for one fact: from the fake dir, a file, or a command's output ("" if unavailable)."""
    if FAKE:
        return read(os.path.join(FAKE, fake_name)) or ""
    if real_path:
        return read(real_path) or ""
    rc, out, _ = run(real_argv)
    return out if rc == 0 else ""


def parse_devices(text):
    """The first NVIDIA device of `ubuntu-drivers devices`: its name and the drivers listed for it."""
    for block in re.split(r"(?m)^== .* ==$", text):
        vendor = re.search(r"(?m)^vendor\s*:\s*(.*)$", block)
        if not vendor or "NVIDIA" not in vendor.group(1):
            continue
        model = re.search(r"(?m)^model\s*:\s*(.*)$", block)
        name = model.group(1).strip() if model else ""
        inner = re.search(r"\[(.*)\]", name)
        gpu = ("NVIDIA " + (inner.group(1) if inner else name)).strip()
        drivers_ = []
        for m in re.finditer(r"(?m)^driver\s*:\s*(\S+)(.*)$", block):
            drivers_.append({"package": m.group(1), "recommended": "recommended" in m.group(2)})
        return {"gpu": gpu, "drivers": drivers_}
    return {"gpu": "", "drivers": []}


def driver_info(package):
    """{"branch", "open"} for a desktop NVIDIA driver package, None for anything else (-server, nouveau...)."""
    m = DRIVER_RE.match(package or "")
    return {"branch": int(m.group(1)), "open": bool(m.group(2))} if m else None


def parse_running(text):
    m = VERSION_RE.search(text or "")   # the first dotted number is the NVRM version line's
    return m.group(0) if m else ""


def needs_reboot(running, installed_version):
    """Installed libraries and the loaded module disagree (or nothing is loaded yet)."""
    return bool(installed_version) and running != installed_version


def parse_policy(text):
    """apt-cache policy output -> {package: {"installed": version or None, "candidate": version or None}}."""
    out = {}
    for block in re.split(r"(?m)^(?=\S)", text or ""):
        head = re.match(r"(\S+):", block)
        if not head:
            continue

        def ver(label):
            m = re.search(r"(?m)^\s*%s:\s*(\S+)" % label, block)
            v = VERSION_RE.match(m.group(1)) if m and m.group(1) != "(none)" else None
            return v.group(0) if v else None
        out[head.group(1)] = {"installed": ver("Installed"), "candidate": ver("Candidate")}
    return out


def parse_dpkg(text):
    """`dpkg-query -W -f='${Package} ${Version} ${db:Status-Abbrev}\\n'` -> the installed driver or None.
    Only fully installed packages ("ii") count: removed-but-configured ("rc") and unknown ("un") do not."""
    for line in (text or "").splitlines():
        f = line.split()
        if len(f) >= 3 and f[2].startswith("ii") and INSTALLED_RE.match(f[0]):
            v = VERSION_RE.match(f[1])
            return {"package": f[0], "version": v.group(0) if v else f[1]}
    return None


def pci_has_nvidia():
    """An NVIDIA display device on the PCI bus (works without any driver or ubuntu-drivers)."""
    for d in glob.glob("/sys/bus/pci/devices/*"):
        if (read(d + "/vendor") or "").strip() == "0x10de" and (read(d + "/class") or "").startswith("0x03"):
            return True
    return False


def change_running():
    """True while drivers-helper holds its lock (a driver change is running, maybe started by another window)."""
    if FAKE:
        return os.path.exists(os.path.join(FAKE, "changing"))
    try:
        with open(LOCK) as f:
            fcntl.flock(f, fcntl.LOCK_SH | fcntl.LOCK_NB)
    except BlockingIOError:
        return True
    except OSError:
        return False
    return False


def workaround_state(conf, params):
    return {"on": PARAM + "=1" in (conf or ""), "supported": PARAM in (params or "")}


def status():
    dev = parse_devices(source("devices.txt", real_argv=["/usr/bin/ubuntu-drivers", "devices"]))
    o = {"ubuntuDrivers": bool(dev["gpu"]), "offered": [], "changing": change_running()}
    o["running"] = parse_running(source("proc-version.txt", real_path=PROC_VERSION))
    o["installed"] = parse_dpkg(source("dpkg.txt", real_argv=["dpkg-query", "-W", "-f=${Package} ${Version} ${db:Status-Abbrev}\n",
                                                            "nvidia-driver-*"]))
    o["hasNvidia"] = bool(dev["gpu"] or o["running"] or o["installed"] or (not FAKE and pci_has_nvidia()))
    o["gpu"] = dev["gpu"] or ("NVIDIA graphics card" if o["hasNvidia"] else "")
    pkgs = []
    for d in dev["drivers"]:
        info = driver_info(d["package"])
        if info and d["package"] not in [p["package"] for p in pkgs]:
            pkgs.append(dict(d, **info))
    pol = parse_policy(source("policy.txt", real_argv=["apt-cache", "policy"] + [p["package"] for p in pkgs])) if pkgs else {}
    for p in sorted(pkgs, key=lambda p: (-p["branch"], not p["open"])):
        p["installed"] = bool(o["installed"]) and o["installed"]["package"] == p["package"]
        p["candidate"] = (pol.get(p["package"]) or {}).get("candidate")
        o["offered"].append(p)
    o["needsReboot"] = needs_reboot(o["running"], o["installed"]["version"] if o["installed"] else "")
    conf = source("modprobe.conf", real_path=MODPROBE_CONF)
    params = source("module-params.txt", real_argv=["modinfo", "-F", "parm", "nvidia"])
    o["workaround"] = workaround_state(conf, params)
    if not FAKE and o["workaround"]["on"]:   # the services must be off too, or the workaround is half applied
        rc, out, _ = run(["systemctl", "is-enabled"] + SERVICES)
        o["workaround"]["on"] = all(l.strip() in ("disabled", "masked") for l in out.splitlines() if l.strip())
    o["previous"] = (source("previous", real_path=PREVIOUS) or "").strip()
    o["helper"] = True if FAKE else os.path.exists(HELPER)
    return o


def setup():
    install = " && ".join("install -D -m %s %s %s" % (mode, shlex.quote(os.path.join(SYSTEM, p.lstrip("/"))), p)
                          for p, mode in SYSTEM_FILES)
    argv = ["/bin/sh", "-ec", install]
    return {"argv": argv, "display": "pkexec " + " ".join(shlex.quote(a) for a in argv)}


def main(argv):
    cmd = argv[1] if len(argv) > 1 else "status"
    if cmd == "status":
        print(json.dumps(status()))
    elif cmd == "setup":
        print(json.dumps(setup()))
    else:
        print(json.dumps({"error": "usage: drivers.py status|setup"}))
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
