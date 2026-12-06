{
  pkgs,
  rockboxSrc,
  obexPatch,
  testSrc,
}:

pkgs.stdenv.mkDerivation {
  pname = "bt-obex-tests";
  version = "1";

  src = rockboxSrc;
  patches = [ obexPatch ];

  # ASan/UBSan require unhardened host compilation.
  hardeningDisable = [ "all" ];

  buildPhase = ''
    runHook preBuild

    mkdir -p work
    cp firmware/bluetooth/obex.c work/obex.c
    grep -vE '^#include "(bt|system)\.h"' firmware/bluetooth/rfcomm.c > work/rfcomm_body.inc
    grep -vE '^#include "(bt|system)\.h"' firmware/bluetooth/sdp.c > work/sdp_body.inc
    cp ${testSrc} work/test_obex.c

    "$CC" -O2 -g -pthread -Wall -Wextra -Werror -fsanitize=address,undefined \
      -Iwork work/test_obex.c -o work/test_obex

    ASAN_OPTIONS=detect_leaks=0 ./work/test_obex

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    echo "ok" > "$out/result"
    runHook postInstall
  '';
}
