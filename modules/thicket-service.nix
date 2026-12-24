# services.thicket: Thicket-Service on NixOS, as an arcade (the default) or a server.
# It writes /etc/thicket/thicket.config with every key Thicket-Service's thicket-setup writes (same defaults), and
# runs the service with the same hardening as the deb, rpm and tarball. Node-hosted game servers aren't supported
# here (as in the snap).
{ config, lib, pkgs, ... }:
let
  cfg = config.services.thicket;
  arcade = cfg.mode == "arcade";
  share = "${cfg.package}/share/thicket-service";
  str = s: ''"${lib.replaceStrings [ "\\" "\"" ] [ "\\\\" "\\\"" ] s}"'';
  arr = l: "[${lib.concatMapStringsSep ", " str l}]";
  bool = b: if b then "true" else "false";
  val = v: if builtins.isBool v then bool v else if builtins.isList v then arr v
    else if builtins.isString v then str v else toString v;
  lines = file: lib.filter (l: l != "" && !(lib.hasPrefix "#" l) && builtins.match "[[:space:]].*" l == null)
    (lib.splitString "\n" (builtins.readFile file));
  port = cfg.port;

  sections = lib.recursiveUpdate {
    Service = { MODE = if arcade then "ARCADE" else "SERVER"; UDP = true; TCP = true; DB = !arcade; };
    Network = {
      ENET_PORT = port;
      BIND = if arcade then "127.0.0.1" else "*";
      SERVER_HOST = cfg.serverHost;
      SERVER_PORT = cfg.serverPort;
      SERVER_FINGERPRINT = cfg.serverFingerprint;
      SERVER_HOST_LAN = cfg.serverHostLan;
      BOOTSTRAP_NODES = if arcade then lines "${share}/bootstrap-nodes.txt" else [ ];
      PRIMARY_COMPANY = lib.head (lines "${share}/primary-company.txt" ++ [ "" ]);
      NEWS_LOCATION = "";
      SERVER_DTLS = true;
      HW_REPORT_INTERVAL = 300;
      PUBLIC_HOST = cfg.publicHost;
      SEED_NODES = cfg.seedNodes;
      JOIN_TOKEN = "";  # from joinTokenFile at start, never in the store
      GENESIS_NODES = [ ];
      GENESIS_SELF = cfg.genesis;
      MAX_NODE_LINKS = 8;
      NODE_FORGET_DAYS = 14;
      MAX_CLIENTS = 256;
      MAX_CHILDREN = 0;
      WS_PORT = 0;
      WS_CERT = "";
      WS_KEY = "";
      WS_MAX_CLIENTS = 1024;
      RENDEZVOUS_PORT = port + 500;
      RELAY_PORTS = "${toString (port + 501)}-${toString (port + 600)}";
      RELAY_MAX = 100;
      UDP_PORT = 8012;
      TCP_PORT = 9012;
    };
    Lobbies = {
      NODE_HOSTS = 0; NODE_HOST_MEM = 512; NODE_HOST_CPU = 100; NODE_HOST_IDLE = 300; NODE_HOST_APPS = [ ];
      NODE_HOST_PORTS = "${toString (port + 601)}-${toString (port + 700)}";
      REJOIN_SECS = 60;
    };
    Storage = {
      STORAGE_ROOT = "/srv/thicket";
      DATA_ROOT = "/var/lib/thicket";
      GAMES_ROOT = "/srv/thicket/games";
      # thicket-setup's defaults: in StateDirectory, the one place besides the games folder the service may write (384)
      FILE_ROOT = "/var/lib/thicket/storage/files"; BLOCK_ROOT = "/var/lib/thicket/storage/blocks";
      FILE_MAX_SIZE = 0; VIDEO_MAX_SIZE = 104857600; COMPANY_QUOTA = 536870912; USER_QUOTA = 268435456;
      PROFILE_IMAGE_MAX_LOGO = 1048576; PROFILE_IMAGE_MAX_BANNER = 4194304; PROFILE_IMAGE_MAX_BACKGROUND = 8388608;
      FETCH_SOURCES = 3; FILE_GC_DAYS = 90; FILE_SWEEP_TIME = 3600;
      FILE_SERVER = false; FILE_SERVER_SPACE = 0; REPLICAS = 2; MIN_HOLDERS = 3; KEEP_FREE = "0.15";
      UPLINK_MBPS = 100; ORIGIN_AWAY_DAYS = 30;
      ARCADE_PREFETCH = cfg.arcadePrefetch;
      SITE_SHARE = cfg.siteShare;
      SITE_PORT = port + 1;
    };
    DB = {
      DB_URL = if arcade then "" else "/run/postgresql";
      DB_PORT = "";
      DB_NAME = "thicket";
      DB_USERNAME = if arcade then "" else "thicket";
      DB_PASSWORD = "";
    };
  } cfg.extraConfig;

  # KEEP_FREE is a float in Godot's ConfigFile: written bare, like setup.sh does
  render = k: v: if k == "KEEP_FREE" then "${k}=${v}" else "${k}=${val v}";
  configText = "; Thicket-Service config, written by NixOS (services.thicket). See its README.md for every key.\n"
    + lib.concatStrings (lib.mapAttrsToList (sec: kv:
      "\n[${sec}]\n\n" + lib.concatStrings (lib.mapAttrsToList (k: v: render k v + "\n") kv)) sections);
  configFile = pkgs.writeText "thicket.config" configText;

  # settingsFile: KEY=VALUE lines (first file) replace those keys in the config (second file). Strings are
  # quoted for Godot's ConfigFile, numbers and true/false written bare; other keys are ignored.
  settingsAwk = pkgs.writeText "thicket-settings.awk" ''
    BEGIN { split("SERVER_HOST SERVER_FINGERPRINT SERVER_HOST_LAN PUBLIC_HOST", s, " "); for (i in s) str[s[i]] = 1
            split("SERVER_PORT SITE_SHARE ARCADE_PREFETCH", b, " "); for (i in b) bare[b[i]] = 1 }
    FNR == NR { if (match($0, /^[A-Z_]+=/)) { k = substr($0, 1, RLENGTH - 1); v = substr($0, RLENGTH + 1)
                  gsub(/^"|"$/, "", v); gsub(/[\\"]/, "", v)
                  if (k in str) set[k] = "\"" v "\""
                  else if ((k in bare) && v ~ /^([0-9]+|true|false)$/) set[k] = v }
                next }
    { if (match($0, /^[A-Z_]+=/)) { k = substr($0, 1, RLENGTH - 1); if (k in set) { print k "=" set[k]; next } } print }
  '';

  # Server: thicket.sql's sections, as Thicket-Service's setup.sh loads them
  dbInit = pkgs.writeShellScript "thicket-db-init" ''
    set -euo pipefail
    # as root: psql runs as postgres; the admin's password goes to /root, as Thicket-Service's setup.sh does
    pg() { (cd / && ${pkgs.util-linux}/bin/runuser -u postgres -- ${config.services.postgresql.package}/bin/psql -X -v ON_ERROR_STOP=1 -q "$@"); }
    section() { ${pkgs.gawk}/bin/awk -v from="$1" -v to="''${2:-}" '
      index($0, from) == 1 { on = 1 }
      to != "" && index($0, to) == 1 { on = 0 }
      on' ${share}/thicket.sql; }
    owner() { { echo "SET ROLE thicket;"; cat; } | pg -d thicket -f -; }
    pg -d thicket -c "REVOKE ALL ON DATABASE thicket FROM PUBLIC" \
      -c "CREATE EXTENSION IF NOT EXISTS pgcrypto" -c "CREATE EXTENSION IF NOT EXISTS pg_trgm"
    if [ -z "$(pg -d thicket -Atc "SELECT to_regclass('public.users')")" ]; then
      section "-- User section" "-- Upgrade an existing install" | owner
    fi
    section "-- Node sync" | owner
    if [ "$(pg -d thicket -Atc "SELECT count(*) FROM users WHERE type = 'admin' AND disabled IS NOT TRUE")" = 0 ] \
      && [ -z "$(pg -d thicket -Atc "SELECT 1 FROM users WHERE username = 'admin'")" ]; then
      pw=$(${pkgs.openssl}/bin/openssl rand -base64 30 | tr -d '/+=\n' | cut -c1-32)
      printf "\\set pw '%s'\nINSERT INTO users (username, secret, type, sync) VALUES ('admin', crypt(:'pw', gen_salt('bf')), 'admin', false);\n" "$pw" | owner
      (umask 077; printf 'Thicket-Service admin account\nusername: admin\npassword: %s\n' "$pw" > /root/thicket-admin.txt)
    fi
  '';
in
{
  options.services.thicket = {
    enable = lib.mkEnableOption "Thicket-Service";
    package = lib.mkPackageOption pkgs "thicket-service" { };
    mode = lib.mkOption {
      type = lib.types.enum [ "arcade" "server" ];
      default = "arcade";
      description = "An arcade (listens on 127.0.0.1 only, for the arcade app) or a server (PostgreSQL, every address).";
    };
    port = lib.mkOption { type = lib.types.port; default = 63000; description = "The service's UDP port (ENET_PORT)."; };
    serverHost = lib.mkOption {
      type = lib.types.str; default = "";
      description = "Arcade: your server's address. Empty: the release's bootstrap nodes (Rhema Games' network).";
    };
    serverPort = lib.mkOption { type = lib.types.port; default = 63000; };
    serverFingerprint = lib.mkOption {
      type = lib.types.str; default = "";
      description = "Arcade: your server's fingerprint (64 hex digits); needed with serverHost.";
    };
    serverHostLan = lib.mkOption { type = lib.types.str; default = ""; description = "Arcade: the server's address on this site's LAN."; };
    siteShare = lib.mkOption { type = lib.types.bool; default = false; description = "Arcade: share game files with the site's other arcades (UDP port + 1, LAN)."; };
    arcadePrefetch = lib.mkOption { type = lib.types.bool; default = false; description = "Arcade: download the catalog's files before anyone asks."; };
    publicHost = lib.mkOption { type = lib.types.str; default = ""; description = "Server: the address other nodes and players dial."; };
    seedNodes = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
    genesis = lib.mkOption { type = lib.types.bool; default = false; description = "Server: the first node of a new network."; };
    joinTokenFile = lib.mkOption {
      # a string, not a path: a path would be copied into the (world-readable) Nix store
      type = lib.types.nullOr lib.types.str; default = null;
      description = "Server: an absolute path to a file holding the owner's setup token, readable by the thicket user (kept out of the Nix store).";
    };
    settingsFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str; default = null;
      example = "/etc/thicket-os/settings.env";
      description = ''
        A file of KEY=VALUE lines read at each start, outside the Nix store, overriding these [Network] and
        [Storage] keys: SERVER_HOST, SERVER_PORT, SERVER_FINGERPRINT, SERVER_HOST_LAN, PUBLIC_HOST, SITE_SHARE,
        ARCADE_PREFETCH. Thicket-OS's installer writes one, so every arcade runs the same system.
      '';
    };
    openFirewall = lib.mkOption { type = lib.types.bool; default = true; description = "Server: open its ports; arcade: SITE_PORT when siteShare."; };
    extraConfig = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf (lib.types.oneOf [ lib.types.str lib.types.int lib.types.bool (lib.types.listOf lib.types.str) ]));
      default = { };
      example = { Storage.FILE_GC_DAYS = 30; };
      description = "Keys merged into the config, by section.";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [
    {
      assertions = [
        { assertion = !arcade || cfg.serverHost == "" || builtins.match "[0-9a-f]{64}" cfg.serverFingerprint != null;
          message = "services.thicket.serverFingerprint (64 hex digits) is needed with serverHost"; }
        { assertion = !arcade || cfg.serverHost != "" || cfg.settingsFile != null || lines "${share}/bootstrap-nodes.txt" != [ ];
          message = "services.thicket.serverHost is needed: this release lists no bootstrap nodes"; }
        { assertion = (sections.Lobbies.NODE_HOSTS or 0) == 0;
          message = "Node-hosted game servers (NODE_HOSTS) aren't supported on NixOS"; }
        { assertion = arcade || !(cfg.genesis && cfg.joinTokenFile != null);
          message = "services.thicket: genesis or joinTokenFile, not both"; }
      ];

      users.users.thicket = { isSystemUser = true; group = "thicket"; home = "/var/lib/thicket"; description = "Thicket Service"; };
      users.groups.thicket = { };

      environment.etc."thicket/thicket.config" = { source = configFile; mode = "0640"; user = "root"; group = "thicket"; };
      systemd.tmpfiles.rules = [
        "d /etc/thicket/tls 0750 root thicket -"
        "d /srv/thicket 0750 root thicket -"
        "d /srv/thicket/games 0750 thicket thicket -"  # the service installs the games turned on for the arcade
      ];

      systemd.services.thicket-service = {
        description = "Thicket Service";
        documentation = [ "https://github.com/RhemaGames/Thicket-Service" ];
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        restartTriggers = [ configFile ];
        environment = {
          HOME = "/var/lib/thicket";
          XDG_DATA_HOME = "/var/lib/thicket";
          XDG_CONFIG_HOME = "/var/lib/thicket/config";
          XDG_CACHE_HOME = "/var/cache/thicket";
        };
        # The config is read-only in /etc; the settings file and a join token go in a private copy (the token
        # file can go once the node has joined)
        script = ''
          conf=/etc/thicket/thicket.config
          ${lib.optionalString (cfg.settingsFile != null) ''
            if [ -s ${cfg.settingsFile} ]; then
              ${pkgs.gawk}/bin/awk -f ${settingsAwk} ${cfg.settingsFile} "$conf" > "$RUNTIME_DIRECTORY/thicket.config.s"
              conf=$RUNTIME_DIRECTORY/thicket.config.s
            fi
          ''}
          ${lib.optionalString (cfg.joinTokenFile != null) ''
            if [ -s ${cfg.joinTokenFile} ]; then
              tok=$(tr -d '[:space:]' < ${cfg.joinTokenFile})
              sed "s/^JOIN_TOKEN=.*/JOIN_TOKEN=\"$tok\"/" "$conf" > "$RUNTIME_DIRECTORY/thicket.config.j"
              conf=$RUNTIME_DIRECTORY/thicket.config.j
            fi
          ''}
          exec ${cfg.package}/bin/thicket-service --headless -- --config "$conf"
        '';
        serviceConfig = {
          Type = "simple";
          User = "thicket";
          Group = "thicket";
          WorkingDirectory = "/var/lib/thicket";
          StateDirectory = "thicket";
          StateDirectoryMode = "0750";
          CacheDirectory = "thicket";
          CacheDirectoryMode = "0750";
          RuntimeDirectory = "thicket";
          RuntimeDirectoryMode = "0700";
          UMask = "0027";
          Restart = "on-failure";
          RestartSec = 5;
          KillMode = "control-group";
          NoNewPrivileges = true;
          CapabilityBoundingSet = "";
          AmbientCapabilities = "";
          ProtectSystem = "strict";
          ReadWritePaths = [ "-/srv/thicket/games" ];
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = !arcade;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectKernelLogs = true;
          ProtectControlGroups = true;
          ProtectClock = true;
          ProtectHostname = true;
          ProtectProc = "invisible";
          RestrictNamespaces = true;
          RestrictRealtime = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          RemoveIPC = true;
          RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" "AF_NETLINK" ];
          SystemCallArchitectures = "native";
          SystemCallFilter = [ "@system-service" "~@privileged" "capset" ];
        } // lib.optionalAttrs arcade {
          # the arcade drop-in: joypads and other input devices
          DevicePolicy = "closed";
          DeviceAllow = [ "char-input r" ];
          SupplementaryGroups = [ "input" ];
        };
      };
    }

    (lib.mkIf (!arcade) {
      services.postgresql = {
        enable = true;
        ensureDatabases = [ "thicket" ];
        ensureUsers = [{ name = "thicket"; ensureDBOwnership = true; }];
      };
      systemd.services.thicket-db-init = {
        description = "Thicket-Service database tables";
        requires = [ "postgresql.service" ];
        after = [ "postgresql.service" "postgresql-setup.service" ];
        before = [ "thicket-service.service" ];
        requiredBy = [ "thicket-service.service" ];
        serviceConfig = { Type = "oneshot"; RemainAfterExit = true; ExecStart = dbInit; };
      };
      systemd.services.thicket-service = { requires = [ "postgresql.service" ]; after = [ "postgresql.service" ]; };
      networking.firewall = lib.mkIf cfg.openFirewall {
        allowedUDPPorts = [ port (port + 500) ];
        allowedUDPPortRanges = [{ from = port + 501; to = port + 600; }];
      };
    })

    (lib.mkIf (arcade && cfg.siteShare && cfg.openFirewall) {
      networking.firewall.allowedUDPPorts = [ (port + 1) ];
    })
  ]);
}
