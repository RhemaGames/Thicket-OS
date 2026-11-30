# thicket.updates: the machine keeps itself current from Thicket-OS on GitHub (every arcade runs the same
# system; its own settings are in /etc/thicket-os, outside it). Weekly at night, rebooting into the new system
# only inside the window; old systems stay in the boot menu for 14 days (rollback).
{ config, lib, ... }:
let cfg = config.thicket.updates; in
{
  options.thicket.updates = {
    enable = lib.mkEnableOption "weekly updates from Thicket-OS";
    flake = lib.mkOption { type = lib.types.str; default = "github:RhemaGames/Thicket-OS#arcade"; };
    dates = lib.mkOption { type = lib.types.str; default = "Sun 03:00"; };
  };
  config = lib.mkIf cfg.enable {
    nix.settings.experimental-features = [ "nix-command" "flakes" ];
    system.autoUpgrade = {
      enable = true;
      inherit (cfg) flake dates;
      flags = [ "--refresh" "-L" ];
      randomizedDelaySec = "1h";
      allowReboot = true;
      rebootWindow = { lower = "03:00"; upper = "05:00"; };
      persistent = true;
    };
    nix.gc = { automatic = true; dates = "weekly"; options = "--delete-older-than 14d"; };
    boot.loader.grub.configurationLimit = lib.mkDefault 10;
  };
}
