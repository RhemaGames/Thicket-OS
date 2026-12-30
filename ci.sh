#!/usr/bin/env bash
# Runs nix in the nixos/nix docker image (no Nix on this machine needed), with a docker volume as its store so
# builds are kept between runs. /dev/kvm is passed in for the NixOS VM tests.
#
#   ./ci.sh build .#thicket-arcade        any nix command, from this folder (path: so local/ is seen)
#   ./ci.sh check                         nix flake check: every package, the ISO and the VM tests
#   ./ci.sh iso                           the installer ISO -> result-iso/
#
# local/ holds tarballs used instead of the published ones (see README); `path:.` makes nix see them.
# result-iso/ is hidden from nix: it copies this whole folder into its store at every build, 2 GB an ISO.

set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
IMAGE=${NIX_IMAGE:-nixos/nix:latest}
VOLUME=${NIX_VOLUME:-thicket-os-nix}
kvm=(); [ -e /dev/kvm ] && kvm=(--device /dev/kvm)

nixrun() {
	mkdir -p "$HERE/result-iso"  # ours, or docker makes it as root
	docker run --rm "${kvm[@]}" -v "$VOLUME:/nix" -v "$HERE:/src" --tmpfs /src/result-iso -v "$HERE/result-iso:/out" -w /src \
		-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" "$IMAGE" sh -c '
		set -e
		mkdir -p /etc/nix
		cat > /etc/nix/nix.conf <<NIXCONF
experimental-features = nix-command flakes
sandbox = true
system-features = kvm nixos-test benchmark big-parallel
max-jobs = auto
NIXCONF
		git config --global --add safe.directory /src
		rc=0; "$@" || rc=$?
		chown "$HOST_UID:$HOST_GID" /src/flake.lock 2>/dev/null || true  # nix writes it as root in here
		exit $rc' sh "$@"
}

case ${1:-check} in
	check)  # US spelling first (545)
		DESIGN=${THICKET_DESIGN:-$HERE/../thicket-design-reference}
		if [ -f "$DESIGN/tools/spelling.py" ]; then python3 "$DESIGN/tools/spelling.py" "$HERE"; else echo "SKIP  spelling: no thicket-design-reference beside this repository"; fi
		nixrun nix flake check -L --keep-going path:. ;;
	iso)
		nixrun sh -c 'nix build -L path:.#iso -o /tmp/iso && rm -f /out/*.iso \
			&& cp -L /tmp/iso/iso/*.iso /out/ && chown "$HOST_UID:$HOST_GID" /out/*.iso'
		ls -la "$HERE/result-iso" ;;
	*) nixrun nix "$@" ;;
esac
