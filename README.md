# NixOS Config

This repository defines NixOS systems named `Z16`, `T16`, `X1C`, `MINI`, and `pi5` using flakes, Home Manager, `disko`, and `sops-nix`.

## Build

```bash
nix flake check
nixos-rebuild build --flake .#Z16
nixos-rebuild build --flake .#T16
nixos-rebuild build --flake .#pi5
```

From the repository root, common checks are wrapped in `just`:

```bash
just check
just mini
just t16
just switch Z16
```

Installed systems also include `nh`; day-to-day rebuilds can use:

```bash
nh os switch
```

Nix garbage collection runs weekly and deletes generations older than 14 days.
Store optimization is enabled automatically.

Avahi/mDNS is enabled, so hosts should be discoverable on the LAN as names like
`Z16.local`, `T16.local`, `MINI.local`, and `pi5.local` when the local network supports it.

Desktop hosts (`Z16`, `T16`, and `X1C`) include CUPS printing, automatic network
printer discovery, and driverless USB printing. Open **Print Settings** from the
app launcher (or run `system-config-printer`) to add a printer, choose a default,
manage jobs, or print a test page. Connect to the printer's network or plug it
in over USB, then select **Add**. Prefer **IPP Everywhere / driverless** when
available; Gutenprint and HP drivers are included for older models. Some older
printers need an additional model-specific driver.

The CUPS web interface is available at <http://localhost:631>; printer sharing
and remote administration are disabled by default. **Document Scanner**
(`simple-scan`) supports compatible USB and network scanners, including
AirScan/eSCL multifunction printers.

After these changes reach `origin/main`, run `nhr` on each desktop to install
and activate the printer tools.

`pi5` is an `aarch64-linux` Raspberry Pi 5 configuration. Build it from an
aarch64 machine or a builder that can handle that target.
It currently targets a microSD boot with a plain FAT firmware partition and
plain ext4 root by label; it does not use the shared x86 LUKS/LVM `disko`
layout.

All hosts enable OpenSSH, Mosh, Tailscale, fail2ban, and Avahi/mDNS. SSH password
authentication is disabled, root SSH login is disabled, and user `k` is
authorized from `https://github.com/kadencartwright.keys`.

`MINI` is headless. It uses the headless Home Manager profile, so
GUI/window-manager dotfiles and desktop packages are not installed there.
After first boot, run `sudo tailscale up` once or provision an auth key later.

Desktop hosts include Slack and Bluetui, run the ydotool daemon, and enable
Docker with BuildKit, Buildx, and Compose. Podman remains installed for
Distrobox, while headless hosts retain the lightweight Podman-backed `docker`
compatibility command.

Desktop configuration follows the pinned `kadencartwright/dotfiles` input.
Alacritty is the active terminal; Ghostty is not installed or managed.
Quickshell is the active desktop panel, with its configuration managed directly
by Home Manager. Its Codex usage dropdown is backed by the packaged `codexbar`
command and the existing Codex CLI login.

### Ladybird browser

Desktop hosts install Ladybird from the locked `nixpkgs-unstable` input, without
changing the default browser. This is a development snapshot, not necessarily
the alpha binary published at <https://ladybird.org/download/>; expect bugs and
website compatibility issues.

Run or install it separately on x86_64 or aarch64 Linux:

```bash
nix run .#ladybird
nix profile add .#ladybird
```

After these changes reach `origin/main`, run `nhr` on each desktop to apply
the system installation. Launch **Ladybird** from the app launcher or run
`Ladybird` in a terminal.

### Meeting recorder

