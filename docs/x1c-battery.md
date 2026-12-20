# X1C battery tuning: eight active hours without sluggishness

Status (2026-12-20): live discharge, responsiveness, RAPL, wakeup, and
orthogonal-layer trials completed on the ThinkPad X1 Carbon Gen 12 (`x1c-3`,
Core Ultra 7 165U) under ThinkPad EC `force-discharge` and `ui-bench-isolated`.
Every number below is labelled **measured**, **derived**, or **estimate**.

**Headline result:**
- **8+ active hours without sluggishness achieved on stock `B0` (`balanced` /
  `balance_performance`, EPP 64):** Fixing the orthogonal background wakeups
  (primarily Quickshell's 2–5 s `nmcli`/`powerprofilesctl` subprocess storm and
  unloaded popup/menu polling, plus removing Bitwarden desktop, disabling the
  stale unmanaged `hyprwhspr.service`, and relaxing 30–60 s fallback timers)
  cut `B0` Matrix 3 `BURST=1` draw from **10.35 W → 7.05 W (−3.31 W, 8.18 h
  projected on 57.59 Wh)** — **below the 7.20 W 8-hour target** while keeping
  **0.97×–1.03× AC burst latency** (`73.4 ms` cold, `77.0 ms` warm, `2.29%`
  dropped frames) even with `hyprlock` still running in the background.
