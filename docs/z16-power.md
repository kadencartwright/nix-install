# Z16 Gen 2: battery life and responsiveness

Goal: 8 active hours on battery (browser, Electron apps, remote T3, terminal,
Spotify) with no loss of snappiness. Policy module:
[`modules/hardware/z16-power.nix`](../modules/hardware/z16-power.nix), enabled
only by [`modules/hardware/profiles/z16.nix`](../modules/hardware/profiles/z16.nix).
No other host imports it.

Every number below is labelled:

- **Measured**: read directly from the Z16 (`k@100.110.154.33`).
- **Derived**: arithmetic on measured values.
- **Estimate**: not measured.

## Hardware and baseline (measured 2026-12-19, read-only over SSH)

| Item | Value |
| --- | --- |
| Model / BIOS | ThinkPad Z16 Gen 2, 21JX0027US, N41ET63W (1.40) |
| CPU / RAM | Ryzen 9 PRO 7940HS (8C/16T, Phoenix, 5.26 GHz max boost), 64 GB RAM |
| Kernel / generation | 6.18.66, NixOS 26.05.20261209 |
| Battery | SMP 5B10W51887, 275 cycles, **65.08 Wh full** / 72.01 Wh design (**90.4 % health**) |
| Charge thresholds | start 90 %, stop 95 % (`hardware.batteryCare`) |
| Charger reading | UCSI reports 5 V × 3 A even while the battery charges at ~32 W, so it reflects the advertised baseline, not negotiated USB-PD power. |
| CPU driver | `amd-pstate-epp`, status `active`, prefcore enabled, boost 1. Accepts named EPPs (`performance`, `balance_performance`, `balance_power`, `power`) and numeric 0–255 when governor is `powersave`. |
| Policy on AC | PPD `performance` → governor `performance`, EPP `performance`, `platform_profile=performance` |
| Platform profiles | `thinkpad-acpi-profile`: `low-power` / `balanced` / `performance` |
| iGPU | Radeon 780M (`1002:15bf`, `card2` / `renderD129`), drives eDP; lowest `sclk` 800 MHz, `mclk` 400/800 MHz, `fclk` 400/800/1600 MHz |
| dGPU | RX 6550M (`1002:743f`, `card1` / `renderD128`), `power/control=auto`, **runtime-suspended** (measured **98.9 % suspended** over >8.5 h uptime across all trials: 30,386 s suspended vs 337 s active) |
| Panel | 3840×2400 @ 60 Hz OLED, Hyprland scale 2, no VRR, PSR enabled (`psr_residency` increments on static frames). `panel_power_savings` (ABM) is not exposed for this OLED. |
| Wi-Fi | MT7922 (`mt7921e`). Gateway ping (1 s and 0.2 s intervals): min 1.4 ms, avg 5.6 ms, max 16.5 ms. |
| Other power settings | PCIe ASPM `default`, USB autosuspend 2 s, `snd_hda_intel.power_save=10`, sleep `s2idle`. |
| Power managers | Only `power-profiles-daemon` 0.30 (no TLP, `auto-cpufreq`, `tuned`, or `system76-power`). |
| Always-on load (before) | `openamp-engine` held PipeWire at **64 frames / 48 kHz (1.33 ms, ~750 cycles/s)** with no audio playing (~15 % of a core). Removed from `hosts/Z16/default.nix`. |
| Hardware acceleration | Verified via `chrome://gpu` on Chromium 158 (Wayland, `renderD129`, Mesa `radeonsi_drv_video.so`): **Canvas, Compositing, Video Decode, and WebGL are all Hardware accelerated** out of the box (Video Encode is software-only, normal on Linux AMD). No extra Chromium flags needed. |

## Target (derived)

- `65.08 Wh / 8 h` = **8.14 W** average system draw from a 100 % charge.
- Daily 95 % stop threshold (`61.83 Wh / 8 h`): **7.73 W**.
- 90 % start threshold (`58.57 Wh / 8 h`): **7.32 W**.
- Leaving a 2 % floor from 95 % (`60.52 Wh / 8 h`): **7.57 W**.

