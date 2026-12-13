{
  inputs,
  outputs,
  config,
  host,
  lib,
  pkgs,
  ...
}:
{
  imports = lib.flatten [
    inputs.home-manager.nixosModules.home-manager
    (lib.custom.scanPaths ./.)

    (map lib.custom.relativeToRoot [
      "modules/global"
    ])
    inputs.catppuccin.nixosModules.catppuccin

    # Desktop environment (if enabled)
    (lib.optional (host.niri or false) (lib.custom.relativeToRoot "modules/nixos/desktop/niri"))
    (lib.optional (host.plasma or false) (lib.custom.relativeToRoot "modules/nixos/desktop/plasma"))
  ];

  environment.localBinInPath = true;

  # System-wide GC. The home-manager programs.nh.clean (modules/home/core)
  # only runs `nh clean user`, which never prunes system generations.
  programs.nh = {
    enable = true;
    clean.enable = true;
    clean.extraArgs = "--keep-since 10d --keep 10";
  };

  services.devmon.enable = true;

  # Printing is a desktop-oriented service - servers have no use for it
  services.printing = lib.mkIf host.hasDesktop {
    enable = true;
    drivers = [ pkgs.cups-dymo ];
  };

  # Force home-manager to use global packages
  home-manager.useGlobalPkgs = true;
  # Install user packages to /etc/profiles per user
  home-manager.useUserPackages = true;
  # If there is a conflict file that is backed up, use this extension
  home-manager.backupFileExtension = "backup";

  ## Overlays ##
  nixpkgs = {
    overlays = [
      outputs.overlays.default
    ];
    config = {
      allowUnfree = true;
      # allowUnfreePredicate = _: true;
      # permittedInsecurePackages = [
      #   "mbedtls-2.28.10"
      # ];
    };
  };

  ## Networking ##
  networking.hostName = lib.mkDefault host.network.hostName;

  ## Localization ##
  i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";
  time.timeZone = lib.mkDefault "America/New_York";
  networking.timeServers = [ "pool.ntp.org" ];
  environment.sessionVariables.TZ = config.time.timeZone;

  ## SUDO and Terminal ##
  # Only the terminals actually used. enableAllTerminfo pulls in ~13 emulators'
  # terminfo outputs, which means building whole packages from source whenever
  # cache.nixos.org lags (rxvt-unicode and contour both broke under GCC 16).
  # alacritty sets TERM=xterm-256color and tmux uses tmux-256color, both
  # already in ncurses.
  environment.systemPackages = [ pkgs.ghostty.terminfo ];

  security.sudo = {
    extraConfig = ''
      Defaults lecture = never # rollback results in sudo lectures after each reboot, it's somewhat useless anyway
      Defaults pwfeedback # password input feedback - makes typed password visible as asterisks
      Defaults timestamp_timeout=120 # only ask for password every 2h
      # Keep SSH_AUTH_SOCK so that pam_ssh_agent_auth.so can do its magic.
      Defaults env_keep+=SSH_AUTH_SOCK
    '';
  };

  ## Primary shell enablement ##
  programs.zsh.enable = true;
  environment.shells = with pkgs; [
    zsh
    bash
  ];

  environment.pathsToLink = [
    "/share/applications"
    "/share/xdg-desktop-portal"
  ];

  catppuccin = {
    enable = true;
    autoEnable = true;
  };

  ## NIX NIX NIX ##
  documentation.nixos.enable = lib.mkForce false;
}
