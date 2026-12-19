"""Host-neutral battery and responsiveness trial tools.

Unprivileged and read-only. Subcommands:
  sample   one JSON snapshot of power, policy and activity counters
  trial    timed run with periodic samples, optional workload, validity checks
  compare  energy deltas and UI p95 ratios between trial results

Never reads a runtime-suspended GPU's DPM or busy files, because that wakes it.
"""

import argparse
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import time
from pathlib import Path

SYS = Path(os.environ.get("POWER_BENCH_SYSFS", "/sys"))
PROC = Path(os.environ.get("POWER_BENCH_PROCFS", "/proc"))
EXTERNAL_SUPPLIES = ("Mains", "USB", "USB_C", "USB_PD", "USB_PD_DRP", "Wireless")


def read(path):
    try:
        return Path(path).read_text().strip()
    except (OSError, UnicodeDecodeError):
        return None


def number(path):
    value = read(path)
    try:
        return int(value) if value is not None else None
    except ValueError:
        return None


def selected(value):
    """The bracketed choice in a sysfs list such as '[auto] inhibit-charge'."""
    if value is None:
        return None
    m = re.search(r"\[([^\]]+)\]", value)
    return m.group(1) if m else value


def supplies(root):
    batteries, ac_online = {}, False
    for supply in sorted((root / "class/power_supply").glob("*")):
        kind = read(supply / "type")
        if kind == "Battery" and read(supply / "scope") in (None, "System"):
            voltage = number(supply / "voltage_now")
            energy = number(supply / "energy_now")
            full = number(supply / "energy_full")
            design = number(supply / "energy_full_design")
            power = number(supply / "power_now")
            if energy is None and voltage is not None:
                # charge_* is µAh; convert with the present voltage (µV).
                charge = number(supply / "charge_now")
                energy = charge * voltage // 10**6 if charge is not None else None
                for attr, key in (("charge_full", "full"), ("charge_full_design", "design")):
                    value = number(supply / attr)
                    if value is not None:
                        converted = value * voltage // 10**6
                        full, design = (converted, design) if key == "full" else (full, converted)
            if power is None:
                current = number(supply / "current_now")
                power = abs(current) * voltage // 10**6 if None not in (current, voltage) else None
            batteries[supply.name] = {
                "status": read(supply / "status"),
                "capacity": number(supply / "capacity"),
                "energy_uwh": energy,
                "energy_full_uwh": full,
                "energy_full_design_uwh": design,
                "power_uw": abs(power) if power is not None else None,
                "cycle_count": number(supply / "cycle_count"),
                "start_threshold": number(supply / "charge_control_start_threshold"),
                "end_threshold": number(supply / "charge_control_end_threshold"),
                # ThinkPad EC: force-discharge runs the system from the battery
                # with AC connected, so trials can run while plugged in.
                "charge_behaviour": selected(read(supply / "charge_behaviour")),
            }
        elif kind and kind.startswith(EXTERNAL_SUPPLIES) and number(supply / "online") == 1:
            ac_online = True
    return batteries, ac_online


def backlight(root):
    for device in sorted((root / "class/backlight").glob("*")):
        value = number(device / "actual_brightness")
        if value is None:
            value = number(device / "brightness")
        top = number(device / "max_brightness")
        if value is not None and top:
            return {"device": device.name, "raw": value, "max": top, "pct": round(100 * value / top, 1)}
    return None


def cpu(root):
    base = root / "devices/system/cpu"
    intel = base / "intel_pstate"
    policies = {}
    for policy in sorted((base / "cpufreq").glob("policy[0-9]*"), key=lambda p: int(p.name[6:])):
        policies[policy.name] = {
            "driver": read(policy / "scaling_driver"),
            "governor": read(policy / "scaling_governor"),
            "epp": read(policy / "energy_performance_preference"),
            "cur_khz": number(policy / "scaling_cur_freq"),
            "max_khz": number(policy / "scaling_max_freq"),
            "hw_max_khz": number(policy / "cpuinfo_max_freq"),
            "min_khz": number(policy / "scaling_min_freq"),
            "boost": number(policy / "boost"),
        }
    epps = sorted({p["epp"] for p in policies.values() if p["epp"]})
    return {
        "intel_pstate": read(intel / "status"),
        "no_turbo": number(intel / "no_turbo"),
        "max_perf_pct": number(intel / "max_perf_pct"),
        "min_perf_pct": number(intel / "min_perf_pct"),
        "global_boost": number(base / "cpufreq/boost"),
        "amd_pstate": read(base / "amd_pstate/status"),
        "epp_set": epps,
        "policies": policies,
    }


