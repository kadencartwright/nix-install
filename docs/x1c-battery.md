# X1C battery tuning: eight active hours without sluggishness

Status (2026-12-19): live discharge and responsiveness trials completed on the
ThinkPad X1 Carbon Gen 12 (`x1c-3`, Core Ultra 7 165U) under ThinkPad EC
`force-discharge` and an isolated headless Wayland compositor
(`ui-bench-isolated`), plus a pinned P/E-core EPP probe and RAPL idle/DPMS
breakdown. Every number below is labelled **measured**, **derived**, or
**estimate**.

**Headline result:**
- **Rejected as default:** `hardware.x1cBattery.batteryAwareBalanced = true`
  (UPower + PPD `balanced` → EPP 192 `balance_power`) saves **3.16–3.90 W**
  (reaching 6.45 W, > 8 h on the isolated benchmark) **but degrades single-thread
  interactive bursts by 2.62–2.80×** (198–200 ms vs 75–76 ms AC, nearly identical
  to `power-saver`'s 205–215 ms). It is rejected by the ≤ 1.10× AC responsiveness
  gate and disabled by default in `modules/hardware/profiles/x1c.nix`.
- **Root cause (measured):** Meteor Lake's active `intel_pstate` HWP has a
  single-step hardware cliff between **EPP 130 and EPP 131**. At EPP ≤ 130,
  P-core bursts run at full speed (91.6–91.7 ms) with ~4.9–5.1 W idle package
  power; at EPP ≥ 131, package power drops ~1.4 W immediately **and** P-core
  burst latency jumps 1.54× at EPP 131, 2.3–2.4× at EPP 136, and 2.6–2.8× at
  EPP 192. No static active-HWP EPP value on this CPU meets both ≤ 7.20 W and
  ≤ 1.10× AC burst latency.
- **Shipped zero-regression fix:** `hardware.x1cBattery.fixHypridleDpms = true`.
  The shared `hypridle.conf` calls `hyprctl dispatch dpms off`, which fails with
  a Lua parse error on Hyprland 0.57.2, leaving the panel on (`dpmsStatus: 1`)
  and `hyprlock` rendering at 60 Hz (`RC6 = 86%`) indefinitely while locked.
  Rewriting it to the verified idempotent Lua form
  `hl.dsp.dpms({action="off"})` / `hl.dsp.dpms({action="on"})` drops `psys` by
  **~2.85 W** (`package-0` by **~1.07 W**, GPU RC6 **86% → 99.9%**) whenever
  idle ≥ 10 min, with zero impact on active responsiveness.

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
| PPD / CPU driver | PPD 0.30, `intel_pstate` `active`, governor `powersave`, `no_turbo=0`, `max_perf_pct=100`, `hwp_dynamic_boost=0`, `platform_profile` driver |
| Wi-Fi / ASPM | `iwlwifi` `power_save=N`, `iwlmvm` `power_scheme=2` (balanced), `pcie_aspm` policy `[default]` (`pcie_aspm=force pcie_port_pm=on`), `snd_hda_intel.power_save=1`, `nvme.noacpi=1` |
| `sched_ext` / `thermald` | both disabled / inactive |
| Idle background activity | Locked session (`dpmsStatus: 1` due to broken `hypridle.conf`): `Hyprland` ~6.0% CPU + `hyprlock` ~2.2–3.5% CPU, ~181 `i915` IRQs/s, ~1817 LOC/s, ~105 TRM/s. System `dbus-broker` ~350 wakeups/s; `NetworkManager` ~1.6% CPU; `slack`, `bitwarden` (Electron), `1password`, `voxtype-gguf-worker`, `hyprwhspr`, `codex`, `avahi-daemon`, `cups-browsed`, `gvfsd-dnssd` running; `battery-care.timer` (30 s), `openvpn-import.timer` (60 s), `photos-sync.timer` (60 s) |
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

All discharge trials below ran on the X1C under ThinkPad EC `force-discharge`
(`BAT0/charge_behaviour = force-discharge`, `status = Discharging`, validated by
`power-bench` against AC/sleep/brightness/policy drift and ≥ 0.2 Wh loss).
Brightness was fixed at **40%** (`15515/38787`), with `ui-bench-isolated`
running Chromium 158 (Wayland ozone) in a headless `cage` compositor on the iGPU
at 60 Hz.

> **Important session caveat (measured):** During Matrix 1 and Matrix 3, the
> laptop's main Hyprland session remained locked with `dpmsStatus: 1` (due to the
> unpatched `hypridle.conf`), so `hyprlock` + `Hyprland` added ~8% CPU, 181
> `i915` IRQs/s, and ~1.1 W `package-0` (~1.5–2.0 W battery, **estimate** from
> the DPMS breakdown below) uniformly across every candidate. Relative deltas
> between candidates are clean and repeatable; absolute watts on a clean unlocked
> desktop without `hyprlock` are lower by roughly that constant offset.

