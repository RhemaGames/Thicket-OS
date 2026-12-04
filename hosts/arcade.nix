# The arcade machine. Every arcade runs this same system (so the installer copies it from the ISO, offline):
# drivers for common hardware, the disks found by label, and the machine's own settings read at run time from
# /etc/thicket-os (written by the installer; root:thicket 0640):
#   settings.env         SERVER_HOST, SERVER_PORT, SERVER_FINGERPRINT, SERVER_HOST_LAN, SITE_SHARE,
#                        DISPLAY_ROTATION (KEY=VALUE)
#   authorized_keys      SSH keys for root; SSH is off while it's empty or missing
#   claim.code           a claim code the service claims the arcade with on first start (optional)
{ config, lib, pkgs, modulesPath, ... }:
{
  imports = [ (modulesPath + "/profiles/all-hardware.nix") ];

  thicket.arcade.enable = true;
  thicket.machine.enable = true;  # settings.env, claim.code and the settings helper (modules/machine.nix)
  thicket.updates.enable = lib.mkDefault true;

  # 243: the hostname isn't fixed here, so the machine can be named after its arcade at runtime (/etc/hostname,
  # written by the installer, then by the settings helper). Below mkDefault, so a test or a machine can still fix it.
  networking.hostName = lib.mkOverride 1100 "";
  time.timeZone = lib.mkDefault "UTC";
  i18n.defaultLocale = "en_US.UTF-8";

  # GPT: a 512 MB ESP labelled THICKET-ESP and an ext4 root labelled thicket-root (the installer makes them)
  fileSystems."/" = { device = "/dev/disk/by-label/thicket-root"; fsType = "ext4"; };
  fileSystems."/boot" = { device = "/dev/disk/by-label/THICKET-ESP"; fsType = "vfat"; options = [ "umask=0077" ]; };
  boot.loader.grub = { enable = true; efiSupport = true; efiInstallAsRemovable = true; device = "nodev"; };
  boot.loader.timeout = 2;
  # 245c: GRUB's $thicket_video (its environment block, set by thicket-boot-rotation from DISPLAY_ROTATION) goes on
  # every kernel line: the panel orientation the boot splash and the console are turned by. Unset, it's nothing.
  boot.kernelParams = [ "\${thicket_video}" ];

  # Rhema Games' logo while it starts: on the boot menu and as the boot splash; "Thicket-OS" in the menu (211)
  system.nixos.distroName = "Thicket-OS";
  boot.loader.grub.splashImage = ../branding/grub.png;
  boot.loader.grub.backgroundColor = "#000000";
  boot.plymouth = {
    enable = true;
    theme = "thicket";
    themePackages = [
      (pkgs.runCommand "thicket-plymouth" { } ''
        d=$out/share/plymouth/themes/thicket
        mkdir -p $d
        cp ${../branding/logo.png} $d/logo.png
        cat > $d/thicket.plymouth <<EOF
        [Plymouth Theme]
        Name=Thicket-OS
        Description=Rhema Games' logo on black
        ModuleName=script

        [script]
        ImageDir=$d
        ScriptFile=$d/thicket.script
        EOF
        cat > $d/thicket.script <<'EOF'
        Window.SetBackgroundTopColor(0, 0, 0);
        Window.SetBackgroundBottomColor(0, 0, 0);
        logo = Image("logo.png");
        scale = Math.Min(Window.GetWidth() * 0.5 / logo.GetWidth(), 1);
        logo = logo.Scale(logo.GetWidth() * scale, logo.GetHeight() * scale);
        sprite = Sprite(logo);
        sprite.SetX(Window.GetWidth() / 2 - logo.GetWidth() / 2);
        sprite.SetY(Window.GetHeight() / 2 - logo.GetHeight() / 2);
        EOF
      '')
    ];
  };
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
