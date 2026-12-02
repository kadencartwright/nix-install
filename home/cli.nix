{
  inputs,
  lib,
  pkgs,
  pkgsUnstable,
  isDesktop ? false,
  ...
}:

let
  platformSystem = pkgs.stdenv.hostPlatform.system;
  chatgptVersion = "26.1123.92249";
  codex = pkgsUnstable.callPackage ../packages/codex.nix { };
  # Pin the release manifest while retaining nixpkgs' native binary packaging.
  claudeCode = pkgsUnstable.claude-code.override {
    manifest = {
      version = "2.1.334";
      platforms = {
        linux-x64 = {
          binary = "claude.zst";
          checksum = "6e9a33ea03db155d11eeb65ce30ae18067247dc47115499cbc1c3fd769759b35";
        };
        linux-arm64 = {
          binary = "claude.zst";
          checksum = "35f12a8209b1e961e9517f080ac2bb2b182c9f22c73c4e558fb9c63a1df4a44c";
        };
      };
    };
  };
  herdr = pkgs.callPackage ../packages/herdr.nix { };
  tm = pkgs.callPackage ../packages/tm.nix {
    tm-src = inputs.tm;
  };
  openaiChatgptDesktop =
    inputs.openai-chatgpt-desktop-nix.packages.${platformSystem}.default.overrideAttrs
      (oldAttrs: {
        version = chatgptVersion;
        src = pkgs.fetchurl {
          url = "https://persistent.oaistatic.com/codex-app-prod/linux/deb/pool/main/c/chatgpt/chatgpt_${chatgptVersion}_amd64.deb";
          hash = "sha256-n+1/BO4GwbuWSXotT7c3seycEXsVXm58g2XSE5a0ZxE=";
        };
        # New releases omit the bundled Tectonic binary (and its bin directory).
        # Keep the upstream replacement symlink at the path the plugin probes.
        installPhase =
          builtins.replaceStrings
            [ ''rm "$out/lib/chatgpt/resources/plugins/openai-bundled/plugins/latex/bin/tectonic"'' ]
            [ ''mkdir -p "$out/lib/chatgpt/resources/plugins/openai-bundled/plugins/latex/bin"
rm -f "$out/lib/chatgpt/resources/plugins/openai-bundled/plugins/latex/bin/tectonic"'' ]
            oldAttrs.installPhase;
      });
  pi = inputs.pi.packages.${platformSystem}.default;
  portmux = inputs.portmux.packages.${platformSystem}.default;
  t3 = pkgsUnstable.callPackage ../packages/t3-cli { inherit codex; };
  t3code = pkgsUnstable.callPackage ../packages/t3code.nix { inherit codex; };
in

{
  home.packages = with pkgs; [
    awscli2
    bat
    bubblewrap
    btop
    atuin
    eza
    fd
    fnm
    fzf
    gh
    jq
    lazygit
    nodejs
    pass
    ripgrep
    tmux
    zoxide
  ] ++ [ pi ]
  ++ [ codex ]
  ++ [ claudeCode ]
  ++ [ herdr ]
  ++ [ portmux ]
  ++ lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [
    t3
    t3code
  ]
  ++ lib.optional pkgs.stdenv.hostPlatform.isx86_64 openaiChatgptDesktop
  ++ [
    tm
  ];

  # Use native Wayland for desktop input integration.
  xdg.configFile."chatgpt-flags.conf" = lib.mkIf (isDesktop && pkgs.stdenv.hostPlatform.isx86_64) {
    text = ''
      --ozone-platform=wayland
    '';
  };

  xdg.configFile."tm/config.toml".source = "${inputs.dotfiles}/tm/config.toml";

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };
}