### 1. Matrix 1 — Light typing & scrolling (10 min runs, `DUTY=15:45`, no CPU bursts, 40% br)

3 rotated rounds (18 runs total, 0.95–1.66 Wh lost per battery run).
`ui-bench` proxies are in-browser rAF timings (not input-to-photon latency).

| Label | Effective policy (platform / EPP) | Valid runs | Median W (spread) | ΔW vs B0 | Runtime ratio vs B0 | key→rAF p95 (ratio vs AC) | wheel→scroll p95 (ratio vs AC) | frame p95 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `AC` | `performance` / `performance` (0) | 3 (lat ref) | — | — | — | 16.4 ms (1.00×) | 32.9 ms (1.00×) | 20.4 ms |
| `B0` | `balanced` / `balance_performance` (128) | 3 | **9.62 W** (9.56–9.85) | 0.00 W | 1.00× | 16.6 ms (1.01×) | 33.2 ms (1.01×) | 22.1 ms |
| `B1` | `balanced` / `balance_power` (192) | 3 | **6.45 W** (6.34–6.52) | −3.16 W | 1.49× | 17.0 ms (1.04×) | 33.4 ms (1.02×) | 23.8 ms |
| `B2` | `balanced` / `160` | 3 | **6.46 W** (6.34–6.58) | −3.15 W | 1.49× | 17.0 ms (1.04×) | 33.5 ms (1.02×) | 23.8 ms |
| `S` | `low-power` / `power` (255) | 2* | **5.75 W** (5.63–5.87) | −3.87 W | 1.67× | 16.6 ms (1.01×) | 33.4 ms (1.01×) | 24.4 ms |

\* `S-2` ran on `balanced` / `balance_performance` (9.56 W) due to a PPD restore
race and was automatically excluded by `power-bench compare`'s policy-consistency
filter. The 3 `L1` runs in Matrix 1 also hit the PPD platform-write race
(effective policy `low-power` / `power`, 5.69–5.93 W, matching `S`), which led to
fixing `power-policy` to wait out PPD and verify (`d9c56cc`).

**Takeaway from Matrix 1:** Light 8 Hz keypress + scroll events do almost no CPU
work (~0.2 ms/event) and do **not** separate `power-saver` from `balanced`
(every candidate stayed ≤ 1.04× AC). That misses the exact sluggishness users
feel on React/Electron/browser actions, so Matrix 3 added fixed JS + DOM layout
bursts (`BURST=1`).

### 2. Matrix 3 — Interactive burst workload (5 min runs, `DUTY=10:20`, `BURST=1`, 40% br)

3 rotated rounds (24 runs total, 0.52–0.88 Wh lost per battery run; 9 cold
bursts after 20 s idle gaps + 50 warm bursts per run). Every run passed policy
verification with zero mismatches.

