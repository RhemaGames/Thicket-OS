# The arcade as installed: Thicket-Service in arcade mode with this machine's settings.env, the kiosk running the
# Thicket app, the app linked to the service, and a .pck in the games folder run by godot-runner as the app does.
{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "thicket-arcade";
  nodes.machine = { lib, ... }: {
    imports = with self.nixosModules; [ thicket-service arcade updates ../hosts/arcade.nix ];
    thicket.updates.enable = false;  # no internet in tests
    virtualisation = { memorySize = 3072; cores = 2; diskSize = 4096; };
    environment.etc."thicket-os/settings.env" = {
      mode = "0640"; group = "thicket";
      text = ''
        SERVER_HOST=10.0.2.99
        SERVER_PORT=63000
        SERVER_FINGERPRINT=${lib.fixedWidthString 64 "a" ""}
        SITE_SHARE=true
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
    with subtest("a .pck in the games folder runs with godot-runner"):
        machine.succeed("install -d -o root -g thicket -m 0750 /srv/thicket/games/com.example.t "
                        "&& install -o root -g thicket -m 0640 ${pkgs.thicket-arcade}/lib/thicket-arcade/Thicket.pck /srv/thicket/games/com.example.t/game.pck")
        machine.succeed("runuser -u arcade -- ${pkgs.thicket-arcade}/lib/thicket-arcade/godot-runner --headless "
                        "--main-pack /srv/thicket/games/com.example.t/game.pck --quit-after 120 2>&1 | tee /tmp/pck.log "
                        "| grep -q 'Godot Engine'")
        machine.fail("grep -q 'Couldn.t load project data\\|Error: Couldn' /tmp/pck.log")
  '';
}