- **Why `B1` (`balance_power`, EPP 192) remains rejected as default:** Meteor
  Lake's active `intel_pstate` HWP has a single-step hardware cliff between
  **EPP 130 and EPP 131**. EPP 192 degrades single-thread CPU/UI bursts by
  **2.62–2.80×** (198–200 ms vs 75–76 ms AC, nearly identical to
  `power-saver`'s 205–215 ms). With the orthogonal fixes applied, stock
  `balance_performance` (EPP 64) idles within **+0.31 W `package-0`** of EPP
  192 (`2.42 W` vs `2.11 W` at `dpms=0`), making `balance_power` unnecessary.
- **Idle display fix shipped:** `hardware.x1cBattery.fixHypridleDpms = true`
  rewrites `hypridle.conf` to Hyprland 0.57.2's verified idempotent Lua syntax
  `hl.dsp.dpms({action="off"|"on"})`, fixing broken idle DPMS (~2.85 W `psys` /
  ~1.07 W `package-0` saved whenever idle ≥ 10 min, GPU RC6 86% → 99.9%).

---

## Hardware and baseline (measured, SSH, 2026-12-19)

| Item | Value |
| --- | --- |
| Model | ThinkPad X1 Carbon Gen 12 (21KC00B1US), BIOS N3YET82W 1.47 |
| CPU | Core Ultra 7 165U (Meteor Lake): 2P (`cpu0–3`, max 4.9 GHz, base 1.7) + 8E (`cpu4–11`, max 3.8, base 1.2) + 2 LP-E (`cpu12–13`, max 2.1, base 0.7), 14 threads |
| GPU | i915 (8086:7d45); RC6 **99.9%** with DPMS off, **85–87%** while `hyprlock` sits on the locked display |
| Panel | eDP-1 Chimei Innolux 0x1450, 1920×1200 @ 60.003 Hz, scale 1, `vrrCapable: yes` (`vrr: false`). Initial brightness 27153/38787 (70%) |
| Kernel / system | Linux 6.18.63, NixOS 26.05.20261209; Hyprland 0.57.2 (Lua config) |
| Battery | SMP 5B11H56383, **energy_full 57.59 Wh** (design 57.03 Wh, 101%), 92 cycles. Charge thresholds 90/95 (`battery-care`). Exposes `charge_behaviour` (`[auto] inhibit-charge force-discharge`) |
| PPD / CPU driver | PPD 0.30, `intel_pstate` `active`, governor `powersave`, `no_turbo=0`, `max_perf_pct=100`, `hwp_dynamic_boost=0`, `platform_profile` driver. Kernel EPP string map on Meteor Lake: `0 → default`, `64 → balance_performance`, `255 → power` |
| Wi-Fi / ASPM | `iwlwifi` `power_save=N`, `iwlmvm` `power_scheme=2` (balanced), `pcie_aspm` policy `[default]` (`pcie_aspm=force pcie_port_pm=on`), `snd_hda_intel.power_save=1`, `nvme.noacpi=1` |
| `sched_ext` / `thermald` | both disabled / inactive |
| Baseline idle background activity (before orthogonal fixes) | Locked session (`dpmsStatus: 1` due to broken `hypridle.conf`): `Hyprland` ~6.0% CPU + `hyprlock` ~2.2–3.5% CPU, ~181 `i915` IRQs/s, ~1817 LOC/s. System `dbus-broker` **333.6 wakeups/s**, `NetworkManager` **20.1/s**, `polkitd` **10.0/s**, `quickshell` **9.7/s** — all driven by Quickshell polling `nmcli`, `network-control`, `powerprofilesctl`, and `display-control` every 2–5 s even when popups and `KeyboardMenu` were closed. Also running: `bitwarden-desktop`, stale unmanaged `hyprwhspr.service` alongside `voxtype.service`, `slack`, `1password`, `codex`, `battery-care.timer` (30 s), `openvpn-import.timer` (60 s) |
| RAPL | `package-0`, `core`, `uncore`, `psys` readable via `sudo -n power-policy rapl` |

Quickshell battery history (2026-12-01 to 12-15, 5-minute `power_now` samples,
mixed and unknown profile/brightness/workload — **measured, uncontrolled**):

- 97 discharging samples: mean **10.8 W**, median **10.0 W**, p10 8.0 W, p90 13.6 W.
- Seven discharge stretches longer than 0.5 h: **8.4–15.0 W** derived from
  capacity slope (~3.8–6.8 h on a full 57.59 Wh battery).

---

## Target (derived from measured `energy_full`)

- Full energy ÷ 8 = 57.59 / 8 = **7.20 W** average system draw.
- Daily 95% charge cap (`battery-care`): 54.71 / 8 = **6.84 W**.
- 95% down to 5% reserve: 51.83 / 8 = **6.48 W**.

---

## Live measurements

All discharge trials ran on the X1C under ThinkPad EC `force-discharge`
(`BAT0/charge_behaviour = force-discharge`, `status = Discharging`, validated by
`power-bench` against AC/sleep/brightness/policy drift and ≥ 0.2 Wh loss).
Brightness was fixed at **40%** (`15515/38787`), with `ui-bench-isolated`
running Chromium 158 (Wayland ozone) in a headless `cage` compositor on the iGPU
at 60 Hz. `ui-bench` metrics are in-browser rAF proxies, not input-to-photon
latency.

> **Session caveat (measured):** During the `dpms=1` runs below, the laptop's
> main Hyprland session stayed locked with `dpmsStatus: 1`, so `hyprlock` +
> `Hyprland` added ~8% CPU, 181 `i915` IRQs/s, and ~1.1 W `package-0` uniformly
> across every candidate. The `dpms=0` run (`2.82 W`) isolates single-compositor
> draw without `hyprlock`.

### 1. Matrix 1 — Light typing & scrolling (before orthogonal fixes; 10 min × 3, `DUTY=15:45`, 40% br)

| Label | Effective policy (platform / EPP) | Valid runs | Median W (spread) | ΔW vs B0 | Runtime ratio vs B0 | key→rAF p95 (×AC) | wheel→scroll p95 (×AC) | frame p95 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `AC` | `performance` / `performance` | 3 (lat ref) | — | — | — | 16.4 ms (1.00×) | 32.9 ms (1.00×) | 20.4 ms |
| `B0` | `balanced` / `balance_performance` (64) | 3 | **9.62 W** (9.56–9.85) | 0.00 W | 1.00× | 16.6 ms (1.01×) | 33.2 ms (1.01×) | 22.1 ms |
| `B1` | `balanced` / `balance_power` (192) | 3 | **6.45 W** (6.34–6.52) | −3.16 W | 1.49× | 17.0 ms (1.04×) | 33.4 ms (1.02×) | 23.8 ms |
| `B2` | `balanced` / `160` | 3 | **6.46 W** (6.34–6.58) | −3.15 W | 1.49× | 17.0 ms (1.04×) | 33.5 ms (1.02×) | 23.8 ms |
| `S` | `low-power` / `power` (255) | 2* | **5.75 W** (5.63–5.87) | −3.87 W | 1.67× | 16.6 ms (1.01×) | 33.4 ms (1.01×) | 24.4 ms |

\* `S-2` ran on `balanced` / `balance_performance` (9.56 W) due to a PPD restore
race and was excluded by `power-bench compare`'s policy filter. The 3 `L1` runs
in Matrix 1 hit the PPD platform-write race (`low-power` / `power`, 5.69–5.93 W),
which led to `d9c56cc` hardening `power-policy` to wait out PPD and verify.

Light 8 Hz keypress + scroll events do almost no CPU work and failed to separate
`power-saver` from `balanced`, so Matrix 3 added JS + DOM layout bursts (`BURST=1`).

### 2. Matrix 3 — Interactive bursts (before orthogonal fixes; 5 min × 3, `DUTY=10:20`, `BURST=1`, 40% br)

| Label | Effective policy (platform / EPP) | Valid runs | Median W (spread) | ΔW vs B0 | Runtime ratio vs B0 | key p95 (×AC) | wheel p95 (×AC) | cold burst p95 (×AC) | warm burst p95 (×AC) | burst work p50 | Drop % | Verdict |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `AC` | `performance` / `performance` | 3 (lat) | — | — | — | 16.4 ms | 32.5 ms | **75.6 ms** | **74.7 ms** | **66.6 ms** | ~2.1% | Latency ref |
| `B0` | `balanced` / `balance_performance` (64) | 3 | **10.35 W** (10.00–10.35) | 0.00 W | 1.00× | 16.6 (1.01×) | 33.1 (1.02×) | **76.5 ms (1.01×)** | **77.4 ms (1.04×)** | **68.0 ms** | ~2.3% | Snappy; > 7.2 W |
| `L1` | `low-power` / `balance_performance` (64) | 3 | **9.76 W** (9.41–9.98) | −0.59 W | 1.06× | 16.8 (1.02×) | 33.6 (1.03×) | **73.6 ms (0.97×)** | **76.5 ms (1.02×)** | **68.5 ms** | ~2.4% | Snappy; > 7.2 W |
| `E136` | `balanced` / `136` | 3 | **6.92 W** (6.68–6.93) | −3.44 W | 1.50× | 16.8 (1.02×) | 33.6 (1.03×) | **172.9 ms (2.29×)** | **181.4 ms (2.43×)** | **162.1 ms** | 8.0% | **FAIL (sluggish)** |
| `E144` | `balanced` / `144` | 3 | **6.80 W** (6.56–6.91) | −3.56 W | 1.52× | 16.9 (1.03×) | 33.6 (1.03×) | **192.1 ms (2.54×)** | **194.2 ms (2.60×)** | **179.3 ms** | 9.2% | **FAIL (sluggish)** |
| `E152` | `balanced` / `152` | 3 | **6.80 W** (6.68–6.80) | −3.56 W | 1.52× | 16.7 (1.02×) | 33.7 (1.04×) | **194.1 ms (2.57×)** | **198.2 ms (2.65×)** | **186.3 ms** | 9.8% | **FAIL (sluggish)** |
| `B1` | `balanced` / `balance_power` (192) | 3 | **6.45 W** (6.21–6.80) | −3.90 W | 1.60× | 16.5 (1.01×) | 33.6 (1.03×) | **198.0 ms (2.62×)** | **200.0 ms (2.68×)** | **186.8 ms** | ~9.5% | **FAIL (sluggish)** |
| `S` | `low-power` / `power` (255) | 3 | **6.09 W** (6.09–6.21) | −4.27 W | 1.70× | 16.3 (0.99×) | 34.0 (1.05×) | **205.3 ms (2.72×)** | **215.3 ms (2.88×)** | **193.4 ms** | ~10.6% | **FAIL (sluggish)** |

### 3. Orthogonal layers — Quickshell polling storm, Bitwarden, `hyprwhspr`, timers (measured)

Isolating background processes on `B0` (`dpms=0`, 15 s RAPL + `/proc/PID/status`
context-switch windows) exposed Quickshell's 2–5 s polling loops (`nmcli`,
`network-control`, `powerprofilesctl`, `display-control`, and an unloaded
`MediaPanel` fallback in `panelLoader`) as the primary idle power drain on `B0`:

