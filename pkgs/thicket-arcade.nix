# The Thicket arcade app from its release tarball. Godot loads its graphics, sound and input libraries at run
# time (dlopen), so the wrapper puts them on LD_LIBRARY_PATH; /run/opengl-driver holds NixOS's GPU drivers.
# Only bin/thicket is a wrapper: Godot finds Thicket.pck by its real binary's name, and godot-runner (the .pck
# games' runner, which the app looks for next to its binary) inherits the app's LD_LIBRARY_PATH.
{ lib, stdenv, callPackage, autoPatchelfHook, makeWrapper, libglvnd, vulkan-loader, wayland, libxkbcommon
, libdecor, libx11, libxcursor, libxinerama, libxext, libxrandr, libxrender, libxi, alsa-lib, libpulseaudio, udev, fontconfig, dbus }:
let
  source = callPackage ./source.nix { } "thicket-arcade";
  libs = lib.makeLibraryPath [
    libglvnd vulkan-loader wayland libxkbcommon libdecor alsa-lib libpulseaudio udev fontconfig dbus
    libx11 libxcursor libxinerama libxext libxrandr libxrender libxi
  ];
in
stdenv.mkDerivation {
  pname = "thicket-arcade";
  inherit (source) version src;
  nativeBuildInputs = [ autoPatchelfHook makeWrapper ];
  buildInputs = [ stdenv.cc.cc.lib ];
  dontBuild = true;
  dontStrip = true;
  installPhase = ''
    runHook preInstall
    install -Dm0755 -t $out/lib/thicket-arcade Thicket.x86_64 godot-runner
    install -Dm0644 -t $out/lib/thicket-arcade Thicket.pck
    install -Dm0644 com.rhemagames.Thicket.desktop $out/share/applications/com.rhemagames.Thicket.desktop
    install -Dm0644 com.rhemagames.Thicket.svg $out/share/icons/hicolor/scalable/apps/com.rhemagames.Thicket.svg
    runHook postInstall
  '';
  postFixup = ''
    makeWrapper $out/lib/thicket-arcade/Thicket.x86_64 $out/bin/thicket \
      --prefix LD_LIBRARY_PATH : /run/opengl-driver/lib:${libs}
  '';
  meta = {
    description = "Thicket: the arcade screen of a Thicket arcade machine";
    homepage = "https://github.com/RhemaGames/Thicket";
    license = lib.licenses.gpl3Only;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    mainProgram = "thicket";
  };
}
