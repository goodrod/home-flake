{
  config,
  pkgs,
  lib,
  ...
}: let
  inherit (lib) mkOption mkEnableOption types mkIf optionalAttrs;
  inherit (types) path str;
  settings = config.module.quickshell;
  features = config.module.hyprland.features;

  # The bar mirrors the Hyprland features: category icons only when windows
  # are actually sorted onto those workspaces, task bits only with tasks.
  workspaces =
    if features.categoryWorkspaces.enable
    then config.module.workspaces.entries
    else {};
  sortedWs = lib.sort (a: b: a.id < b.id) (lib.attrValues workspaces);

  workspaceEntries = map (ws: {
    inherit (ws) id icon persistent;
    shiftedIcon =
      if ws.shiftedIcon != null
      then ws.shiftedIcon
      else ws.icon + " +";
  }) sortedWs;

  workspacesJson = pkgs.writeText "quickshell-bar-workspaces.json" (builtins.toJSON {
    entries = workspaceEntries;
  });

  taskScripts = import ../hyprland/task-workspace-scripts.nix {
    inherit pkgs lib config;
  };

  notifFocusScripts = import ../hyprland/notif-focus-scripts.nix {inherit pkgs;};
  hyprlandScripts = import ../hyprland/scripts.nix {inherit pkgs;};
  timer = import ../timer/package.nix {inherit pkgs;};

  # The bar runs as a systemd user service, so a process it starts itself
  # gets the service's environment, not the session's. On non-NixOS that
  # lacks the Nix PATH and whatever the session sets up for graphics. Pin
  # hyprctl and let Hyprland spawn graphical commands, the way a keybind does.
  hyprlandPackage = config.wayland.windowManager.hyprland.package;
  hyprctl =
    if hyprlandPackage != null
    then "${hyprlandPackage}/bin/hyprctl"
    else "hyprctl";

  lockCmd =
    if config.module.hyprland.lockscreen == "swaylock"
    then "swaylock -f"
    else "hyprlock";

  scriptsJson = pkgs.writeText "quickshell-bar-scripts.json" (builtins.toJSON ({
      # Same script mod+N runs, called with a notification id so the center can
      # jump to the entry the keyboard cursor is on.
      notifJump = "${notifFocusScripts.focusLastNotifApp}";
      screenshot = "${hyprlandScripts.screenshot}";
      screenshotMenu = "${hyprlandScripts.screenshotMenu}";
      inherit hyprctl;
      lockCmd = lockCmd;
      shiftedWorkspaces = features.shiftedWorkspaces.enable;
    }
    // optionalAttrs features.taskWorkspaces.enable {
      taskStatus = "${taskScripts.taskStatusScript}";
      taskPicker = "${taskScripts.taskPicker}";
    }
    // optionalAttrs config.module.timer.enable {
      timer = "${timer}/bin/timer";
    }));

  mergedConfigDir = pkgs.runCommand "quickshell-bar-config" {} ''
    mkdir -p "$out"
    cp -r "${settings.config-source-directory}/." "$out/"
    cp "${workspacesJson}" "$out/workspaces.json"
    cp "${scriptsJson}" "$out/scripts.json"
  '';
in {
  options.module.quickshell = {
    enable = mkEnableOption "quickshell";

    config-source-directory = mkOption {
      default = ./config;
      type = path;
      description = "Path to the directory containing the static QML config files (workspaces.json is generated and merged in on top).";
    };

    config-output-directory = mkOption {
      default = ".config/quickshell/bar";
      type = str;
      description = "Path to the output directory the config files are copied to. Output is relative to your home directory. Must match the `-c` name passed to `qs` (the systemd service uses `qs -c bar`).";
    };
  };

  config = mkIf settings.enable {
    fonts.fontconfig.enable = true;
    home.packages = with pkgs;
      [quickshell qt6Packages.qt6ct brightnessctl]
      ++ builtins.filter lib.attrsets.isDerivation (builtins.attrValues pkgs.nerd-fonts);

    home.file."${settings.config-output-directory}" = {
      source = mergedConfigDir;
      executable = false;
      recursive = true;
    };

    home.file.".config/qt6ct/qt6ct.conf".text = ''
      [Appearance]
      custom_palette=true
      color_scheme_path=${pkgs.qt6Packages.qt6ct}/share/qt6ct/colors/darker.conf
      style=Fusion
    '';

    systemd.user.services.quickshell = {
      Unit = {
        Description = "Quickshell bar";
        After = ["graphical-session.target"];
        PartOf = ["graphical-session.target"];
        # Quickshell doesn't notice home-manager swapping the config
        # symlinks, so restart it whenever the config changes.
        X-Restart-Triggers = ["${mergedConfigDir}"];
      };
      Service = {
        ExecStart = "${pkgs.quickshell}/bin/qs -c bar";
        Restart = "on-failure";
        Environment = [
          "QT_QPA_PLATFORMTHEME=qt6ct"
          # Force software rendering: on non-NixOS the Nix Mesa/EGL can't
          # initialize the system GPU driver, so hardware GL context creation
          # fails ("Failed to initialize graphics backend for OpenGL").
          "QT_QUICK_BACKEND=software"
        ];
      };
      Install.WantedBy = ["graphical-session.target"];
    };
  };
}