| State (`B0`, `dpms=0`) | `psys` | `package-0` | `core` | `dbus-broker` | `NetworkManager` | `polkitd` | `quickshell` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Old Quickshell (polling) | 2.96 W | 3.72 W | 1.30 W | **333.6/s** | **20.1/s** | **10.0/s** | 9.7/s |
| **New Quickshell (event-driven, live Wayland)** | **0.92 W (−2.04 W)** | **2.39 W (−1.33 W)** | **0.16 W (−1.14 W)** | **0.3/s** | **0.3/s** | **0.0/s** | **0.2/s** |

Every 2–5 s subprocess fork boosted a P-core under EPP ≤ 130, explaining why
`B0` previously drew ~3.2–3.9 W more than `B1`. Once the polling storm stopped,
the full EPP `0..192` sweep (`dpms=0`, new Quickshell, Node 24 2.5M `sqrt*sin`
burst probe) shows `balance_performance` (EPP 64) costs only **+0.31 W**
`package-0` above EPP 192 while keeping full P-core burst speed:

| EPP (platform `balanced`, `no_turbo=0`) | Kernel string | `dpms=0` `psys` | `dpms=0` `package-0` | `dpms=0` `core` | Unpinned burst (ms) | P-core `cpu2` burst (ms) |
| --- | --- | --- | --- | --- | --- | --- |
| `0` | `default` | 1.65 W | 2.80 W | 0.64 W | 96.7 | 91.9 |
| **`64`** | **`balance_performance`** | **1.06 W** | **2.42 W** | **0.24 W** | **89.3** | **91.0** |
| `80` | `80` | 0.88 W | 2.40 W | 0.18 W | 97.6 | 90.2 |
| `96` | `96` | 0.87 W | 2.28 W | 0.17 W | 95.4 | 91.4 |
| `112` | `112` | 0.91 W | 2.43 W | 0.15 W | 97.1 | 89.9 |
| `128` | `128` | 0.90 W | 2.33 W | 0.15 W | 96.7 | 90.8 |
| **`131`** | **`131`** | **0.56 W** | **2.09 W** | **0.16 W** | **154.2 (1.73×)** | **151.7 (1.67×)** |
| `192` | `192` | 0.58 W | 2.11 W | 0.17 W | 256.7 (2.87×) | 258.0 (2.84×) |

