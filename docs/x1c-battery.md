# X1C battery tuning: eight active hours without sluggishness

Status (2026-12-19): the tuning and harness are built and evaluated, and the
offline tests pass. **The live discharge trials have not run yet.** The X1C was
charging on AC for the whole session, and power-policy changes need the new sudo
rule, which takes effect only after `nhr`. Every result below is labelled
**measured** or **estimate**.

## Hardware and baseline (measured, read-only over SSH, 2026-12-19)

| Item | Value |
| --- | --- |
| Model | ThinkPad X1 Carbon Gen 12 (21KC00B1US), BIOS N3YET82W 1.47 |
| CPU | Core Ultra 7 165U (Meteor Lake): 2P + 8E + 2 LP-E cores, 14 threads. P max 4.9 GHz, E 3.8, LP-E 2.1 |
| GPU | i915 (8086:7d45), RC6 100% at idle |
| Panel | eDP-1 1920×1200 @ 60.003 Hz, scale 1, no VRR. Brightness 27153/38787 (70%) when first sampled |
| Kernel / system | 6.18.63, generation 92 (26.05.20261209); booted from the 20261116 generation |
| Battery | SMP 5B11H56383, **energy_full 57.59 Wh** (design 57.03 Wh, 101%), 92 cycles. Charge thresholds 90/95 |
| Supply during session | AC online, charging from 45% to 60% (no discharge data possible) |
| PPD | 0.30, intel_pstate active, governor powersave, platform_profile driver. **UPower not installed** |
| On AC (performance) | EPP `performance`, DYTC `performance`, no_turbo 0, max_perf_pct 100, hwp_dynamic_boost 0 |
| sched_ext | disabled |
| Activity on AC at idle | about 2.8k context switches/s. Timer interrupts 2.0k/s (LOC). **System dbus-broker about 350 wakeups/s**, NetworkManager about 21/s, Quickshell about 21/s, polkitd about 12/s, avahi + cups-browsed + gvfsd-dnssd about 11/s each. Slack, Electron and 1Password are running |
| RAPL | `energy_uj` is root-only (read with `sudo power-policy rapl` once applied) |

The Quickshell battery history (2026-12-01 to 12-15, 5-minute `power_now`
samples, mixed and unknown profile/brightness/workload) is **measured but
uncontrolled**:

- 97 discharging samples: mean 10.8 W, median 10.0 W, p10 8.0 W, p90 13.6 W.
- Seven discharge stretches longer than 0.5 h: **8.4–15.0 W** derived from the
  capacity slope. That is roughly 3.8–6.8 h on a full 57.6 Wh battery.

## Target

- Full energy ÷ 8 = 57.59 / 8 = **7.20 W** (calculated from measured capacity).
- In daily use the battery stops charging at 95%, so 54.7 Wh / 8 = **6.84 W**.
  Ending around 5% instead of 0% gives 51.8 Wh / 8 = **6.48 W**.
- Current typical use is about 10–11 W (history above), so the gap is
  **about 3.5–4.5 W**. That's an estimate from uncontrolled history.

## What the current profiles do (from PPD 0.30 source and sysfs)

