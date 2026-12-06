{
  lib,
  stdenv,
  pkg-config,
  libusb1,
  src,
}:

stdenv.mkDerivation {
  pname = "smtlink-dump";
  version = "0-unstable-2026";
  inherit src;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ libusb1 ];

  makeFlags = [
    "CC=${stdenv.cc.targetPrefix}cc"
    "LIBUSB=1"
  ];

  installPhase = ''
    runHook preInstall
    install -Dm755 smtlink_dump "$out/bin/smtlink-dump"
    runHook postInstall
  '';

  meta = {
    description = "USB flash dumper and flasher for Smartlink SL6801 and SL6806 players";
    homepage = "https://github.com/ilyakurdyukov/smartlink_flash";
    mainProgram = "smtlink-dump";
    platforms = lib.platforms.linux;
  };
}
