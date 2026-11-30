# thicket.arcade: the machine is an arcade. The Thicket app runs full screen in cage (a Wayland kiosk) as the
# `arcade` user on tty1, restarted whenever it quits; Thicket-Service runs in arcade mode beside it.
{ config, lib, pkgs, ... }:
let cfg = config.thicket.arcade; in
{
  options.thicket.arcade = {
    enable = lib.mkEnableOption "the Thicket arcade kiosk";
    package = lib.mkPackageOption pkgs "thicket-arcade" { };
  };

  config = lib.mkIf cfg.enable {
    services.thicket = { enable = true; mode = "arcade"; };

    users.users.arcade = {
      isNormalUser = true;
      description = "Thicket arcade";
      # thicket: read the games; input: joypads; video/render: the GPU; audio: sound
      extraGroups = [ "thicket" "input" "video" "render" "audio" ];
    };

    services.cage = {
      enable = true;
      user = "arcade";
      program = "${cfg.package}/bin/thicket --display-driver wayland --fullscreen";
      extraArguments = [ "-d" ];  # no window decorations
      environment.XKB_DEFAULT_LAYOUT = "us";
    };
    systemd.services."cage-tty1" = {
      after = [ "thicket-service.service" ];
      wants = [ "thicket-service.service" ];
      serviceConfig = { Restart = lib.mkForce "always"; RestartSec = 2; };
    };
    # cage has tty1; no login prompt anywhere on the screen
    systemd.services."getty@tty1".enable = false;
    services.logind.settings.Login.NAutoVTs = 0;
    boot.kernelParams = [ "quiet" "vt.global_cursor_default=0" ];
    boot.consoleLogLevel = lib.mkDefault 3;

    hardware.graphics.enable = true;
    services.pipewire = { enable = true; pulse.enable = true; alsa.enable = true; };
    security.rtkit.enable = true;
    services.udev.packages = [ pkgs.game-devices-udev-rules ];
    hardware.uinput.enable = true;

    networking.networkmanager.enable = true;  # wired DHCP by default; Wi-Fi profiles from the installer
    networking.firewall.enable = true;

    fonts.packages = [ pkgs.dejavu_fonts ];
    documentation.enable = false;
  };
}
