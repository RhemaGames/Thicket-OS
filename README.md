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
     `doc/arcade-setup.md`); leave them empty to use Rhema Games' network,
   - **how the screen is mounted**: landscape, portrait (the monitor turned clockwise or counter-clockwise), or
     upside down,
   - **remote access (SSH)**, off unless you give it a key: from a file on a USB stick (`authorized_keys` or a
     `.pub`), from your GitHub user name (it fetches `github.com/<name>.keys`, so it needs the network), or typed
     in. It shows each key's fingerprint to confirm, and at the end the machine's own SSH fingerprint, so you can
     check it the first time you connect,
   - **a claim code** from Mgr (optional): the machine then claims itself for its company and location when it
     first starts, with nobody logging in at it.
4. It installs (no internet needed for this) and restarts. Take the stick out. It also adds a **Thicket-OS** entry
   at the top of the firmware's boot order, so the machine starts from its disk, not the stick or the network; if
   the firmware refuses one, it still starts from the disk's fallback path.
5. With a claim code, the arcade claims itself and is ready. Otherwise the Thicket app shows its first-time setup:
   log in with your Dashboard account and claim the machine for your company and location, as in
   Thicket-Service's `doc/arcade-setup.md`, step 2.

### Many machines

Mgr's **New arcades** screen writes all of this for you onto a stick. By hand: put a second USB stick (or any
removable media) next to the installer stick with a folder named `THICKET-AUTO` at its top, or a stick labelled
`THICKET-AUTO`, holding `install.env`:

```sh
DISK=/dev/sda                 # optional: the first disk found otherwise
SERVER=thicket.example.com:63000
FINGERPRINT=c5583bd374640255e796d57e2bfdf6bbd21dfc829336b6b2b7f09610c3837700
LAN=192.168.1.20              # optional: the server's address on this site's network
SITE_SHARE=true               # optional: share game files with the site's other arcades
WIFI_SSID=Arcade              # optional
WIFI_PSK=secret               # optional
AUTHORIZED_KEYS=ssh-ed25519 AAAA... you@example.com    # optional: SSH keys for root, separated by "|"
AUTHORIZED_KEYS_GITHUB=you    # optional: GitHub user names whose keys are fetched (needs the network)
DISPLAY_ROTATION=normal       # optional: normal, right (turned clockwise), left or inverted
CLAIM_CODE=thicket-claim-code:...   # optional: or claim-*.code files, below
AFTER=reboot                  # or poweroff
```

The installer then asks nothing. Also read from the folder, with or without `install.env` (an interactive install
offers them): SSH keys in `authorized_keys` and `*.pub`, and claim codes in `claim.code` or `claim-1.code`,
`claim-2.code`, .... Each machine takes the first unused code and renames it `.used`, so one stick sets up as many
machines as it has codes (on a read-only stick, one). If two sticks have different `install.env`, the installer
stops and says which. Kernel options do the same: `thicket.install=auto thicket.disk=/dev/sda
thicket.server=HOST:PORT thicket.fingerprint=FP` (and `thicket.lan=`, `thicket.siteshare=1`, `thicket.after=`,
`thicket.rotation=`).

## On the machine

- **Its settings** are in `/etc/thicket-os/settings.env` (`SERVER_HOST`, `SERVER_PORT`, `SERVER_FINGERPRINT`,
  `SERVER_HOST_LAN`, `SITE_SHARE`, `DISPLAY_ROTATION`); edit it and `systemctl restart thicket-service` (or
  `cage-tty1` for the rotation). Every arcade runs the same system, so these stay through updates.
- **The arcade app changes them** through `thicket-os-settings`: it drops `KEY=VALUE` lines in
  `/var/lib/thicket-os/requests/<name>.req` (only the `arcade` user may), and the helper checks each value as the
  installer does, writes `settings.env` (or joins a Wi-Fi network), applies it, and answers "ok" or "error: why"
  in `/var/lib/thicket-os/results/<name>.result`. It refuses a new server while the machine is claimed: retire it
  first (Mgr, or the app's This machine screen).
- **Screen rotation** turns every screen of the kiosk (`thicket-rotate right`, with `wlr-randr`) and touch screens
  with it (libinput's calibration matrix). The boot menu and boot messages stay landscape.
- **A claim code** in `/etc/thicket-os/claim.code` (from the installer) is tried when the arcade first reaches its
  server; if it's refused (used, expired, or for another company), the app's setup says why and you claim it at the
  screen as usual.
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
| `modules/machine.nix` | `thicket.machine`: `/etc/thicket-os` settings, screen rotation, the claim code, and the settings helper |
| `branding/` | Rhema Games' logo for the boot menu and splash, rendered from `Logo2.svg` by `render.gd` (Godot) |
| `hosts/arcade.nix` | the arcade system every machine runs |
| `installer/` | the installer ISO and `thicket-install` |
| `tests/` | NixOS VM tests: the arcade (kiosk, app linked, rotation, the settings helper, a .pck game) and a server |

Thicket-Service's VM suite (`tests/vm`, scenario 36) boots this ISO, installs unattended, and checks the arcade
links to a test server and can be claimed.

## License

GPL-3.0 (see `LICENSE`), like Thicket and Thicket-Service.
