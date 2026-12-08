{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  alsa-lib,
  libnotify,
  pulseaudio,
  which,
  wl-clipboard,
  wtype,
  dotool,
  xclip,
  xdotool,
  # transcribe.cpp worker for GGUF models; voxtype looks for it next to itself.
  ggufWorker,
}:

let
  version = "1.3.2";
  fetchBinary =
    variant: hash:
    fetchurl {
      url = "https://github.com/peteonrails/voxtype/releases/download/v${version}/voxtype-${version}-linux-x86_64-${variant}";
      inherit hash;
    };
  daemon = fetchBinary "onnx-avx2" "sha256-r/geYD5/i0MI0Oz9oUQ9Jm4zRIm/ASlIZafXB35iEWc=";
  audioBridge = fetchBinary "audio-bridge" "sha256-Xc4QLxE0Fjw1h9QnPzbH0rZ0zZ/zM1hIyYYET1KFLr0=";
  osd = fetchBinary "osd" "sha256-TWCUYiogfqTgHg2p6cx8kKPPG4hARaO+lMH6AWW0qLw=";
  osdQuickshell = fetchBinary "osd-quickshell" "sha256-mTu+CQ/6NxdRQ2cAbgtTIiGV2+Weu8UIRAela0SVFug=";
in
stdenv.mkDerivation {
  pname = "voxtype-bin";
  inherit version;
  dontUnpack = true;
  dontBuild = true;
  dontStrip = true;

  nativeBuildInputs = [ autoPatchelfHook makeWrapper ];
  buildInputs = [ stdenv.cc.cc.lib alsa-lib ];

  # Upstream's ONNX/AVX2 release statically includes ONNX Runtime. Only the
  # small GGUF worker is compiled locally (see ./voxtype-gguf-worker).
  installPhase = ''
    runHook preInstall
    install -Dm755 ${daemon} "$out/bin/voxtype"
    install -Dm755 ${audioBridge} "$out/bin/voxtype-audio-bridge"
    install -Dm755 ${osd} "$out/bin/voxtype-osd"
    install -Dm755 ${osdQuickshell} "$out/bin/voxtype-osd-quickshell"
    ln -s ${lib.getExe ggufWorker} "$out/bin/voxtype-gguf-worker"
    runHook postInstall
  '';

  postFixup = ''
    wrapProgram "$out/bin/voxtype" \
      --prefix PATH : "$out/bin:${lib.makeBinPath [ libnotify pulseaudio which wl-clipboard wtype dotool xclip xdotool ]}"
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/voxtype" --version
    "$out/bin/voxtype-audio-bridge" --version
    "$out/bin/voxtype-osd" --version
    "$out/bin/voxtype-osd-quickshell" --version
    runHook postInstallCheck
  '';

  meta = {
    description = "Prebuilt Voxtype (ONNX build plus a local GGUF worker, AVX2 required)";
    homepage = "https://github.com/peteonrails/voxtype";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "voxtype";
  };
}
