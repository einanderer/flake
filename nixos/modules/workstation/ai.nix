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
          "${pkgs.llama-cpp-rocm}/bin/llama-server "
          + "--models-dir ${servedDir} "
          + "--models-preset ${servedDir}/presets.ini "
          + "--models-max 1 --models-memory-margin 1024 "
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

    environment.systemPackages = aiPackages ++ cfg.aiPackages;
  };
}