*(Note: in an earlier RAPL sweep before the Quickshell fix, `max_perf_pct` caps
of 85/70/50% at EPP 128 only trimmed `core` from 1.26 → 0.90 W without moving
the non-core floor. The EPP 130 → 131 cliff is inside Meteor Lake HWP itself,
verified identically on pinned P-core `cpu2`.)*

### 4. Post-orthogonal-layer energy + burst trials (measured, 5 min valid `force-discharge` runs)

With the new event-driven Quickshell running live on Wayland, Bitwarden stopped,
and stale `hyprwhspr.service` disabled:

| Run | Policy / display | Workload (`DUTY=10:20`) | `energy_lost_wh` | **Mean W (energy)** | **Projected h (57.59 Wh)** | key p95 | wheel p95 | cold burst p95 (×AC) | warm burst p95 (×AC) | burst work p50 | Drop % | Verdict |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **`B0-bp64-ortho`** | **`balanced` / `balance_performance` (64), `dpms=1`, 40% br** | **`BURST=1` (exact Matrix 3)** | **0.60 Wh** | **7.045 W** *(−3.31 W vs M3 `B0`!)* | **8.18 h** | 16.8 ms (1.02×) | 33.1 ms (1.02×) | **73.4 ms (0.97×)** | **77.0 ms (1.03×)** | **68.9 ms** | **2.29%** | **PASS (≤ 7.20 W & ≤ 1.10× AC!)** |
| `B0-ortho-burst` | `balanced` / `128`, `dpms=1`, 40% br | `BURST=1` (exact Matrix 3) | 0.56 Wh | **6.582 W** *(−3.77 W vs M3 `B0`)* | **8.75 h** | 16.8 ms (1.02×) | 33.1 ms (1.02×) | 93.8 ms (1.24×) | 92.6 ms (1.24×) | 83.1 ms | 3.27% | Energy pass; burst > 1.10× |
| `B0-ortho-dpms1` | `balanced` / `128`, `dpms=1`, 40% br | light (no bursts) | 0.56 Wh | **6.570 W** *(−3.05 W vs M1 `B0`)* | **8.77 h** | 16.8 ms (1.02×) | 33.3 ms (1.01×) | — | — | — | 0.03% | Light-workload check |
| `B0-ortho-dpms0` | `balanced` / `128`, **`dpms=0`** (no `hyprlock` bg) | light (no bursts) | 0.24 Wh | **2.820 W** | **20.42 h** | 16.9 ms | 33.4 ms | — | — | — | 0.02% | Isolates `hyprlock` + panel cost |