## Live measurements (2026-12-19, ThinkPad `force-discharge`)

All battery runs used `sudo power-policy discharge on` (ThinkPad EC
`charge_behaviour=force-discharge`), fixed brightness (`40 %`, raw `160000` /
actual `115224` of `400000`), `hypridle` stopped during measurement, and
policy verification before every run.

### Measurement caveats discovered live

1. **DPMS toggle bug during the 8-minute matrix:** An earlier `abtest.sh` exit
   trap ran `hyprctl dispatch 'hl.dsp.dpms("on")'`, which on Hyprland 0.57.2
   **toggles** `dpmsStatus` (`true → false`) rather than setting it idempotently.
   The 2-round 8-minute matrix therefore ran with `dpmsStatus=false` (panel off).
   Chromium still paced at 60 Hz and executed the full JS/layout burst workload,
   so the **latency ratios and policy deltas are valid**, while absolute watts
   exclude the panel. A separate DPMS-verified-ON (`dpmsStatus=true`, 40 %
   brightness) breakdown and 90-second `BURST=1` + RAPL/APU probe was run
   afterwards to capture panel-on power and verify every latency ratio with the
   panel lit.
2. **Spotify paused mid-round on 2 of 16 runs:** `B0-active` (round 1) and
   `P2-active` (round 1) plus their following `light` runs saw Spotify transition
   to `Paused`, lowering draw by ~2–3 W. Analysis below notes both the full
   `power-bench compare` output and the Spotify-playing subset.
3. **ThinkPad Z16 fuel-gauge `energy_now` vs `power_now`:**
   - Under steady `force-discharge` above 35 % SoC, `mean_w_energy`
     (`Δenergy_now / Δt`) ran systematically **1.20–1.30× higher** than
     `mean_w_power_now` (e.g. `14.3 W` vs `11.1 W`), and below ~31 % SoC the
     fuel gauge recalibrated sharply (`20 % → 7 %` in 8 min, reporting 64.6 W
     on an idle terminal).
   - Immediately after stopping a ~32 W charge (`discharge on`), `power_now`
     decays downward over ~45–60 s.
   - To avoid EC/gauge bias when comparing policies, the DPMS-ON probe recorded
     instantaneous silicon **RAPL `package-0`** and **APU `hwmon`
     `power1_average` (PPT)** alongside settled `power_now`.

### 1. Interleaved 8-minute matrix (`DUTY=10:20`, `BURST=1`, 60 Hz, Spotify on ws 9)

Latency proxy (`ui-bench` p95 vs 3× `AC` reference runs: `key=16.6 ms`,
`wheel=33.0 ms`, `burst_work=72.8 ms`, `cold_burst=74.8 ms`, `warm_burst=75.1 ms`,
`drop=2.32 %`):

| Candidate | Platform / Boost / EPP | Valid runs | `mean_w_energy` median (spread) | `mean_w_power_now` (Spotify playing) | `burst_work` p95 | `cold_burst` p95 (× AC) | `warm_burst` p95 (× AC) | Drop % | Latency gate (`≤ 1.10×`) |
| --- | --- | ---: | --- | --- | ---: | ---: | ---: | ---: | --- |
| **AC** | `performance` / 1 / `performance` | 3 (ref) | n/a (charging) | n/a | 72.8 ms | 74.8 ms (1.00×) | 75.1 ms (1.00×) | 2.32 % | reference |
| **B0** | `balanced` / 1 / `balance_performance` | 2 (+1*) | 13.74 W (12.93–14.55) | 11.69 W | 76.2 ms | 78.3 ms (**1.047×**) | 78.0 ms (**1.039×**) | 2.45 % | **PASS** |
| **B1** | `balanced` / 1 / `balance_power` | 3 | 14.33 W (13.81–14.55) | 11.05–11.09 W | 86.5 ms | 88.5 ms (**1.183×**) | 87.8 ms (**1.169×**) | 2.96 % | **FAIL (sluggish)** |
| **P2** | `low-power` / 1 / `balance_power` | 3 | 13.88 W (10.63–14.03) | 10.92–10.93 W | 87.9 ms | 92.1 ms (**1.231×**) | 89.0 ms (**1.185×**) | 2.90 % | **FAIL (sluggish)** |
| **P3** | `low-power` / **0** / `power` | 2 | 11.21 W (11.06–11.36) | 8.54–9.39 W | 221.8 ms | 224.2 ms (**2.997×**) | 225.2 ms (**2.999×**) | 10.22 % | **FAIL (3× sluggish)** |

