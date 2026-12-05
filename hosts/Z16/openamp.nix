# OpenAmp: live guitar host (NAM amps, cab IRs, stereo FX, touch UI) for the
# Scarlett 2i2 (3rd gen). Source and docs: https://github.com/kadencartwright/openamp
#
# UI: http://localhost:8484 (loopback only). Plug the guitar into input 1 with
# INST on, then use the Rig tab. `systemctl --user status openamp-engine
# openamp-control` for logs.
{ inputs, ... }:

{
  imports = [ inputs.openamp.nixosModules.default ];

  services.openamp = {
    enable = true;
    user = "k";
    engine.blockSize = 64; # 32 | 64 | 128; drop to 32 once the xrun test passes
    scarlett.guitarInput = 1;
    realtime.enable = true; # rtkit + @audio rtprio/memlock limits; adds k to audio
    # Opt-in "openamp-live" boot entry (threadirqs + performance governor);
    # only if the 60-minute xrun test fails on the normal entry.
    realtime.specialisation = false;
  };
}
