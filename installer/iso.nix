# The installer ISO: NixOS's minimal installer plus the arcade system (so it installs offline) and
# thicket-install, which starts by itself on tty1.
{ config, lib, pkgs, modulesPath, arcadeSystem, ... }:
let
  installer = pkgs.runCommand "thicket-install" { nativeBuildInputs = [ pkgs.makeWrapper ]; } ''
    install -Dm0755 ${./thicket-install} $out/bin/thicket-install
    substituteInPlace $out/bin/thicket-install \
      --replace-fail @system@ ${arcadeSystem.config.system.build.toplevel} \
      --replace-fail @version@ ${arcadeSystem.config.services.thicket.package.version}
    wrapProgram $out/bin/thicket-install --prefix PATH : ${lib.makeBinPath (with pkgs; [
      dialog util-linux gptfdisk parted dosfstools e2fsprogs gawk gnused coreutils systemd
      nixos-install-tools
    ])}
  '';
in
{
  imports = [ (modulesPath + "/installer/cd-dvd/installation-cd-minimal.nix") ];

  image.baseName = lib.mkForce "thicket-os-${arcadeSystem.config.services.thicket.package.version}-x86_64";
  isoImage.volumeID = lib.mkForce "THICKET_OS";
  isoImage.appendToMenuLabel = " Thicket-OS installer";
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
  networking.wireless.enable = lib.mkForce false;
  networking.networkmanager.enable = true;
}
