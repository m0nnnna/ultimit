#!/usr/bin/python3 -I
"""Tests for drivers-helper (the root half of Settings > Drivers), with stubbed apt, ubuntu-drivers,
systemctl and dpkg: python3 apps/settings/test_drivers_helper.py. Nothing here installs anything."""
import contextlib
import fcntl
import importlib.util
import io
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import drivers  # noqa: E402

HELPER = os.path.normpath(os.path.join(HERE, "../../../distro/system/usr/libexec/ultimit/drivers-helper"))
DEVICES = os.path.join(HERE, "fixtures", "drivers", "devices.txt")
CONF_LINE = "options nvidia NVreg_UseKernelSuspendNotifiers=1\n"


def load():
    loader = importlib.machinery.SourceFileLoader("drivers_helper", HELPER)
    spec = importlib.util.spec_from_loader("drivers_helper", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class Helper(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="drivers-helper-test-")
        self.root = os.path.join(self.tmp, "root")
        self.log = os.path.join(self.tmp, "calls.log")
        stubs = {
            "apt-get": 'echo "$DEBIAN_FRONTEND $*" >> "$STUB_LOG"\nsleep ${STUB_APT_SLEEP:-0}\necho "pmstatus:pkg:50.0:Installing"\n[ -z "$STUB_MARKER" ] || echo done > "$STUB_MARKER"\nexit ${STUB_APT_RC:-0}',
            "ubuntu-drivers": 'cat "%s"' % DEVICES,
            "systemctl": 'echo "systemctl $*" >> "$STUB_LOG"',
            "dpkg": 'echo "dpkg $DEBIAN_FRONTEND $*" >> "$STUB_LOG"',
            "dpkg-query": 'echo "${STUB_INSTALLED:-nvidia-driver-595-open} ii "',
        }
        for name, body in stubs.items():
            p = os.path.join(self.tmp, name)
            with open(p, "w") as f:
                f.write("#!/bin/sh\n" + body + "\n")
            os.chmod(p, os.stat(p).st_mode | stat.S_IEXEC)
        self.params = os.path.join(self.tmp, "params.txt")
        with open(self.params, "w") as f:
            f.write("parm: NVreg_UseKernelSuspendNotifiers:int\n")
        self.env = {
            "DRIVERS_APT_GET": os.path.join(self.tmp, "apt-get"),
            "DRIVERS_UBUNTU_DRIVERS": os.path.join(self.tmp, "ubuntu-drivers"),
            "DRIVERS_SYSTEMCTL": os.path.join(self.tmp, "systemctl"),
            "DRIVERS_DPKG": os.path.join(self.tmp, "dpkg"),
            "DRIVERS_DPKG_QUERY": os.path.join(self.tmp, "dpkg-query"),
            "DRIVERS_ROOT": self.root,
            "DRIVERS_MODULE_PARAMS": self.params,
            "STUB_LOG": self.log,
        }
        self.saved = {k: os.environ.get(k) for k in list(self.env) + ["STUB_APT_RC", "STUB_INSTALLED"]}
        os.environ.update(self.env)
        os.environ.pop("STUB_APT_RC", None)
        os.environ.pop("STUB_INSTALLED", None)
        self.h = load()

    def tearDown(self):
        for k, v in self.saved.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
        shutil.rmtree(self.tmp, ignore_errors=True)

    def calls(self):
        try:
            with open(self.log) as f:
                return f.read()
        except OSError:
            return ""

    def conf(self):
        return os.path.join(self.root, "etc/modprobe.d/ultimit-nvidia-suspend.conf")

    def previous(self):
        try:
            with open(os.path.join(self.root, "var/lib/ultimit/drivers-previous")) as f:
                return f.read().strip()
        except OSError:
            return None

    def set_previous(self, text):
        p = os.path.join(self.root, "var/lib/ultimit/drivers-previous")
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(text + "\n")

    def run_helper(self, *argv):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            rc = self.h.main(["drivers-helper"] + list(argv))
        lines = [json.loads(l) for l in out.getvalue().splitlines() if l.strip()]
        return rc, lines


OFFERED = ["nvidia-driver-620-open", "nvidia-driver-595-open", "nvidia-driver-595"]


class Pure(Helper):
    def test_validate(self):
        self.assertIsNone(self.h.validate("nvidia-driver-620-open", OFFERED))
        for bad in ("nvidia-driver-620-open; rm -rf /", "--help", "nvidia-driver-620-server-open", "", "nvidia-driver-580-open"):
            self.assertIsNotNone(self.h.validate(bad, OFFERED + ["nvidia-driver-620-server-open"]), bad)

    def test_modules_for(self):
        self.assertEqual(self.h.modules_for("nvidia-driver-620-open"), "linux-modules-nvidia-620-open-generic")
        self.assertEqual(self.h.modules_for("nvidia-driver-595"), "linux-modules-nvidia-595-generic")

    def test_parsers_agree(self):
        with open(DEVICES) as f:
            text = f.read()
        self.assertEqual(self.h.parse_devices(text), [d["package"] for d in drivers.parse_devices(text)["drivers"]])


class Workaround(Helper):
    def test_workaround_on_off(self):
        msg = self.h.apply_workaround(True, True, self.root)
        with open(self.conf()) as f:
            self.assertEqual(f.read(), CONF_LINE)
        self.assertIn("systemctl disable nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service", self.calls())
        self.assertTrue(msg)
        self.h.apply_workaround(False, True, self.root)
        self.assertFalse(os.path.exists(self.conf()))
        self.assertIn("systemctl enable nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service", self.calls())

    def test_workaround_refused_when_unsupported(self):
        msg = self.h.apply_workaround(True, False, self.root)
        self.assertIn("doesn't support", msg)
        self.assertFalse(os.path.exists(self.conf()))
        self.assertEqual(self.calls(), "")

    def test_carry_workaround(self):
        self.assertEqual(self.h.carry_workaround(self.root, True), "")   # it was off: nothing to carry
        os.makedirs(os.path.dirname(self.conf()))
        with open(self.conf(), "w") as f:
            f.write(CONF_LINE)
        self.h.carry_workaround(self.root, True)
        self.assertTrue(os.path.exists(self.conf()))
        msg = self.h.carry_workaround(self.root, False)
        self.assertFalse(os.path.exists(self.conf()))
        self.assertIn("removed", msg)
        self.assertIn("systemctl enable", self.calls())

    def test_workaround_command(self):
        rc, lines = self.run_helper("workaround", "on")
        self.assertEqual((rc, lines[-1]["ok"]), (0, True))
        self.assertTrue(os.path.exists(self.conf()))
        rc, lines = self.run_helper("workaround", "off")
        self.assertEqual((rc, lines[-1]["ok"]), (0, True))
        self.assertFalse(os.path.exists(self.conf()))


class Install(Helper):
    def test_install_records_previous_and_builds_plan(self):
        rc, lines = self.run_helper("install", "nvidia-driver-620-open")
        self.assertEqual(rc, 0)
        self.assertEqual(lines[-1], {"ok": True})
        self.assertIn("noninteractive", self.calls())
        self.assertIn("install -y nvidia-driver-620-open linux-modules-nvidia-620-open-generic", self.calls())
        self.assertEqual(self.previous(), "nvidia-driver-595-open")
        self.assertTrue(any(l.get("stage") == "install" and l.get("pct") == 50.0 for l in lines))

    def test_install_failure_keeps_previous(self):
        os.environ["STUB_APT_RC"] = "100"
        self.set_previous("nvidia-driver-580-open")
        rc, lines = self.run_helper("install", "nvidia-driver-620-open")
        self.assertEqual(rc, 1)
        self.assertFalse(lines[-1]["ok"])
        self.assertIn("sudo ubuntu-drivers install", lines[-1]["error"])
        self.assertEqual(self.previous(), "nvidia-driver-580-open")
        self.assertIn("dpkg noninteractive --force-confold --configure -a", self.calls())   # no prompts: stdin is empty

    def test_switch_finishes_when_the_helper_is_killed(self):
        # Settings destroys its job (SIGKILL to the helper) when the page is left: apt must carry on
        marker = os.path.join(self.tmp, "apt-finished")
        env = dict(os.environ, STUB_APT_SLEEP="1.5", STUB_MARKER=marker)
        p = subprocess.Popen([sys.executable, "-I", HELPER, "install", "nvidia-driver-620-open"], env=env,
                             stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        deadline = time.time() + 5
        while "install -y" not in self.calls() and time.time() < deadline:
            time.sleep(0.05)
        self.assertIn("install -y", self.calls())          # apt has started
        p.kill()
        p.wait()
        p.stdout.close()
        p.stderr.close()
        deadline = time.time() + 10
        while not os.path.exists(marker) and time.time() < deadline:
            time.sleep(0.1)
        self.assertTrue(os.path.exists(marker), "apt was cut off when the helper was killed")
        log = os.path.join(self.root, "var/log/ultimit-drivers.log")

        def logged():
            try:
                with open(log) as f:
                    return f.read()
            except OSError:
                return ""
        deadline = time.time() + 5
        while '"ok": true' not in logged() and time.time() < deadline:
            time.sleep(0.1)
        self.assertIn('"ok": true', logged())               # the outcome is kept in a log for the page to find

    def test_install_refuses_bad_package(self):
        for bad in ("nvidia-driver-620-open; rm -rf /", "nvidia-driver-620-server-open", "nvidia-driver-470"):
            rc, lines = self.run_helper("install", bad)
            self.assertEqual(rc, 1, bad)
            self.assertFalse(lines[-1]["ok"], bad)
        self.assertNotIn("install -y", self.calls())

    def test_install_already_installed_is_a_no_op(self):
        os.environ["STUB_INSTALLED"] = "nvidia-driver-620-open"
        rc, lines = self.run_helper("install", "nvidia-driver-620-open")
        self.assertEqual((rc, lines[-1]["ok"]), (0, True))
        self.assertNotIn("install -y", self.calls())

    def test_install_while_another_change_runs(self):
        lock_path = self.h.LOCK
        os.makedirs(os.path.dirname(lock_path), exist_ok=True)
        with open(lock_path, "w") as held:
            fcntl.flock(held, fcntl.LOCK_EX)
            rc, lines = self.run_helper("install", "nvidia-driver-620-open")
        self.assertEqual(rc, 1)
        self.assertIn("already running", lines[-1]["error"])
        self.assertNotIn("install -y", self.calls())

    def test_install_carries_the_workaround_to_a_driver_without_the_option(self):
        os.makedirs(os.path.dirname(self.conf()))
        with open(self.conf(), "w") as f:
            f.write(CONF_LINE)
        with open(self.params, "w") as f:
            f.write("parm: NVreg_SomethingElse:int\n")
        rc, lines = self.run_helper("install", "nvidia-driver-620-open")
        self.assertEqual(rc, 0)
        self.assertFalse(os.path.exists(self.conf()))
        self.assertIn("removed", json.dumps(lines))

    def test_unknown_command(self):
        for argv in ((), ("bogus",), ("install",), ("workaround",), ("workaround", "maybe")):
            rc, lines = self.run_helper(*argv)
            self.assertEqual(rc, 2, argv)
            self.assertFalse(lines[-1]["ok"], argv)


if __name__ == "__main__":
    unittest.main()