def gpus(root):
    found = {}
    for card in sorted((root / "class/drm").glob("card[0-9]")):
        device = card / "device"
        driver = os.path.basename(os.path.realpath(device / "driver")) if (device / "driver").exists() else None
        runtime = read(device / "power/runtime_status")
        entry = {
            "driver": driver,
            "pci": os.path.basename(os.path.realpath(device)),
            "runtime_status": runtime,
            "runtime_active_ms": number(device / "power/runtime_active_time"),
            "runtime_suspended_ms": number(device / "power/runtime_suspended_time"),
        }
        # Reading DPM or busy counters on a suspended device resumes it.
        if runtime in (None, "active"):
            if driver == "i915":
                gt = card / "gt/gt0"
                entry["act_mhz"] = number(card / "gt_act_freq_mhz")
                entry["rc6_ms"] = number(gt / "rc6_residency_ms")
            elif driver == "amdgpu":
                entry["busy_pct"] = number(device / "gpu_busy_percent")
        found[card.name] = entry
    return found


def rapl(root):
    zones = {}
    for zone in sorted((root / "class/powercap").glob("intel-rapl:*")):
        value = number(zone / "energy_uj")
        if value is not None:
            zones[read(zone / "name") or zone.name] = {
                "uj": value,
                "max_uj": number(zone / "max_energy_range_uj"),
            }
    return zones or None


def counters(proc):
    out = {"ctxt": None, "intr": None, "cpu_busy": None, "cpu_total": None}
    stat = read(proc / "stat") or ""
    for line in stat.splitlines():
        fields = line.split()
        if fields and fields[0] == "cpu":
            values = [int(v) for v in fields[1:]]
            idle = values[3] + (values[4] if len(values) > 4 else 0)
            out["cpu_total"], out["cpu_busy"] = sum(values[:8]), sum(values[:8]) - idle
        elif fields and fields[0] in ("ctxt", "intr"):
            out[fields[0]] = int(fields[1])
    return out


def ppd_profile():
    tool = shutil.which("powerprofilesctl")
    if not tool:
        return None
    try:
        return subprocess.run(
            [tool, "get"], capture_output=True, text=True, timeout=3, check=True
        ).stdout.strip() or None
    except (OSError, subprocess.SubprocessError):
        return None


def sample(root=SYS, proc=PROC, profile=True):
    batteries, ac = supplies(root)
    return {
        "wall": time.time(),
        "mono": time.clock_gettime(time.CLOCK_MONOTONIC),
        "boot": time.clock_gettime(time.CLOCK_BOOTTIME),
        "ac_online": ac,
        "batteries": batteries,
        "backlight": backlight(root),
        "ppd_profile": ppd_profile() if profile else None,
        "platform_profile": read(root / "firmware/acpi/platform_profile"),
        "cpu": cpu(root),
        "gpu": gpus(root),
        "rapl": rapl(root),
        "counters": counters(proc),
    }


def total_energy(snapshot):
    values = [b["energy_uwh"] for b in snapshot["batteries"].values()]
    return sum(values) if values and None not in values else None


def total_full(snapshot):
    values = [b["energy_full_uwh"] for b in snapshot["batteries"].values()]
    return sum(values) if values and None not in values else None


def policy_fingerprint(snapshot):
    c = snapshot["cpu"]
    return {
        "ppd_profile": snapshot["ppd_profile"],
        "platform_profile": snapshot["platform_profile"],
        "epp_set": c["epp_set"],
        "no_turbo": c["no_turbo"],
        "max_perf_pct": c["max_perf_pct"],
        "global_boost": c["global_boost"],
        "policy_boost": sorted({p["boost"] for p in c["policies"].values() if p["boost"] is not None}),
        "governors": sorted({p["governor"] for p in c["policies"].values() if p["governor"]}),
    }


