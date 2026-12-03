#!/usr/bin/python3 -I
"""Tests for drivers.py (Settings > Drivers' status reader): python3 apps/settings/test_drivers.py"""
import json
import os
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import drivers  # noqa: E402

FIX = os.path.join(HERE, "fixtures", "drivers")


def fixture(name):
    with open(os.path.join(FIX, name)) as f:
        return f.read()


class FakeDir(unittest.TestCase):
    """A copy of the 4070 fixtures that tests may change, wired in as DRIVERS_FAKE_DIR."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="drivers-test-")
        for n in os.listdir(FIX):
            shutil.copy(os.path.join(FIX, n), self.tmp)
        self.old = drivers.FAKE
        drivers.FAKE = self.tmp

    def tearDown(self):
        drivers.FAKE = self.old
        shutil.rmtree(self.tmp, ignore_errors=True)

    def put(self, name, text):
        with open(os.path.join(self.tmp, name), "w") as f:
            f.write(text)


class Parsers(unittest.TestCase):
    def test_parse_devices_4070(self):
        r = drivers.parse_devices(fixture("devices.txt"))
        self.assertEqual(r["gpu"], "NVIDIA GeForce RTX 4070")
        pkgs = [d["package"] for d in r["drivers"]]
        self.assertEqual(len(pkgs), 11)
        self.assertEqual([d["package"] for d in r["drivers"] if d["recommended"]], ["nvidia-driver-620-open"])
        self.assertIn("xserver-xorg-video-nouveau", pkgs)   # filtering is driver_info's job

    def test_parse_devices_without_nvidia(self):
        self.assertEqual(drivers.parse_devices(""), {"gpu": "", "drivers": []})

    def test_driver_info(self):
        self.assertEqual(drivers.driver_info("nvidia-driver-595-open"), {"branch": 595, "open": True})
        self.assertEqual(drivers.driver_info("nvidia-driver-580"), {"branch": 580, "open": False})
        for bad in ("nvidia-driver-620-server-open", "nvidia-driver-580-server",
                    "xserver-xorg-video-nouveau", "nvidia-driver-620-open; rm", ""):
            self.assertIsNone(drivers.driver_info(bad), bad)

    def test_parse_running(self):
        self.assertEqual(drivers.parse_running(fixture("proc-version.txt")), "595.99.02")
        self.assertEqual(drivers.parse_running(""), "")

    def test_needs_reboot(self):
        self.assertTrue(drivers.needs_reboot("595.99.02", "620.73.04"))
        self.assertFalse(drivers.needs_reboot("620.73.04", "620.73.04"))
        self.assertTrue(drivers.needs_reboot("", "620.73.04"))     # installed, nothing loaded
        self.assertFalse(drivers.needs_reboot("", ""))             # nothing installed, nothing loaded
        self.assertFalse(drivers.needs_reboot("595.99.02", ""))


class Status(FakeDir):
    def test_status_4070(self):
        s = drivers.status()
        self.assertTrue(s["hasNvidia"])
        self.assertEqual(s["gpu"], "NVIDIA GeForce RTX 4070")
        self.assertEqual([d["package"] for d in s["offered"]],
                         ["nvidia-driver-620-open", "nvidia-driver-595-open", "nvidia-driver-595",
                          "nvidia-driver-580-open", "nvidia-driver-580"])
        self.assertEqual([d["package"] for d in s["offered"] if d["recommended"]], ["nvidia-driver-620-open"])
        self.assertEqual(s["installed"], {"package": "nvidia-driver-620-open", "version": "620.73.04"})
        self.assertEqual(s["running"], "595.99.02")
        self.assertTrue(s["needsReboot"])
        by = {d["package"]: d for d in s["offered"]}
        self.assertTrue(by["nvidia-driver-620-open"]["installed"])
        self.assertFalse(by["nvidia-driver-595-open"]["installed"])
        self.assertEqual(by["nvidia-driver-595-open"]["candidate"], "595.112.07")
        self.assertEqual(by["nvidia-driver-595-open"]["branch"], 595)
        self.assertTrue(by["nvidia-driver-595-open"]["open"])
        json.dumps(s)

    def test_status_no_nvidia(self):
        for n in ("devices.txt", "proc-version.txt", "dpkg.txt", "policy.txt"):
            self.put(n, "")
        s = drivers.status()
        self.assertFalse(s["hasNvidia"])
        self.assertEqual(s["offered"], [])
        self.assertIsNone(s["installed"])
        self.assertFalse(s["needsReboot"])
        json.dumps(s)

    def test_installed_driver_that_ubuntu_does_not_offer(self):
        # a -server driver (or a branch Ubuntu stopped listing) is still what is installed
        self.put("dpkg.txt", "nvidia-driver-595-server-open 595.99.02-0ubuntu0.26.04.1 ii \n")
        s = drivers.status()
        self.assertEqual(s["installed"], {"package": "nvidia-driver-595-server-open", "version": "595.99.02"})
        self.assertFalse(s["needsReboot"])                 # 595.99.02 is running
        self.assertFalse(any(d["installed"] for d in s["offered"]))
        self.put("proc-version.txt", "")
        self.assertTrue(drivers.status()["needsReboot"])   # installed, nothing loaded

    def test_only_installed_state_counts(self):
        self.put("dpkg.txt", "nvidia-driver-620-open 620.73.04-0ubuntu0.26.04.1 rc \nnvidia-driver-595-open 595.99.02-1 ii \n")
        self.assertEqual(drivers.status()["installed"]["package"], "nvidia-driver-595-open")

    def test_status_when_ubuntu_drivers_is_missing(self):
        self.put("devices.txt", "")                        # ubuntu-drivers gave nothing, the card is still there
        s = drivers.status()
        self.assertTrue(s["hasNvidia"])                    # its module is loaded
        self.assertFalse(s["ubuntuDrivers"])
        self.assertEqual(s["offered"], [])
        self.assertTrue(s["needsReboot"])                  # 595 running, 620 installed: still shown
        self.assertEqual(s["installed"]["package"], "nvidia-driver-620-open")
        json.dumps(s)

    def test_status_with_ubuntu_drivers(self):
        self.assertTrue(drivers.status()["ubuntuDrivers"])

    def test_changing_flag(self):
        self.assertFalse(drivers.status()["changing"])
        self.put("changing", "1\n")
        self.assertTrue(drivers.status()["changing"])      # a driver change is running (the helper holds its lock)

    def test_workaround_state(self):
        s = drivers.status()
        self.assertEqual(s["workaround"], {"on": False, "supported": False})
        self.put("modprobe.conf", "options nvidia NVreg_UseKernelSuspendNotifiers=1\n")
        self.put("module-params.txt", "parm: NVreg_UseKernelSuspendNotifiers:int\n")
        self.assertEqual(drivers.status()["workaround"], {"on": True, "supported": True})

    def test_previous_and_helper(self):
        self.assertEqual(drivers.status()["previous"], "")
        self.put("previous", "nvidia-driver-595-open\n")
        s = drivers.status()
        self.assertEqual(s["previous"], "nvidia-driver-595-open")
        self.assertTrue(s["helper"])      # fake mode shows the full page: the helper counts as installed


class Setup(unittest.TestCase):
    def test_setup_installs_helper_and_policy(self):
        o = drivers.setup()
        self.assertEqual(o["argv"][:2], ["/bin/sh", "-ec"])
        self.assertIn("drivers-helper", o["argv"][2])
        self.assertIn("org.ultimit.drivers.policy", o["argv"][2])
        self.assertNotIn("rules.d", o["argv"][2])       # no password-free rule, ever
        self.assertTrue(o["display"].startswith("pkexec "))


if __name__ == "__main__":
    unittest.main()
