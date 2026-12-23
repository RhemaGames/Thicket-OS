# The installer's drive and Wi-Fi functions (installer/lib.sh), on a machine set up like the ISO: NetworkManager
# lists and joins a simulated Wi-Fi network (mac80211_hwsim and hostapd) and says why it couldn't (238), and a
# THICKET-AUTO folder one folder down on an exFAT disk is found, or a drive that can't be read says why (239). A
# Ventoy stick (244): the ISO a file on the stick's exFAT partition, mapped by device-mapper and mounted on /iso as
# Ventoy does; the folder beside it is found through a mapping of its own, and the stick is this installer's disk.
# The ISO itself must keep NetworkManager's wpa_supplicant (238): checked on its config, since a test VM turns Wi-Fi
# off by itself (qemu-vm.nix), which this machine overrides.
{ pkgs, self }:
let
  inherit (pkgs) lib;
  iso = self.nixosConfigurations.installer.config;
in
assert lib.assertMsg (iso.systemd.services ? wpa_supplicant)
  "the installer ISO has no wpa_supplicant, so NetworkManager can't join Wi-Fi (238)";
assert lib.assertMsg (iso.boot.supportedFilesystems.exfat or false) "the installer ISO can't read exFAT (239)";
pkgs.testers.runNixOSTest {
  name = "thicket-installer";
  # Never the internet: an arcade that can't reach its server tries the live ones, and ci.sh's container has no sandbox
  defaults.virtualisation.restrictNetwork = true;
  nodes.machine = { lib, pkgs, ... }: {
    boot.kernelModules = [ "mac80211_hwsim" ];  # two radios: wlan0 the access point, wlan1 the installer's
    boot.supportedFilesystems = [ "exfat" "ntfs" ];
    networking.networkmanager.enable = true;
    networking.networkmanager.unmanaged = [ "wlan0" ];
    networking.wireless.enable = lib.mkOverride 0 true;  # qemu-vm.nix turns it off; NetworkManager needs it
    # the access point: radio wlan0 moved into its own network namespace (testScript), so the installer's traffic
    # crosses the simulated air; it gives addresses, as a real one does (NetworkManager waits for one)
    environment.etc."hostapd-test.conf".text = ''
      interface=wlan0
      driver=nl80211
      ssid=Thicket Test
      hw_mode=g
      channel=6
      country_code=US
      wpa=2
      wpa_key_mgmt=WPA-PSK
      rsn_pairwise=CCMP
      wpa_passphrase=thicket-pass-1
    '';
    virtualisation.emptyDiskImages = [ 64 16 ];  # vdb: an exFAT stick; vdc: no filesystem
    # 244: a USB stick (made empty by the test script, in the VM's state folder), for the Ventoy layout
    virtualisation.qemu.options = [ "-device qemu-xhci,id=xhci"
      "-drive if=none,id=ventoy,format=raw,file=$TMPDIR/ventoy.img" "-device usb-storage,bus=xhci.0,drive=ventoy,removable=on" ];
    environment.systemPackages = with pkgs; [ exfatprogs hostapd iw dnsmasq gptfdisk e2fsprogs lvm2 ];
  };
  testScript = ''
    import shlex
    machine.state_dir.mkdir(parents=True, exist_ok=True)
    with open(machine.state_dir / "ventoy.img", "wb") as f:
        f.truncate(256 * 1024 * 1024)

    def sh(cmd):
        return "bash -c " + shlex.quote("LOG=/tmp/install.log; . ${../installer/lib.sh}; " + cmd)

    machine.wait_for_unit("NetworkManager.service")
    machine.wait_until_succeeds("test -e /sys/class/net/wlan0/phy80211/name", timeout=30)
    machine.succeed("ip netns add ap", "iw phy $(cat /sys/class/net/wlan0/phy80211/name) set netns name ap")
    ap = "ip netns exec ap "
    machine.succeed(ap + "ip link set lo up", ap + "ip addr add 10.77.0.1/24 dev wlan0",
                    ap + "hostapd -B -P /run/hostapd-test.pid /etc/hostapd-test.conf")
    machine.wait_until_succeeds(ap + "ip link show wlan0 | grep -q 'state UP'", timeout=30)
    machine.succeed(ap + "dnsmasq --port=0 --interface=wlan0 --bind-interfaces --dhcp-range=10.77.0.10,10.77.0.50,1h --pid-file=/run/dnsmasq-test.pid --log-dhcp")
    with subtest("238: the Wi-Fi networks in reach are listed"):
        machine.wait_until_succeeds(sh("wifi_scan") + " | grep -q '^Thicket Test\t'", timeout=90)
        print(machine.succeed(sh("wifi_scan")))
    with subtest("238: a wrong password says so, and leaves no profile"):
        status, out = machine.execute(sh("wifi_join 'Thicket Test' wrong-password-1"))
        assert status != 0 and "refused the password" in out, out
        machine.fail("nmcli -t -f NAME connection | grep -qx 'Thicket Test'")
    with subtest("238: a network that isn't there says so"):
        status, out = machine.execute(sh("wifi_join 'Nowhere Near' thicket-pass-1"))
        assert status != 0 and "No network named Nowhere Near" in out, out
    with subtest("238: the right password joins"):
        machine.succeed(sh("wifi_join 'Thicket Test' thicket-pass-1"))
        machine.wait_until_succeeds("nmcli -t -f GENERAL.STATE dev show wlan1 | grep -q '(connected)'", timeout=60)
        machine.succeed("ip -4 addr show wlan1 | grep -q 'inet 10.77.0.'")
    with subtest("239: a THICKET-AUTO folder one folder down on an exFAT stick is found, read-only"):
        machine.succeed("mkfs.exfat -L STICK /dev/vdb", "mkdir /x", "mount /dev/vdb /x",
                        "mkdir -p '/x/Arcade setup/THICKET-AUTO'", "echo code > '/x/Arcade setup/THICKET-AUTO/claim-1.code'",
                        "umount /x")
        out = machine.succeed(sh("auto_dirs_on /dev/vdb"))
        assert out.strip() == "/dev/vdb|/run/thicket-media/vdb/Arcade setup/THICKET-AUTO", out
        machine.succeed("findmnt -no FSTYPE,OPTIONS /run/thicket-media/vdb | grep -E '^exfat +ro,'")
    with subtest("239: a drive that can't be read says why"):
        machine.fail(sh("mounted_at /dev/vdc"))
        out = machine.succeed("cat /tmp/thicket-mount-error")
        assert out.startswith("/dev/vdc (no filesystem found): "), out
    with subtest("244: a Ventoy stick: the folder beside the ISO is found, and the stick is the installer's disk"):
        stick = machine.succeed("lsblk -dnpo NAME,TRAN | awk '$2 == \"usb\" { print $1 }'").strip()
        assert stick.startswith("/dev/sd"), stick
        machine.succeed(f"sgdisk -n1:1MiB:+200MiB -t1:0700 {stick}", "udevadm settle",
                        f"mkfs.exfat -L Ventoy {stick}1", "mkdir -p /v", f"mount {stick}1 /v",
                        "mkdir /v/THICKET-AUTO", "echo code > /v/THICKET-AUTO/claim-1.code",
                        "dd if=/dev/zero of=/v/thicket-os.iso bs=1M count=64 status=none", "mkfs.ext4 -q -F /v/thicket-os.iso",
                        # a mark in the first sector, which ext4 leaves alone: where the file starts on the partition
                        "printf THICKET-VENTOY-MARK | dd of=/v/thicket-os.iso conv=notrunc status=none", "umount /v")
        offset = int(machine.succeed(f"grep -obUa THICKET-VENTOY-MARK {stick}1 | head -1 | cut -d: -f1").strip())
        assert offset % 512 == 0, offset
        machine.succeed(f"dmsetup create ventoy --readonly --table '0 131072 linear {stick}1 {offset // 512}'",
                        "mkdir -p /iso", "mount -o ro /dev/mapper/ventoy /iso")
        out = machine.succeed(sh("boot_disk"))
        assert out.strip() == stick.removeprefix("/dev/"), out
        machine.fail(f"mount -o ro {stick}1 /v")  # what the installer met: the partition itself is held
        out = machine.succeed(sh("find_auto_dirs"))
        assert out.strip() == f"{stick}1|/run/thicket-media/{stick.removeprefix('/dev/')}1/THICKET-AUTO", out
        machine.succeed(f"findmnt -no SOURCE,FSTYPE,OPTIONS /run/thicket-media/{stick.removeprefix('/dev/')}1 | grep -E '^/dev/mapper/thicket-sd[a-z]1 +exfat +ro,'")
  '';
}