def quantile(values, p):
    """Nearest-rank quantile; None for an empty list."""
    values = sorted(v for v in values if v is not None)
    if not values:
        return None
    return values[max(0, min(len(values) - 1, int(-(-len(values) * p // 1)) - 1))]


def summarize(samples, min_energy_uwh=200_000):
    first, last = samples[0], samples[-1]
    elapsed = last["mono"] - first["mono"]
    # CLOCK_BOOTTIME advances during suspend, CLOCK_MONOTONIC does not.
    suspended = sum(
        max(0.0, (b["boot"] - a["boot"]) - (b["mono"] - a["mono"]))
        for a, b in zip(samples, samples[1:])
    )
    reasons = []
    if not first["batteries"]:
        reasons.append("no battery found")
    def forced(s):
        return all(b.get("charge_behaviour") == "force-discharge" for b in s["batteries"].values())

    discharging = all(
        (not s["ac_online"] or forced(s)) and s["batteries"]
        and all(b["status"] == "Discharging" for b in s["batteries"].values())
        for s in samples
    )
    forced_discharge = any(s["ac_online"] for s in samples) and all(forced(s) for s in samples)
    if not discharging:
        reasons.append("not discharging for the whole run (AC online or charging)")
    if suspended > 1:
        reasons.append(f"suspended for {suspended:.1f}s")
    brightness = {json.dumps(s["backlight"] and s["backlight"]["raw"]) for s in samples}
    if len(brightness) > 1:
        reasons.append("brightness changed")
    fingerprints = {json.dumps(policy_fingerprint(s), sort_keys=True) for s in samples}
    if len(fingerprints) > 1:
        reasons.append("power policy changed during run")
    e0, e1 = total_energy(first), total_energy(last)
    lost = e0 - e1 if None not in (e0, e1) else None
    mean_w = lost / 1e6 / (elapsed / 3600) if lost is not None and elapsed > 0 else None
    if lost is None or lost <= 0:
        reasons.append("no measurable battery energy loss")
        mean_w = None
    elif lost < min_energy_uwh:
        reasons.append(f"energy loss {lost / 1e6:.3f} Wh below {min_energy_uwh / 1e6:.1f} Wh resolution floor")
    powers = [sum(b["power_uw"] or 0 for b in s["batteries"].values()) / 1e6 for s in samples]
    c0, c1 = first["counters"], last["counters"]

    def rate(key):
        return (c1[key] - c0[key]) / elapsed if None not in (c0[key], c1[key]) and elapsed > 0 else None

    busy = None
    if None not in (c0["cpu_total"], c1["cpu_total"]) and c1["cpu_total"] > c0["cpu_total"]:
        busy = 100 * (c1["cpu_busy"] - c0["cpu_busy"]) / (c1["cpu_total"] - c0["cpu_total"])
    package_w = None
    if first["rapl"] and last["rapl"] and "package-0" in first["rapl"] and "package-0" in last["rapl"]:
        a, b = first["rapl"]["package-0"], last["rapl"]["package-0"]
        delta = b["uj"] - a["uj"]
        if delta < 0 and a["max_uj"]:
            delta += a["max_uj"]
        package_w = delta / 1e6 / elapsed if elapsed > 0 else None
    full = total_full(first)
    return {
        "valid": not reasons,
        "reasons": reasons,
        "forced_discharge": forced_discharge,
        "elapsed_s": round(elapsed, 1),
        "samples": len(samples),
        "start_capacity": [b["capacity"] for b in first["batteries"].values()],
        "end_capacity": [b["capacity"] for b in last["batteries"].values()],
        "energy_lost_wh": round(lost / 1e6, 4) if lost is not None else None,
        "mean_w_energy": round(mean_w, 3) if mean_w is not None else None,
        "mean_w_power_now": round(statistics.fmean(powers), 3) if powers else None,
        "p95_w_power_now": quantile(powers, 0.95),
        "projected_h_full": round(full / 1e6 / mean_w, 2) if full and mean_w else None,
        "eight_hour_target_w": round(full / 1e6 / 8, 3) if full else None,
        "package_w_rapl": round(package_w, 3) if package_w is not None else None,
        "cpu_busy_pct": round(busy, 2) if busy is not None else None,
        "ctxt_per_s": round(rate("ctxt"), 1) if rate("ctxt") is not None else None,
        "intr_per_s": round(rate("intr"), 1) if rate("intr") is not None else None,
        "brightness": first["backlight"],
        "policy": policy_fingerprint(first),
    }


def run_trial(args):
    samples = [sample()]
    workload, proc = None, None
    if args.command:
        proc = subprocess.Popen(args.command, stdout=subprocess.PIPE, text=True)
    deadline = samples[0]["mono"] + args.seconds
    try:
        while True:
            now = time.clock_gettime(time.CLOCK_MONOTONIC)
            if now >= deadline and (proc is None or proc.poll() is not None):
                break
            time.sleep(max(0.0, min(args.interval, deadline - now) if now < deadline else 0.5))
            samples.append(sample())
    except KeyboardInterrupt:
        if proc:
            proc.terminate()
        samples.append(sample())
        args.label += " (interrupted)"
    if proc:
        out = proc.communicate()[0]
        try:
            workload = json.loads(out.strip().splitlines()[-1]) if out.strip() else None
        except json.JSONDecodeError:
            workload = {"raw": out[-2000:]}
        workload_rc = proc.returncode
    summary = summarize(samples, args.min_energy_wh * 1e6)
    if proc and workload_rc != 0:
        summary["valid"] = False
        summary["reasons"].append(f"workload exited {workload_rc}")
    result = {
        "label": args.label,
        "host": read("/proc/sys/kernel/hostname"),
        "kernel": read("/proc/sys/kernel/osrelease"),
        "system": os.path.realpath("/run/current-system") if os.path.exists("/run/current-system") else None,
        "command": args.command or None,
        "summary": summary,
        "workload": workload,
    }
    if args.samples:
        result["samples"] = samples
    text = json.dumps(result, indent=2)
    if args.out:
        with open(args.out, "x") as f:
            f.write(text + "\n")
    print(text)
    return 0 if summary["valid"] else 1


UI_METRICS = (
    "frame_ms",
    "key_to_raf_ms",
    "wheel_to_scroll_raf_ms",
    "burst_work_ms",
    "burst_to_raf_ms",
    "cold_burst_to_raf_ms",
    "warm_burst_to_raf_ms",
)
# Interactions are gated on p95 vs AC. Frame intervals and pure task time are
# reported; frame pacing is gated only with --gate-frames.
GATED = ("key_to_raf_ms", "wheel_to_scroll_raf_ms", "burst_to_raf_ms", "cold_burst_to_raf_ms", "warm_burst_to_raf_ms")


def effective_policy(run):
    """What the hardware ran, independent of the label or PPD's reported profile."""
    p = run.get("summary", {}).get("policy") or {}
    return json.dumps(
        [p.get("platform_profile"), p.get("epp_set"), p.get("no_turbo"), p.get("max_perf_pct"),
         p.get("global_boost"), p.get("policy_boost")]
    )


def load(paths):
    runs = []
    for path in paths:
        with open(path) as f:
            data = json.load(f)
        data["_path"] = path
        runs.append(data)
    return runs


def ui_of(run):
    workload = run.get("workload") if "summary" in run else run
    return workload if workload and "frame_ms" in workload else None


def group(runs):
    out = {}
    for run in runs:
        label = run.get("label") or run["_path"]
        out.setdefault(label, []).append(run)
    return out


def median(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def compare(args):
    runs = load(args.runs)
    groups = group(runs)
    ac_runs = load(args.ac) if args.ac else []
    ac_p95 = {m: median([(ui_of(r) or {}).get(m, {}).get("p95") for r in ac_runs]) for m in UI_METRICS}
    rows = {}
    for label, members in groups.items():
        valid = [r for r in members if r.get("summary", {}).get("valid", True) and (ui_of(r) or {}).get("valid", True)]
        # Drop runs whose effective policy differs from the label's majority, e.g.
        # PPD reporting power-saver while the hardware stayed on balanced.
        policies = [effective_policy(r) for r in valid]
        majority = max(set(policies), key=policies.count) if policies else None
        mismatched = [r["_path"] for r, pol in zip(valid, policies) if pol != majority]
        valid = [r for r, pol in zip(valid, policies) if pol == majority]
        watts = median([r.get("summary", {}).get("mean_w_energy") for r in valid])
        p95 = {m: median([(ui_of(r) or {}).get(m, {}).get("p95") for r in valid]) for m in UI_METRICS}
        drops = median([(ui_of(r) or {}).get("estimated_drop_pct") for r in valid])
        rows[label] = {
            "runs": len(members),
            "valid_runs": len(valid),
            "median_w": watts,
            "w_spread": [
                min((r["summary"]["mean_w_energy"] for r in valid if r.get("summary", {}).get("mean_w_energy")), default=None),
                max((r["summary"]["mean_w_energy"] for r in valid if r.get("summary", {}).get("mean_w_energy")), default=None),
            ],
            "p95_ms": p95,
            "drop_pct": drops,
            "p95_ratio_vs_ac": {
                m: round(p95[m] / ac_p95[m], 3) if p95[m] and ac_p95[m] else None for m in UI_METRICS
            },
            "policy": json.loads(majority) if majority else None,
            "policy_mismatch_excluded": mismatched,
        }
    ref = rows.get(args.reference) if args.reference else None
    for label, row in rows.items():
        if ref and ref["median_w"] and row["median_w"]:
            row["delta_w_vs_ref"] = round(row["median_w"] - ref["median_w"], 3)
            row["runtime_ratio_vs_ref"] = round(ref["median_w"] / row["median_w"], 3)
        gated = GATED + (("frame_ms",) if args.gate_frames else ())
        ratios = [v for m, v in row["p95_ratio_vs_ac"].items() if m in gated and v is not None]
        checks = []
        if row["valid_runs"] < args.min_runs:
            checks.append(f"only {row['valid_runs']} valid run(s), need {args.min_runs}")
        if ratios and max(ratios) > args.max_p95_ratio:
            worst = max((m for m in gated if (row["p95_ratio_vs_ac"].get(m) or 0) == max(ratios)))
            checks.append(f"{worst} p95 ratio {max(ratios)} > {args.max_p95_ratio} (sluggish)")
        if not ratios and ac_runs:
            checks.append("no UI latency data")
        if args.target_w and row["median_w"] and row["median_w"] > args.target_w:
            checks.append(f"{row['median_w']:.2f} W above {args.target_w} W target")
        row["verdict"] = "pass" if not checks else "fail"
        row["why"] = checks
    print(json.dumps({"reference": args.reference, "ac_p95_ms": ac_p95, "candidates": rows}, indent=2))
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(prog="power-bench")
    sub = parser.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("sample", help="print one JSON snapshot")
    s.add_argument("--no-profile", action="store_true", help="skip powerprofilesctl")
    t = sub.add_parser("trial", help="timed sampled run; extra args after -- are the workload")
    t.add_argument("--label", required=True)
    t.add_argument("--seconds", type=float, default=600)
    t.add_argument("--interval", type=float, default=10)
    t.add_argument("--min-energy-wh", type=float, default=0.2)
    t.add_argument("--out", help="write result here too (refuses to overwrite)")
    t.add_argument("--samples", action="store_true", help="include raw samples")
    t.add_argument("command", nargs=argparse.REMAINDER)
    c = sub.add_parser("compare", help="compare trial results grouped by label")
    c.add_argument("runs", nargs="+")
    c.add_argument("--ac", nargs="*", default=[], help="AC reference UI results (trial or ui-bench JSON)")
    c.add_argument("--reference", help="label of the energy reference, e.g. the stock power-saver runs")
    c.add_argument("--target-w", type=float)
    c.add_argument("--max-p95-ratio", type=float, default=1.10)
    c.add_argument("--min-runs", type=int, default=3)
    c.add_argument("--gate-frames", action="store_true", help="also gate frame-interval p95 vs AC")
    args = parser.parse_args(argv)
    if args.cmd == "sample":
        print(json.dumps(sample(profile=not args.no_profile), indent=2))
        return 0
    if args.cmd == "trial":
        if args.command and args.command[0] == "--":
            args.command = args.command[1:]
        return run_trial(args)
    return compare(args)


if __name__ == "__main__":
    sys.exit(main())