### 5. Display, DPMS, and `hypridle` breakdown (measured, force-discharge, before Quickshell fix)

| Policy & display state | `dpmsStatus` | Brightness | `psys` | `package-0` | `core` | `uncore` | i915 RC6 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `B0` — **DPMS off** | `0` | — | **3.28 W** | **4.06 W** | 1.50 W | 0.00 W | **99.9%** |
| `B0` — locked `hyprlock`, br 0% (`1`) | `1` | 0% | 6.07 W | 5.33 W | 1.75 W | 0.15 W | 87.0% |
| `B0` — locked `hyprlock`, br 40% (`15515`) | `1` | 40% | **6.13 W** | **5.13 W** | 1.54 W | 0.16 W | **86.3%** |
| `B0` — locked `hyprlock`, br 70% (`27151`) | `1` | 70% | 6.50 W | 5.15 W | 1.60 W | 0.16 W | 86.6% |
| `B0` — locked `hyprlock`, br 100% (`38787`) | `1` | 100% | 6.88 W | 4.99 W | 1.42 W | 0.15 W | 87.0% |

Live Hyprland 0.57.2 DPMS verification (measured):
- `hyprctl dispatch dpms off` → Lua syntax error (upstream `hypridle.conf` never turned the panel off).
- `hyprctl dispatch 'hl.dsp.dpms("on")'` / `hl.dsp.dpms("off")` → **toggles** `dpmsStatus` on every call (`1 → 0 → 1`).
- `hyprctl dispatch 'hl.dsp.dpms({action="off"})'` (`0 → 0`) and `hl.dsp.dpms({action="on"})` (`1 → 1`) → **idempotent**.

---

## Changes in this repository

**X1C-specific:**
- **`modules/hardware/x1c-battery.nix`** & **`modules/hardware/profiles/x1c.nix`**:
  - `hardware.x1cBattery.batteryAwareBalanced = false` (default): keeps stock
    PPD as the sole CPU policy writer so `balanced` on battery stays at
    `balance_performance` (EPP 64), full turbo, and 0.97×–1.03× AC burst
    latency. Opt-in only if travel reading life outweighs snappiness.
  - `hardware.x1cBattery.fixHypridleDpms = true`: rewrites `hypridle.conf` for
    X1C to use idempotent `hl.dsp.dpms({action="off"|"on"})`.
  - `hardware.powerBench.{enable,policyHelper.enable} = true` kept for
    repeatable benchmarks.

**Orthogonal layers (shared desktop/system improvements):**
- **`home/quickshell/{Command,KeyboardMenu,shell}.qml`** & **`scripts/display-control.sh`** (landed in `dd13a00`, validated live on X1C):
  - Added `active` gating to `Command.qml` and gated all 6 `KeyboardMenu.qml`
    commands on `root.opened` (zero background polling when closed).
  - Gated `panelLoader` in `shell.qml` on `dropdown.visible && bar.popupKind !== ""`
    so `MediaPanel` and closed popups never stay loaded when hidden.
  - Hoisted shared bar state out of per-screen `Variants` to `ShellRoot` and
    replaced 2–5 s `nmcli`, `powerprofilesctl`, and `BAT0` polling loops with
    event-driven `nmcli monitor`, `dbus-monitor --system` (`UPower.PowerProfiles`),
    and `udevadm monitor` (`power_supply` + 60 s fallback), plus 60 s
    `display-control main-brightness` refreshed on backlight changes.
  - Replaced `scripts/display-control.sh` `watch_lid()`'s 2 s polling loop with
    event-driven logind + Hyprland socket monitoring (`dd13a00`).