| Label | Effective policy (platform / EPP) | Valid runs | Median W (spread) | ΔW vs B0 | Runtime ratio vs B0 | key p95 (×AC) | wheel p95 (×AC) | cold burst p95 (×AC) | warm burst p95 (×AC) | burst work p50 | Drop % | Verdict (≤ 7.2 W & ≤ 1.10× AC) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `AC` | `performance` / `0` | 3 (lat) | — | — | — | 16.4 ms | 32.5 ms | **75.6 ms** | **74.7 ms** | **66.6 ms** | ~2.1% | Latency reference |
| `B0` | `balanced` / `128` (`balance_performance`) | 3 | **10.35 W** (10.00–10.35) | 0.00 W | 1.00× | 16.6 (1.01×) | 33.1 (1.02×) | **76.5 ms (1.01×)** | **77.4 ms (1.04×)** | **68.0 ms** | ~2.3% | **Snappy**; above 7.2 W |
| `L1` | `low-power` / `128` (`balance_performance`) | 3 | **9.76 W** (9.41–9.98) | −0.59 W | 1.06× | 16.8 (1.02×) | 33.6 (1.03×) | **73.6 ms (0.97×)** | **76.5 ms (1.02×)** | **68.5 ms** | ~2.4% | **Snappy**; above 7.2 W |
| `E136` | `balanced` / `136` | 3 | **6.92 W** (6.68–6.93) | −3.44 W | 1.50× | 16.8 (1.02×) | 33.6 (1.03×) | **172.9 ms (2.29×)** | **181.4 ms (2.43×)** | **162.1 ms** | 8.0% | **FAIL (sluggish)** |
| `E144` | `balanced` / `144` | 3 | **6.80 W** (6.56–6.91) | −3.56 W | 1.52× | 16.9 (1.03×) | 33.6 (1.03×) | **192.1 ms (2.54×)** | **194.2 ms (2.60×)** | **179.3 ms** | 9.2% | **FAIL (sluggish)** |
| `E152` | `balanced` / `152` | 3 | **6.80 W** (6.68–6.80) | −3.56 W | 1.52× | 16.7 (1.02×) | 33.7 (1.04×) | **194.1 ms (2.57×)** | **198.2 ms (2.65×)** | **186.3 ms** | 9.8% | **FAIL (sluggish)** |
| `B1` | `balanced` / `192` (`balance_power`) | 3 | **6.45 W** (6.21–6.80) | −3.90 W | 1.60× | 16.5 (1.01×) | 33.6 (1.03×) | **198.0 ms (2.62×)** | **200.0 ms (2.68×)** | **186.8 ms** | ~9.5% | **FAIL (sluggish)** |
| `S` | `low-power` / `255` (`power`) | 3 | **6.09 W** (6.09–6.21) | −4.27 W | 1.70× | 16.3 (0.99×) | 34.0 (1.05×) | **205.3 ms (2.72×)** | **215.3 ms (2.88×)** | **193.4 ms** | ~10.6% | **FAIL (sluggish)** |

### 3. Pinpointing the Meteor Lake EPP 130 → 131 hardware cliff (measured)

To test whether the slowdown above EPP 128 was caused by P-core vs E-core
scheduling or by HWP frequency throttling itself, a standalone Node 24 JS loop
(same 2.5M `sqrt*sin` work, started cold after 2 s idle, 5 reps each) was timed
unpinned (`any`), pinned to P-core `cpu2` (`taskset -c 2`), and pinned to E-core
`cpu6` (`taskset -c 6`), alongside 10 s idle RAPL (`package-0`, `core`, `uncore`,
`psys`) sweeps:

| EPP (platform `balanced`, `no_turbo=0`) | `any` median (ms) | P-core `cpu2` median (ms) | E-core `cpu6` median (ms) | Idle `package-0` (DPMS=1) | Idle `core` | Idle `pkg − core − unc` |
| --- | --- | --- | --- | --- | --- | --- |
| `128` (`balance_performance`) | **95.5** (91.9–114.8) | **91.6** (91.4–93.5) | **164.4** (163.6–170.5) | **4.98–5.13 W** | 1.45–1.59 W | **~3.38 W** |
| `129` | — | — | — | **5.12 W** | 1.59 W | **3.38 W** |
| `130` | **96.3** (92.2–115.5) | **91.7** (90.5–92.6) | **164.4** (161.5–164.9) | **5.08 W** | 1.58 W | **3.35 W** |
| **`131`** | **149.4** (144.6–176.0, **1.56×**) | **141.0** (130.8–148.2, **1.54×**) | — | **3.68 W** | 0.95 W | **2.57 W** |
| `132` | **154.6** (148.3–156.2, **1.62×**) | **150.8** (148.1–153.0, **1.65×**) | **195.3** (189.7–203.6) | **3.73 W** | 0.92 W | **2.64 W** |
| `136` | **165.7** (152.5–174.8) | **157.7** (94.5–159.8) | **192.5** (170.6–206.3) | **3.53 W** | 0.92 W | **2.45 W** |
| `144` | **196.8** (187.2–201.2) | **187.5** (151.6–198.4) | **212.3** (191.2–226.1) | — | — | — |
| `192` (`balance_power`) | **255.1** (253.5–261.4, **2.67×**) | **259.9** (258.4–311.9, **2.84×**) | **328.3** (325.0–345.2) | **3.44–3.63 W** | 0.85–0.99 W | **~2.45 W** |