\*One additional `B0` run in `round2-duty` dropped below 31 % SoC (fuel-gauge
jump invalid for energy); its latency matched (`cold=76.6 ms`, `warm=76.4 ms`,
`drop=2.49 %`).

Continuous active `ui-bench` (earlier `round1-continuous`, no duty idle gap,
Spotify playing) confirmed the same ~0.7 W B1-vs-B0 delta: `B0` `15.66 W` eW /
`12.05 W` pW vs `B1` `14.84 W` eW / `11.31 W` pW (−0.74 W pW / −0.82 W eW).

Light workload (`1 Hz` ping to remote T3 host `100.80.91.44` over Tailscale,
Spotify playing):

- `B0`: `14.31 W` eW / `11.44 W` pW (`ping` p50 `28.3 ms`, p95 `145 ms`)
- `B1`: `12.30–13.63 W` eW / `9.87–10.69 W` pW (`ping` p50 `27.6 ms`, p95 `128–150 ms`)
- `P2`: `11.76–12.73 W` eW / `9.09–9.92 W` pW (`ping` p50 `27.8 ms`, p95 `143–151 ms`)
- `P3`: `9.74–10.03 W` eW / `7.96–8.06 W` pW (`ping` p50 `28.5 ms`, p95 `130–143 ms`)
- `AC`: `ping` p50 `28.8 ms`, p95 `140 ms` — confirming the ~130–150 ms p95 is
  Tailscale/WAN jitter, **not** Wi-Fi or CPU power management (local gateway
  ping stayed at avg `5.6 ms`, max `16.5 ms`).

### 2. DPMS-ON (`40 %` brightness, no Spotify) RAPL/APU & EPP sweep probe

90-second `ui-bench` (`DUTY=10:20`, `BURST=1`, 60 Hz) with `dpmsStatus=true`
verified on every run, `dGPU=suspended`, Spotify stopped:

| Candidate | Platform / Boost / EPP | Fan RPM | APU PPT | RAPL `package-0` | `burst_work` p95 | `cold_burst` p95 (× AC) | `warm_burst` p95 (× AC) | Drop % | Verdict |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| **AC** | `performance` / 1 / `performance` (0) | 3003 | 7.94 W | 8.09 W | 73.6 ms | 73.0 ms (1.00×) | 75.9 ms (1.00×) | 2.33 % | reference |
| **B0** | `balanced` / 1 / `balance_performance` (128) | 2982 | **6.84 W** | **6.97 W** | 75.8 ms | 75.8 ms (**1.04×**) | 78.7 ms (**1.04×**) | 2.28 % | **Adopted (PASS)** |
| **L1** | `low-power` / 1 / `balance_performance` (128) | **0** | 6.75 W | 6.95 W | 76.8 ms | 72.1 ms (**0.99×**) | 78.8 ms (**1.04×**) | 2.50 % | Passes latency, stops fan (~0.8 W), but fights PPD |
| **EPP 160** | `balanced` / 1 / `160` (custom) | 2997 | 6.33 W | 6.59 W | 78.2 ms | 77.4 ms (**1.06×**) | 80.6 ms (**1.06×**) | 2.45 % | Passes latency (−0.38 W vs B0), but PPD cannot set custom EPP |
| **B1** | `balanced` / 1 / `balance_power` (192) | 2984 | 6.00 W | 6.19 W | 84.2 ms | 83.5 ms (**1.14×**) | 86.2 ms (**1.14×**) | 2.94 % | **Rejected default** (opt-in via `batteryAwareBalanced`) |
| **P2** | `low-power` / 1 / `balance_power` (192) | **0** | 5.97 W | 6.19 W | 84.1 ms | 85.9 ms (**1.18×**) | 86.1 ms (**1.13×**) | 2.78 % | **Rejected** (sluggish + fights PPD) |

