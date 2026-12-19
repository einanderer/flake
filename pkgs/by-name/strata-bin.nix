{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  autoPatchelfHook,
  makeWrapper,
  python3,
}:

# Strata (Niko1221/Strata) with the engines upstream releases for the RX 6000
# cards (gfx1030 / gfx1031 / gfx1032): the main `strata` engine in the shape
# that runs Qwen4-35B-A3B and `strata-inkling` for Inkling-2-Mini, each with
# its own ROCm beside it, and the Python server from the release's source.
# strata-prepare converts a .strata tier for the main engine
# (static/strata-prepare.py).
let
  version = "0.2.35";
  engineVersion = "0.1.85";
  engine = fetchurl {
    url = "https://github.com/Niko1221/Strata/releases/download/v${version}/strata-q4-lite-${engineVersion}-linux-x86_64-hip-rx6000.tar.gz";
    hash = "sha256-xAlYIIDse2yELH3eFf9/zZnDRDh70cKXXTXK0gczZ7E=";
  };
  # The newest strata-inkling upstream's feed of this release names for these
  # cards; it was not rebuilt since 0.2.33.
  inklingEngine = fetchurl {
    url = "https://github.com/Niko1221/Strata/releases/download/v0.2.33/strata-inkling-0.1.83-linux-x86_64-hip-rx6000.tar.gz";
    hash = "sha256-GKoHP9MOepTx4EEFNLBC3IHjdepy76snPDn8udBlE6M=";
  };
  # terminal/requirements.txt, in nixpkgs' versions.
  pythonEnv = python3.withPackages (
    ps: with ps; [
      numpy
      jinja2
      regex
      pyyaml
      tqdm
      requests
      pillow
      psutil
      zstandard
      truststore
    ]
  );
in
stdenv.mkDerivation {
  pname = "strata-bin";
  inherit version;

  src = fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    tag = "v${version}";
    hash = "sha256-bp+aKZLT3U07ir1NUPDi9M4LKriXSrNRis7QZAyBzLk=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  # Everything else an engine links is in its own directory.
  buildInputs = [ stdenv.cc.cc.lib ];

  # The two archives carry the same ROCm library names. Patched in one run,
  # either engine would be pointed at the other one's copies.
  dontAutoPatchelf = true;
  postFixup = ''
    autoPatchelf -- $out/libexec/strata
    autoPatchelf -- $out/libexec/strata-inkling
  '';

  dontConfigure = true;
  dontBuild = true;

  # Each engine archive keeps its own directory, as upstream installs them:
  # the server reads BUILD.json beside the program it starts.
  #
  # The conversion tools look for gguf-py at ../engine/third_party from
  # terminal/, so both keep their places under share/strata.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/libexec/strata $out/libexec/strata-inkling $out/share/strata/engine/third_party
    tar -xzf ${engine} -C $out/libexec/strata
    tar -xzf ${inklingEngine} -C $out/libexec/strata-inkling

    cp -r terminal $out/share/strata/terminal
    rm -rf $out/share/strata/terminal/{tests,bench}
    cp -r engine/third_party/strata-gguf-py $out/share/strata/engine/third_party/
    install -Dm644 ${../../static/strata-prepare.py} $out/share/strata/prepare.py

    makeWrapper ${pythonEnv}/bin/python $out/bin/strata-server \
      --add-flags "$out/share/strata/terminal/serve/server.py --engine strata"
    makeWrapper ${pythonEnv}/bin/python $out/bin/strata-prepare \
      --add-flags "$out/share/strata/prepare.py --terminal $out/share/strata/terminal --exe $out/libexec/strata/strata"

    runHook postInstall
  '';

  meta = {
    description = "Strata's released engines for Radeon RX 6000 cards and their OpenAI-compatible server";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    mainProgram = "strata-server";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = with lib.sourceTypes; [
      binaryNativeCode
      fromSource
    ];
  };
}
