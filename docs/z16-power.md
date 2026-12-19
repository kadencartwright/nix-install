# Z16 Gen 2: battery life and responsiveness

Goal: 8 active hours on battery (browser, Electron apps, remote T3, terminal,
Spotify) with no loss of snappiness. Policy module:
[`modules/hardware/z16-power.nix`](../modules/hardware/z16-power.nix), enabled
only by `modules/hardware/profiles/z16.nix`. No other host imports it.

Every number below is labelled:

- **Measured**: read from the Z16 itself.
- **Derived**: arithmetic on measured values.
- **Estimate**: not measured.

## Hardware and baseline (measured 2026-12-19, read-only over SSH)

The machine was on AC and mid-`nh os switch`, so load figures are **not** an
idle baseline.

| Item | Value |
| --- | --- |
| Model / BIOS | ThinkPad Z16 Gen 2, 21JX0027US, N41ET63W (1.40) |
| CPU / RAM | Ryzen 9 PRO 7940HS (16 threads), 64 GB |
| Kernel / generation | 6.18.66, NixOS 26.05.20261201 (older than this branch's lock, 20261209) |
| Battery | SMP 5B10W51887, 275 cycles, **65.08 Wh full** / 72.01 Wh design (**90.4 % health**) |
| Charge thresholds | start 90 %, stop 95 % (battery-care) |
| Charger reading | UCSI reports 5 V × 3 A even while the battery charges at 31.9 W, so it shows the advertised baseline, not the negotiated power. Don't use it to judge the adapter. |
| CPU driver | `amd-pstate-epp`, status `active`, prefcore enabled, boost 1 |
| Policy on AC | PPD `performance` → governor performance, EPP performance, platform_profile performance |
| Platform profiles | `thinkpad-acpi-profile`: low-power / balanced / performance |
| iGPU | Radeon 780M, 1002:15bf, card2 / renderD129, drives the eDP |
| dGPU | RX 6550M, 1002:743f, card1 / renderD128, `power/control=auto`, **runtime-suspended** (≈200 s suspended vs 30 s active since boot) |
| Panel | 3840×2400 at 60 Hz OLED, Hyprland scale 2, no VRR. Backlight 240000/400000. `panel_power_savings` (ABM) is not exposed for this OLED. |
| Wi-Fi | MT7922 (`mt7921e`). NetworkManager `wifi.powersave` is unset (driver default). |
| Other power settings | ASPM `default`. USB autosuspend 2 s. `snd_hda_intel.power_save=10`. Sleep is s2idle. |
| Power managers | Only power-profiles-daemon 0.30 runs (no TLP, auto-cpufreq, tuned or thermald). **UPower was not enabled.** |
| Always-on load | `openamp-engine` user service held the PipeWire graph at **64 frames / 48 kHz (1.33 ms, about 750 cycles/s)** with no audio playing: about 15 % of a core and 1130 graph errors in a few seconds. It came from the 2026-12-01 generation. Current `main` (desktopMode) no longer starts it, and this branch removes OpenAmp from the Z16 entirely. |
| Browser | Chromium 158, Wayland ozone, GPU process on renderD129 (iGPU). Only `--force-dark-mode` is set. |

Wakeup proxies (10 s sample while the nix build ran; **not** idle):
189 k context switches/s, mt7921e at 31 k IRQ/s (download traffic), local
timer at 12.8 k/s. Repeat on an idle desktop on battery before using these.

## Target (derived)

- 65.08 Wh / 8 h = **8.14 W** average system draw, from a 100 % charge.
- In daily use the charge stops at 95 %: 61.83 Wh / 8 h = **7.73 W**.
- Starting from the 90 % restart threshold: 58.57 Wh / 8 h = **7.32 W**.
- UPower now shuts down at 2 %, which leaves about 1.3 Wh unused. Budget
  **≈7.5 W** as the real pass line for a normal 95 % day.

## Policy decisions

| Candidate on battery | Platform | EPP | Boost | Verdict |
| --- | --- | --- | --- | --- |
| B0: PPD balanced, no UPower (old) | balanced | balance_performance | on | Old behaviour. PPD can't see the battery, so it never picks balance_power. |
| **B1: PPD balanced + UPower (new default)** | balanced | balance_power | on | **Adopted.** Keeps burst boost, adds no manager, and comes from PPD's own on-battery logic. |
| P2: hybrid | low-power | balance_power | on | Candidate only. PPD can't express it, so it would need a second writer that PPD fights. Adopt only if the benchmark shows a large energy win with p95 within the limit. |
| P3: PPD power-saver | low-power | power | **off** | Rejected for automatic use. PPD 0.30 sets `cpb=0` and min freq to `cpuinfo_min` on amd-pstate (`ppd-driver-amd-pstate.c`), which removes burst boost. Still selectable by hand. |

Source check: PPD 0.30 `profile_to_epp_pref(BALANCED, battery)` returns
`balance_power` only when `on_battery`, which comes from UPower.

AC behaviour is unchanged: `power.nix` still forces `performance` on AC.

Other items:

- **dGPU**: already suspends. The module adds a udev rule pinning
  `power/control=auto` for 1002:743f. The benchmark must never read `pp_*`
  or `gpu_busy_percent` on card1 while it's suspended, because that wakes it.
- **Hardware acceleration**: Chromium already composites and rasterises on
  the iGPU. VA-API video decode is not confirmed. Live test: check
  `chrome://gpu` "Video Decode" and play a 1080p video while sampling power.
  Change flags only if decode is software and the change saves power.
- **OpenAmp**: disabled on Z16 for now. Re-enable by restoring `./openamp.nix`
  in `hosts/Z16/default.nix`. Its flake input stays.
- **Wi-Fi power save, ASPM `powersupersave`, Hyprland blur**: untested
  candidates. Leave them unchanged until the harness shows an energy delta
  without worse ping or frame-time p95.
- **UPower critical action**: `PowerOff`. The default, `HybridSleep`, cannot
  work because the Z16 has no swap.

## Benchmark procedure

Uses the shared harness: [docs/power-bench.md](power-bench.md)
(`power-bench sample|trial|compare`, `ui-bench`, `sudo power-policy`). The Z16
profile enables `hardware.powerBench.enable` and `policyHelper.enable`. Follow
that protocol, with these Z16 specifics.

Presets. Apply them after unplugging, while PPD is on `balanced`. On AC the
governor is `performance`, which rejects EPP writes.

| Label | Command | Notes |
| --- | --- | --- |
| `B0` (old) | `sudo power-policy apply --epp balance_performance` | What battery sessions got without UPower |
| `B1` (new default) | none: `powerprofilesctl set balanced`, then check `power-bench sample` shows EPP `balance_power` | Reference label |
| `P2` (hybrid) | `sudo power-policy apply --platform low-power --turbo on --epp balance_power` | Writing low-power makes PPD switch to power-saver (boost 0, min freq `cpuinfo_min`, EPP power). The helper then turns boost back on and writes EPP, but min freq stays at `cpuinfo_min`. |
| `P3` (power-saver) | `powerprofilesctl set power-saver` | Boost off. Expected to fail the p95 limit. |
| `AC` | plugged in, `performance` | Latency reference only |

Between labels, run `sudo power-policy restore`, then
`powerprofilesctl set balanced`.

```bash
# Z16 panel: 60 Hz. Brightness: 40 % (record `brightnessctl get`).
power-bench trial --label B1 --seconds 900 --out B1-$(date +%s).json -- ui-bench 900 60
power-bench compare B0-*.json B1-*.json P2-*.json P3-*.json --ac AC-*.json \
  --reference B1 --target-w 7.5
```

`--target-w 7.5` is the threshold-adjusted line from the Target section. Use
the full-charge `energy_full/8` (8.14 W) when starting from 100 % with
`battery-charge full`.

Also check for each run:

- `power-bench sample | jq '.gpus'`: the 1002:743f entry must stay
  `suspended`.
- ping p95 to the T3 host (`ping -i 1 -c 300 <host>`): this is the Wi-Fi
  wake-latency proxy for remote T3.
- Spotify and Slack open, but not driven by the harness: these are
  uncontrolled background load, the same in every run.

## Rollback

- **Whole policy**: set `hardware.z16Power.enable = false;` (or remove the
  line) in `modules/hardware/profiles/z16.nix`, then `nhr`.
- **Immediate, no rebuild**: on the Z16, run
  `sudo /nix/var/nix/profiles/system-<N>-link/bin/switch-to-configuration switch`
  for the previous generation, or choose it at boot.
- **Runtime only**: `powerprofilesctl set balanced` (or `performance`).
  Nothing in this module persists outside the NixOS generation.

## Remaining live tests (not yet run)

- [ ] A real discharge on an idle desktop and on the mixed workload, B1 vs B0.
      **No discharge has been measured yet** (the battery was at 1 % and
      charging).
- [ ] After `nhr`, confirm `systemctl is-active upower` is active and
      `energy_performance_preference` reads `balance_power` on battery and
      `performance` on AC.
- [ ] dGPU stays `suspended` through the browser, Spotify and Slack.
- [ ] P2 and P3 comparison with `ui-bench` p95.
- [ ] Chromium VA-API decode status, and its energy for 1080p playback.
- [ ] UPower `PowerOff` at 2 % (watch it once at low charge, or trust the
      config).
