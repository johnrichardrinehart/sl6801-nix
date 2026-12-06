{
  pkgs,
  rockboxSrc,
  basePatches,
  battPatch,
  testSrc,
}:

pkgs.stdenv.mkDerivation {
  pname = "batt-model-tests";
  version = "1";
  src = rockboxSrc;

  patches = basePatches ++ [ battPatch ];

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    $CC -std=gnu11 -O2 -g -Wall -Wextra -Werror \
      -fsanitize=address,undefined -fno-omit-frame-pointer \
      -I firmware/export \
      ${testSrc} \
      firmware/common/yp3_batt_model.c \
      -o test_batt_model
    ./test_batt_model
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 test_batt_model "$out/bin/test_batt_model"
    runHook postInstall
  '';
}