Additional RAPL sweep checks at EPP 128 (`balanced`, DPMS=1):
- Capping `max_perf_pct` to `85%` (`pkg=4.77 W`), `70%` (`4.57 W`), or `50%`
  (`4.43 W`) trims `core` watts slightly (1.26 → 0.90 W) **without** moving the
  **~3.35 W** non-core/uncore package floor at EPP ≤ 130.
- Switching DYTC platform to `low-power` while keeping EPP 128 (`L1`) trims
  `pkg` by ~0.4 W at idle (4.72 W) and total battery draw by **0.59 W** in
  Matrix 3 (9.76 W vs 10.35 W) with zero latency regression, because DYTC
  `low-power` does not trigger the EPP > 130 HWP cliff. However, PPD cannot
  express `low-power` + EPP 128 (it overwrites EPP to `power` whenever platform
  becomes `low-power`), so automating `L1` would require a second daemon
  fighting PPD for only 0.59 W.

**Conclusion:** The cliff is inside Meteor Lake's HWP controller itself (not
thread placement — it reproduces identically when pinned to P-core `cpu2`).
EPP 130 and EPP 131 sit on opposite sides of the exact same hardware threshold:
you cannot lower EPP past 130 to reclaim the ~1.4 W package / ~3.4 W battery
overhead without losing 1.54×–2.84× single-thread burst speed.

### 4. Display, DPMS, and `hypridle` breakdown (measured, force-discharge)

10 s RAPL + GPU RC6 windows after 18 s settle on the locked X1C:

| Policy & display state | `dpmsStatus` | Brightness | `psys` | `package-0` | `core` | `uncore` | i915 RC6 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `B0` (`balanced`, EPP 128) — **DPMS off** | `0` | — | **3.28 W** | **4.06 W** | 1.50 W | 0.00 W | **99.9%** |
| `B0` — locked `hyprlock`, br 0% (`1`) | `1` | 0% | 6.07 W | 5.33 W | 1.75 W | 0.15 W | 87.0% |
| `B0` — locked `hyprlock`, br 40% (`15515`) | `1` | 40% | **6.13 W** | **5.13 W** | 1.54 W | 0.16 W | **86.3%** |
| `B0` — locked `hyprlock`, br 70% (`27151`) | `1` | 70% | 6.50 W | 5.15 W | 1.60 W | 0.16 W | 86.6% |
| `B0` — locked `hyprlock`, br 100% (`38787`) | `1` | 100% | 6.88 W | 4.99 W | 1.42 W | 0.15 W | 87.0% |
| `L1` (`low-power`, EPP 128) — **DPMS off** | `0` | — | **2.72 W** | **3.66 W** | 1.19 W | 0.00 W | **99.7%** |
| `L1` — locked `hyprlock`, br 40% | `1` | 40% | 5.33 W | 4.73 W | 1.20 W | 0.15 W | 86.4% |
| `B1` (`balanced`, EPP 192) — **DPMS off** | `0` | — | **1.87 W** | **2.87 W** | 0.77 W | 0.00 W | **99.6%** |
| `B1` — locked `hyprlock`, br 40% | `1` | 40% | 4.39 W | 3.63 W | 0.99 W | 0.16 W | 85.8% |
| `S` (`low-power`, EPP 255) — **DPMS off** | `0` | — | **1.68 W** | **2.73 W** | 0.65 W | 0.00 W | **99.7%** |
| `S` — locked `hyprlock`, br 40% | `1` | 40% | 3.77 W | 3.27 W | 0.75 W | 0.17 W | 85.1% |

