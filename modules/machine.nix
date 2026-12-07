# thicket.machine: what a Thicket-OS arcade reads from its own settings (/etc/thicket-os/settings.env), and the one
# way the arcade app changes them.
#   - DISPLAY_ROTATION=normal|right|left|inverted turns the kiosk's screens (wlr-randr) and its touch screens (208).
#   - /etc/thicket-os/claim.code: a claim code from the installer, which the service claims the arcade with (222).
#   - thicket-os-settings (210): the app (user arcade, group thicket-os-settings) drops KEY=VALUE requests in
#     /var/lib/thicket-os/requests/<name>.req; this root helper checks each value as the installer does, writes
#     settings.env (or joins Wi-Fi), applies it, and answers in /var/lib/thicket-os/results/<name>.result.
#     MEDIA=mount (235) mounts the USB sticks read-only under /run/thicket-os/media/<partition> for the app (a claim
#     code file to choose); MEDIA=unmount takes them away again.
#     ("ok" or "error: why"). A new server is refused while the arcade is claimed: retire it first.
#     SSH_KEYS (245b): the SSH keys root takes, "|" between them; "" turns SSH off.
#     POWER=restart|poweroff (0.4.0, 294): a console's restart or power off, sent on by the kiosk app; it runs 5 s
#     later, so the answer gets back first, and only on its own (with no other setting).
#     NETWORK_WIRED / NETWORK_WIRELESS=on|off (0.4.0, 285): wired network devices or the Wi-Fi radio on or off,
#     kept in settings.env and set again at each boot (thicket-network).
#   - The boot splash and console are turned as the screen is (245c): DISPLAY_ROTATION sets the kernel's panel
#     orientation in GRUB's environment block (thicket-boot-rotation), which every boot entry passes on.
{ config, lib, pkgs, ... }:
let
  cfg = config.thicket.machine;
  settings = "/etc/thicket-os/settings.env";
  # The service's own record of its claim (Thicket-Service 217): COMPANY= is empty while it's unclaimed
  claimState = "/var/lib/thicket/godot/app_userdata/Thicket-Service/claim_state";
  dir = "/var/lib/thicket-os";
  setting = key: ''$(sed -n 's/^${key}=//p' ${settings} 2>/dev/null | tail -1)'';

  # thicket-rotate R: turns every screen of the running kiosk. The kiosk runs it at start; the app may run it
  # itself to show a change at once.
  rotate = pkgs.writeShellScriptBin "thicket-rotate" ''
    case "''${1:-normal}" in right) t=90 ;; left) t=270 ;; inverted) t=180 ;; *) t=normal ;; esac
    for o in $(${pkgs.wlr-randr}/bin/wlr-randr | ${pkgs.gawk}/bin/awk '/^[^ ]/ { print $1 }'); do
      ${pkgs.wlr-randr}/bin/wlr-randr --output "$o" --transform "$t"
    done
  '';
  kiosk = pkgs.writeShellScript "thicket-kiosk" ''
    ${rotate}/bin/thicket-rotate "${setting "DISPLAY_ROTATION"}" || echo "thicket-kiosk: couldn't turn the screen" >&2
    exec ${config.thicket.arcade.package}/bin/thicket --display-driver wayland --fullscreen
  '';

  # thicket-boot-rotation R [ROOT]: the boot splash (Plymouth) and the console turn as the screen is, from the next
  # boot (245c). Every boot entry passes GRUB's $thicket_video on to the kernel (hosts/arcade.nix); this sets it in
  # GRUB's environment block. The orientation is the panel's: a monitor turned clockwise has its left side up.
  bootRotation = pkgs.writeShellScriptBin "thicket-boot-rotation" ''
    PATH=${lib.makeBinPath [ pkgs.coreutils pkgs.grub2 ]}
    env=''${2:-}/boot/grub/grubenv
    [ -d "$(dirname "$env")" ] || { echo "no GRUB here ($(dirname "$env"))" >&2; exit 1; }
    case "''${1:-normal}" in
      right) o=left_side_up ;; left) o=right_side_up ;; inverted) o=upside_down ;; normal) o="" ;;
      *) echo "DISPLAY_ROTATION is normal, right, left or inverted" >&2; exit 1 ;;
    esac
    if [ -n "$o" ]; then grub-editenv "$env" set "thicket_video=video=panel_orientation=$o"
    else grub-editenv "$env" unset thicket_video 2>/dev/null || true; fi
  '';

  # Touch screens follow the rotation: libinput's calibration matrix, as a udev rule in /run
  touch = pkgs.writeShellScript "thicket-touch" ''
    case "${setting "DISPLAY_ROTATION"}" in
      right) m="0 1 0 -1 0 1" ;; left) m="0 -1 1 1 0 0" ;; inverted) m="-1 0 1 0 -1 1" ;; *) m="" ;;
    esac
    mkdir -p /run/udev/rules.d
    if [ -n "$m" ]; then
      echo "ENV{ID_INPUT_TOUCHSCREEN}==\"1\", ENV{LIBINPUT_CALIBRATION_MATRIX}=\"$m\"" > /run/udev/rules.d/99-thicket-touch.rules
    else
      rm -f /run/udev/rules.d/99-thicket-touch.rules
    fi
    udevadm control --reload
    udevadm trigger --subsystem-match=input --action=change
  '';

  helper = pkgs.writeShellScript "thicket-os-settings" ''
    set -u
    PATH=${lib.makeBinPath (with pkgs; [ coreutils gnused gnugrep gawk networkmanager systemd util-linux openssh ])}
    valid_host() { [[ $1 =~ ^[A-Za-z0-9.-]+$ ]]; }
    # SSH_KEYS (245b): every key, "|" between them, must be an SSH public key ("" is none: SSH off)
    ssh_keys_ok() {
      local k n=0
      while IFS= read -r k || [ -n "$k" ]; do
        [ -n "$k" ] || continue
        ssh-keygen -lf <(printf '%s\n' "$k") >/dev/null 2>&1 || { echo "not an SSH public key: ''${k:0:30}..."; return 1; }
        n=$((n + 1))
      done < <(printf '%s' "$1" | tr '|' '\n')
      [ $n -le 20 ] || { echo "at most 20 SSH keys"; return 1; }
    }

    # USB and removable partitions, read-only and nothing run from them, readable by the app (235).
    media() {
      local base=/run/thicket-os/media name type fs pk disk m opts t uid gid
      if [ "$1" = unmount ]; then
        for m in $base/*; do [ -d "$m" ] || continue; umount "$m" 2>/dev/null; rmdir "$m" 2>/dev/null; done
        return 0
      fi
      mkdir -p $base; chmod 0755 $base
      udevadm settle -t 5 2>/dev/null || true
      uid=$(id -u arcade); gid=$(id -g arcade)
      while read -r name type fs pk; do
        [ -n "$fs" ] || continue
        case $type in part) disk=$pk ;; disk) disk=$name ;; *) continue ;; esac
        [ "$(lsblk -dno TRAN "$disk" 2>/dev/null)" = usb ] || [ "$(lsblk -dno RM "$disk" 2>/dev/null | tr -d ' ')" = 1 ] || continue
        findmnt -rn --source "$name" >/dev/null 2>&1 && continue  # mounted already
        m=$base/$(basename "$name"); t=$fs; opts=ro,nosuid,nodev,noexec
        case $fs in
          vfat|exfat) opts=$opts,uid=$uid,gid=$gid,fmask=0133,dmask=0022 ;;
          ntfs) t=ntfs3; opts=$opts,uid=$uid,gid=$gid,fmask=0133,dmask=0022 ;;
        esac
        mkdir -p "$m"
        mount -t "$t" -o "$opts" "$name" "$m" 2>/dev/null || rmdir "$m"
      done < <(lsblk -lnpo NAME,TYPE,FSTYPE,PKNAME)
      return 0
    }

    # network WIRED WIRELESS: each "on", "off" or "" (as it is). Wired devices are let go of or managed again; the
    # Wi-Fi radio turned off or on (285).
    network() {
      local d
      if [ -n "$1" ]; then
        for d in $(nmcli -t -f DEVICE,TYPE device | awk -F: '$2 == "ethernet" { print $1 }'); do
          if [ "$1" = off ]; then nmcli device disconnect "$d" >/dev/null 2>&1 || true
          else nmcli device connect "$d" >/dev/null 2>&1 || true; fi
        done
      fi
      if [ -n "$2" ]; then nmcli radio wifi "$2" || { echo "couldn't turn the Wi-Fi $2"; return 1; }; fi
      return 0
    }

    # Checks request file $1 and applies it; prints why not and fails if it can't.
    apply() {
      declare -A want=()
      local line k v
      while IFS= read -r line || [ -n "$line" ]; do
        line=''${line%$'\r'}
        case $line in ""|"#"*) continue ;; *=*) ;; *) echo "not KEY=VALUE: ''${line:0:40}"; return 1 ;; esac
        k=''${line%%=*}; v=''${line#*=}
        case $k in
          SERVER_HOST) [ -z "$v" ] || valid_host "$v" || { echo "SERVER_HOST isn't a host name or address"; return 1; } ;;
          SERVER_PORT) [[ $v =~ ^[0-9]{1,5}$ ]] && [ "$v" -ge 1 ] && [ "$v" -le 65535 ] || { echo "SERVER_PORT isn't a port"; return 1; } ;;
          SERVER_FINGERPRINT) [ -z "$v" ] || [[ $v =~ ^[0-9a-fA-F]{64}$ ]] || { echo "SERVER_FINGERPRINT is 64 hex digits"; return 1; } ;;
          SERVER_HOST_LAN) [ -z "$v" ] || valid_host "$v" || { echo "SERVER_HOST_LAN isn't a host"; return 1; } ;;
          SITE_SHARE) [[ $v =~ ^(true|false)$ ]] || { echo "SITE_SHARE is true or false"; return 1; } ;;
          DISPLAY_ROTATION) [[ $v =~ ^(normal|right|left|inverted)$ ]] || { echo "DISPLAY_ROTATION is normal, right, left or inverted"; return 1; } ;;
          WIFI_SSID) [ ''${#v} -ge 1 ] && [ ''${#v} -le 32 ] || { echo "WIFI_SSID is 1 to 32 characters"; return 1; } ;;
          WIFI_PSK) [ -z "$v" ] || { [ ''${#v} -ge 8 ] && [ ''${#v} -le 63 ]; } || { echo "WIFI_PSK is 8 to 63 characters"; return 1; } ;;
          MEDIA) [[ $v =~ ^(mount|unmount)$ ]] || { echo "MEDIA is mount or unmount"; return 1; } ;;
          HOSTNAME) [[ $v =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || { echo "HOSTNAME is 1 to 63 of a-z, 0-9 and -, not starting or ending with -"; return 1; } ;;
          SSH_KEYS) ssh_keys_ok "$v" || return 1 ;;
          POWER) [[ $v =~ ^(restart|poweroff)$ ]] || { echo "POWER is restart or poweroff"; return 1; } ;;
          NETWORK_WIRED|NETWORK_WIRELESS) [[ $v =~ ^(on|off)$ ]] || { echo "$k is on or off"; return 1; } ;;
          *) echo "$k can't be set here"; return 1 ;;
        esac
        want[$k]=$v
      done < <(head -c 4096 "$1")
      [ ''${#want[@]} -gt 0 ] || { echo "nothing to set"; return 1; }
      if [ -n "''${want[POWER]+x}" ]; then
        [ ''${#want[@]} -eq 1 ] || { echo "POWER goes on its own"; return 1; }
        local verb=reboot; [ "''${want[POWER]}" = poweroff ] && verb=poweroff
        systemd-run --unit=thicket-power --on-active=5 --timer-property=AccuracySec=1s systemctl "$verb" >/dev/null 2>&1 \
          || { echo "a restart or power off is already on its way"; return 1; }
        return 0
      fi
      if [ -n "''${want[NETWORK_WIRED]+x}" ] || [ -n "''${want[NETWORK_WIRELESS]+x}" ]; then
        network "''${want[NETWORK_WIRED]-}" "''${want[NETWORK_WIRELESS]-}" || return 1
      fi
      if [ -n "''${want[MEDIA]+x}" ]; then
        media "''${want[MEDIA]}"
        unset 'want[MEDIA]'
        [ ''${#want[@]} -gt 0 ] || return 0
      fi

      if [ -n "''${want[HOSTNAME]+x}" ] && [ "''${want[HOSTNAME]}" != "$(cat /etc/hostname 2>/dev/null)" ]; then
        # 243: the machine's name: /etc/hostname for each boot (NixOS's hostnamed won't write it, and this system
        # leaves it unmanaged), and the running name now. settings.env keeps it too, for setup.
        [ ! -L /etc/hostname ] || { echo "this system's hostname is fixed in its configuration"; return 1; }
        printf '%s\n' "''${want[HOSTNAME]}" > /etc/hostname.new && mv /etc/hostname.new /etc/hostname \
          || { echo "couldn't write /etc/hostname"; return 1; }
        hostnamectl set-hostname --transient "''${want[HOSTNAME]}" 2>/dev/null || hostname "''${want[HOSTNAME]}" \
          || { echo "couldn't set the hostname"; return 1; }
      fi

      if [ -n "''${want[SSH_KEYS]+x}" ]; then
        # 245b: root's SSH keys; sshd runs only while there's one (hosts/arcade.nix)
        local tmp; tmp=$(mktemp /etc/thicket-os/authorized_keys.XXXXXX)
        printf '%s' "''${want[SSH_KEYS]}" | tr '|' '\n' | sed '/^$/d' > "$tmp"
        chmod 0644 "$tmp"; mv "$tmp" /etc/thicket-os/authorized_keys
        if [ -s /etc/thicket-os/authorized_keys ]; then
          systemctl restart sshd.service || { echo "saved the keys, but SSH didn't start"; return 1; }
        else
          systemctl stop sshd.service || { echo "removed the keys, but SSH is still running"; return 1; }
        fi
        unset 'want[SSH_KEYS]'  # not a setting: authorized_keys is the record
      fi

      local server=0
      for k in SERVER_HOST SERVER_PORT SERVER_FINGERPRINT SERVER_HOST_LAN SITE_SHARE; do [ -n "''${want[$k]+x}" ] && server=1; done
      if [ $server = 1 ]; then
        [ -f ${claimState} ] || { echo "can't tell whether this arcade is claimed (no claim state yet)"; return 1; }
        [ -z "$(sed -n 's/^COMPANY=//p' ${claimState})" ] || { echo "this arcade is claimed: retire it before changing its server"; return 1; }
        local h=''${want[SERVER_HOST]-$(sed -n 's/^SERVER_HOST=//p' ${settings})}
        local f=''${want[SERVER_FINGERPRINT]-$(sed -n 's/^SERVER_FINGERPRINT=//p' ${settings})}
        [ -z "$h" ] || [[ $f =~ ^[0-9a-fA-F]{64}$ ]] || { echo "a server needs its fingerprint"; return 1; }
      fi

      if [ -n "''${want[WIFI_SSID]+x}" ]; then
        nmcli connection delete thicket-wifi >/dev/null 2>&1 || true
        if [ -n "''${want[WIFI_PSK]-}" ]; then
          nmcli connection add type wifi con-name thicket-wifi ssid "''${want[WIFI_SSID]}" wifi-sec.key-mgmt wpa-psk \
            wifi-sec.psk "''${want[WIFI_PSK]}" connection.autoconnect yes >/dev/null || { echo "couldn't save the Wi-Fi"; return 1; }
        else
          nmcli connection add type wifi con-name thicket-wifi ssid "''${want[WIFI_SSID]}" connection.autoconnect yes >/dev/null \
            || { echo "couldn't save the Wi-Fi"; return 1; }
        fi
        nmcli connection up thicket-wifi >/dev/null 2>&1 || { echo "saved, but couldn't join ''${want[WIFI_SSID]} now"; return 1; }
        unset 'want[WIFI_PSK]'  # its name stays, in settings.env, for setup to show (242)
      fi

      if [ ''${#want[@]} -gt 0 ]; then  # the rest goes in settings.env, replaced in place or added
        local tmp; tmp=$(mktemp ${settings}.XXXXXX)
        cp ${settings} "$tmp" 2>/dev/null || : > "$tmp"
        for k in "''${!want[@]}"; do
          if grep -q "^$k=" "$tmp"; then
            awk -v k="$k" -v v="''${want[$k]}" 'index($0, k "=") == 1 { print k "=" v; next } { print }' "$tmp" > "$tmp.n" && mv "$tmp.n" "$tmp"
          else
            echo "$k=''${want[$k]}" >> "$tmp"
          fi
        done
        chown root:thicket "$tmp"; chmod 0640 "$tmp"; mv "$tmp" ${settings}
      fi
      if [ $server = 1 ]; then systemctl restart thicket-service.service; fi
      if [ -n "''${want[DISPLAY_ROTATION]+x}" ]; then
        ${bootRotation}/bin/thicket-boot-rotation "''${want[DISPLAY_ROTATION]}" >&2 || true  # 245c: from the next boot
        systemctl restart thicket-touch.service || true
        local uid; uid=$(id -u arcade)
        runuser -u arcade -- env XDG_RUNTIME_DIR=/run/user/$uid WAYLAND_DISPLAY=wayland-0 \
          ${rotate}/bin/thicket-rotate "''${want[DISPLAY_ROTATION]}" >/dev/null 2>&1 || true
      fi
    }

    if [ "''${1:-}" = boot ]; then  # thicket-network: the switches as settings.env has them
      network "${setting "NETWORK_WIRED"}" "${setting "NETWORK_WIRELESS"}"
      exit 0
    fi

    for r in ${dir}/requests/*.req; do
      [ -e "$r" ] || continue
      name=$(basename "$r" .req)
      if [ -L "$r" ] || [ ! -f "$r" ] || ! [[ $name =~ ^[A-Za-z0-9_-]{1,64}$ ]]; then rm -f "$r"; continue; fi
      if out=$(apply "$r" 2>&1); then res=ok; else res="error: $(echo "$out" | tail -1)"; fi
      rm -f "$r"
      echo "$res" > ${dir}/results/$name.result
      chgrp thicket-os-settings ${dir}/results/$name.result; chmod 0640 ${dir}/results/$name.result
      echo "$name: $res"
    done
  '';
  # 243: the machine is named as its arcade is. The service writes HOSTNAME= in its claim state (named at setup,
  # or by a member from Mgr); this asks the helper for it when it differs from the machine's.
  followName = pkgs.writeShellScript "thicket-hostname" ''
    PATH=${lib.makeBinPath (with pkgs; [ coreutils gnused systemd ])}
    h=$(sed -n 's/^HOSTNAME=//p' ${claimState} 2>/dev/null)
    [[ $h =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] || exit 0
    [ "$h" = "$(cat /etc/hostname 2>/dev/null)" ] && exit 0
    printf 'HOSTNAME=%s\n' "$h" > ${dir}/requests/thicket-hostname.req
    chgrp thicket-os-settings ${dir}/requests/thicket-hostname.req
  '';
in
{
  options.thicket.machine.enable = lib.mkEnableOption "Thicket-OS's own settings for this arcade (/etc/thicket-os)";

  config = lib.mkIf cfg.enable {
    services.thicket.settingsFile = settings;
    services.thicket.extraConfig.Network.CLAIM_CODE_FILE = "/etc/thicket-os/claim.code";

    services.cage.program = lib.mkForce "${kiosk}";
    environment.systemPackages = [ rotate bootRotation pkgs.wlr-randr ];
    boot.supportedFilesystems = [ "exfat" "ntfs" ];  # USB sticks for MEDIA=mount (235)

    systemd.services.thicket-touch = {
      description = "Touch screens turned as the screen is (DISPLAY_ROTATION)";
      wantedBy = [ "multi-user.target" ];
      before = [ "cage-tty1.service" ];
      after = [ "systemd-udevd.service" ];
      path = [ pkgs.gnused pkgs.coreutils config.systemd.package ];
      serviceConfig = { Type = "oneshot"; RemainAfterExit = true; ExecStart = touch; };
    };

    users.groups.thicket-os-settings = { };
    users.users.arcade.extraGroups = [ "thicket-os-settings" ];
    systemd.tmpfiles.rules = [
      "d ${dir} 0755 root root -"
      "d ${dir}/requests 1770 root thicket-os-settings -"
      "d ${dir}/results 0750 root thicket-os-settings -"
    ];
    systemd.paths.thicket-os-settings = {
      wantedBy = [ "multi-user.target" ];
      pathConfig = { PathExistsGlob = "${dir}/requests/*.req"; MakeDirectory = false; };
    };
    systemd.paths.thicket-hostname = {
      wantedBy = [ "multi-user.target" ];
      pathConfig.PathChanged = claimState;
    };
    systemd.services.thicket-hostname = {
      description = "The machine named as its arcade is (243)";
      unitConfig.StartLimitIntervalSec = 0;
      serviceConfig = { Type = "oneshot"; ExecStart = followName; };
    };
    systemd.services.thicket-network = {
      description = "Wired network and Wi-Fi on or off, as settings.env has them (285)";
      wantedBy = [ "multi-user.target" ];
      after = [ "NetworkManager.service" ];
      wants = [ "NetworkManager.service" ];
      serviceConfig = { Type = "oneshot"; RemainAfterExit = true; ExecStart = "${helper} boot"; };
    };
    systemd.services.thicket-os-settings = {
      description = "Thicket-OS settings requests from the arcade app";
      # No start limit: a few requests in a row (setup sends the screen, server and Wi-Fi) would otherwise hit
      # systemd's 5 starts in 10 s, and the path unit would stop watching until a reboot (227). Each run answers
      # every request waiting, so starts can't pile up.
      unitConfig.StartLimitIntervalSec = 0;
      serviceConfig = { Type = "oneshot"; ExecStart = helper; };
    };
  };
}
