{
  lib,
  rustPlatform,
  fetchFromGitHub,
  cmake,
}:

# Voxtype's out-of-process GGUF worker, rebuilt against transcribe.cpp 0.6.0.
# Upstream 1.3.2 pins transcribe-cpp 0.2.3, which rejects the cohere_v2
# architecture of Cohere Transcribe 2.0. The worker source is unchanged; only
# the pin moves. The prebuilt voxtype daemon finds it next to itself.
# Drop this once upstream ships a worker on transcribe-cpp >= 0.6.0.
rustPlatform.buildRustPackage {
  pname = "voxtype-gguf-worker";
  version = "1.3.2-transcribe-cpp-0.6.0";

  src = fetchFromGitHub {
    owner = "peteonrails";
    repo = "voxtype";
    rev = "v1.3.2";
    hash = "sha256-PtnVXhyOqUb11bmpwGBY9l5e3fDbkPQfDr7/lHaplZ0=";
  };

  cargoRoot = "crates/gguf-worker";
  buildAndTestSubdir = "crates/gguf-worker";
  cargoLock.lockFile = ./Cargo.lock;

  # Build the worker as its own workspace so cargo never resolves the whole
  # voxtype package. The dev-dependency on voxtype is only for upstream tests.
  postPatch = ''
    manifest=crates/gguf-worker/Cargo.toml
    substituteInPlace "$manifest" \
      --replace-fail 'transcribe-cpp = { version = "=0.2.3"' 'transcribe-cpp = { version = "=0.6.0"'
    sed -i '/^\[dev-dependencies\]/,/^$/d' "$manifest"
    printf '\n[workspace]\n' >> "$manifest"
    cp ${./Cargo.lock} crates/gguf-worker/Cargo.lock
  '';

  nativeBuildInputs = [ cmake ];
  dontUseCmakeConfigure = true;

  # ggml defaults to -march=native on Linux. Pin the same AVX2 floor as the
  # prebuilt onnx-avx2 daemon so the result does not depend on the builder.
  env.TRANSCRIBE_CMAKE_ARGS = lib.concatStringsSep " " [
    "-DGGML_NATIVE=OFF"
    "-DGGML_AVX=ON"
    "-DGGML_AVX2=ON"
    "-DGGML_FMA=ON"
    "-DGGML_F16C=ON"
    "-DGGML_BMI2=ON"
  ];

  # The worker's unit tests need the voxtype dev-dependency and real models.
  doCheck = false;

  meta = {
    description = "Voxtype GGUF worker built against transcribe.cpp 0.6.0 (Cohere Transcribe 2.0)";
    homepage = "https://github.com/peteonrails/voxtype";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "voxtype-gguf-worker";
  };
}