*(Note: on Meteor Lake, `psys` has a baseline offset below `package-0` at very
low power; compare `psys` deltas to `psys` and `package-0` deltas to
`package-0`. `BAT0/power_now` smooths over > 30 s, so short step tests use RAPL
while Matrix 1/3 use true `energy_now` deltas.)*

Live Hyprland 0.57.2 DPMS syntax check (measured):
- `hyprctl dispatch dpms off` → **error**: `return hl.dispatch(dpms on):1: ')' expected near 'on'` (upstream `hypridle.conf` never turned the display off).
- `hyprctl dispatch 'hl.dsp.dpms("on")'` / `hl.dsp.dpms("off")` / `hl.dsp.dpms(true)` → **toggles** `dpmsStatus` on every call (`1 → 0 → 1`)!
- `hyprctl dispatch 'hl.dsp.dpms({action="off"})'` → **idempotent** (`0 → 0`).
- `hyprctl dispatch 'hl.dsp.dpms({action="on"})'` → **idempotent** (`1 → 1`).

---

## Changes in this repository (X1C only)

- **`modules/hardware/x1c-battery.nix`** (imported only by `modules/hardware/profiles/x1c.nix`):
  - `hardware.x1cBattery.batteryAwareBalanced` (default `false`): kept off in
    `x1c.nix` because live Matrix 3 + EPP probe runs proved PPD's `balance_power`
    (EPP 192) is a 2.6–2.8× burst-latency regression on Meteor Lake. Stock PPD
    (without UPower) remains the sole CPU policy writer, keeping `balanced` on
    battery at **EPP 128 (`balance_performance`)**, full turbo, and **1.01–1.04×
    AC burst latency**. The option remains available as an explicit opt-in for
    travel/reading days where battery life outweighs snappiness.
  - `hardware.x1cBattery.fixHypridleDpms = true` (enabled in `x1c.nix`):
    rewrites `hypridle.conf` for this host to use the verified idempotent
    `hyprctl dispatch 'hl.dsp.dpms({action="off"})'` / `{action="on"}` syntax,
    stopping the ~2.85 W `psys` idle/lock-screen drain with zero responsiveness
    cost.
- **`hardware.powerBench.{enable,policyHelper.enable}`** stays enabled on X1C so
  `power-bench`, `ui-bench`, `ui-bench-isolated`, and narrow `sudo power-policy`
  remain available for future trials.
- **Other hosts untouched:** `Z16`, `T16`, `MINI`, and `pi5` evaluate to the
  exact same toplevel `.drv` as before.
- **Prior experiment untouched:** `/home/agent/.t3/worktrees/nix-install/experiment-x1c-interact-d0b41de99f6a9d7e`
  was left unmodified. Its benchmark cadence and telemetry fields were reused in
  `packages/power-bench/`; its PPD patch, `max_perf_pct` cap (shown ineffective
  on the 3.35 W EPP ≤ 130 floor), LAVD, and cgroup focus weighting were not
  adopted here.

---

## Feasibility of 8 active hours without sluggishness

| Regime | Power (40% br) | Projected runtime (57.59 Wh full / 95%→5% 51.8 Wh) | Burst latency vs AC | Status |
| --- | --- | --- | --- | --- |
| `B0` (shipped default, EPP 128) — **measured** in Matrix 1/3 (w/ locked `hyprlock` bg) | **9.62–10.35 W** | **5.6–6.0 h** (5.0–5.4 h) | **1.01–1.04×** | Snappy; misses 8 h |
| `B0` on clean unlocked desktop (subtracting ~1.5–2.0 W `hyprlock` overhead) — **estimate** | **~8.0–8.5 W** | **~6.8–7.2 h** (~6.1–6.5 h) | **~1.02×** | Snappy; still ~1.0–1.5 W above 7.20 W |
| `L1` (`low-power` + EPP 128) — **measured** (w/ `hyprlock`) / clean **estimate** | **9.76 W** / **~7.5–8.0 W** | **5.9 h** / **~7.2–7.7 h** | **0.97–1.02×** | Snappy; needs daemon fighting PPD, still marginal |
| `B1` (`balance_power`, EPP 192) or `E136` — **measured** (w/ `hyprlock`) | **6.45–6.92 W** | **8.3–8.9 h** (7.5–8.0 h) | **2.29–2.68×** | **Rejected (sluggish)** |
| `S` (`power-saver`, EPP 255) — **measured** (w/ `hyprlock`) | **6.09 W** | **9.5 h** (8.5 h) | **2.72–2.88×** | **Rejected (sluggish)** |

