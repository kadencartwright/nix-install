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

    # 128 frames: the GE150 only runs at 44.1 kHz, so PipeWire resamples it to
    # the 48 kHz graph, and at 64 frames that drops out about once a second.
    # (Measured 2026-12-05: 64 -> ~1 xrun/s, 128 -> ~5 xruns/min.) Native
    # 44.1 kHz support in OpenAmp is in progress; it was clean at 128.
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
