{
  lib,
  stdenv,
  fetchurl,
  squashfsTools,
  autoPatchelfHook,
  libx11,
  libxcb,
  wayland,
  vulkan-loader,
  libGL,
  libxkbcommon,
  libxcursor,
  libxrandr,
  libxi,
  libxfixes,
  libxext,
  libxrender,
  libxscrnsaver,
  libxtst,
  libxinerama,
  libdecor,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  libusb1,
  curl,
  openssl,
  xdg-utils,
  zenity,
  fribidi,
  libthai,
  dbus,
  coreutils,
}:
let
  runtime = [
    fribidi
    libthai
    dbus
    vulkan-loader
    libGL
    libxkbcommon
    libxcursor
    libxrandr
    libxi
    libxfixes
    libxext
    libxrender
    libxscrnsaver
    libxtst
    libxinerama
    libdecor
    alsa-lib
    libpulseaudio
    pipewire
    udev
    libusb1
    curl
    openssl
    wayland
    libx11
    libxcb
  ];
in
stdenv.mkDerivation rec {
  pname = "bf1943-reborn";
  version = "0.4.8.9";
  src = fetchurl {
    url = "https://github.com/TekRantGaming/Battlefield-1943-Reborn/releases/download/v${version}/BF1943-Reborn-linux-x86_64.AppImage";
    hash = "sha256-8ouENjkyiKpPstPuYy2vMFZhSdJb+5vm+/Ejy9QxYkw=";
  };
  # SDL optional dlopen probes for Steam and OpenXR. Neither is required by this client.
  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libopenxr_loader.so.1"
  ];
  nativeBuildInputs = [
    squashfsTools
    autoPatchelfHook
  ];
  buildInputs = [ stdenv.cc.cc.lib ] ++ map lib.getLib runtime;
  # SquashFS offset for this exact, hashed AppImage. No FUSE or AppImage runtime.
  unpackPhase = ''
    unsquashfs -no-progress -o 944632 -d app "$src"
  '';
  dontBuild = true;
  dontStrip = true;
  installPhase = ''
    mkdir -p "$out/bin" "$out/libexec"
    cp -r app/usr/bin "$out/libexec/1943"
    install -Dm644 app/bf1943-reborn.desktop "$out/share/applications/bf1943-reborn.desktop"
    install -Dm644 app/bf1943-reborn.png "$out/share/pixmaps/bf1943-reborn.png"
    substitute ${./launcher.sh} "$out/bin/bf1943" \
      --replace-fail '@root@' "$out/libexec/1943" \
      --replace-fail '@libs@' '${lib.makeLibraryPath runtime}' \
      --replace-fail '@tools@' '${
        lib.makeBinPath [
          coreutils
          xdg-utils
          zenity
          curl
        ]
      }'
    chmod +x "$out/bin/bf1943"
  '';
  meta = {
    homepage = "https://github.com/TekRantGaming/Battlefield-1943-Reborn";
    description = "Unofficial Linux client requiring a separately supplied Xbox 360 game";
    mainProgram = "bf1943";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
