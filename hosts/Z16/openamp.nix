# OpenAmp Desktop owns its engine while the window is open. Keep the old
# service data directory for routing, presets, models and MCP discovery.
{ inputs, pkgs, ... }:

let
  plugins = inputs.openamp.packages.${pkgs.stdenv.hostPlatform.system}.openamp-plugins;
in
{
  imports = [ inputs.openamp.nixosModules.default ];

  home-manager.users.k = { config, ... }: {
    home.sessionVariables.OPENAMP_DESKTOP_STATE = "${config.home.homeDirectory}/.local/state/openamp";
    home.file.".clap/OpenAmp.clap".source = "${plugins}/lib/clap/OpenAmp.clap";
    home.file.".vst3/OpenAmp.vst3".source = "${plugins}/lib/vst3/OpenAmp.vst3";
  };

  services.openamp = {
    desktopMode = true;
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
