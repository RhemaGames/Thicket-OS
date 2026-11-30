# Thicket-OS

NixOS for Thicket arcade machines. It turns any 64-bit PC (UEFI, from about 2012 on) into an arcade: it boots
straight into the Thicket app, full screen, with Thicket-Service running beside it in arcade mode. There is no
desktop and no login on the screen. It keeps itself up to date, and a bad update can be rolled back from the boot
menu.

## Install an arcade

1. Download `thicket-os-<version>-x86_64.iso` from <https://app.rhemagames.com/packages/> (or build it, below).
2. Write it to a USB stick (all its data is lost):
   - Linux: `sudo dd if=thicket-os-*.iso of=/dev/sdX bs=4M status=progress oflag=sync` (`/dev/sdX` is the stick)
   - Windows or macOS: [balenaEtcher](https://etcher.balena.io/) or Rufus (DD mode).
3. Boot the arcade from the stick (the boot menu key is often F12, F11 or Esc). The installer asks:
   - **which disk** to install on (it will be erased),
   - **Wi-Fi** name and password, if the machine won't have a network cable,
   - **your server's address and fingerprint**, if you run your own server (see Thicket-Service's
     `doc/arcade-setup.md`); leave them empty to use Rhema Games' network.
4. It installs (no internet needed for this) and restarts. Take the stick out.
5. The Thicket app starts and shows its first-time setup: log in with your Dashboard account and claim the
   machine for your company and location, as in Thicket-Service's `doc/arcade-setup.md`, step 2.

### Many machines

Put a FAT-formatted second USB stick labelled `THICKET-AUTO` next to the installer stick, with `install.env`:

```sh
DISK=/dev/sda                 # optional: the first disk found otherwise
SERVER=thicket.example.com:63000
FINGERPRINT=c5583bd374640255e796d57e2bfdf6bbd21dfc829336b6b2b7f09610c3837700
LAN=192.168.1.20              # optional: the server's address on this site's network
SITE_SHARE=true               # optional: share game files with the site's other arcades
WIFI_SSID=Arcade              # optional
WIFI_PSK=secret               # optional
AUTHORIZED_KEYS=ssh-ed25519 AAAA... you@example.com    # optional: SSH keys for root, separated by "|"
AFTER=reboot                  # or poweroff
```

The installer then asks nothing. Kernel options do the same: `thicket.install=auto thicket.disk=/dev/sda
thicket.server=HOST:PORT thicket.fingerprint=FP` (and `thicket.lan=`, `thicket.siteshare=1`, `thicket.after=`).

## On the machine

- **Its settings** are in `/etc/thicket-os/settings.env` (`SERVER_HOST`, `SERVER_PORT`, `SERVER_FINGERPRINT`,
  `SERVER_HOST_LAN`, `SITE_SHARE`); edit it and `systemctl restart thicket-service`. Every arcade runs the same
  system, so these stay through updates.
- **SSH** is off until `/etc/thicket-os/authorized_keys` has a key (root, keys only).
- **Updates**: every Sunday at 03:00 (within an hour) it builds the newest Thicket-OS from
  `github:RhemaGames/Thicket-OS#arcade`, and restarts into it only between 03:00 and 05:00. A machine that was off
  updates when it next starts and restarts into it the next night.
- **Rollback**: the boot menu lists the systems of the last 14 days; pick an older one. To stay on it,
  `nixos-rebuild switch --rollback` over SSH.
- **Games** are in `/srv/thicket/games`; the service's data in `/var/lib/thicket`. Reinstalling erases them; the
  machine then has to be claimed again.

## For developers

No Nix on your machine needed: `./ci.sh` runs it in the `nixos/nix` docker image (with `/dev/kvm` for the VM
tests), keeping its store in the docker volume `thicket-os-nix`.

```sh
./ci.sh build path:.#thicket-arcade     # a package
./ci.sh check                           # every package, the arcade and server VM tests
./ci.sh iso                             # result-iso/thicket-os-<version>-x86_64.iso
```

The packages are the released tarballs listed in `sources.json` (`app.rhemagames.com/packages/tarballs`). Put
`thicket-service-<v>-linux-x86_64.tar.gz` and `thicket-arcade-<v>-linux-x86_64.tar.gz` in `local/` (ignored by
git) to use those instead: a release before it's published, or a test build (`TEST_PACKAGE=1`, which has no live
network in it). `ci.sh` uses `path:.` so Nix sees them. At a release, set each version, URL and sha256 in
`sources.json` (the sha256 is in the tarball's `.sha256` next to it).

| Path | What |
|---|---|
| `pkgs/` | `thicket-service` and `thicket-arcade` from their tarballs (Godot's run-time libraries wrapped in) |
| `modules/thicket-service.nix` | `services.thicket`: Thicket-Service as an arcade or a server (PostgreSQL), on any NixOS |
| `modules/arcade.nix` | `thicket.arcade`: the kiosk (cage), sound, joypads, NetworkManager, no console login |
| `modules/updates.nix` | `thicket.updates`: weekly updates from this flake, rebooting at night |
| `hosts/arcade.nix` | the arcade system every machine runs |
| `installer/` | the installer ISO and `thicket-install` |
| `tests/` | NixOS VM tests: the arcade (kiosk, app linked, a .pck game) and a server |

Thicket-Service's VM suite (`tests/vm`, scenario 36) boots this ISO, installs unattended, and checks the arcade
links to a test server and can be claimed.

## License

GPL-3.0 (see `LICENSE`), like Thicket and Thicket-Service.
