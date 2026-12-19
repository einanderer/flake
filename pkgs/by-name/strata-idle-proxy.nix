{ buildGoModule, lib }:

buildGoModule {
  pname = "strata-idle-proxy";
  version = "0.3.0";
  src = ../../static/strata-idle-proxy;

  # stdlib-only (no vendor dir, no go.sum)
  vendorHash = null;

  meta = {
    description = "Reverse proxy for local model servers: starts the backend a request needs on first use and stops it when idle, so GPU VRAM is only occupied while a model is in use";
    homepage = "https://github.com/anderer/flake";
    license = lib.licenses.asl20;
    mainProgram = "strata-idle-proxy";
  };
}