Unlike Intel Meteor Lake (which hits a ~2.7× cliff past EPP 130 on the X1C), the
Ryzen 9 PRO 7940HS `amd-pstate-epp` scales smoothly with EPP — but EPP 192
(`balance_power`) still crosses the `≤ 1.10×` burst responsiveness gate
(`1.14–1.18× AC`) while saving only **0.62–0.78 W** (~20–25 min runtime).

### 3. Idle floor, OLED content, DPMS, and background load breakdown (measured)

Settled `B0` (`balanced` / `balance_performance`), `dGPU=suspended`, `40 %`
brightness (`bl=115224` actual), `dpmsStatus` verified:

| Condition | `power_now` | APU PPT | RAPL `package-0` | Notes |
| --- | ---: | ---: | ---: | --- |
| Idle, DPMS OFF, no Spotify | **8.90 W** | 5.37 W | 5.73 W | `balanced` fan at ~2980 RPM (~0.8 W); stops at 0 RPM under `low-power` (~8.1 W floor) |
| Idle, DPMS ON 40 %, dark `Alacritty` (ws 2), no Spotify | **9.37 W** | 5.60 W | 5.96 W | Dark terminal on 4K OLED adds only **+0.47 W** over DPMS off |
| Idle, DPMS ON 40 %, desktop wallpaper (ws 9), no Spotify | **9.79 W** | 5.65 W | 5.90 W | Wallpaper adds **+0.89 W** over DPMS off |
| Active `ui-bench` dark page (`DUTY=10:20`, `BURST=1`, 40 %, no Spotify) | **10.10 W** | 6.84 W | 6.97 W | **~6.4 h** derived from 65.08 Wh full (`~6.1 h` from 95 %) |
| Idle + Spotify running hidden on ws 9 (`--ozone-platform=x11`) | +~2.4 W APU | **8.06 W** | **8.08 W** | `.spotify-wrapped` renderer burned **~19 % CPU** continuously under XWayland even when hidden |
| Visible Spotify on ws 1 vs DPMS OFF (`abtest.out`) | 18.8–19.2 W vs 10.0 W | — | — | Visible XWayland Spotify breaks PSR (`psr_residency 0 -> 0`) and lights OLED pixels (**~+9 W**) |

Other measured idle findings:
- **CPU C-states:** 93 % in deepest C3 across all 16 threads.
- **PCI runtime-PM `auto` (22 devices) and disabling NMI watchdog:** tested via
  A/B/A; neither lowered idle draw, and putting the MT7922 Wi-Fi card
  (`0000:04:00.0`) in runtime-PM `auto` dropped the SSH connection. Both were
  dropped.
- **Idle background wakeups (no Spotify):** `NetworkManager` (~1.0 % CPU),
  `dbus-broker` (~0.5 %), `voxtype` (~0.4 %), and `quickshell` (~0.2 %) wake
  the APU repeatedly (bumping `fclk` 400 ↔ 1600 MHz), holding idle APU PPT at
  ~5.4–5.6 W (minimum quiet samples ~4.1 W).

## Policy decisions (`modules/hardware/z16-power.nix`)

