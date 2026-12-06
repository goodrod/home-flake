{ config, pkgs, lib, ... }:
let
  inherit (lib) mkEnableOption mkIf mkMerge mkOrder;
  settings = config.module.timer;
  timer = import ./package.nix { inherit pkgs; };
in
{
  options.module.timer = {
    enable = mkEnableOption "countdowns, clock-time alarms and stopwatches from a fuzzel prompt on mod+K, shown in the quickshell bar";
  };

  config = mkIf settings.enable (mkMerge [
    { home.packages = [ timer ]; }

    (mkIf config.module.hyprland.enable {
      module.hyprland.luaConfig = mkOrder 330 ''
        hl.bind(mainMod .. " + K", hl.dsp.exec_cmd("${timer}/bin/timer"), { description = "Start or stop a timer" })
      '';
    })
  ]);
}
