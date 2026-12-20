{ pkgs, pkgsUnstable, ... }:

let
  chromiumDark = pkgs.symlinkJoin {
    name = "chromium-dark";
    paths = [ pkgs.chromium ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram "$out/bin/chromium" --add-flags "--force-dark-mode"
    '';
  };
  displayControl = import ../../packages/display-control.nix { inherit pkgs pkgsUnstable; };
  ocrScreenshot = pkgs.writeShellApplication {
    name = "ocr-screenshot";
    runtimeInputs = [
      pkgs.grim
      pkgs.libnotify
      pkgs.slurp
      pkgs.tesseract
      pkgs.wl-clipboard
      pkgsUnstable.hyprpicker
    ];
    text = ''
      picker_pid=""
      cleanup() {
        if [[ -n "$picker_pid" ]]; then
          kill "$picker_pid" 2>/dev/null || true
        fi
      }
      trap cleanup EXIT

      # Freeze the desktop while slurp is selecting a region. Keep the picker
      # alive until grim has captured so moving content cannot shift under it.
      hyprpicker -r -z >/dev/null 2>&1 &
      picker_pid=$!
      sleep 0.1
      selection=$(slurp 2>/dev/null || true)
      [[ -n "$selection" ]] || exit 0

      text=$(grim -g "$selection" - | tesseract stdin stdout \
        --oem 1 --psm 6 -l "''${OCR_SCREENSHOT_LANGS:-eng}" --dpi 300 \
        -c preserve_interword_spaces=1 2>/dev/null) || exit 1
      [[ -n "$text" ]] || exit 1

      printf '%s' "$text" | wl-copy
      notify-send -i edit-copy "Screenshot text copied" \
        "Paste it with your normal clipboard shortcut."
    '';
  };
in
{
  # Closing a docked laptop should leave the external display/session running.
  services.logind.settings.Login.HandleLidSwitchDocked = "ignore";

  programs.hyprland = {
    enable = true;
    package = pkgsUnstable.hyprland;
    portalPackage = pkgsUnstable.xdg-desktop-portal-hyprland;
  };

  programs.chromium = {
    enable = true;
    extensions = [
      "nngceckbapebfimnlniiiahkandclblb" # Bitwarden Password Manager
    ];
  };

  environment.systemPackages =
    (with pkgs; [
      alacritty
      bemoji
      bitwarden-desktop
      brightnessctl
      chromiumDark
      displayControl
      fuzzel
      gnome-keyring
      grim
      libnotify
      networkmanagerapplet
      nwg-displays
      nwg-look
      ocrScreenshot
      pavucontrol
      playerctl
      pulsemixer
      qpwgraph
      slurp
      spotify
      spotify-player
      swaynotificationcenter
      thunar
      waybar
      quickshell
      wl-clipboard
      wl-screenrec
      xdg-utils
    ])
    ++ (with pkgsUnstable; [
      hypridle
      hyprlock
      hyprpaper
      hyprpolkitagent
      hyprpicker
      hyprshot
      hyprsunset
    ]);

  services.gnome.gnome-keyring.enable = true;
  hardware.i2c.enable = true;
  # Lemurs sessions do not receive logind's seat-based uaccess ACLs, so grant
  # the interactive user explicit access for external-monitor DDC/CI control.
  users.users.k.extraGroups = [ "i2c" ];
  services.udev.packages = [ pkgs.brightnessctl ];
  services.gvfs.enable = true;
  services.tumbler.enable = true;
  programs.xfconf.enable = true;
}
