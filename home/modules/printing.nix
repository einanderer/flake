{
  lib,
  pkgs,
  config,
  ...
}:
{
  # Phase 1: slicer only (3D printing without a local printer).
  # PrusaSlicer is used headless via CLI for GCODE/PLA output; the GUI is
  # optional on workstations.
  home.packages = lib.optionals config.anderer.home.workstation.enable [
    pkgs.prusa-slicer
  ];
}
