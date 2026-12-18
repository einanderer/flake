{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  autoPatchelfHook,
  makeWrapper,
  python3,
}:

# Strata (Niko1221/Strata) with the engine upstream releases for the RX 6000
# cards (gfx1030 / gfx1031 / gfx1032): the main `strata` engine in the shape
# that runs Qwen4-35B-A3B, with its own ROCm beside it, and the Python server
# from the same release's source. strata-prepare converts a .strata tier for
# that engine (static/strata-prepare.py).
let
  version = "0.2.33";
  engineVersion = "0.1.83";
  engine = fetchurl {
    url = "https://github.com/Niko1221/Strata/releases/download/v${version}/strata-q4-lite-${engineVersion}-linux-x86_64-hip-rx6000.tar.gz";
    hash = "sha256-QQdXWvg2eefc5Hvbson4ghpP831UI/SBNyjpXXiYa50=";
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
    hash = "sha256-FDaoW9R0OmXOpItJUHw4pEuYBhMrSedDLF4ggmIyowU=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  # Everything else the engine links is in its own directory.
  buildInputs = [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;

  # The conversion tools look for gguf-py at ../engine/third_party from
  # terminal/, so both keep their places under share/strata.
  installPhase = ''
    runHook preInstall

    mkdir -p $out/libexec/strata $out/share/strata/engine/third_party
    tar -xzf ${engine} -C $out/libexec/strata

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
    description = "Strata's released engine for Radeon RX 6000 cards and its OpenAI-compatible server";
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
