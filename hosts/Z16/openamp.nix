# OpenAmp: live guitar host (NAM amps, cab IRs, stereo FX, touch UI).
# Source and docs: https://github.com/kadencartwright/openamp
#
# UI: "OpenAmp" in the app launcher, or http://localhost:8484 (loopback only).
# Logs: `systemctl --user status openamp-engine openamp-control`.
#
# Interfaces: whichever is plugged in gets auto-connected (guitar -> in_1,
# out_1/out_2 -> its outputs):
#   - Mooer GE150 Pro Li (USB, fixed 44.1 kHz). Use a patch with its own
#     amp/cab off so OpenAmp gets the clean guitar.
#   - Focusrite Scarlett 2i2 3rd gen, guitar in input 1 set to INST.
{ inputs, ... }:

{
  imports = [ inputs.openamp.nixosModules.default ];

  services.openamp = {
    enable = true;
    user = "k";

    # The GE150 only runs at 44.1 kHz. Running the graph at its rate avoids
    # PipeWire resampling the USB stream (which dropped out ~1/s at 64 frames
    # and ~5/min at 128); NAM captures still run at their 48 kHz training
    # rate behind OpenAmp's resampler (~0.6 ms). Measured 2026-12-05 at
    # 44.1 kHz: 128 frames clean over 30 s, 64 frames 1 xrun in 30 s.
    # The Scarlett is pinned to the same rate when it is the one plugged in.
    engine.sampleRate = 44100;
    engine.blockSize = 128;

    # A `~` spec is one POSIX regex (its own `|` included); first match wins.
    engine.connectInputs = [ "~(Scarlett.*:capture_(FL|AUX0)|GE150Pro.*:capture_FL)$" ];
    engine.connectOutputs = [
      "~(Scarlett.*:playback_(FL|AUX0)|GE150Pro.*:playback_FL)$"
      "~(Scarlett.*:playback_(FR|AUX1)|GE150Pro.*:playback_FR)$"
    ];

    realtime.enable = true; # rtkit + @audio rtprio/memlock limits; adds k to audio
    # Opt-in "openamp-live" boot entry (threadirqs + performance governor);
    # only if the 60-minute xrun test fails on the normal entry.
    realtime.specialisation = false;
  };
}
