{ pkgs }:
# Shared by the timer module (keybind, PATH) and the quickshell bar (click
# opens the menu), so both run the same store path.
pkgs.writeShellApplication {
  name = "timer";
  # libnotify is left out on purpose: notify-send must resolve to the
  # notif-focus wrapper further down PATH.
  # The $vars inside single-quoted jq filters are jq variables.
  excludeShellChecks = [ "SC2016" ];
  runtimeInputs = with pkgs; [ coreutils jq fuzzel systemd util-linux pipewire ];
  text = builtins.replaceStrings
    [ "@sound@" ]
    [ "${pkgs.sound-theme-freedesktop}/share/sounds/freedesktop/stereo/complete.oga" ]
    (builtins.readFile ./timer.sh);
}
