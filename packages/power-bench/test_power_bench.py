"""Offline tests for power_bench.py against a fake sysfs/procfs tree.

Run: python3 -I packages/power-bench/test_power_bench.py
"""

import copy
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import power_bench as pb  # noqa: E402


def write(root, rel, value):
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(f"{value}\n")


def fake_x1c(root, *, energy=40_000_000, status="Discharging", ac=0, epp="balance_power"):
    bat = "class/power_supply/BAT0"
    for k, v in {
        "type": "Battery", "status": status, "capacity": 70, "energy_now": energy,
        "energy_full": 57_590_000, "energy_full_design": 57_030_000, "power_now": 7_200_000,
        "voltage_now": 11_744_000, "cycle_count": 92,
        "charge_control_start_threshold": 90, "charge_control_end_threshold": 95,
    }.items():
        write(root, f"{bat}/{k}", v)
    write(root, "class/power_supply/AC/type", "Mains")
    write(root, "class/power_supply/AC/online", ac)
    # USB-C sink port reported as offline; a Device-scoped battery must be ignored.
    write(root, "class/power_supply/ucsi-source-psy-USBC000:001/type", "USB")
    write(root, "class/power_supply/ucsi-source-psy-USBC000:001/online", 0)
    write(root, "class/power_supply/hidpp_battery_0/type", "Battery")
    write(root, "class/power_supply/hidpp_battery_0/scope", "Device")
    write(root, "class/backlight/intel_backlight/actual_brightness", 15515)
    write(root, "class/backlight/intel_backlight/max_brightness", 38787)
    write(root, "firmware/acpi/platform_profile", "balanced")
    for k, v in {"status": "active", "no_turbo": 0, "max_perf_pct": 100, "min_perf_pct": 8}.items():
        write(root, f"devices/system/cpu/intel_pstate/{k}", v)
    for n in range(3):
        p = f"devices/system/cpu/cpufreq/policy{n}"
        for k, v in {
            "scaling_driver": "intel_pstate", "scaling_governor": "powersave",
            "energy_performance_preference": epp, "scaling_cur_freq": 1_200_000,
            "scaling_max_freq": 4_900_000, "cpuinfo_max_freq": 4_900_000, "scaling_min_freq": 400_000,
        }.items():
            write(root, f"{p}/{k}", v)
    card = root / "class/drm/card1"
    dev = root / "devices/pci0000:00/0000:00:02.0"
    write(dev, "power/runtime_status", "active")
    (dev / "drv").mkdir(parents=True, exist_ok=True)
    i915 = root / "bus/pci/drivers/i915"
    i915.mkdir(parents=True, exist_ok=True)
    card.mkdir(parents=True, exist_ok=True)
    if not (card / "device").exists():
        (card / "device").symlink_to(dev)
        (dev / "driver").symlink_to(i915)
    write(card, "gt_act_freq_mhz", 0)
    write(card, "gt/gt0/rc6_residency_ms", 1000)
    # A runtime-suspended discrete GPU: its busy file must never be read.
    dgpu = root / "devices/pci0000:00/0000:03:00.0"
    write(dgpu, "power/runtime_status", "suspended")
    write(dgpu, "power/runtime_active_time", 5)
    amd = root / "bus/pci/drivers/amdgpu"
    amd.mkdir(parents=True, exist_ok=True)
    (root / "class/drm/card2").mkdir(parents=True, exist_ok=True)
    if not (root / "class/drm/card2/device").exists():
        (root / "class/drm/card2/device").symlink_to(dgpu)
        (dgpu / "driver").symlink_to(amd)
    write(dgpu, "gpu_busy_percent", 99)


def fake_proc(root, ctxt=1000, intr=500, busy=100):
    write(root, "stat", f"cpu {busy} 0 0 {1000 - busy} 0 0 0 0 0 0\nintr {intr} 1 2\nctxt {ctxt}\n")


class SampleTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.sys = Path(self.tmp.name) / "sys"
        self.proc = Path(self.tmp.name) / "proc"
        fake_x1c(self.sys)
        fake_proc(self.proc)

    def tearDown(self):
        self.tmp.cleanup()

    def snap(self):
        return pb.sample(self.sys, self.proc, profile=False)

    def test_battery_and_policy(self):
        s = self.snap()
        self.assertEqual(list(s["batteries"]), ["BAT0"])
        self.assertFalse(s["ac_online"])
        self.assertEqual(s["batteries"]["BAT0"]["energy_full_uwh"], 57_590_000)
        self.assertEqual(s["cpu"]["epp_set"], ["balance_power"])
        self.assertEqual(s["backlight"]["pct"], 40.0)
        self.assertEqual(s["counters"]["ctxt"], 1000)

    def test_suspended_gpu_not_probed(self):
        gpu = self.snap()["gpu"]
        self.assertEqual(gpu["card1"]["driver"], "i915")
        self.assertEqual(gpu["card1"]["rc6_ms"], 1000)
        self.assertEqual(gpu["card2"]["runtime_status"], "suspended")
        self.assertNotIn("busy_pct", gpu["card2"])

    def test_ac_detected(self):
        write(self.sys, "class/power_supply/AC/online", 1)
        self.assertTrue(self.snap()["ac_online"])

    def series(self, n=7, step_s=600, step_uwh=1_200_000):
        a = self.snap()
        out = []
        for i in range(n):
            s = copy.deepcopy(a)
            s["mono"] += i * step_s
            s["boot"] += i * step_s
            s["batteries"]["BAT0"]["energy_uwh"] -= i * step_uwh
            s["counters"]["ctxt"] += i * step_s * 2000
            s["counters"]["cpu_total"] += i * 1000
            s["counters"]["cpu_busy"] += i * 50
            out.append(s)
        return out

    def test_summary_valid(self):
        summary = pb.summarize(self.series())
        self.assertTrue(summary["valid"], summary["reasons"])
        # 7.2 Wh over 1 h
        self.assertAlmostEqual(summary["mean_w_energy"], 7.2, places=3)
        self.assertAlmostEqual(summary["eight_hour_target_w"], 7.199, places=3)
        self.assertAlmostEqual(summary["projected_h_full"], 8.0, places=1)
        self.assertEqual(summary["ctxt_per_s"], 2000)
        self.assertAlmostEqual(summary["cpu_busy_pct"], 5.0)

    def test_summary_rejects_drift(self):
        runs = self.series()
        runs[3]["backlight"]["raw"] += 1
        runs[4]["cpu"]["epp_set"] = ["power"]
        runs[5]["boot"] += 30
        runs[5]["ac_online"] = True
        r = " | ".join(pb.summarize(runs)["reasons"])
        for needle in ("brightness", "policy changed", "discharging", "suspended"):
            self.assertIn(needle, r)

    def test_forced_discharge_on_ac(self):
        write(self.sys, "class/power_supply/BAT0/charge_behaviour", "auto inhibit-charge [force-discharge]")
        runs = self.series()
        for r in runs:
            r["ac_online"] = True
            r["batteries"]["BAT0"]["charge_behaviour"] = "force-discharge"
        self.assertEqual(self.snap()["batteries"]["BAT0"]["charge_behaviour"], "force-discharge")
        summary = pb.summarize(runs)
        self.assertTrue(summary["valid"], summary["reasons"])
        self.assertTrue(summary["forced_discharge"])
        runs[2]["batteries"]["BAT0"]["charge_behaviour"] = "auto"
        self.assertIn("discharging", " ".join(pb.summarize(runs)["reasons"]))

    def test_summary_resolution_floor(self):
        s = pb.summarize(self.series(n=2, step_s=60, step_uwh=100_000))
        self.assertFalse(s["valid"])
        self.assertIn("resolution floor", s["reasons"][0])

    def test_quantile_nearest_rank(self):
        self.assertEqual(pb.quantile(list(range(1, 101)), 0.95), 95)
        self.assertEqual(pb.quantile([5], 0.95), 5)
        self.assertIsNone(pb.quantile([], 0.95))


class CompareTests(unittest.TestCase):
    def run_json(self, tmp, name, label, watts, p95, valid=True, platform="balanced", frame=17.0):
        ui = {m: {"p95": p95} for m in pb.UI_METRICS}
        ui.update(valid=True, estimated_drop_pct=0.5, frame_ms={"p95": frame})
        policy = {"platform_profile": platform, "epp_set": ["power"]}
        data = {"label": label, "summary": {"valid": valid, "mean_w_energy": watts, "policy": policy}, "workload": ui}
        path = Path(tmp) / name
        path.write_text(json.dumps(data))
        return str(path)

    def test_verdicts(self):
        with tempfile.TemporaryDirectory() as tmp:
            ac = self.run_json(tmp, "ac.json", "AC", None, 10.0)
            runs = [self.run_json(tmp, f"s{i}.json", "S", 6.5 + i * 0.1, 14.0) for i in range(3)]
            runs += [self.run_json(tmp, f"c{i}.json", "C", 6.9, 10.5) for i in range(3)]
            runs += [self.run_json(tmp, "x.json", "X", 6.0, 10.0, valid=False)]
            out = Path(tmp) / "out"
            import contextlib
            import io
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                pb.main(["compare", *runs, "--ac", ac, "--reference", "S", "--target-w", "7.2"])
            result = json.loads(buf.getvalue())["candidates"]
            out.write_text(buf.getvalue())
        self.assertEqual(result["S"]["verdict"], "fail")  # sluggish: 14/10 > 1.10
        self.assertEqual(result["C"]["verdict"], "pass")
        self.assertAlmostEqual(result["C"]["runtime_ratio_vs_ref"], round(6.6 / 6.9, 3))
        self.assertEqual(result["X"]["valid_runs"], 0)
        self.assertEqual(result["X"]["verdict"], "fail")


    def compare(self, *argv):
        import contextlib
        import io
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            pb.main(["compare", *argv])
        return json.loads(buf.getvalue())["candidates"]

    def test_policy_mismatch_and_frame_gate(self):
        with tempfile.TemporaryDirectory() as tmp:
            ac = self.run_json(tmp, "ac.json", "AC", None, 10.0, frame=17.0)
            runs = [self.run_json(tmp, f"s{i}.json", "S", 6.0, 10.5, platform="low-power", frame=20.0) for i in range(3)]
            runs.append(self.run_json(tmp, "s3.json", "S", 9.0, 10.5, platform="balanced", frame=20.0))
            row = self.compare(*runs, "--ac", ac)["S"]
            self.assertEqual(row["valid_runs"], 3)
            self.assertEqual(row["median_w"], 6.0)
            self.assertEqual(len(row["policy_mismatch_excluded"]), 1)
            self.assertEqual(row["verdict"], "pass")  # frames informational by default
            gated = self.compare(*runs, "--ac", ac, "--gate-frames")["S"]
            self.assertEqual(gated["verdict"], "fail")
            self.assertIn("frame_ms", gated["why"][0])


if __name__ == "__main__":
    unittest.main(verbosity=1)
