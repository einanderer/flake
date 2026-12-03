{
  stdenv,
  lib,
  fetchurl,
  autoPatchelfHook,
  rocmPackages,
  openssl,
}:

# PrismML llama.cpp fork, prebuilt for Linux x64 with ROCm 7.2. Needed for the
# PQ2_0 and PTQ1_0 packings and the MTP draft head; upstream llama.cpp refuses
# them as unknown types. The archive ships libggml-hip.so next to the binaries,
# and ggml loads backends from the executable's directory, so everything is
# installed into $out/bin.
stdenv.mkDerivation rec {
  pname = "llama-cpp-prism";
  version = "b12232-f702476";

  src = fetchurl {
    url = "https://github.com/PrismML-Eng/llama.cpp/releases/download/prism-${version}/llama-prism-${version}-bin-ubuntu-rocm-7.2-x64.tar.gz";
    hash = "sha256-7YRKo8CELntNsQIlbSTIwl/oxvUuOCajU+04Eurfg4U=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [
    rocmPackages.clr
    rocmPackages.rocblas
    rocmPackages.hipblas
    rocmPackages.hipblaslt
    openssl
    stdenv.cc.cc.lib
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    mkdir -p $out/bin
    cp -a . $out/bin/
    rm -f $out/bin/LICENSE

    runHook postInstall
  '';

  meta = {
    description = "PrismML llama.cpp fork (PQ2_0/PTQ1_0 packings, MTP drafting), ROCm 7.2 build";
    homepage = "https://github.com/PrismML-Eng/llama.cpp";
    license = lib.licenses.mit;
    mainProgram = "llama-server";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