Desktop hosts install the pinned
[`meeting-record`](https://github.com/kadencartwright/meeting-record) flake and
expose a compact recorder control in every Quickshell bar. Idle bars show a
quiet record glyph; an active recording shows a red glyph and locally computed
elapsed time. The popup inventories available PipeWire microphones and sinks,
lets the user select each source without changing WirePlumber defaults, supports
start/pause/resume/stop, lists the 20 newest sessions, and provides detail,
play, open-folder, Notion-upload, and confirmed-delete actions.

The QML singleton is deliberately only a client. It runs short-lived
`meeting-record` commands and watches
`$XDG_RUNTIME_DIR/meeting-record/state.json`; the Go supervisor owns both
`pw-record` children in its own transient user-systemd service. As a result,
closing the popup or restarting Quickshell does not interrupt recording. The
supervisor accepts pause, resume, and stop over
`$XDG_RUNTIME_DIR/meeting-record/control.sock`, finalizes both FLAC files, and
creates a mixed `meeting.m4a` suitable for playback and upload. It
stores sessions under
`${XDG_DATA_HOME:-$HOME/.local/share}/meeting-record/`.

The same flake declaratively installs Notion's official `ntn` CLI. After a
one-time `ntn login`, configure as many named destination pages as needed. The
generated XDG config is shared by the terminal CLI and Quickshell:

```nix
services.kaden.meetingRecorder.notionDestinations = {
  team = {
    label = "Team meetings";
    parentPageId = "0123456789abcdef0123456789abcdef";
  };
  personal = {
    label = "Personal notes";
    parentPageId = "fedcba9876543210fedcba9876543210";
  };
};
```

The recording-details view offers those labels in a compact picker. Quickshell
passes only the selected stable ID to Go; `meeting-record` resolves the parent
page, streams `meeting.m4a` through `ntn files create`, creates a titled subpage,
and places the native Notion AI meeting-notes block inside it. The selected
destination, page URL, and block ID are persisted so a second click cannot
create a duplicate. Notion's current public
CLI/API exposes no calendar endpoint and does not accept an event when creating
a meeting note, so this integration intentionally does not connect to Google or
Gmail.

The same popup also has a USB voice-recorder browser. The shared laptop config
identifies the recorder by its FAT32 filesystem UUID (`5AA7-563B`) and scans its
`RECORD` directory. Opening the browser mounts the device read-only through
UDisks if necessary, then shows the WAV filename, timestamp, duration, and
upload state. A selected memo can be played locally or sent to any configured
Notion destination; Go converts it to a temporary M4A and creates the same
titled child-page/meeting-note structure without modifying the recorder.

Compositor bindings can call the service without duplicating recorder state:

```bash
qs ipc call meetingRecorder toggle
qs ipc call meetingRecorder start
qs ipc call meetingRecorder stop
qs ipc call meetingRecorder pause
qs ipc call meetingRecorder resume
qs ipc call meetingRecorder status
```

For a lifecycle check, start via IPC, note the supervisor PID with
`systemctl --user show meeting-record-supervisor.service -p MainPID`, restart
`quickshell.service`, and confirm both the PID and elapsed session remain. Stop
from the reloaded shell and inspect both FLAC files. Killing the supervisor with
SIGKILL exercises stale-state recovery; the singleton's 30-second safety
reconciliation returns the UI to idle and marks the session failed.

SSH authentication uses Home Manager's standard OpenSSH agent and regular key
files. Bitwarden remains installed as a password manager, but the dotfiles'
Bitwarden `SSH_AUTH_SOCK` override is removed from the generated Hyprland config.

Lemurs authenticates graphical logins through PAM and unlocks the GNOME login
keyring with the same password. The keyring remains the desktop Secret Service;
it does not replace the separate OpenSSH agent. If the login password changes,
run `passwd` as the logged-in user so PAM can update the `Login` keyring too.
Lemurs intentionally requires the account password instead of a fingerprint,
because fingerprint authentication cannot supply a keyring decryption password.
Use Seahorse to repair an already mismatched keyring. The `passwd` PAM control
override uses NixOS's experimental `security.pam.services.*.rules` interface;
recheck the generated PAM stack after major nixpkgs upgrades.

Home Manager installs an Omarchy-compatible theme layer backed by a pinned copy
of Omarchy's stock themes and template renderer. The initial theme is Tokyo
Night. Use `omarchy-theme list`, `omarchy-theme current`, and
`omarchy-theme set <name>` to inspect or switch themes; use
`omarchy-theme background next` to cycle the selected theme's wallpapers.
Locally authored themes can be added under `~/.config/omarchy/themes/<name>` and
background overlays under `~/.config/omarchy/backgrounds/<name>`.

On desktop hosts, the palette button in the Quickshell bar opens a scrollable
theme picker with Omarchy's previews, the selected theme, and custom-theme
badges. The same picker is available from the `Themes` section of the
`Alt+semicolon` command center. `Current System` is a Home Manager-owned custom
theme preserving the configuration's previous One Dark colors, terminal
palettes, Atom One Dark GTK/icons, and NixOS wallpaper.

The runtime theme reaches Alacritty, Kitty, Neovim, btop, Fuzzel, Hyprland,
Hyprlock, Hyprpaper, Waybar, GTK light/dark mode and icons, plus Quickshell's
central palette. Existing Alacritty windows, Neovim sessions, and the running
Quickshell bar update in place. Home Manager continues to own the application
structure while Omarchy only owns generated color files under
`~/.local/state/omarchy/current`.

Desktop hosts use Voxtype for local dictation: `Alt+G` runs `voxtype record toggle`
to start recording, then stop and transcribe. The daemon starts with the graphical
session and uses the Nix-managed full-precision Parakeet TDT 0.6B v3 ONNX model;
no separate setup is required. `packages/voxtype-bin.nix` pins upstream's prebuilt
ONNX/AVX2 daemon, audio bridge, and Quickshell launchers, avoiding local Rust and
Whisper/Vulkan compilation. Desktop CPUs must support AVX2; this package does
not include the previous Vulkan fallback.
The Quickshell bar provides recording status and transcription history, with a
separate recording overlay. Hex is no longer installed.

ChatGPT desktop launches with native Wayland via `chatgpt-flags.conf` for
native input integration. Fully quit and reopen ChatGPT after changing this setting.

Closing the laptop lid disables its internal display while an external display
is active (checked every two seconds). Opening the lid or disconnecting the last
active external display restores the internal display's previous mode, position,
and scale. The saved display layout is not overwritten. Without an external
display, the usual lid/suspend policy is unchanged.

Workspace buttons pulse red when an application on that workspace requests
attention, including supported link-activation requests. Focusing the workspace
clears urgency. Silent app updates that do not signal urgency cannot trigger it.

`Alt+Shift+T` freezes the desktop, selects a region, runs Omarchy's Tesseract
OCR settings, and copies the extracted text to the clipboard. Set
`OCR_SCREENSHOT_LANGS` (for example `eng+spa`) to override the default language;
the matching Tesseract language data must also be installed.

Fingerprint authentication is enabled for sudo and Polkit prompts. Hyprlock
uses its native parallel fprintd integration with password fallback. Enroll a
finger once with `sudo fprintd-enroll k`; the enrolled print is then available
to sudo and the lock screen.

## Battlefield 1943 Reborn on Z16

Run `nhr` on Z16 after the change reaches `origin/main`. Open **Battlefield 1943
Reborn** in the app launcher or run `bf1943`. Connect your controller before
launch. The client uses SDL3 and the laptop's Vulkan drivers.

At first start choose your language and select your own Xbox 360 package
from `5841097E/000D0000` on your console storage. See the
[upstream instructions](https://github.com/TekRantGaming/Battlefield-1943-Reborn/blob/v0.4.8.9/README.md#install-on-linux-steam-deck-and-handhelds).
Keep that file outside the repository. The Nix build needs no game data.

The game installs under `$XDG_DATA_HOME/bf1943-reborn/game` (normally
`~/.local/share/bf1943-reborn/game`). Settings, progress and logs live under
`$XDG_CONFIG_HOME/bf1943-reborn` (normally `~/.config/bf1943-reborn`).
The extracted client skips AppImage self-updates. If servers require a newer
version, update the pinned release, hash and SquashFS offset in
[the package](packages/bf1943-reborn/default.nix) and rebuild.

## Shared Photos

Z16, T16, and X1C synchronize `~/Photos` with the same Google Drive folder,
`photos-drive:Photos`. Local filesystem events trigger sync after three seconds
without changes, including changes in nested or newly created folders. Remote
changes are checked every minute, without an added random delay. These services
run while the user service manager is running. Transfers take additional time;
an already-running sync finishes before the next one starts. Changes observed
during a sync queue a follow-up run. Reading files does not trigger sync.
Each device keeps a full local copy for offline use. Additions, edits, and
deletions propagate in both directions; this includes changes made in Drive.
Offline devices catch up when connected again. Initialize devices one at a time,
letting each initial upload/download finish before starting the next.

Normal sync conflicts keep both versions with numbered `.conflict` names for
manual resolution. During the initial merge, the newer modification time wins
for matching paths; the replaced version goes to history. Deleted/replaced
cloud files move to `Photos-history/<hostname>/remote/<UTC timestamp>`.
Deleted/replaced local files move to `~/.local/share/photos-sync-history` and
are copied to `Photos-history/<hostname>/local` after successful syncs. Local
history remains available if its upload fails; a later successful run retries it.
History is outside the shared folder and is not automatically pruned, so allow
disk and Drive space for it. These copies are recovery history, not an independent
backup protected from loss of the Google account.

All regular files, including darktable sidecars, are included; symlinks are not
followed. Darktable's database outside `~/Photos` is not synchronized. Avoid
editing the same photo on multiple devices before sync completes. The local
lock prevents overlapping runs on one device; it is not a lock across computers.

On each desktop:

1. Create a personal Google OAuth client using
   [rclone's instructions](https://rclone.org/drive/#making-your-own-client-id).
   Its shared client is being retired during 2026. A personal client can be
   reused across devices. Follow the instructions for publishing the OAuth
   app so its authorization does not expire after seven days in Testing mode.
2. Run `rclone config`, create a Google Drive remote named `photos-drive`,
   enter that client ID and secret, choose the `drive.file` scope for files
   created by this app, and finish browser authorization. Use the same Google
   account and OAuth client on every device so they see the same files. Files
   uploaded separately through the Drive website may require the full `drive`
   scope instead. Keep the mutable
   `~/.config/rclone/rclone.conf` and its tokens out of Git and the Nix store.
3. After this configuration reaches `origin/main`, run `nhr` on each desktop.
4. Create the local folder and preview the initial merge:

   ```bash
   mkdir -p ~/Photos
   rclone mkdir photos-drive:Photos
   rclone about photos-drive:
   photos-sync preview
   ```

5. Initialize this device after reviewing the preview. This merges the existing
   local and cloud libraries and enables subsequent scheduled syncs:

   ```bash
   photos-sync init
   systemctl --user start --no-block photos-sync
   journalctl --user -u photos-sync -u photos-sync-local -f
   systemctl --user list-timers photos-sync
   systemctl --user status photos-sync-watch
   ```

Both automatic triggers wait for successful initialization. The recursive
inotify watcher starts when `~/Photos` exists and restarts if the folder is
replaced. A downloaded file can trigger one follow-up check; read-only checks
do not create an endless sync loop. The one-minute timer also catches changes
missed while the watcher was stopped. Sync checks for the hidden
`.photos-sync-check` file on both sides and stops if it is missing; do not remove
it. Deletions above 25% stop the run for review. Persistent bisync listings live
in `~/.local/state/photos-sync/bisync`; do not delete these or share them between
devices. Temporary failures retry on later runs, but serious failures can require
manual recovery. Inspect the journal before running `photos-sync init` again:
reinitializing merges both sides and can resurrect previously deleted files.
The job never automatically reinitializes itself. Check logs for completion;
a scheduled timer alone does not mean files have been synchronized.

To download the current shared library into a separate recovery folder:

```bash
rclone copy photos-drive:Photos ~/Photos-restored --progress
```

## Cloud Music

The Home Manager profiles include a reusable
`services.kaden.cloudMusic` module. The profile installs rclone immediately so
it is available for initial authentication. Once enabled, the module mounts a
music folder from any rclone remote at `~/Music/Cloud`, keeps a bounded VFS
playback cache under the XDG cache directory, and adds beets and Strawberry.
The mount remains disabled by default so a new machine does not start a failing
service before authentication has been configured.

Create one mutable rclone remote per Google account with `rclone config`. Keep
the generated `~/.config/rclone/rclone.conf` out of Nix because it contains and
updates OAuth tokens. Supply a personal Google OAuth client ID while creating
the remotes; [rclone's shared Google client is being retired during
2026](https://rclone.org/drive/#making-your-own-client-id). The same client ID
can be reused while each remote retains the token for its own Google account.
Then opt in from the appropriate host module, for example in
`hosts/Z16/default.nix`:

```nix
home-manager.users.k.services.kaden.cloudMusic = {
  enable = true;
  remote = "music-drive:Music";
  cacheSize = "30G";
};
```

After applying the configuration, inspect the mount with
`systemctl --user status rclone-music`. If Home Manager was activated before
the rclone config existed, create the remote and run
`systemctl --user restart rclone-music` once. Additional Google accounts are
just additional rclone remote names; the module only needs the one that owns
the music library.

The monitor/brightness pill in the Quickshell bar opens a display panel. Drag
the proportional screen tiles to arrange an extended desktop, or mirror every
screen to the selected display. Layout changes are restored at the next
Hyprland login. The separate brightness section uses the kernel backlight for
laptop panels and DDC/CI for external monitors; if an external slider is absent,
enable DDC/CI in that monitor's on-screen settings if it supports the feature.
The Blue Light Filter toggle warms all Hyprland displays to 4500 K. Its setting
is restored at the next login; switching it off restores normal colors.

## VM Test

```bash
scripts/vm-test.sh check
scripts/vm-test.sh dry-build
scripts/vm-test.sh build-vm
scripts/vm-test.sh run-vm
```

`run-vm` uses QEMU's accelerated virtio GPU when `/dev/dri/renderD128` is
available, which current Hyprland requires for a reliable graphical session.
Set `QEMU_OPTS` to override those graphical defaults. The headless VNC and
screenshot/input workflow is documented in `docs/nixos-vm-test.md`.

For an install-flow test against a disposable VM:

```bash
scripts/vm-test.sh install-vm
```

The harness copies the repository to a temp directory by default so untracked local
files are visible to Nix during development. Use `--no-copy` after committing or
staging everything if you want to evaluate the repository path directly.

By default, temp files and VM disk images live under
`~/.cache/nix-install/vm-test`, which keeps them on `/home` instead of
root-backed `/tmp`. If `/nix` is also out of space, add `--local-store`:

```bash
scripts/vm-test.sh --local-store check
scripts/vm-test.sh --local-store build-vm
```

That uses a chroot Nix store under
`~/.cache/nix-install/vm-test/nix-root`.

## Install From The NixOS ISO

Boot either the [NixOS 26.05 minimal ISO](https://channels.nixos.org/nixos-26.05/latest-nixos-minimal-x86_64-linux.iso)
or [graphical ISO](https://channels.nixos.org/nixos-26.05/latest-nixos-graphical-x86_64-linux.iso)
in UEFI mode and connect to the network (`nmtui` works for Wi-Fi). Both paths
are tested; the minimal image has lower live-environment overhead and is the
preferred installer. The installed system and Home Manager inputs are pinned
to their matching 26.05 release branches. Each x86 host has a dedicated guided
entry point suitable for a short link. These commands run as the live user and
request elevation themselves:

```bash
curl -fsSL https://raw.githubusercontent.com/kadencartwright/nix-install/main/scripts/install-z16.sh | bash
curl -fsSL https://raw.githubusercontent.com/kadencartwright/nix-install/main/scripts/install-t16.sh | bash
curl -fsSL https://raw.githubusercontent.com/kadencartwright/nix-install/main/scripts/install-x1c.sh | bash
curl -fsSL https://raw.githubusercontent.com/kadencartwright/nix-install/main/scripts/install-mini.sh | bash
```

Each script fixes its host profile, requests administrator access with `sudo`,
and then guides you through disk selection, LUKS setup, installation, and
reboot. When the installer finishes, answer `y` first and remove the USB only
after reboot has started; the minimal ISO still executes from that media. The
general installer still supports choosing a host interactively:

```bash
curl -fsSL https://raw.githubusercontent.com/kadencartwright/nix-install/main/scripts/install-nixos.sh \
  | bash
```

`pi5` remains deliberately separate. Its profile expects Raspberry Pi firmware
on a FAT microSD partition and does not import the encrypted x86 Disko layout.
`scripts/install-pi5.sh` therefore exits without touching a disk until this
flake exports and tests a bootable Pi 5 SD image.

It guides you through choosing the host and target disk, displays the complete
destructive install plan, and requires you to type a host-specific erase
confirmation. The target must have a stable `/dev/disk/by-id` name. Advanced or
repeatable installs can still preselect values:

```bash
curl -fsSL https://raw.githubusercontent.com/kadencartwright/nix-install/main/scripts/install-nixos.sh \
  | env HOST=T16 DISK=/dev/disk/by-id/<explicit-disk-id> REF=main bash
```

The installer then uses a staged flow that works from the ISO:

- clones this repo to a temporary `/tmp/nix-install.*` directory
- collects the LUKS passphrase without echoing it and writes it to a temporary
  mode-0600 file in `/run`
- patches the temporary `disko` config to use `DISK` and that one-time key file
- runs `disko` to wipe, format, and mount the target disk at `/mnt`
- verifies TPM 2.0 before erasing the disk, enrolls a TPM-backed LUKS2 token
  bound to PCR 7, verifies the token, and only then removes the temporary key
  file; the passphrase keyslot is retained as the recovery path
- creates up to 8 GiB of temporary swap inside the encrypted target filesystem
  so package builds do not depend solely on the live ISO's RAM-backed overlay;
  the swap file is disabled and removed when installation finishes
- runs `nixos-install` so the full system builds into `/mnt/nix/store` on the
  target disk instead of the ISO's RAM-backed `/nix/store`

Pin both the raw script URL and `REF` to a commit when installing real hardware.

Manual fallback:

```bash
git clone https://github.com/kadencartwright/nix-install /tmp/nix-install
cd /tmp/nix-install
HOST=X1C
DISK=/dev/disk/by-id/<explicit-disk-id>
LUKS_KEY_FILE="$(sudo mktemp /run/nix-install-luks-key.XXXXXXXX)"
read -r -s -p 'New LUKS passphrase: ' LUKS_PASSPHRASE
printf '\n'
printf '%s' "$LUKS_PASSPHRASE" | sudo tee "$LUKS_KEY_FILE" >/dev/null
sudo chmod 600 "$LUKS_KEY_FILE"
unset LUKS_PASSPHRASE
sudo sed -i "s#/dev/disk/by-id/replace-me#${DISK}#" hosts/common/disko.nix
sudo sed -i "s#/tmp/secret.key#${LUKS_KEY_FILE}#" hosts/common/disko.nix

sudo nix --extra-experimental-features 'nix-command flakes' \
  run github:nix-community/disko/de5708739256238fb912c62f03988815db89ec9a -- \
  --mode destroy,format,mount \
  --flake /tmp/nix-install#${HOST} \
  --root-mountpoint /mnt \
  --yes-wipe-all-disks \
  --no-deps

LUKS_DEVICE="$(lsblk -nrpo NAME,PARTLABEL "$(readlink -f "$DISK")" \
  | awk '$2 == "disk-main-cryptroot" { print $1 }')"
sudo systemd-cryptenroll \
  --unlock-key-file="$LUKS_KEY_FILE" \
  --tpm2-device=auto \
  --tpm2-pcrs=7 \
  "$LUKS_DEVICE"

sudo rm -f -- "$LUKS_KEY_FILE"
unset LUKS_KEY_FILE LUKS_PASSPHRASE

sudo nixos-install \
  --flake /tmp/nix-install#${HOST} \
  --no-root-passwd \
  --max-jobs 1 \
  --cores 2 \
  --option experimental-features 'nix-command flakes'
```

The LUKS password is supplied to `disko` through the temporary key file and is
kept as a recovery keyslot after TPM enrollment. Set `TPM_LUKS_UNLOCK=0` only
when deliberately installing on a machine without TPM 2.0; that installation
will require the passphrase at every boot. PCR 7 reflects the firmware Secure
Boot policy. TPM unlock still removes the routine prompt when Secure Boot is
off, but it does not provide strong boot-chain tamper resistance in that state;
changing the firmware or Secure Boot policy can require the retained recovery
passphrase. User `k` is provisioned by the flake config; after first boot, use
your SSH key or console login path for that host.

## Battery preservation

Z16, T16, and X1C use a 95% charge cap and start charging below 90%.
The firmware controls charging; these limits do not deliberately discharge the
battery. Unsupported batteries are skipped. The battery popup shows the active
cap and battery health, and provides a **Charge to full for travel** button.

You can also run `sudo battery-charge full` while plugged in, or
`sudo battery-charge default` to restore the configured limit. The temporary
full-charge override resets on unplugging or rebooting. A power-supply event
handler and a 30-second timer keep the limits applied, including after resume.

Per-host limits can be changed with `hardware.batteryCare.startThreshold` and
`hardware.batteryCare.stopThreshold`. Once changes are committed to `origin/main`,
run `nhr` on each laptop to apply them.
