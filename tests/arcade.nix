# The arcade as installed: Thicket-Service in arcade mode with this machine's settings.env, the kiosk running the
# Thicket app, the app linked to the service, and a .pck in the games folder run by godot-runner as the app does.
{ pkgs, self }:
let
  # a FAT USB stick with a THICKET-AUTO folder and a claim code in it, for MEDIA=mount (235)
  stick = pkgs.runCommand "thicket-test-stick.img" { nativeBuildInputs = [ pkgs.dosfstools pkgs.mtools ]; } ''
    truncate -s 8M $out
    mkfs.vfat -n STICK $out
    mmd -i $out ::/THICKET-AUTO
    echo thicket-claim-code:dGVzdA== > code
    mcopy -i $out code ::/THICKET-AUTO/claim-1.code
  '';
in
pkgs.testers.runNixOSTest {
  name = "thicket-arcade";
  # Never the internet: an arcade that can't reach its server tries the live ones, and ci.sh's container has no sandbox
  defaults.virtualisation.restrictNetwork = true;
  nodes.machine = { lib, ... }: {
    imports = with self.nixosModules; [ thicket-service arcade updates machine ../hosts/arcade.nix ];
    thicket.updates.enable = false;  # no internet in tests
    networking.hostName = lib.mkOverride 0 "";  # as an installed arcade: named at runtime (243; the test driver names it too)
    virtualisation = { memorySize = 3072; cores = 2; diskSize = 4096; };
    virtualisation.qemu.options = [
      "-device qemu-xhci,id=xhci" "-drive if=none,id=stick,format=raw,readonly=on,file=${stick}" "-device usb-storage,bus=xhci.0,drive=stick"
    ];
    environment.etc."thicket-os/settings.env" = {
      mode = "0640"; group = "thicket";
      text = ''
        SERVER_HOST=10.0.2.99
        SERVER_PORT=63000
        SERVER_FINGERPRINT=${lib.fixedWidthString 64 "a" ""}
        SITE_SHARE=true
        DISPLAY_ROTATION=right
      '';
    };
  };
  testScript = ''
    machine.wait_for_unit("thicket-service.service")
    machine.wait_until_succeeds("ss -Hlun 'sport = :63000' | grep -q 127.0.0.1", timeout=120)
    with subtest("settings.env is in the config the service runs with"):
        machine.succeed("grep -qx 'SERVER_HOST=\"10.0.2.99\"' /run/thicket/thicket.config.s")
        machine.succeed("grep -qx 'SITE_SHARE=true' /run/thicket/thicket.config.s")
        machine.succeed("grep -qx 'BIND=\"127.0.0.1\"' /run/thicket/thicket.config.s")
    with subtest("the service has its file store: without one no game can come (384)"):
        machine.wait_until_succeeds("runuser -u thicket -- test -w /var/lib/thicket/storage/files", timeout=60)
        machine.succeed("runuser -u thicket -- test -w /var/lib/thicket/storage/blocks/partial")
        machine.fail("journalctl -u thicket-service --no-pager | grep -q 'File storage disabled'")
    with subtest("site share opens UDP 63001"):
        machine.succeed("iptables -S nixos-fw | grep -q 'dport 63001'")
    with subtest("the kiosk runs the Thicket app, linked to the service"):
        machine.wait_for_unit("cage-tty1.service")
        machine.wait_until_succeeds("pgrep -u arcade -f lib/thicket-arcade/Thicket.x86_64", timeout=120)
        machine.wait_until_succeeds("journalctl -u thicket-service --no-pager | grep -q 'Client connected: '", timeout=240)
        machine.sleep(10)
        machine.screenshot("kiosk")
    with subtest("the app comes back when it quits"):
        machine.succeed("pkill -u arcade -f lib/thicket-arcade/Thicket.x86_64")
        machine.sleep(5)
        machine.wait_until_succeeds("pgrep -u arcade -f lib/thicket-arcade/Thicket.x86_64", timeout=120)
    with subtest("no login prompt, no SSH without keys"):
        machine.fail("systemctl is-active getty@tty1.service")
        machine.fail("systemctl is-active sshd.service")
    # 208: the kiosk's screen and touch screens follow DISPLAY_ROTATION
    wl = "runuser -u arcade -- env XDG_RUNTIME_DIR=/run/user/$(id -u arcade) WAYLAND_DISPLAY=wayland-0 "
    with subtest("DISPLAY_ROTATION=right: the kiosk's screen is portrait"):
        machine.wait_until_succeeds(wl + "wlr-randr | grep -q 'Transform: 90'", timeout=60)
        machine.screenshot("portrait")
    with subtest("...and touch screens are turned with it"):
        machine.succeed("grep -q 'LIBINPUT_CALIBRATION_MATRIX}=\"0 1 0 -1 0 1\"' /run/udev/rules.d/99-thicket-touch.rules")
    with subtest("the installer's claim code file is where the service looks (222)"):
        machine.succeed("grep -qx 'CLAIM_CODE_FILE=\"/etc/thicket-os/claim.code\"' /run/thicket/thicket.config.s")

    # 210: the settings helper
    state = "/var/lib/thicket/godot/app_userdata/Thicket-Service/claim_state"
    def ask(name, text):
        machine.succeed(f"runuser -u arcade -- sh -c 'printf \"{text}\" > /var/lib/thicket-os/requests/{name}.req'")
        machine.wait_until_succeeds(f"test -f /var/lib/thicket-os/results/{name}.result", timeout=30)
        return machine.succeed(f"cat /var/lib/thicket-os/results/{name}.result").strip()
    with subtest("the app turns the screen through the helper"):
        machine.succeed("mkdir -p /boot/grub")  # where an installed arcade's GRUB keeps its environment block (245c)
        r = ask("rot", "DISPLAY_ROTATION=left\\n")
        assert r == "ok", r
        machine.succeed("grep -qx 'DISPLAY_ROTATION=left' /etc/thicket-os/settings.env")
        machine.succeed("stat -c '%U:%G %a' /etc/thicket-os/settings.env | grep -qx 'root:thicket 640'")
        machine.wait_until_succeeds(wl + "wlr-randr | grep -q 'Transform: 270'", timeout=30)
    with subtest("...and the boot splash with it, from the next boot (245c)"):
        machine.succeed("grep -qx 'thicket_video=video=panel_orientation=right_side_up' /boot/grub/grubenv")
        r = ask("rot2", "DISPLAY_ROTATION=normal\\n")
        assert r == "ok", r
        machine.fail("grep -q thicket_video /boot/grub/grubenv")
        r = ask("rot3", "DISPLAY_ROTATION=left\\n")
        assert r == "ok", r
    with subtest("a bad value or an unknown key is refused, and nothing changes"):
        r = ask("bad", "DISPLAY_ROTATION=sideways\\n")
        assert r.startswith("error: DISPLAY_ROTATION"), r
        r = ask("key", "SSH=yes\\n")
        assert r == "error: SSH can't be set here", r
        machine.succeed("grep -qx 'DISPLAY_ROTATION=left' /etc/thicket-os/settings.env")
    with subtest("a new server is refused while the arcade is claimed"):
        machine.succeed(f"install -D -o thicket -g thicket -m 0640 /dev/null {state} && printf 'COMPANY=c1\\nLOCATION=l1\\n' > {state}")
        r = ask("srv1", "SERVER_HOST=10.0.2.98\\nSERVER_FINGERPRINT=" + "b" * 64 + "\\n")
        assert r.startswith("error: this arcade is claimed"), r
        machine.succeed("grep -qx 'SERVER_HOST=10.0.2.99' /etc/thicket-os/settings.env")
    with subtest("...and taken while it isn't, restarting the service with it"):
        machine.succeed(f"printf 'COMPANY=\\nLOCATION=\\n' > {state}")
        r = ask("srv2", "SERVER_HOST=10.0.2.98\\nSERVER_FINGERPRINT=" + "b" * 64 + "\\n")
        assert r == "ok", r
        machine.wait_until_succeeds("grep -qx 'SERVER_HOST=\"10.0.2.98\"' /run/thicket/thicket.config.s", timeout=60)
        r = ask("srv3", "SERVER_HOST=10.0.2.97\\nSERVER_FINGERPRINT=\\n")
        assert r == "error: a server needs its fingerprint", r
    with subtest("requests in quick succession are all answered (227)"):
        # 8 requests, each sent as soon as the last is answered, so each is its own start: well past systemd's
        # default 5 starts in 10 s. Without 227 the helper stops answering (start-limit-hit).
        machine.succeed("runuser -u arcade -- timeout 60 sh -c 'for i in 0 1 2 3 4 5 6 7; do printf \"DISPLAY_ROTATION=sideways\\\\n\" > /var/lib/thicket-os/requests/quick$i.req; until [ -f /var/lib/thicket-os/results/quick$i.result ]; do sleep 0.05; done; done'")
        for i in range(8):
            r = machine.succeed(f"cat /var/lib/thicket-os/results/quick{i}.result").strip()
            assert r.startswith("error: DISPLAY_ROTATION"), r
        machine.succeed("systemctl is-active thicket-os-settings.path")
        r = ask("quick8", "DISPLAY_ROTATION=right\\n")
        assert r == "ok", r
        machine.succeed("grep -qx 'DISPLAY_ROTATION=right' /etc/thicket-os/settings.env")
    with subtest("MEDIA=mount: the USB stick, read-only, for the app to choose a claim code from (235)"):
        r = ask("media1", "MEDIA=mount\\n")
        assert r == "ok", r
        machine.succeed("runuser -u arcade -- grep -qx 'thicket-claim-code:dGVzdA==' /run/thicket-os/media/*/THICKET-AUTO/claim-1.code")
        machine.succeed("findmnt -rno OPTIONS --target /run/thicket-os/media/sda* | grep -q '^ro,.*nosuid,nodev,noexec'")
        machine.fail("runuser -u arcade -- touch /run/thicket-os/media/sda*/x")
        r = ask("media2", "MEDIA=mount\\n")  # again: what's mounted stays as it is
        assert r == "ok", r
        r = ask("media3", "MEDIA=unmount\\n")
        assert r == "ok", r
        machine.fail("ls /run/thicket-os/media/*/THICKET-AUTO")
        r = ask("media4", "MEDIA=eject\\n")
        assert r == "error: MEDIA is mount or unmount", r
    with subtest("POWER: a restart is put off 5 s, so the answer gets back; only on its own (294)"):
        r = ask("pow1", "POWER=restart\\nDISPLAY_ROTATION=right\\n")
        assert r == "error: POWER goes on its own", r
        r = ask("pow2", "POWER=explode\\n")
        assert r == "error: POWER is restart or poweroff", r
        r = ask("pow3", "POWER=restart\\n")
        assert r == "ok", r
        machine.succeed("systemctl list-timers --all | grep -q thicket-power.timer")
        machine.succeed("systemctl stop thicket-power.timer")  # the test goes on: no restart
        r = ask("pow4", "POWER=poweroff\\n")
        assert r == "ok", r
        machine.succeed("systemctl cat thicket-power.service | grep -q 'systemctl poweroff'")
        machine.succeed("systemctl stop thicket-power.timer")
    with subtest("NETWORK_WIRELESS / NETWORK_WIRED: switched, kept, and refused when not on or off (285)"):
        r = ask("net1", "NETWORK_WIRELESS=off\\n")
        assert r == "ok", r
        machine.succeed("nmcli radio wifi | grep -qx disabled")
        machine.succeed("grep -qx 'NETWORK_WIRELESS=off' /etc/thicket-os/settings.env")
        r = ask("net2", "NETWORK_WIRELESS=on\\n")
        assert r == "ok", r
        machine.succeed("nmcli radio wifi | grep -qx enabled")
        r = ask("net3", "NETWORK_WIRED=maybe\\n")
        assert r == "error: NETWORK_WIRED is on or off", r
        machine.succeed("systemctl is-active thicket-network.service")
    with subtest("HOSTNAME: the machine is named, and settings.env says so (243)"):
        r = ask("host1", "HOSTNAME=lobby-left\\n")
        assert r == "ok", r
        machine.succeed("grep -qx lobby-left /etc/hostname && [ \"$(hostname)\" = lobby-left ]")
        machine.succeed("grep -qx 'HOSTNAME=lobby-left' /etc/thicket-os/settings.env")
        r = ask("host2", "HOSTNAME=Lobby_Left\\n")
        assert r.startswith("error: HOSTNAME is 1 to 63"), r
        machine.succeed("grep -qx lobby-left /etc/hostname")
    with subtest("...and follows the arcade's own name, from the service's claim state (243)"):
        machine.succeed(f"printf 'COMPANY=\\nLOCATION=\\nHOSTNAME=bar-left\\n' > {state}")
        machine.wait_until_succeeds("grep -qx bar-left /etc/hostname && [ \"$(hostname)\" = bar-left ]", timeout=30)
        machine.wait_until_succeeds("grep -qx 'HOSTNAME=bar-left' /etc/thicket-os/settings.env", timeout=15)  # written just after /etc/hostname
        machine.succeed(f"printf 'COMPANY=\\nLOCATION=\\nHOSTNAME=Not Valid\\n' > {state}")
        machine.sleep(3)
        machine.succeed("grep -qx bar-left /etc/hostname")
    with subtest("SSH_KEYS: SSH comes on with the keys setup gives, and goes off without (245b)"):
        machine.succeed("ssh-keygen -q -t ed25519 -N \"\" -C setup-key -f /tmp/k1", "ssh-keygen -q -t ed25519 -N \"\" -C second -f /tmp/k2")
        k1 = machine.succeed("cat /tmp/k1.pub").strip()
        k2 = machine.succeed("cat /tmp/k2.pub").strip()
        r = ask("ssh1", f"SSH_KEYS={k1}|{k2}\\n")
        assert r == "ok", r
        machine.succeed("[ $(grep -c . /etc/thicket-os/authorized_keys) = 2 ]", "grep -q setup-key /etc/thicket-os/authorized_keys")
        machine.succeed("stat -c '%U %a' /etc/thicket-os/authorized_keys | grep -qx 'root 644'")
        machine.wait_for_unit("sshd.service")
        # a login with the key is accepted (the session itself is left: root's user manager is slow to start here)
        machine.execute("timeout 15 ssh -T -o StrictHostKeyChecking=no -o BatchMode=yes -i /tmp/k1 root@localhost true")
        machine.succeed("journalctl -u sshd --no-pager | grep -q 'Accepted publickey for root'")
        r = ask("ssh2", "SSH_KEYS=not-a-key AAAA\\n")
        assert r.startswith("error: not an SSH public key"), r
        machine.succeed("[ $(grep -c . /etc/thicket-os/authorized_keys) = 2 ]")
        r = ask("ssh3", "SSH_KEYS=\\n")
        assert r == "ok", r
        machine.succeed("! [ -s /etc/thicket-os/authorized_keys ]")
        machine.wait_until_fails("systemctl is-active sshd.service", timeout=20)
        machine.fail("grep -q SSH_KEYS /etc/thicket-os/settings.env")
    with subtest("a request that's a link is dropped unread"):
        machine.succeed("runuser -u arcade -- ln -s /etc/shadow /var/lib/thicket-os/requests/link.req")
        machine.wait_until_succeeds("test ! -e /var/lib/thicket-os/requests/link.req", timeout=30)
        machine.fail("test -e /var/lib/thicket-os/results/link.result")
    with subtest("only the arcade's group may ask"):
        machine.fail("runuser -u thicket -- touch /var/lib/thicket-os/requests/x.req")

    # 211: Thicket-OS's name and Rhema Games' logo at boot
    with subtest("the boot menu and splash are Thicket-OS's"):
        machine.succeed("grep -q '^NAME=\"\\?Thicket-OS' /etc/os-release")
        machine.succeed("grep -q 'Theme=thicket' /etc/plymouth/plymouthd.conf")

    with subtest("the service may install games, and the arcade app may read them"):
        machine.succeed("pid=$(systemctl show -p MainPID --value thicket-service) && nsenter -t $pid -m -- "
                        "runuser -u thicket -- mkdir -p -m 0750 /srv/thicket/games/com.example.w")
        machine.succeed("runuser -u arcade -- ls /srv/thicket/games/com.example.w && rmdir /srv/thicket/games/com.example.w")

    with subtest("a .pck in the games folder runs with godot-runner"):
        machine.succeed("install -d -o root -g thicket -m 0750 /srv/thicket/games/com.example.t "
                        "&& install -o root -g thicket -m 0640 ${pkgs.thicket-arcade}/lib/thicket-arcade/Thicket.pck /srv/thicket/games/com.example.t/game.pck")
        machine.succeed("runuser -u arcade -- ${pkgs.thicket-arcade}/lib/thicket-arcade/godot-runner --headless "
                        "--main-pack /srv/thicket/games/com.example.t/game.pck --quit-after 120 2>&1 | tee /tmp/pck.log "
                        "| grep -q 'Godot Engine'")
        machine.fail("grep -q 'Couldn.t load project data\\|Error: Couldn' /tmp/pck.log")
  '';
}