| Change | Status | Rationale |
| --- | --- | --- |
| Stock PPD `balanced` on battery (`B0`: `balance_performance`, boost on) | **Adopted (default)** | Only PPD-native battery policy that passes `≤ 1.10×` burst responsiveness (`1.04–1.05× AC`, 2.3–2.5 % drops). Zero extra managers. |
| `hardware.z16Power.batteryAwareBalanced` (UPower → `B1` `balance_power` + `PowerOff` at 2 %) | **Off by default (opt-in)** | Fails the `≤ 1.10×` burst gate (`1.14–1.18× AC`) for only 0.62–0.78 W saved (~20–25 min). Enable if you prefer that trade-off. |
| `hypridle.conf` DPMS + battery-only suspend (`hl.dsp.dpms({action="off"\|"on"})`, 330 s DPMS off, 1200 s battery-only `s2idle`) | **Adopted** | Verified idempotent on Hyprland 0.57.2 (`false→false`, `true→true`); turns OLED off 30 s after lock and suspends on battery after 20 min while leaving AC/docked sessions awake. |
| `hardware.z16Power.quietFan` (`thinkfan`, 0 RPM < 50 °C, EC `auto` > 80 °C) | **Adopted (default)** | Stops the `balanced` firmware's ~2980 RPM spin at 35–40 °C (~0.8 W saved at idle/light load, zero CPU latency cost). Monitors only `k10temp` + `thinkpad` CPU/board hwmon sensors so the RX 6550M stays suspended. Active after reboot (`thinkpad_acpi fan_control=1`). |
| Quickshell event-driven bar watchers + closed-panel gating, event-driven `display-lid` (`home/quickshell/`, `scripts/display-control.sh`) | **Adopted (all desktops)** | Replaced 2–5 s background `nmcli`/`powerprofilesctl`/`display-control` polling loops with `nmcli monitor`, `dbus-monitor`, `udevadm monitor`, and `socat` Hyprland IPC events; gated `KeyboardMenu` `Command` timers on `opened` and `panelLoader` on `dropdown.visible`. |
| RX 6550M (`1002:743f`) udev `power/control=auto` pin | **Adopted** | Confirms dGPU stays runtime-suspended (98.9 % measured). |
| OpenAmp removed from `hosts/Z16/default.nix` | **Adopted** | Eliminated 64-frame / 48 kHz PipeWire spin (~15 % CPU). Restore `./openamp.nix` in `hosts/Z16/default.nix` to re-enable. |
| `P2` / `P3` / `L1` / custom EPP 160 | **Rejected** | `P2` and `P3` fail responsiveness (`1.23×` and `3.00×`). `L1` and `EPP 160` cannot be expressed by PPD 0.30 alone without a second writer that fights PPD. |
| Chromium VA-API flags | **Unchanged** | Hardware video decode is already active out of the box (`chrome://gpu`). |

AC behaviour is unchanged: `modules/hardware/power.nix` selects `performance`
when any external power supply is online.

## Honest 8-hour feasibility assessment

- **Derived 8-hour target:** **8.14 W** from 100 % (`7.73 W` from 95 %).
- **Measured clean floor (`B0`, 40 % brightness, dark theme, no Spotify):**
  - Idle dark terminal: **9.37 W** → **6.9 h** (100 %) / **6.6 h** (95 %)
  - Active dark `ui-bench` (`DUTY=10:20`, `BURST=1`): **10.10 W** → **6.4 h** (100 %) / **6.1 h** (95 %)
- **Verdict:** On a **Ryzen 9 PRO 7940HS (HS-class APU) + 64 GB RAM + 4K OLED
  + 65.08 Wh battery**, **8 continuous active hours is not achievable through
  CPU power policy alone** without breaking responsiveness (even boost-off
  `power-saver` at 3.0× burst latency drew `9.7–11.4 W` with Spotify running).
- **Practical levers that make the biggest real-world difference:**
  1. **Close/avoid XWayland Spotify when on battery** (~2.4 W saved even when
     hidden, up to ~9 W when visible); use a native Wayland / lightweight
     client or web player tab instead.
  2. **Dark themes + lower OLED brightness:** dark UI at 40 % adds only ~0.47 W
     over DPMS off, whereas light/bright windows on a 4K OLED add several watts.
  3. **Idempotent `hypridle` DPMS (now fixed):** ensures idle breaks actually
     turn off the panel.
  4. **Optional `hardware.z16Power.batteryAwareBalanced = true`:** trades
     `1.14–1.18×` burst latency (~+10–14 ms) for ~0.6–0.8 W (~+20–25 min) plus
     UPower clean `PowerOff` at 2 %.