| Profile | DYTC platform_profile | EPP | EPB | Turbo |
| --- | --- | --- | --- | --- |
| performance (AC, auto) | performance | performance (0) | 0 | on |
| balanced, today, on battery | balanced | **balance_performance (128)**, because PPD gets battery state only from UPower, which is absent | 6 | on |
| balanced, with this change, on battery | balanced | **balance_power (192)** | 8 | on |
| power-saver (manual) | **low-power** | **power (255)** | 15 | on (PPD doesn't touch intel `no_turbo`) |

Power-saver keeps turbo. It feels sluggish because EPP 255 makes HWP ramp late
and stay low, and DYTC low-power also lowers the package power limits. The
change keeps the balanced DYTC limits and full turbo, and moves EPP only
partway toward power.

## Change in this repository (X1C only)

- `modules/hardware/x1c-battery.nix` sets `hardware.x1cBattery.batteryAwareBalanced = true`.
  It enables UPower so PPD itself applies `balance_power` to balanced on battery.
  PPD remains the only CPU policy writer, so the setting survives resume,
  profile changes and charger events. UPower starts at boot, ordered
  before PPD, because PPD never D-Bus-activates it. UPower uses `noPollBatteries` (the EC
  already sends ACPI events). Its critical action is `PowerOff`, because this
  host has no swap or hibernate and the module default is HybridSleep. That
  means a clean shutdown at UPower's critical level (2%) instead of the battery
  cutting out. The assertion rejects TLP, auto-cpufreq, tuned or a fixed
  governor.
- `hardware.powerBench.{enable,policyHelper.enable}` installs the shared harness
  ([power-bench.md](power-bench.md)) and the sudo rule for `power-policy` only.
- The other hosts evaluate to the same toplevel `.drv` as before (checked for
  Z16, T16, MINI and pi5).

The prior experiment `experiment/x1c-interactive-power` was not modified. These
parts were reused: the benchmark page and cadence (now `ui-bench`), and the
telemetry field list (now `power-bench sample`). These were not adopted:

- The patched PPD, which forced `balance_performance` on battery. That is the
  opposite direction and adds an extra component to maintain.
- The `max_perf_pct` limiter, LAVD and the focus weighting.

They remain on that branch for later trials.

## Candidates to measure (all keep turbo on and max_perf_pct 100)

| Label | How to apply | Purpose |
| --- | --- | --- |
| AC | plugged in, performance | latency reference |
| S | `powerprofilesctl set power-saver` | current saver, energy reference |
| B0 | `sudo power-policy apply --platform balanced --epp balance_performance --turbo on` | balanced as it behaves today |
| **B1** | `powerprofilesctl set balanced` once UPower is live (or `--platform balanced --epp balance_power`) | **the shipped candidate** |
| B2 | `sudo power-policy apply --platform balanced --epp 160 --turbo on` | in between, in case B1 fails the latency check |
| L1 | `sudo power-policy apply --platform low-power --epp balance_performance --turbo on` | separates DYTC limits from EPP |

After each candidate, run `sudo power-policy restore`. Use 40% brightness, the
same Spotify playlist, the same T3 remote session left open, and one terminal.
Run `power-bench trial ... -- ui-bench 900 60` (15 min, about 1.5–2 Wh per run,
above the 0.2 Wh floor) and at least 3 rotated runs per label. Then run
`power-bench compare --reference S --target-w 7.2` (or 6.84).

**Decision rule.** Keep B1 only if every UI p95 ≤ 1.10× AC and median W is
≤ W(B0). If B1 fails the latency check but B0 passes, set
`hardware.x1cBattery.batteryAwareBalanced = false`, which brings back today's
balanced. If S already meets the energy target and nothing else does, B1 is
still preferable unless the difference is large. Power-saver is rejected for
interactive use on responsiveness grounds alone.

## Estimates (not measured)

| Lever | Expected change in light interactive use |
| --- | --- |
| EPP 128 → 192 (B1 vs B0) | −0.3 to −1.0 W, little cost to bursts because turbo and DYTC limits stay |
| Brightness 70% → 40% | −0.8 to −1.5 W (1920×1200 low-power IPS) |
| Background Electron, dbus churn (350/s), mDNS browsing | −0.2 to −0.8 W if reduced. Not changed here, because it affects how apps behave |
| Power-saver vs B1 | probably −0.3 to −1 W at noticeably worse latency. To be measured |

**Feasibility (estimate).** Eight hours needs about 6.5–7.2 W. Starting from
about 10–11 W, B1 plus 40% brightness plausibly reaches about 8–9 W, or about
6.5 h. Getting to 8 h probably also needs fewer always-on background apps
(Slack, 1Password, ChatGPT/Electron) or lower brightness. CPU policy alone
won't close a gap of about 3.5–4.5 W. The live trials will replace these
numbers.

## Pending live tests

1. Merge to `origin/main`, then `nhr` on the X1C when convenient. A reboot isn't
   needed, but log out and back in to pick up the user packages. Check:
   `systemctl status upower`, `sudo -n power-policy show`.
2. Unplug and check: `powerprofilesctl get` shows balanced, and every policy
   shows EPP `balance_power`. Plug in and check performance with EPP
   `performance`. Check that suspend and resume keep these values.
3. Run the candidate matrix and the comparison above. Add the results and
   per-run JSON summaries to this file.
4. Check the critical action wording in the Quickshell/Wayle battery widget.
   The widget may now read UPower.

## Rollback

- **Transient trial state:** run `sudo power-policy restore`, or reboot
  (`/run` is cleared).
- **The tuning:** set `hardware.x1cBattery.batteryAwareBalanced = false;` in
  `modules/hardware/profiles/x1c.nix`, commit, and run `nhr`. UPower is removed
  and PPD goes back to balance_performance on battery.
- **The tools and sudo rule:** set the two `hardware.powerBench` options to
  false.
- **Everything at once:** boot the previous generation from systemd-boot, or
  run `sudo nixos-rebuild switch --rollback`.
