{
  lib,
  stdenv,
  src,
}:

stdenv.mkDerivation {
  pname = "fwhelper";
  version = "0-unstable-2026";
  src = "${src}/fwhelper";

  makeFlags = [ "CC=${stdenv.cc.targetPrefix}cc" ];

  installPhase = ''
    runHook preInstall
    install -Dm755 fwhelper "$out/bin/fwhelper"
    runHook postInstall
  '';

  meta = {
    description = "Firmware image scanner and converter for Smartlink SL6801 and SL6806 dumps";
    homepage = "https://github.com/ilyakurdyukov/smartlink_flash";
    mainProgram = "fwhelper";
    platforms = lib.platforms.linux;
  };
}
