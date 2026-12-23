# Server mode: PostgreSQL, the tables from thicket.sql, an admin account, listening on every address.
{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "thicket-server";
  # Never the internet: an arcade that can't reach its server tries the live ones, and ci.sh's container has no sandbox
  defaults.virtualisation.restrictNetwork = true;
  nodes.machine = {
    imports = with self.nixosModules; [ thicket-service arcade updates ];
    services.thicket = { enable = true; mode = "server"; genesis = true; publicHost = "192.168.1.2"; };
    virtualisation.memorySize = 2048;
  };
  testScript = ''
    machine.wait_for_unit("thicket-db-init.service")
    machine.wait_for_unit("thicket-service.service")
    machine.wait_until_succeeds("ss -Hlun 'sport = :63000' | grep -qv 127.0.0.1", timeout=120)
    machine.succeed("runuser -u thicket -- psql -h /run/postgresql -d thicket -Atc 'SELECT 1 FROM users LIMIT 1' >/dev/null")
    machine.succeed("test -s /root/thicket-admin.txt")
    machine.succeed("runuser -u thicket -- psql -h /run/postgresql -d thicket -Atc \"SELECT count(*) FROM users WHERE type = 'admin'\" | grep -qx 1")
    machine.wait_until_succeeds("journalctl -u thicket-service --no-pager | grep -q 'Node fingerprint: '", timeout=120)
    machine.succeed("iptables -S nixos-fw | grep -q 'dport 63000'")
    # the database setup runs again at each boot without changing anything
    machine.succeed("systemctl restart thicket-db-init.service")
    machine.succeed("runuser -u thicket -- psql -h /run/postgresql -d thicket -Atc \"SELECT count(*) FROM users WHERE type = 'admin'\" | grep -qx 1")
  '';
}
