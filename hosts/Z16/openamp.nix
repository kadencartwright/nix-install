# OpenAmp: live guitar host (NAM amps, cab IRs, stereo FX, touch UI).
# Source and docs: https://github.com/kadencartwright/openamp
#
# UI: "OpenAmp" in the app launcher, or http://localhost:8484 (loopback only).
# Logs: `systemctl --user status openamp-engine openamp-control`.
#
# Routing: guitar from the Focusrite Scarlett 2i2 (input 1, set to INST);
# out_1/out_2 to the KINMAX KM-HA03 headphone amp. The two are separate USB
# devices with their own clocks, so PipeWire resamples one to the other
# (adaptively); if that ever drops out, use the Scarlett's own line outs
# (the module's default routing) instead.
{ inputs, ... }:

{
  imports = [ inputs.openamp.nixosModules.default ];

  services.openamp = {
    enable = true;
    user = "k";

    # 48 kHz: the rate NAM captures are trained at (no model resampling), and
    # the Scarlett's. (The Mooer GE150 Pro Li, used before 2026-12-05, only
    # runs at 44.1 kHz: for it, set engine.sampleRate = 44100 and route to
    # "GE150Pro.*:capture_FL" / "GE150Pro.*:playback_FL|FR".)
    engine.sampleRate = 48000;
    # 64 frames = 1.33 ms per buffer at 48 kHz. If it crackles (the Scarlett
    # and the KM-HA03 run on separate clocks, so PipeWire resamples between
    # them), go back to 128.
    engine.blockSize = 64;

    # A `~` spec is one POSIX regex, matched against JACK port names.
    engine.connectInputs = [ "~Scarlett.*:capture_(FL|AUX0)$" ];
    engine.connectOutputs = [
      "~KINMAX_KM_HA03.*:playback_FL$"
      "~KINMAX_KM_HA03.*:playback_FR$"
    ];

    realtime.enable = true; # rtkit + @audio rtprio/memlock limits; adds k to audio
    # Opt-in "openamp-live" boot entry (threadirqs + performance governor);
    # only if the 60-minute xrun test fails on the normal entry.
    realtime.specialisation = false;
  };
}