**Honest feasibility verdict:**
1. **Static active-HWP EPP alone cannot reach 8 active hours on this X1C without
   sluggishness.** Because Meteor Lake couples the ~3.4 W battery savings to the
   same EPP 130→131 hardware threshold that cuts single-thread burst speed by
   1.54×–2.84×, every static active-HWP policy either misses 7.20 W (`B0`, `L1`)
   or fails responsiveness (`E131`–`E152`, `B1`, `S`).
2. **Reaching 8 active hours while staying snappy is plausible only by combining
   orthogonal levers (estimates, untested):**
   - **Shipped now:** `fixHypridleDpms = true` (reclaims ~2.85 W `psys` whenever
     idle ≥ 10 min; helps intermittent workdays immediately).
   - **Background load reduction (not changed here because it alters user
     apps/timers):** trimming the ~350/s `dbus-broker` wakeups, always-running
     Electron apps (Slack, Bitwarden, 1Password), always-on voice daemons
     (`voxtype-gguf-worker`, `hyprwhspr`), and 30–60 s polling timers
     (`battery-care.timer`, `openvpn-import.timer`, `photos-sync.timer`) —
     **estimate −0.5 to −1.5 W** on `B0`.
   - **Kernel frequency-scaling alternative (pending future experiment):**
     testing `intel_pstate=passive` with `schedutil` (or dynamic EPP switching /
     `scx_lavd` from the prior experiment) to see whether Linux PELT-driven
     frequency scaling avoids Meteor Lake's EPP 130→131 cliff while keeping idle
     package power near `B1`/`S` levels. Not shipped without live validation.

---

## Pending live tests (after next `nhr` on X1C)

1. **Apply via `nhr`** on X1C, then confirm `systemctl is-active upower` is
   inactive, `powerprofilesctl get` is `balanced` after a **real physical
   unplug** (without `force-discharge`), and all policies report EPP
   `balance_performance` (128). Plug back in and confirm `performance`. Verify
   both survive suspend/resume.
2. **Verify `hypridle` DPMS off/on** after `nhr` (and restarting `hypridle` or
   re-logging in): confirm `~/.config/hypr/hypridle.conf` contains
   `hl.dsp.dpms({action="off"})` / `{action="on"}` and that the panel actually
   turns off at the 10 min idle timeout and wakes cleanly on input.
3. **Real-use unlocked battery run (1 h, uncontrolled):** on an unlocked session
   at 40% brightness with Spotify playing, remote T3, browser and terminal open:
   `power-bench trial --label B0-real --seconds 3600 --out B0-real.json`
   to measure clean unlocked `B0` watts without `hyprlock`'s 60 Hz background
   load.
4. **Optional next experiment:** test `intel_pstate=passive` + `schedutil` using
   the exact same `BURST=1` Matrix 3 protocol (`ui-bench-isolated`) to see if it
   breaks the active-HWP EPP 130→131 trade-off.

---

## Rollback

- **Transient trial state:** `sudo power-policy restore` (also resets
  `charge_behaviour` back to `auto`), or reboot (`/run` is cleared).
- **Disable `hypridle` DPMS rewrite:** set
  `hardware.x1cBattery.fixHypridleDpms = false;` in
  `modules/hardware/profiles/x1c.nix`, commit, and run `nhr`.
- **Opt in to `balance_power` (EPP 192) despite burst slowdown:** set
  `hardware.x1cBattery.batteryAwareBalanced = true;` in
  `modules/hardware/profiles/x1c.nix`, commit, and run `nhr`.
- **Remove trial tools and narrow sudo rule:** set both `hardware.powerBench`
  options to `false`.
- **Everything at once:** boot the previous generation from systemd-boot, or
  run `sudo nixos-rebuild switch --rollback`.
