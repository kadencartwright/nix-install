{ lib, osConfig, ... }:

let
  host = osConfig.networking.hostName;
in
{
  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;
    # `nix shell` does not set IN_NIX_SHELL. Capture its direct store paths
    # before imported dotfiles and version managers prepend their own paths.
    envExtra = lib.mkBefore ''
      typeset -ga _nix_inherited_bins
      _nix_inherited_bins=( "''${(@M)path:#/nix/store/*/bin}" )
    '';
    initContent = lib.mkAfter ''
      nhos() { nh os switch github:kadencartwright/nix-install/main#${host} -- --option tarball-ttl 0 "$@"; }
      nhr() { nhos "$@"; }

      # Keep explicit Nix packages ahead of startup-configured tools.
      path=( "''${_nix_inherited_bins[@]}" "''${path[@]}" )
      typeset -U path

      # Do not let fnm's directory-change hook replace a Nix-provided Node.
      _nix_has_node=0
      for _nix_bin in "''${_nix_inherited_bins[@]}"; do
        if [[ -x "$_nix_bin/node" ]]; then
          _nix_has_node=1
          break
        fi
      done
      if (( ! _nix_has_node )) && command -v fnm >/dev/null 2>&1; then
        eval "$(fnm env --use-on-cd --shell zsh)"
      fi
      unset _nix_inherited_bins _nix_has_node _nix_bin
    '';
  };

  programs.starship.enable = true;
  programs.zoxide.enable = true;
}
