# Battery and responsiveness trials (host-neutral)

These tools measure one thing: whether a power policy reaches a battery-life
target without making the desktop feel slower. The X1C and Z16 both use them.
Host profiles import `modules/hardware/power-bench.nix`. Nothing in `common`
imports it.

```nix
hardware.powerBench.enable = true;               # power-bench, ui-bench (user k)
hardware.powerBench.policyHelper.enable = true;  # sudo power-policy (root, NOPASSWD)
```

| Tool | Privilege | Purpose |
| --- | --- | --- |
| `power-bench sample` | user | One JSON snapshot: batteries (energy, power, thresholds), AC, backlight, PPD + platform profile, per-policy driver/governor/EPP/freq/boost, intel `no_turbo`/`max_perf_pct`, `/proc/stat` counters, GPUs, RAPL if readable |
| `power-bench trial` | user | Timed run with 10 s samples and an optional workload after `--`. Prints energy-based mean W and checks validity |
| `power-bench compare` | user | Groups runs by label. Computes the median W, the delta and runtime ratio against a reference label, and the UI p95 ratio against AC runs, then gives a pass or fail |
| `ui-bench [s] [Hz]` | user | Playwright and Chromium (Wayland) proxy: frame interval, key→next rAF, wheel→scroll rAF p50/p95/p99, estimated dropped frames. `DUTY=15:45` alternates 15 s of input bursts with 45 s of idle reading (no input, no rAF loop). `BURST=1` adds a fixed JS and layout task (about 70 ms on a fast core) on the first input after each idle gap (cold: the CPU has clocked down) and every 2 s while active (warm). It reports `burst_work_ms` and `cold_`/`warm_burst_to_raf_ms` |
| `ui-bench-isolated [s] [Hz]` | user | Runs `ui-bench` inside a headless `cage` compositor on the boot-VGA GPU (the iGPU, never the dGPU). Works with the desktop locked or unattended. Frame pacing comes from a 60 Hz wlroots timer, not the panel |
| `sudo power-policy` | root via a narrow sudo rule | `show`, `apply [--platform P] [--epp E] [--max-perf-pct N] [--turbo on\|off]`, `restore`, `rapl`, `discharge on\|off` |

## Guarantees and limits

- **Read-only sampling.** `power-bench` never writes to sysfs. It reads only
  `power/runtime_status` on a GPU that is runtime-suspended, because reading
  DPM or busy files would wake it (this matters for the Z16 dGPU).
- **Validity.** A trial is **invalid** unless every sample shows the battery
  discharging with no external supply online. It must also show no suspend
  (CLOCK_BOOTTIME vs MONOTONIC), the same raw brightness, the same policy
  fingerprint (PPD profile, platform profile, EPP set, turbo/boost, max_perf_pct,
  governors), and at least 0.2 Wh lost (fuel-gauge resolution). It is also
  invalid if the workload exits non-zero. Battery-care thresholds of 90/95% are
  fine: start any run at 95% or below.
- **The energy figure is measured.** `mean_w_energy` is the drop in
  `energy_now` divided by elapsed time. `mean_w_power_now` is the gauge's
  instantaneous reading, a secondary figure. `projected_h_full` and
  `eight_hour_target_w` use `energy_full`, the battery's current full capacity,
  not its design capacity.
- **The UI figures are proxies.** `ui-bench` measures inside Chromium: rAF
  timing after generated input. It does not include input-device or display
  latency, and it is not input-to-photon latency. A run with `HEADLESS=1` only
  tests the harness and is always reported as `valid: false`.
- **`power-policy` is transient.** The first `apply` saves the current values
  to `/run/power-policy/saved`, which a reboot clears. `restore` writes them back.
  The platform profile is written first. PPD watches it and re-selects its own
  profile, rewriting EPP, so `apply`/`restore` write EPP afterwards. Arguments
  must be fixed EPP names or 0–255, a value from the kernel's
  `platform_profile_choices`, `on`/`off`, or 30–100. The helper takes no paths.

## Trials while plugged in (ThinkPad `charge_behaviour`)

On ThinkPads whose battery exposes `charge_behaviour` with `force-discharge`
(Z16 Gen 2 does), `sudo power-policy discharge on` makes the EC run the system
from the battery with AC still connected. `discharge off`, `restore` and a
reboot return it to `auto`.

`power-bench trial` accepts these runs as valid only if every sample shows
every battery in `force-discharge` and `Discharging`. The summary marks them
`forced_discharge: true`.

AC still reads online, so UPower reports `OnBattery=false`, PPD stays in its
AC mode, and power-source hooks may re-select `performance`. Set the policy
explicitly after `discharge on`. The automatic on-battery path still needs one
real unplug to verify.

## Protocol

1. Keep everything else fixed: unplug docks and monitors, and keep the same
   apps and tabs open in every run. Spotify plays the same playlist at the same
   volume in every run. Use the same network, and keep the room cool.
2. Run `brightnessctl set 40%` once, then record `brightnessctl get`. Stop the
   screen from dimming: `pkill hypridle`, and afterwards
   `hyprctl dispatch exec hypridle`.
3. Unplug, wait 5 minutes, and apply a candidate (see the host doc). Each run:

   ```bash
   umask 077; mkdir -p ~/power-trials && cd ~/power-trials
   power-bench trial --label B1 --seconds 900 --out B1-$(date +%s).json -- ui-bench 900 60
   ```

   Use the panel's actual refresh rate for the Hz argument
   (`hyprctl -j monitors | jq '.[].refreshRate'`). Leave the benchmark window in
   front and don't touch the input.
4. Rotate the order of candidates, for example S, B1, B0, then B0, S, B1, and so
   on. Take at least 3 valid runs per label. Take 3 AC reference runs while
   plugged in, on `performance`. They are invalid for energy but valid for
   latency.
5. Compare:

   ```bash
   power-bench compare S-*.json B0-*.json B1-*.json --ac AC-*.json \
     --reference S --target-w "$(power-bench sample | jq '[.batteries[].energy_full_uwh]|add/8e6')"
   ```

   `compare` excludes runs whose effective policy (platform profile, EPP set,
   turbo, max_perf_pct) differs from the majority of their label. A
   candidate passes only if it has at least 3 valid runs, every interaction
   p95 (key, wheel, burst) is ≤ 1.10× the AC value (frame-interval p95 is
   reported and gated only with `--gate-frames`), and its median W is at or under the target. The runtime
   ratio against the reference is `W(ref) / W(candidate)`.
6. Finish with `sudo power-policy restore`, restore the brightness, and restart
   hypridle.

Add a real-use run (`power-bench trial --label B1-real --seconds 3600` with no
workload, while working normally) for each finalist. Label these as
uncontrolled.
