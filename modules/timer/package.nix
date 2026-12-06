{ pkgs }:
# Shared by the timer module (keybind, PATH) and the quickshell bar (click
# opens the menu), so both run the same store path.
pkgs.writeShellApplication {
  name = "timer";
  # The $vars inside single-quoted jq filters are jq variables.
  excludeShellChecks = [ "SC2016" ];
  # libnotify is left out on purpose: notify-send must resolve to the
  # notif-focus wrapper further down PATH.
  runtimeInputs = with pkgs; [ coreutils jq fuzzel systemd util-linux pipewire ];
  text = builtins.replaceStrings
    [ "@sound@" ]
    [ "${pkgs.kdePackages.ocean-sound-theme}/share/sounds/ocean/stereo/outcome-success.oga" ]
    (builtins.readFile ./timer.sh);
}
