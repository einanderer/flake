{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  ninja,
  makeWrapper,
  python3,
  rocmPackages,
  # HIP code objects to compile. gfx1030 = RX 6800 / 6900 / 6950 XT (RDNA2).
  gpuTargets ? [ "gfx1030" ],
}:

# Strata (Niko1221/Strata) for AMD cards, built from source: the two shape
# engines that run models held entirely or mostly on a 16 GB card
# (strata-q4-lite: Qwen4-35B-A3B .strata packs, strata-inkling: Inkling-2-Mini)
# and the Python server that puts an OpenAI-compatible API in front of one of
# them. Upstream ships these as prebuilt component downloads; none of that runs
# from the Nix store, so the engines are compiled here against nixpkgs' ROCm.
let
  archs = lib.concatStringsSep ";" gpuTargets;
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
  hipFlags = [
    "-G Ninja"
    "-DCMAKE_BUILD_TYPE=Release"
    "-DCMAKE_HIP_COMPILER_ROCM_ROOT=${rocmPackages.clr}"
  ];
in
stdenv.mkDerivation {
  pname = "strata-hip";
  version = "0.1.75.2-unstable-2026-12-05";

  src = fetchFromGitHub {
    owner = "Niko1221";
    repo = "Strata";
    rev = "209be8e612f987e3f1ccb76f74e2dd16368106eb";
    hash = "sha256-SlF32byL3/v2y9EG4zlgAv9kLYD/lX5vOJbklKYkipg=";
  };

  nativeBuildInputs = [
    cmake
    ninja
    makeWrapper
  ];

  buildInputs = with rocmPackages; [
    clr
    hipblas
    hipblas-common
    rocblas
    hipblaslt
  ];

  # Two CMake projects (engine/ and engine/src/q4lite), configured by hand.
  dontUseCmakeConfigure = true;

  env = {
    HIP_PLATFORM = "amd";
    HIP_COMPILER = "clang";
    HIP_RUNTIME = "rocclr";
    ROCM_PATH = "${rocmPackages.clr}";
    HIP_PATH = "${rocmPackages.clr}";
    # CMake's HIP language reads the compiler from HIPCXX.
    HIPCXX = "${rocmPackages.clr.hipClangPath}/clang++";
  };

  # Prompt batches on RDNA2: the routed experts, the dense projections and the
  # GDN chunk scan with fewer memory accesses per multiply-accumulate. Results
  # equal the unpatched engine bit for bit. Not upstream yet.
  #
  # Prompt-end checkpoint of strata-q4-lite: upstream PR #9153, ported to this
  # commit. Off unless STRATA_Q4_PROMPT_CKPT=1 (set for the units in ai.nix).
  # Drop it once the pinned commit has the PR.
  patches = [
    ../../static/strata-rdna2-prefill.patch
    ../../static/strata-q4lite-prompt-ckpt.patch
  ];

  # serve passes --ram-reserve-mib to strata-q4-lite only when an installed
  # component manifest reports engine 0.1.75 or newer. A source build has no
  # manifest; this engine is 0.1.75.2 and takes the flag.
  #
  # serve drops --kv-init-cells, which the engine takes: it is missing from
  # the list of flags serve passes on (upstream PR #9147).
  postPatch = ''
    substituteInPlace terminal/strata_control/qwen4_family.py \
      --replace-fail 'STRATA_BUILD_FLAG_READY["ram_reserve"] = False' \
                     'STRATA_BUILD_FLAG_READY["ram_reserve"] = True' \
      --replace-fail 'STRATA_SERVE_FLAGS["--ram-reserve-mib"] = 1' \
                     'STRATA_SERVE_FLAGS["--ram-reserve-mib"] = 1; STRATA_SERVE_FLAGS["--kv-init-cells"] = 1'
  '';

  buildPhase = ''
    runHook preBuild

    cmake -S engine -B build-hip ${lib.concatStringsSep " " hipFlags} \
      -DSTRATA_ENABLE_HIP=ON -DSTRATA_ENABLE_CUDA=OFF -DSTRATA_BUILD_TESTS=OFF \
      "-DCMAKE_HIP_ARCHITECTURES=${archs}"
    cmake --build build-hip --target strata-inkling -j "$NIX_BUILD_CORES"

    cmake -S engine/src/q4lite -B build-q4lite ${lib.concatStringsSep " " hipFlags} \
      -DQ4LITE_HIP=ON "-DQ4LITE_HIP_ARCH=${archs}" -DQ4LITE_VENDORED_ZSTD=ON
    cmake --build build-q4lite --target strata-q4-lite -j "$NIX_BUILD_CORES"

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    install -Dm755 -t $out/bin build-hip/src/inkling2/strata-inkling build-q4lite/strata-q4-lite

    mkdir -p $out/share/strata
    cp -r terminal $out/share/strata/terminal
    rm -rf $out/share/strata/terminal/{tests,bench}
    makeWrapper ${pythonEnv}/bin/python $out/bin/strata-server \
      --add-flags "$out/share/strata/terminal/serve/server.py --engine strata"

    runHook postInstall
  '';

  meta = {
    description = "Strata inference engines for AMD Radeon (HIP) and their OpenAI-compatible server";
    homepage = "https://github.com/Niko1221/Strata";
    license = lib.licenses.mit;
    mainProgram = "strata-server";
    platforms = [ "x86_64-linux" ];
  };
}
