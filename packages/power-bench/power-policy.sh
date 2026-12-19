# Transient CPU policy switcher for battery trials. Runs as root via a narrow
# sudo rule, so every argument is validated against fixed vocabularies and
# kernel-provided choice lists. Nothing here persists across reboot.
#
#   power-policy show
#   power-policy apply [--platform P] [--epp E] [--max-perf-pct N] [--turbo on|off]
#   power-policy restore          # write back the values saved by the first apply
#   power-policy rapl             # read-only RAPL energy counters (root-only files)
#   power-policy discharge on|off # ThinkPad EC: run from the battery with AC
#                                 # connected (force-discharge), or back to auto
#
# PPD watches platform_profile and switches its own profile (rewriting EPP) when
# it changes, so platform is written first and EPP last, after PPD settles.

state=/run/power-policy
cpu=/sys/devices/system/cpu
platform=/sys/firmware/acpi/platform_profile

die() { echo "power-policy: $*" >&2; exit 2; }

# Packaged non-interactive bash has no compgen; expand globs with nullglob.
shopt -s nullglob
files() { local f; for f in "$cpu"/cpufreq/policy[0-9]*/"$1"; do printf '%s\n' "$f"; done; }
epp_files() { files energy_performance_preference; }
boost_files() { files boost; }
behaviour_files() { local f; for f in /sys/class/power_supply/BAT[0-9]*/charge_behaviour; do printf '%s\n' "$f"; done; }

show() {
  printf 'ppd=%s platform=%s\n' "$(powerprofilesctl get 2>/dev/null || echo '?')" "$(cat "$platform" 2>/dev/null || echo none)"
  [[ -r $cpu/intel_pstate/no_turbo ]] && printf 'no_turbo=%s max_perf_pct=%s\n' "$(cat $cpu/intel_pstate/no_turbo)" "$(cat $cpu/intel_pstate/max_perf_pct)"
  [[ -r $cpu/cpufreq/boost ]] && printf 'boost=%s\n' "$(cat $cpu/cpufreq/boost)"
  local f
  for f in $(epp_files); do printf '%s\n' "$(cat "$f")"; done | sort | uniq -c | sed 's/^ */epp x/'
  for f in $(behaviour_files); do printf '%s %s\n' "${f#/sys/class/power_supply/}" "$(cat "$f")"; done
  [[ -e $state/saved ]] && echo "saved state present: $state/saved (run restore)"
  return 0
}

save() {
  [[ -e $state/saved ]] && return 0
  install -d -m 0700 "$state"
  local f
  {
    printf 'platform %s\n' "$(cat "$platform" 2>/dev/null || echo -)"
    printf 'no_turbo %s\n' "$(cat $cpu/intel_pstate/no_turbo 2>/dev/null || echo -)"
    printf 'max_perf_pct %s\n' "$(cat $cpu/intel_pstate/max_perf_pct 2>/dev/null || echo -)"
    printf 'global_boost %s\n' "$(cat $cpu/cpufreq/boost 2>/dev/null || echo -)"
    for f in $(epp_files); do printf 'epp %s %s\n' "${f#"$cpu"/cpufreq/}" "$(cat "$f")"; done
    for f in $(boost_files); do printf 'boost %s %s\n' "${f#"$cpu"/cpufreq/}" "$(cat "$f")"; done
  } > "$state/saved.tmp"
  mv "$state/saved.tmp" "$state/saved"
}

valid_platform() {
  [[ -r ${platform}_choices ]] || die "no platform_profile on this machine"
  local c choices
  read -r -a choices < "${platform}_choices"
  for c in "${choices[@]}"; do [[ $c == "$1" ]] && return 0; done
  die "platform '$1' not in: $(cat "${platform}_choices")"
}

valid_epp() {
  case "$1" in
    performance|balance_performance|default|balance_power|power) return 0 ;;
  esac
  [[ $1 =~ ^[0-9]{1,3}$ ]] && (( 10#$1 <= 255 )) && return 0
  die "epp must be performance|balance_performance|default|balance_power|power or 0-255"
}

write_epp() {
  local f
  for f in $(epp_files); do echo "$1" > "$f" || die "EPP write failed for $f (governor must be powersave)"; done
}

settle() { sleep 1; }

apply() {
  local plat="" epp="" pct="" turbo=""
  while (($#)); do
    case "$1" in
      --platform) plat=${2-}; valid_platform "$plat"; shift 2 ;;
      --epp) epp=${2-}; valid_epp "$epp"; shift 2 ;;
      --max-perf-pct) pct=${2-}
        if ! [[ $pct =~ ^[0-9]{2,3}$ ]] || (( 10#$pct < 30 || 10#$pct > 100 )); then die "max-perf-pct must be 30-100"; fi
        shift 2 ;;
      --turbo) turbo=${2-}; [[ $turbo == on || $turbo == off ]] || die "turbo must be on|off"; shift 2 ;;
      *) die "unknown argument '$1'" ;;
    esac
  done
  [[ -n $plat$epp$pct$turbo ]] || die "nothing to apply"
  save
  if [[ -n $plat ]]; then
    echo "$plat" > "$platform"
    # PPD follows a platform write by switching its own profile and then
    # rewriting EPP/boost/min freq; wait for that before writing ours.
    local want
    case "$plat" in low-power|quiet|cool) want=power-saver ;; performance) want=performance ;; *) want=balanced ;; esac
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      [[ $(powerprofilesctl get 2>/dev/null) == "$want" ]] && break
      sleep 0.5
    done
    settle
  fi
  local try
  for try in 1 2 3 4 5; do
    write_rest
    sleep 1
    if verify; then show; return 0; fi
    echo "power-policy: values changed under us (PPD race), retry $try" >&2
    settle
  done
  die "could not make the requested policy stick; current state: $(show | tr '\n' ' ')"
}

