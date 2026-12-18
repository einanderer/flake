{
  config,
  lib,
  pkgs,
  packages,
  ...
}:
let
  cfg = config.anderer.os.workstation;
  inherit (lib) mkIf;
  aiPackages = [
    pkgs.pi-coding-agent
    pkgs.omp
  ];
  # Plain directory in the user's home, so models are managed without sudo.
  # The service sees it read-only at servedDir via BindReadOnlyPaths. The home
  # is 0700, so the dynamic user cannot traverse to modelDir itself.
  modelDir = "/home/anderer/llama-models";
  servedDir = "/var/lib/llama-cpp/gguf";

  # Strata: one server process per model, from packages.strata-bin (upstream's
  # released engine) or packages.strata-hip (built from source). Same pattern
  # as above: models in a plain directory in the home, bound read-only into
  # the service's state directory.
  strataModelDir = "/home/anderer/strata-models";
  strataServedDir = "/var/lib/strata/models";
  strataBase = {
    cwd = "/var/lib/strata";
    backend = "hip";
    lib_dirs = [ ];
  };
  # Qwen4-35B-A3B .strata tier on strata-q4-lite. The K/V is mapped as the
  # conversation grows (the engine's default), up to 131072 tokens.
  #
  # ramReserve (--ram-reserve-mib): what the engine leaves to the rest of the
  # desktop. Without it, it plans all RAM but 2 GiB for pinned experts and the
  # lookup table.
  qwen4 = tier: id: ramReserve: {
    inherit id;
    config = strataBase // {
      exe = "${packages.strata-hip}/bin/strata-q4-lite";
      args = [
        "--model"
        "${strataServedDir}/qwen4-35b-a3b/Qwen4-35B-A3B-${tier}.strata"
        "--ple-gguf"
        "${strataServedDir}/qwen4-35b-a3b/Qwen4-35B-A3B-PLE-Q4.gguf"
        "--max-ctx"
        "131072"
        "--kv"
        "int8"
        "--ram-reserve-mib"
        ramReserve
      ];
      tokenizer = "${strataServedDir}/qwen4-35b-a3b/tokenizer";
      model_name = id;
      arch = "qwen4exp_q4_lite";
      drafting = "off";
      effort = "high";
      thinking = "on";
      ui_thinking_written = "on";
      qwen4_mtp = "${strataServedDir}/qwen4-35b-a3b/Qwen4-35B-A3B-MTP.strata";
      qwen4_mtp_mode = "auto";
    };
  };
  # Qwen4-35B-A3B .strata tier on the main engine of packages.strata-bin. The
  # unit has Strata's setup code convert the tier before its first start and
  # starts the engine with the arguments that code writes, plus extra_args
  # (strataService, docs/ai.md).
  qwen4Main = tier: id: {
    inherit id;
    package = packages.strata-bin;
    # The model's Hugging Face tokenizer files, read by the conversion.
    prepareTokenizer = "${strataServedDir}/qwen4-35b-a3b/tokenizer-hf";
    config = strataBase // {
      args = [
        "--model"
        "${strataServedDir}/qwen4-35b-a3b/Qwen4-35B-A3B-${tier}.strata"
        "--ple-gguf"
        "${strataServedDir}/qwen4-35b-a3b/Qwen4-35B-A3B-PLE-Q4.gguf"
        "--max-ctx"
        "131072"
        "--kv"
        "int8"
      ];
      # The K/V past 32768 tokens of a conversation lies in pinned RAM, which
      # leaves the card to the draft layer and the experts. The engine fills
      # what is free at its start but 700 MiB; 2 GiB stay with the desktop, as
      # with llama.cpp (--fit-target).
      extra_args = [
        "--kv-resident"
        "32768"
        "--vram-reserve-mib"
        "2048"
      ];
      model_name = id;
      arch = "qwen4exp_q4_lite";
      drafting = "off";
      effort = "high";
      thinking = "on";
      ui_thinking_written = "on";
      # Qwen's draft layer of 2026-12-07. "on": under "auto" Strata leaves it
      # off on a 16 GB card, where the model writes 40 % faster with it.
      qwen4_mtp = "${strataServedDir}/qwen4-35b-a3b/Qwen4-35B-A3B-MTP-ptq-e45bb9529f2e.strata";
      qwen4_mtp_mode = "on";
    };
  };
  # Unit strata-<name>.service serves model `id` on 127.0.0.1:<port>. The order
  # of this list is the units' After= order (see strataService).
  strataModels = [
    (
      # 7 GiB of experts are pinned in RAM. With a reserve of 12288 the engine
      # locked the lookup table (10.7 GiB) on top, and a desktop of 17 GiB went
      # into swap: the table stays on the drive.
      qwen4 "Balanced" "qwen4-35b-a3b-balanced" "20000"
      // {
        name = "qwen4-balanced";
        port = 8196;
      }
    )
    (
      # The v3 pack (upstream, 2026-12-10): closer to Balanced than the first
      # Compact pack.
      qwen4Main "Compact-v3" "qwen4-35b-a3b-compact"
      // {
        name = "qwen4-compact";
        port = 8197;
      }
    )
    {
      name = "inkling";
      port = 8198;
      id = "inkling-2-mini-sq-10";
      config = strataBase // {
        exe = "${packages.strata-hip}/bin/strata-inkling";
        args = [
          "--native"
          "${strataServedDir}/inkling-2-mini/Inkling-2-Mini-SQ-10.strata"
          "--max-context"
          "131072"
          "--vram-reserve-mib"
          "3072"
        ];
        tokenizer = "${strataServedDir}/inkling-2-mini/tokenizer";
        model_name = "inkling-2-mini-sq-10";
        arch = "inkling2_loop";
        drafting = "dflash2";
        parallel = 1;
      };
    }
  ];
  strataUnit = m: "strata-${m.name}.service";
  strataService =
    m:
    let
      others = builtins.filter (o: o.name != m.name) strataModels;
      # Every pair of units needs one ordering edge so that the stop of one
      # finishes before the other starts; a unit is ordered after the ones
      # listed before it.
      earlier = lib.take (lib.lists.findFirstIndex (o: o.name == m.name) 0 strataModels) strataModels;
      package = m.package or packages.strata-hip;
      # A model of qwen4Main: converted and given its run config by
      # strata-prepare before the server starts.
      prepared = m ? prepareTokenizer;
      runConfig = "/run/strata-${m.name}/config.json";
      configFile = pkgs.writeText "strata-${m.name}.json" (
        builtins.toJSON (m.config // { log = "/var/log/strata/${m.name}.log"; })
      );
    in
    {
      description = "Strata server for ${m.id} (started on demand by strata-idle-proxy)";
      # Not wanted by any target: strata-idle-proxy starts it.
      wantedBy = [ ];
      # One model on the card at a time, llama.cpp included: starting this unit
      # stops the others.
      conflicts = [ "llama-cpp.service" ] ++ map strataUnit others;
      after = [ "llama-cpp.service" ] ++ map strataUnit earlier;
      environment = {
        # ROCm keeps its compiled-kernel cache in $HOME/.cache.
        HOME = "/var/cache/strata";
        # strata-q4-lite keeps its expert usage profile here.
        STRATA_HOME = "/var/lib/strata";
        # strata-q4-lite keeps the state at the end of each prompt, so a reply
        # that comes back in other tokens costs that reply, not the whole
        # conversation (docs/ai.md). Only strata-q4-lite reads it.
        STRATA_Q4_PROMPT_CKPT = "1";
      };
      serviceConfig = {
        Type = "simple";
        DynamicUser = true;
        # One name for all three units, so they share the directories below.
        User = "strata";
        StateDirectory = "strata";
        CacheDirectory = "strata";
        LogsDirectory = "strata";
        WorkingDirectory = "/var/lib/strata";
        # Requires strataModelDir to exist before start (see llama-cpp above).
        BindReadOnlyPaths = [ "${strataModelDir}:${strataServedDir}" ];
        # The engines lock the lookup table and pin experts in RAM.
        LimitMEMLOCK = "infinity";
        # Out of memory: the kernel ends the engine before anything else. The
        # next request starts it again.
        OOMScoreAdjust = 1000;
        ExecStart =
          "${package}/bin/strata-server "
          + "--config ${if prepared then runConfig else configFile} "
          + "--host 127.0.0.1 --port ${toString m.port}";
      }
      // lib.optionalAttrs prepared {
        RuntimeDirectory = "strata-${m.name}";
        # Converts the tier into /var/lib/strata/converted when that is not
        # done yet (5 GB, two to three minutes) and writes the run config.
        ExecStartPre =
          "${package}/bin/strata-prepare --config ${configFile} "
          + "--converted /var/lib/strata/converted "
          + "--tokenizer ${m.prepareTokenizer} --out ${runConfig}";
        TimeoutStartSec = 900;
      };
    };