## Reproduction

Uses the shared harness ([docs/power-bench.md](power-bench.md)):

```bash
# On Z16, after `nhr`, with screen unlocked and DPMS on:
hyprctl dispatch 'hl.dsp.dpms({action="on"})'
brightnessctl set 40%
pkill hypridle   # restart afterwards with: hyprctl dispatch 'hl.dsp.exec("hypridle")'

# Example candidate run under force-discharge (keep battery >= 35 % SoC, wait 60 s after discharge on):
sudo power-policy discharge on
sleep 60
powerprofilesctl set balanced
DUTY=10:20 BURST=1 power-bench trial --label B0-active --seconds 480 \
  --out B0-active-$(date +%s).json -- ui-bench 480 60

# Compare against AC performance reference runs:
power-bench compare B0-active-*.json B1-active-*.json P2-active-*.json P3-active-*.json \
  --ac AC-active-*.json --reference B0-active --target-w 8.14

# Restore:
sudo power-policy restore
sudo power-policy discharge off
powerprofilesctl set performance
```

## Rollback

- **Disable `thinkfan` quiet fan curve:** set
  `hardware.z16Power.quietFan = false;` in
  [`modules/hardware/profiles/z16.nix`](../modules/hardware/profiles/z16.nix),
  commit, and run `nhr` (returns immediately to EC firmware `level auto`).
- **Whole Z16 policy:** set `hardware.z16Power.enable = false;` in
  [`modules/hardware/profiles/z16.nix`](../modules/hardware/profiles/z16.nix),
  commit, and run `nhr`.
- **Re-enable UPower / `balance_power` (`B1`):** set
  `hardware.z16Power.batteryAwareBalanced = true;` in
  [`modules/hardware/profiles/z16.nix`](../modules/hardware/profiles/z16.nix),
  commit, and run `nhr`.
- **Immediate, no rebuild:** on the Z16, run
  `sudo /nix/var/nix/profiles/system-<N>-link/bin/switch-to-configuration switch`
  for the previous generation, or choose it at boot.
- **Runtime only:** `sudo power-policy restore && sudo power-policy discharge off`
  and `powerprofilesctl set balanced` (or `performance`). Nothing in
  `power-policy` persists across reboot.

## Remaining live tests (after `nhr`)

- [ ] Merge to `origin/main` and run `nhr` on the Z16 when convenient to pick
      up the idempotent `hl.dsp.dpms({action="off"|"on"})` `hypridle.conf` fix
      and the `batteryAwareBalanced = false` default.
- [ ] Perform one real unplug (without `force-discharge`) to confirm
      `autoSwitchOnPowerSource` switches PPD to `balanced` with EPP
      `balance_performance` on battery and back to `performance` on AC, and
      that settings survive suspend/resume.
- [ ] After `nhr` + one reboot (so `thinkpad_acpi` loads with `fan_control=1`),
      confirm `systemctl is-active thinkfan` is active, fan sits at `0 RPM`
      below 50 °C, and RX 6550M (`card1`) stays `suspended`.
- [ ] Confirm `hypridle` turns the OLED off cleanly at 330 s, turns it back on
      on wake without toggling off an already-on display, and suspends at 20 min
      only when unplugged.
- [ ] Check idle `APU` / `power_now` after `nhr` to measure the real-world watt
      reduction from stopping Quickshell / `display-lid` polling + `thinkfan`.
- [ ] Optional: run a 1-hour uncontrolled real-use trial on battery
      (`power-bench trial --label B0-real --seconds 3600`) with your normal
      apps (without XWayland Spotify spinning) to verify real-world runtime.
