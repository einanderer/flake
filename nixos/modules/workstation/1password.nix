{
  config,
  lib,
  ...
}:
let
  cfg = config.anderer.os.workstation;
  inherit (lib) mkEnableOption mkIf;
in
{
  options.anderer.os.workstation._1password = mkEnableOption "1Password support" // {
    default = config.anderer.os.workstation.enable;
  };

  config = mkIf cfg._1password {
    programs._1password.enable = true;
    programs._1password-gui = {
      enable = true;
      polkitPolicyOwners = [ "anderer" ];
    };

    environment.variables = {
      SSH_AUTH_SOCK = "/home/anderer/.1password/agent.sock";
    };

    # No polkit agent runs in sway, so nothing could prompt for the password:
    # approve 1Password's own actions (unlock, CLI, SSH agent) directly.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if (action.id.indexOf("com.1password.1Password.") == 0 &&
          subject.user == "anderer") {
          return polkit.Result.YES;
        }
      });
    '';
  };
}
