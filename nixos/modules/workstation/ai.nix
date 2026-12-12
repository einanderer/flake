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

  # Strata (packages.strata-hip): one server process per model. Same pattern as
  # above: models in a plain directory in the home, bound read-only into the
  # service's state directory.
  strataModelDir = "/home/anderer/strata-models";
  strataServedDir = "/var/lib/strata/models";
  strataBase = {
    cwd = "/var/lib/strata";
    backend = "hip";
    lib_dirs = [ ];
  };
  # Qwen4-35B-A3B .strata tier on strata-q4-lite.
  #
  # Half the context, with the whole K/V mapped at the start: with the default
  # the K/V grows into the space of the experts, and the engine died twice in a
  # GPU page fault during that (docs/ai.md).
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
        "65536"
        "--kv-init-cells"
        "65536"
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
      # Compact pack, and no longer wholly on the card.
      qwen4 "Compact-v3" "qwen4-35b-a3b-compact" "12288"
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
        # conversation (docs/ai.md). strata-inkling does not read it.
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
        ExecStart =
          "${packages.strata-hip}/bin/strata-server "
          + "--config ${configFile} --host 127.0.0.1 --port ${toString m.port}";
      };
    };
in
{
  config = mkIf cfg.enable {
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