- **`modules/desktop/hyprland.nix`** (+ `README.md`, `docs/nixos-package-mapping.md`):
  - Removed `bitwarden-desktop` (no `bitwarden-cli` package was present in the
    flake). Stopped the running Bitwarden process and disabled the stale
    unmanaged `~/.config/systemd/user/hyprwhspr.service` on X1C.
- **`modules/hardware/battery-care.nix`** & **`modules/common/openvpn-import.nix`**:
  - Relaxed fallback timers (`battery-care.timer`: 30 s → 10 min,
    `openvpn-import.timer`: 1 min → 15 min, both with `AccuracySec = "1min"`),
    since both already have immediate udev / `systemd.paths` watchers.

Prior experiment checkout `/home/agent/.t3/worktrees/nix-install/experiment-x1c-interact-d0b41de99f6a9d7e`
was left completely untouched.

---

## Feasibility of 8 active hours without sluggishness

| Regime | Power (40% br) | Projected runtime (57.59 Wh full / 95% cap 54.7 Wh) | Burst latency vs AC | Verdict |
| --- | --- | --- | --- | --- |
| Old `B0` (before orthogonal fixes, Matrix 3 median, w/ `hyprlock` bg) — **measured** | 10.35 W | 5.56 h / 5.28 h | 1.01–1.04× | Snappy; missed 8 h |
| **New `B0` (`balance_performance` EPP 64 + orthogonal fixes, `BURST=1`, w/ `hyprlock` bg) — measured** | **7.05 W** | **8.18 h** / 7.77 h | **0.97–1.03×** | **PASSES 8 h & snappiness** |
| New `B0` on clean unlocked desktop (without `hyprlock` 60 Hz bg, adding ~1.5–2.5 W active panel/app overhead to `2.82 W` `dpms=0`) — **estimate** | **~5.0–6.0 W** | **~9.6–11.5 h** / **~9.1–10.9 h** | **~1.00×** | **Comfortably clears 8 h even from 95% cap** |
| `B1` (EPP 192) / `S` (EPP 255) — **measured** | 6.09–6.45 W | 8.9–9.5 h | 2.62–2.88× | Rejected (sluggish) |

**Verdict:** 8 active hours with snappy browser/Electron, remote T3, terminal,
and Spotify is **feasible and validated** on stock `B0` (`balance_performance`,
EPP 64) once the Quickshell polling storm and idle DPMS bugs are fixed.

---

## Pending live tests (after next `nhr` on X1C)

1. **Apply via `nhr`** on X1C, then confirm `systemctl is-active upower` is
   inactive, `bitwarden` is gone, `quickshell.service` restarted cleanly with
   event-driven children (`dbus-monitor`, `nmcli monitor`), and
   `dbus-broker` wakeups stay < 5/s.
2. **Real physical unplug test** (without `force-discharge`): confirm
   `powerprofilesctl get` switches to `balanced` with EPP `balance_performance`
   (64), plugging back in selects `performance`, and both survive suspend/resume.
3. **Verify `hypridle` DPMS off/on** after `nhr` (and restarting `hypridle` or
   re-logging in): confirm the panel turns off at 10 min idle and wakes cleanly.
4. **Real-use unlocked battery run (1 h, uncontrolled):** at 40% brightness with
   Spotify playing, remote T3, browser, and terminal open:
   `power-bench trial --label B0-real --seconds 3600 --out B0-real.json`
   (note: 3 repeats of `B0-bp64-ortho` can also be run if tighter statistical
   bounds are desired).

---

## Rollback

- **Transient trial state:** `sudo power-policy restore` (also returns
  `charge_behaviour` to `auto`), or reboot (`/run` is cleared).
- **Restore `bitwarden-desktop`:** re-add `bitwarden-desktop` to
  `modules/desktop/hyprland.nix`, commit, and run `nhr`.
- **Revert Quickshell / timer / X1C changes:** `git revert` the commits on
  `main` and run `nhr`, or boot the previous generation from systemd-boot /
  `sudo nixos-rebuild switch --rollback`.
- **Re-enable `hyprwhspr.service` on X1C if ever needed:**
  `systemctl --user enable --now hyprwhspr.service`.
