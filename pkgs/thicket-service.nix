# Thicket-Service from its release tarball. The Godot export needs only libc; the wrapper gives it the
# commands the service runs (df, ip, wayland-info) and keeps its .pck next to the binary.
{ lib, stdenv, callPackage, autoPatchelfHook, makeWrapper, coreutils, iproute2, wayland-utils }:
let source = callPackage ./source.nix { } "thicket-service"; in
stdenv.mkDerivation {
  pname = "thicket-service";
  inherit (source) version src;
  nativeBuildInputs = [ autoPatchelfHook makeWrapper ];
  buildInputs = [ stdenv.cc.cc.lib ];
  dontBuild = true;
  dontStrip = true;  # the .pck is appended data Godot finds by path; stripping is never wanted on an export
  installPhase = ''
    runHook preInstall
    install -Dm0755 Thicket_Service.x86_64 $out/lib/thicket-service/Thicket_Service.x86_64
    install -Dm0644 Thicket_Service.pck $out/lib/thicket-service/Thicket_Service.pck
    install -Dm0644 -t $out/share/thicket-service thicket.sql bootstrap-nodes.txt primary-company.txt \
      thicket-service.service arcade.conf README.md LICENSE
    makeWrapper $out/lib/thicket-service/Thicket_Service.x86_64 $out/bin/thicket-service \
      --prefix PATH : ${lib.makeBinPath [ coreutils iproute2 wayland-utils ]}
    runHook postInstall
  '';
  meta = {
    description = "Thicket-Service: the Thicket network's node, server or arcade";
    homepage = "https://github.com/RhemaGames/Thicket-Service";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "thicket-service";
  };
}
