# The installer ISO: NixOS's minimal installer plus the arcade system (so it installs offline) and
# thicket-install, which starts by itself on tty1.
{ config, lib, pkgs, modulesPath, arcadeSystem, ... }:
let
  installer = pkgs.runCommand "thicket-install" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
    install -Dm0755 ${./thicket-install} $out/bin/thicket-install
    install -Dm0644 ${./lib.sh} $out/lib/thicket-install/lib.sh
    substituteInPlace $out/bin/thicket-install \
      --replace-fail @lib@ $out/lib/thicket-install/lib.sh \
      --replace-fail @system@ ${arcadeSystem.config.system.build.toplevel} \
      --replace-fail @version@ ${arcadeSystem.config.services.thicket.package.version}
    wrapProgram $out/bin/thicket-install --prefix PATH : ${lib.makeBinPath (with pkgs; [
      dialog util-linux gptfdisk parted dosfstools e2fsprogs gawk gnused coreutils diffutils systemd
      nixos-install-tools openssh curl networkmanager efibootmgr lvm2
    ])}
  '';
in
{
  imports = [ (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix") ];

  image.baseName = lib.mkForce "thicket-os-${arcadeSystem.config.services.thicket.package.version}-x86_64";
  isoImage.volumeID = lib.mkForce "THICKET_OS";
  isoImage.appendToMenuLabel = " Thicket-OS installer";
  # Rhema Games' logo on the boot menus (BIOS and UEFI), and Thicket-OS in their entries (211)
  isoImage.splashImage = ../branding/iso-bios.png;
  isoImage.efiSplashImage = ../branding/iso-efi.png;
  isoImage.grubTheme = null;
  system.nixos.distroName = "Thicket-OS";
  # the whole arcade system: nixos-install --system copies it from here
  isoImage.storeContents = [ arcadeSystem.config.system.build.toplevel ];

  environment.systemPackages = [ installer ];
  # root is logged in on tty1 (the installer ISO does that); the installer starts there
  programs.bash.loginShellInit = ''
    if [ "$(tty)" = /dev/tty1 ] && [ ! -e /tmp/.thicket-install-ran ]; then
      touch /tmp/.thicket-install-ran
      thicket-install
    fi
  '';
  # quiet, so the installer's screen isn't covered by kernel messages
  boot.kernelParams = [ "quiet" "loglevel=3" ];
  # sticks for the THICKET-AUTO folder come formatted all ways (234): FAT and ext4 are there already
  boot.supportedFilesystems = [ "exfat" "ntfs" ];
  # NetworkManager joins Wi-Fi through its own wpa_supplicant (238: forcing networking.wireless off took that away)
  networking.networkmanager.enable = true;
}
