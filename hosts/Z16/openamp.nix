# OpenAmp: live guitar host (NAM amps, cab IRs, stereo FX, touch UI).
# Source and docs: https://github.com/kadencartwright/openamp
#
# UI: "OpenAmp" in the app launcher, or http://localhost:8484 (loopback only).
# Logs: `systemctl --user status openamp-engine openamp-control`.
#
# Routing: not set here. OpenAmp remembers the connections last used (I/O
# tab, qpwgraph, pw-link) in ~/.local/state/openamp/routing.json and restores
# them after restarts and re-plugging. The module's Scarlett 2i2 defaults
# (input 1 -> in_1, line outs 1/2 <- out_1/out_2) only apply to ports that
# were never routed; delete routing.json to go back to them.
{ inputs, ... }:

{
  imports = [ inputs.openamp.nixosModules.default ];

  services.openamp = {
    enable = true;
    user = "k";

    # 48 kHz: the rate NAM captures are trained at (no model resampling), and
    # the Scarlett's. (The Mooer GE150 Pro Li, used before 2026-12-05, only
    # runs at 44.1 kHz: for it, set engine.sampleRate = 44100.)
    engine.sampleRate = 48000;
    # 64 frames = 1.33 ms per buffer at 48 kHz. If it crackles, go back to 128
    # (output on a second USB device, e.g. a headphone amp, makes PipeWire
    # resample between two clocks, which needs more headroom).
    engine.blockSize = 64;

    realtime.enable = true; # rtkit + @audio rtprio/memlock limits; adds k to audio
    # Opt-in "openamp-live" boot entry (threadirqs + performance governor);
    # only if the 60-minute xrun test fails on the normal entry.
    realtime.specialisation = false;
  };
}
