# Thicket-OS installer's drive and Wi-Fi functions, sourced by thicket-install (and by tests/installer.nix, which
# runs them against an exFAT disk and a simulated Wi-Fi network). LOG is where the details go.
LOG=${LOG:-/dev/null}
MOUNT_ERROR=${MOUNT_ERROR:-/tmp/thicket-mount-error}  # why the last mount_ro failed (it runs in subshells)

# --- drives ------------------------------------------------------------------------------------------------
boot_disk() { local s; s=$(findmnt -no SOURCE /iso 2>/dev/null || true); [ -n "$s" ] && lsblk -no PKNAME "$s" 2>/dev/null | head -1; }
# Every filesystem on removable or USB disks except this installer's own (a partition, or a whole disk without one)
media_parts() {
	local skip name type fs pk disk
	skip=/dev/$(boot_disk || true)
	lsblk -lnpo NAME,TYPE,FSTYPE,PKNAME | while read -r name type fs pk; do
		[ -n "$fs" ] || continue
		case $type in part) disk=$pk ;; disk) disk=$name ;; *) continue ;; esac
		[ "$disk" = "$skip" ] && continue
		[ "$(lsblk -dno TRAN "$disk" 2>/dev/null)" = usb ] || [ "$(lsblk -dno RM "$disk" 2>/dev/null | tr -d ' ')" = 1 ] || continue
		echo "$name"
	done
}
# Mounts DEV read-only on DIR (NTFS through the kernel's ntfs3; exFAT and the rest as they are). On failure
# MOUNT_ERROR says why, in mount's words with the filesystem lsblk sees (239).
mount_ro() {
	local fs out; fs=$(lsblk -no FSTYPE "$1" 2>/dev/null | head -1)
	mkdir -p "$2"
	if [ "$fs" = ntfs ]; then out=$(mount -t ntfs3 -o ro "$1" "$2" 2>&1) || out=$(mount -o ro "$1" "$2" 2>&1)
	elif [ -n "$fs" ]; then out=$(mount -t "$fs" -o ro "$1" "$2" 2>&1)
	else out=$(mount -o ro "$1" "$2" 2>&1); fi && return 0
	echo "mount $1 ($fs): $out" >>"$LOG"
	printf '%s (%s): %s\n' "$1" "${fs:-no filesystem found}" "${out#mount: }" > "$MOUNT_ERROR"
	rmdir "$2" 2>/dev/null
	return 1
}
# Where DEV is mounted: mounted read-only under /run/thicket-media/<name> if it isn't yet.
mounted_at() {
	local m; m=$(findmnt -no TARGET "$1" 2>/dev/null | head -1)
	if [ -z "$m" ]; then m=/run/thicket-media/$(basename "$1"); mount_ro "$1" "$m" || return 1; fi
	echo "$m"
}
# "DEV|folder" for each THICKET-AUTO folder on DEV: the partition itself if it's labelled so, or a folder of that
# name (any letter case) at its top or one folder down (234).
auto_dirs_on() {
	local m d
	m=$(mounted_at "$1") || return 0
	[ "$(lsblk -no LABEL "$1" 2>/dev/null)" = THICKET-AUTO ] && echo "$1|$m"
	for d in "$m"/* "$m"/*/*; do
		[ -d "$d" ] && [ "$(basename "$d" | tr a-z A-Z)" = THICKET-AUTO ] && echo "$1|$d"
	done
}
find_auto_dirs() { local p; for p in $(media_parts | sort -u); do auto_dirs_on "$p"; done; }
# Every filesystem on any disk but this installer's: "name size fstype label", for picking the folder's drive by hand.
all_parts() {
	local skip; skip=/dev/$(boot_disk || true)
	lsblk -lnpo NAME,TYPE,FSTYPE,PKNAME,SIZE,LABEL | awk -v s="$skip" '$3 != "" && ($2 == "part" || $2 == "disk") && $1 != s && $4 != s && $1 !~ /^\/dev\/(loop|sr|zram)/ {
		label = ""; for (i = 6; i <= NF; i++) label = label (i > 6 ? " " : "") $i; print $1, $5, $3, label }'
}

# --- Wi-Fi (238) -------------------------------------------------------------------------------------------
wifi_device() { nmcli -t -f DEVICE,TYPE dev 2>/dev/null | awk -F: '$2 == "wifi" { print $1; exit }'; }
# "ssid<TAB>signal<TAB>security" for each network in reach, strongest first, each name once.
wifi_scan() {
	nmcli radio wifi on >/dev/null 2>&1
	nmcli -t -f SIGNAL,SECURITY,SSID dev wifi list --rescan yes 2>>"$LOG" | sort -t: -k1,1nr | while IFS=: read -r sig sec ssid; do
		ssid=${ssid//\\:/:}; ssid=${ssid//\\\\/\\}
		[ -n "$ssid" ] && printf '%s\t%s\t%s\n' "$ssid" "$sig" "$sec"
	done | awk -F'\t' '!seen[$1]++'
}
# Joins Wi-Fi network SSID with password PSK ("" for an open one), for up to about 30 s while it isn't seen yet.
# On failure prints why, in a few words, and leaves no profile behind.
wifi_join() {
	local ssid=$1 psk=$2 dev out i
	dev=$(wifi_device)
	[ -n "$dev" ] || { echo "No Wi-Fi adapter was found on this machine"; return 1; }
	nmcli radio wifi on >/dev/null 2>&1
	for i in 1 2 3 4 5; do
		nmcli dev wifi list --rescan yes >/dev/null 2>&1
		if [ -n "$psk" ]; then out=$(nmcli -w 40 dev wifi connect "$ssid" password "$psk" ifname "$dev" 2>&1)
		else out=$(nmcli -w 40 dev wifi connect "$ssid" ifname "$dev" 2>&1); fi && { echo "joined $ssid" >>"$LOG"; return 0; }
		echo "wifi $ssid (try $i): $out" >>"$LOG"
		nmcli connection delete id "$ssid" >/dev/null 2>&1
		case $out in *"No network with SSID"*) sleep 3 ;; *) break ;; esac
	done
	case $out in
		*"No network with SSID"*) echo "No network named $ssid is in reach" ;;
		*"Secrets were required"*|*"secrets"*|*"802.1X supplicant"*) echo "$ssid refused the password" ;;
		*) out=${out##*Error: }; echo "${out:-it did not connect}" | tail -1 ;;
	esac
	return 1
}
