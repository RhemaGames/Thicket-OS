# The arcade machine. Every arcade runs this same system (so the installer copies it from the ISO, offline):
# drivers for common hardware, the disks found by label, and the machine's own settings read at run time from
# /etc/thicket-os (written by the installer; root:thicket 0640):
#   settings.env         SERVER_HOST, SERVER_PORT, SERVER_FINGERPRINT, SERVER_HOST_LAN, SITE_SHARE (KEY=VALUE)
#   authorized_keys      SSH keys for root; SSH is off while it's empty or missing
{ config, lib, pkgs, modulesPath, ... }:
{
  imports = [ (modulesPath + "/profiles/all-hardware.nix") ];

  thicket.arcade.enable = true;
  thicket.updates.enable = lib.mkDefault true;
  services.thicket.settingsFile = "/etc/thicket-os/settings.env";

  networking.hostName = lib.mkOverride 1100 "thicket-arcade";  # below mkDefault, so a test or a machine can name it
  time.timeZone = lib.mkDefault "UTC";
  i18n.defaultLocale = "en_US.UTF-8";

  # GPT: a 512 MB ESP labelled THICKET-ESP and an ext4 root labelled thicket-root (the installer makes them)
  fileSystems."/" = { device = "/dev/disk/by-label/thicket-root"; fsType = "ext4"; };
  fileSystems."/boot" = { device = "/dev/disk/by-label/THICKET-ESP"; fsType = "vfat"; options = [ "umask=0077" ]; };
  boot.loader.grub = { enable = true; efiSupport = true; efiInstallAsRemovable = true; device = "nodev"; };
  boot.loader.timeout = 2;
  zramSwap.enable = true;

  # SSH only with keys in /etc/thicket-os/authorized_keys
  services.openssh = {
    enable = true;
    settings = { PasswordAuthentication = false; KbdInteractiveAuthentication = false; PermitRootLogin = "prohibit-password"; };
    authorizedKeysFiles = [ "/etc/thicket-os/authorized_keys" ];
  };
  systemd.services.sshd.unitConfig.ConditionFileNotEmpty = "/etc/thicket-os/authorized_keys";

  # SITE_SHARE=true in settings.env opens the site port (UDP 63001) to the LAN
  networking.firewall.extraCommands = ''
    if grep -qx 'SITE_SHARE=true' /etc/thicket-os/settings.env 2>/dev/null; then
      ip46tables -A nixos-fw -p udp --dport ${toString (config.services.thicket.port + 1)} -j nixos-fw-accept
    fi
  '';
  systemd.tmpfiles.rules = [ "d /etc/thicket-os 0750 root thicket -" ];

  system.stateVersion = "26.11";
}