write_rest() {
  if [[ -n $turbo ]]; then
    if [[ -w $cpu/intel_pstate/no_turbo ]]; then
      if [[ $turbo == on ]]; then echo 0; else echo 1; fi > $cpu/intel_pstate/no_turbo
    fi
    local f
    for f in $cpu/cpufreq/boost $(boost_files); do
      if [[ -w $f ]]; then
        if [[ $turbo == on ]]; then echo 1; else echo 0; fi > "$f"
      fi
    done
  fi
  if [[ -n $pct ]]; then
    [[ -w $cpu/intel_pstate/max_perf_pct ]] || die "max_perf_pct needs intel_pstate"
    echo "$pct" > $cpu/intel_pstate/max_perf_pct
  fi
  if [[ -n $epp ]]; then write_epp "$epp"; fi
}

# Read back every value apply wrote. EPP "default" and numeric EPP read back
# as a firmware-chosen name, so they are not compared.
verify() {
  local f v want_b
  if [[ -n $plat ]] && [[ $(cat "$platform") != "$plat" ]]; then return 1; fi
  if [[ -n $turbo ]]; then
    if [[ $turbo == on ]]; then want_b=1; else want_b=0; fi
    if [[ -r $cpu/intel_pstate/no_turbo ]] && [[ $(cat $cpu/intel_pstate/no_turbo) != $((1 - want_b)) ]]; then return 1; fi
    for f in $(boost_files); do [[ $(cat "$f") == "$want_b" ]] || return 1; done
  fi
  if [[ -n $pct ]] && [[ $(cat $cpu/intel_pstate/max_perf_pct) != "$pct" ]]; then return 1; fi
  if [[ -n $epp && $epp != default && ! $epp =~ ^[0-9]+$ ]]; then
    for f in $(epp_files); do v=$(cat "$f"); [[ $v == "$epp" ]] || return 1; done
  fi
  return 0
}

restore() {
  [[ -r $state/saved ]] || { echo "power-policy: nothing saved"; show; return 0; }
  local kind a b
  # Platform first (PPD follows it), then everything PPD may have rewritten.
  while read -r kind a b; do
    [[ $kind == platform && $a != - ]] && { echo "$a" > "$platform"; settle; }
  done < "$state/saved"
  while read -r kind a b; do
    case "$kind" in
      no_turbo) [[ $a != - ]] && echo "$a" > $cpu/intel_pstate/no_turbo ;;
      max_perf_pct) [[ $a != - ]] && echo "$a" > $cpu/intel_pstate/max_perf_pct ;;
      global_boost) [[ $a != - ]] && echo "$a" > $cpu/cpufreq/boost ;;
      epp) [[ $a =~ ^policy[0-9]+/energy_performance_preference$ ]] && echo "$b" > "$cpu/cpufreq/$a" ;;
      boost) [[ $a =~ ^policy[0-9]+/boost$ ]] && echo "$b" > "$cpu/cpufreq/$a" ;;
    esac
  done < "$state/saved"
  rm -f "$state/saved"
  set_behaviour auto
  show
}

# Kernel default is auto and a reboot resets it, so nothing is saved; restore
# also returns to auto so a forgotten forced discharge cannot drain the battery.
set_behaviour() {
  local f
  for f in $(behaviour_files); do
    if [[ $1 == auto ]] && ! grep -q '\[force-discharge\]' "$f"; then continue; fi
    grep -qw -- "$1" "$f" || die "$f does not support $1"
    echo "$1" > "$f"
  done
}

discharge() {
  case "${1-}" in
    on) [[ -n $(behaviour_files) ]] || die "no battery charge_behaviour control"; set_behaviour force-discharge ;;
    off) set_behaviour auto ;;
    *) die "discharge takes on|off" ;;
  esac
  show
}

rapl() {
  local z
  for z in /sys/class/powercap/intel-rapl:*; do
    if [[ -r $z/energy_uj ]]; then
      printf '%s %s %s\n' "$(cat "$z/name")" "$(cat "$z/energy_uj")" "$(cat "$z/max_energy_range_uj")"
    fi
  done
}

[[ $EUID == 0 ]] || die "run with sudo"
cmd=${1-}
shift || true
case "$cmd" in
  show) show ;;
  apply) apply "$@" ;;
  restore) restore ;;
  rapl) rapl ;;
  discharge) discharge "$@" ;;
  *) die "usage: power-policy {show|apply|restore|rapl|discharge on|off}" ;;
esac