in
{
  config = mkIf cfg.enable {
    # core.nix has the kernel end the process that asks for memory when none
    # is left. Beside an engine with 12 to 18 GiB that was the terminals, Steam
    # and journald (2026-12-18) while the engine went on. Here the kernel picks
    # by size and OOMScoreAdjust, which is the engine (units below).
    boot.kernel.sysctl."vm.oom_kill_allocating_task" = mkIf cfg.ai (lib.mkForce 0);

    # llama.cpp in router mode: the unit names no model. Every GGUF in servedDir
    # is listed under its file name (without .gguf) and loaded on the first
    # request that names it. --models-max 1 keeps one model in VRAM at a time.
    systemd.services.llama-cpp = mkIf cfg.ai {
      # Created so llama-idle-proxy can start it on demand; not wanted by any
      # target, so it does not start at boot.
      enable = true;
      wantedBy = [ ];
      serviceConfig = {
        Type = "simple";
        DynamicUser = true;
        StateDirectory = "llama-cpp";
        CacheDirectory = "llama-cpp";
        WorkingDirectory = "/var/lib/llama-cpp";
        # systemd performs this bind as root. The dynamic user cannot traverse
        # /home/anderer, so the bind target is servedDir. Requires modelDir to
        # exist before start.
        BindReadOnlyPaths = [ "${modelDir}:${servedDir}" ];
        Environment = [ "LLAMA_CACHE=/var/cache/llama-cpp" ];
        # Out of memory: the kernel ends the model server before anything else.
        OOMScoreAdjust = 1000;
        Restart = "on-failure";
        RestartSec = "300";
        ExecStart =
          "${packages.llama-cpp-prism}/bin/llama-server "
          + "--models-dir ${servedDir} "
          + "--models-preset ${servedDir}/presets.ini "
          + "--models-max 1 --fit-target 2048 "
          + "--flash-attn on --no-webui "
          + "--host 127.0.0.1 --port 8081";
      };
    };

    # Client-facing reverse proxy (127.0.0.1:8080). Starts llama-cpp.service on
    # the first request (waits up to 90s for the load) and stops it after 300s
    # idle, freeing GPU VRAM. Returns 503 while the backend is down or loading.
    systemd.services.llama-idle-proxy = mkIf cfg.ai {
      description = "Idle reverse proxy for llama-cpp (starts/stops backend on demand)";
      wantedBy = [ "multi-user.target" ];
      path = [ pkgs.systemd ];
      serviceConfig = {
        ExecStart =
          "${packages.llama-idle-proxy}/bin/llama-idle-proxy "
          + "--listen 127.0.0.1:8080 --backend 127.0.0.1:8081 "
          + "--service llama-cpp.service --idle 300";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };

    # Strata: one unit per model, none started at boot.
    systemd.services.strata-qwen4-balanced = mkIf cfg.ai (
      strataService (builtins.elemAt strataModels 0)
    );
    systemd.services.strata-qwen4-compact = mkIf cfg.ai (
      strataService (builtins.elemAt strataModels 1)
    );
    systemd.services.strata-inkling = mkIf cfg.ai (strataService (builtins.elemAt strataModels 2));

    # Client-facing proxy for Strata (127.0.0.1:8095). The request's "model"
    # picks the unit; starting it stops the other Strata units and llama-cpp
    # (Conflicts= above). A switch between Strata models waits for the running
    # requests of the other model; Balanced takes over a minute to load, hence
    # the longer startup wait. Stops the unit after 300s idle.
    systemd.services.strata-idle-proxy = mkIf cfg.ai {
      description = "Idle reverse proxy for Strata (starts the model a request names, stops it when idle)";
      wantedBy = [ "multi-user.target" ];
      path = [ pkgs.systemd ];
      serviceConfig = {
        ExecStart =
          "${packages.llama-idle-proxy}/bin/llama-idle-proxy "
          + "--listen 127.0.0.1:8095 "
          + lib.concatMapStringsSep " " (
            m: "--route ${m.id}=${strataUnit m}=127.0.0.1:${toString m.port}"
          ) strataModels
          + " --idle 300 --startup 300";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };

    environment.systemPackages = aiPackages ++ cfg.aiPackages;
  };
}
