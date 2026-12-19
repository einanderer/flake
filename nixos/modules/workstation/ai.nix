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
  # Strata: one server process per model, from packages.strata-bin (upstream's
  # released engines). The models are in a plain directory in the user's home,
  # so they are managed without sudo. The services see it read-only at
  # strataServedDir via BindReadOnlyPaths: the home is 0700, so the dynamic
  # user cannot traverse to strataModelDir itself.
  strataModelDir = "/home/anderer/strata-models";
  strataServedDir = "/var/lib/strata/models";
  strataBase = {
    cwd = "/var/lib/strata";
    backend = "hip";
    lib_dirs = [ ];
  };
  # Qwen4-35B-A3B .strata tier on the main engine. The unit has Strata's setup
  # code convert the tier before its first start and starts the engine with
  # the arguments that code writes, plus extraArgs (strataService, docs/ai.md).
  #
  # mtpMode: the draft layer "on", or "auto" for Strata's own choice.
  qwen4 = tier: id: mtpMode: extraArgs: {
    inherit id;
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
      # --vram-reserve-mib 2048 for the desktop; the card is full with the
      # model loaded all the same (docs/ai.md).
      extra_args = [
        "--vram-reserve-mib"
        "2048"
      ]
      ++ extraArgs;
      model_name = id;
      arch = "qwen4exp_q4_lite";
      drafting = "off";
      effort = "high";
      thinking = "on";
      ui_thinking_written = "on";
      # Qwen's draft layer of 2026-12-07.
      qwen4_mtp = "${strataServedDir}/qwen4-35b-a3b/Qwen4-35B-A3B-MTP-ptq-e45bb9529f2e.strata";
      qwen4_mtp_mode = mtpMode;
    };
  };
  # Unit strata-<name>.service serves model `id` on 127.0.0.1:<port>. The order
  # of this list is the units' After= order (see strataService).
  strataModels = [
    (
      # Strata's own arguments for the tier.
      qwen4 "Balanced" "qwen4-35b-a3b-balanced" "auto" [ ]
      // {
        name = "qwen4-balanced";
        port = 8196;
      }
    )
    (
      # The v3 pack (upstream, 2026-12-10): closer to Balanced than the first
      # Compact pack. The draft layer is "on": under "auto" Strata leaves it
      # off on a 16 GB card, where the model writes 40 % faster with it. The
      # K/V past 32768 tokens of a conversation lies in pinned RAM, which
      # leaves the card to the draft layer and the experts.
      qwen4 "Compact-v3" "qwen4-35b-a3b-compact" "on" [
        "--kv-resident"
        "32768"
      ]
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
        exe = "${packages.strata-bin}/libexec/strata-inkling/strata-inkling";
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
      package = packages.strata-bin;
      # A Qwen4 tier: converted and given its run config by strata-prepare
      # before the server starts.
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
      # One model on the card at a time: starting this unit stops the others.
      conflicts = map strataUnit others;
      after = map strataUnit earlier;
      environment = {
        # ROCm keeps its compiled-kernel cache in $HOME/.cache.
        HOME = "/var/cache/strata";
        # Strata's own state stays in the state directory.
        STRATA_HOME = "/var/lib/strata";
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
        # systemd performs this bind as root. Requires strataModelDir to exist
        # before start.
        BindReadOnlyPaths = [ "${strataModelDir}:${strataServedDir}" ];
        # The engines pin K/V and experts in RAM.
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
        # done yet (Compact: 5 GB, two to three minutes) and writes the run
        # config.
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

    # Strata: one unit per model, none started at boot.
    systemd.services.strata-qwen4-balanced = mkIf cfg.ai (
      strataService (builtins.elemAt strataModels 0)
    );
    systemd.services.strata-qwen4-compact = mkIf cfg.ai (
      strataService (builtins.elemAt strataModels 1)
    );
    systemd.services.strata-inkling = mkIf cfg.ai (strataService (builtins.elemAt strataModels 2));

    # Client-facing proxy for Strata (127.0.0.1:8095). The request's "model"
    # picks the unit; starting it stops the other Strata units (Conflicts=
    # above). A switch between models waits for the running requests of the
    # other model; Balanced takes over a minute to load, hence the longer
    # startup wait. Stops the unit after 300s idle.
    systemd.services.strata-idle-proxy = mkIf cfg.ai {
      description = "Idle reverse proxy for Strata (starts the model a request names, stops it when idle)";
      wantedBy = [ "multi-user.target" ];
      path = [ pkgs.systemd ];
      serviceConfig = {
        ExecStart =
          "${packages.strata-idle-proxy}/bin/strata-idle-proxy "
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
