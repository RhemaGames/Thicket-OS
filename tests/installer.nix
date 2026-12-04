# The installer's drive and Wi-Fi functions (installer/lib.sh), on a machine set up like the ISO: NetworkManager
# lists and joins a simulated Wi-Fi network (mac80211_hwsim and hostapd) and says why it couldn't (238), and a
# THICKET-AUTO folder one folder down on an exFAT disk is found, or a drive that can't be read says why (239).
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
    environment.systemPackages = with pkgs; [ exfatprogs hostapd iw dnsmasq ];
  };
  testScript = ''
    import shlex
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
  '';
}
