{
  pkgs,
  rockboxSrc,
  rockslopSrc,
  variantName ? "release",
  simulator ? false,
  enableRecoveryWatchdog ? true,
  enableDevLog ? false,
  extraDefines ? [ ],
  patches ? [ ],
  rockboxConfig ? null,
  version ? "sl6801-${variantName}",
}:

let
  inherit (pkgs) lib stdenv;

  rockboxConfigLib = import ./rockbox-config.nix { inherit lib; };

  generatedConfigFile =
    if rockboxConfig == null then null else rockboxConfigLib.mkRockboxConfigFile pkgs rockboxConfig;

  allDefines =
    lib.optionals (!simulator && enableRecoveryWatchdog) [ "-DYP3_RECOVERY_WATCHDOG" ]
    ++ lib.optionals (!simulator && enableDevLog) [ "-DYP3_DEV" ]
    ++ extraDefines;

  extraDefinesStr = lib.concatStringsSep " " allDefines;

  # Use nixpkgs arm-none-eabi toolchain for cross builds; native cc + SDL2 for simulator.
  armToolchain = pkgs.gcc-arm-embedded;
in
stdenv.mkDerivation {
  pname = if simulator then "rockbox-yp3-sim-${variantName}" else "rockbox-yp3-${variantName}";
  inherit version;

  src = rockboxSrc;
  inherit patches;

  # Disable Nix hardening flags that conflict with Rockbox bare-metal and simulator builds.
  hardeningDisable = [ "all" ];

  nativeBuildInputs = [
    pkgs.gnumake
    pkgs.perl
    pkgs.python3
    pkgs.pkg-config
    pkgs.zip
    pkgs.gnutar
    pkgs.xz
  ]
  ++ lib.optionals (!simulator) [
    armToolchain
  ]
  ++ lib.optionals simulator [
    pkgs.SDL2.dev
    pkgs.makeBinaryWrapper
  ];

  buildInputs = lib.optionals simulator [
    pkgs.SDL2
  ];

  dontConfigure = true;
  dontFixup = !simulator;

  buildPhase = ''
    runHook preBuild

    # Copy source to a short path so Rockbox's dependency generation does not exceed ARG_MAX.
    rm -rf /build/s /build/b
    cp -a . /build/s
    chmod -R u+w /build/s
    patchShebangs /build/s

    mkdir -p /build/b
    cd /build/b

    export SOURCE_DATE_EPOCH=${toString (rockboxSrc.lastModified or 1795309362)}

    ${
      if simulator then
        ''
          /build/s/tools/configure \
            --no-ccache \
            --target=yp3 \
            --ram=1 \
            --type=S
          ${lib.optionalString (extraDefinesStr != "") ''
            sed -i "s|^export EXTRA_DEFINES=.*|& ${extraDefinesStr}|" Makefile
          ''}

          make /build/b/lang_enum.h || true
          make -j"$NIX_BUILD_CORES"
          make NODEPS=1 install
          ${lib.optionalString (generatedConfigFile != null) ''
            install -Dm644 ${generatedConfigFile} /build/b/simdisk/.rockbox/config.cfg
          ''}
        ''
      else
        ''
          /build/s/tools/configure \
            --no-ccache \
            --compiler-prefix=arm-none-eabi- \
            --target=yp3 \
            --ram=1 \
            --rbdir=/.rockbox \
            --type=N
          ${lib.optionalString (extraDefinesStr != "") ''
            sed -i "s|^export EXTRA_DEFINES=.*|& ${extraDefinesStr}|" Makefile
          ''}

          make /build/b/lang_enum.h || true
          make -j"$NIX_BUILD_CORES" \
            /build/b/rockbox.elf \
            /build/b/lib/rbcodec/codecs/xip/codecs.flash

          # Some oversized plugins do not fit the SL6801 plugin buffer; continue past those.
          make -k -j"$NIX_BUILD_CORES" || true
          make NODEPS=1 fulltar

          mkdir -p /build/card
          tar -xf /build/b/rockbox-full.tar -C /build/card
          rm -f /build/card/.rockbox/rockbox.yp3
          if [ -x /build/s/tools/yp3/rocks.sh ]; then
            /build/s/tools/yp3/rocks.sh /build/b /build/card
            tar -xf /build/b/rockbox-full.tar -C /build/card --skip-old-files \
              --exclude='*.rock' --exclude='*.ovl' .rockbox/rocks || true
          fi
          ${lib.optionalString (generatedConfigFile != null) ''
            install -Dm644 ${generatedConfigFile} /build/card/.rockbox/config.cfg
          ''}

          python3 ${rockslopSrc}/packaging/mkpkg.py yp3 \
            --fast \
            --placer /build/s/tools/yp3/package.py \
            --elf /build/b/rockbox.elf \
            --codecs /build/b/lib/rbcodec/codecs/xip/codecs.flash \
            --card /build/card \
            --version "${version}" \
            --title "Rockbox for SL6801 (${variantName})" \
            -o "/build/rockbox-yp3-${variantName}.tar.xz"

          mkdir -p /build/pkg-extract
          tar -xJf "/build/rockbox-yp3-${variantName}.tar.xz" -C /build/pkg-extract
        ''
    }

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    ${
      if simulator then
        ''
          mkdir -p "$out/libexec/rockbox-yp3-sim" "$out/bin"
          cp -a /build/b/rockboxui "$out/libexec/rockbox-yp3-sim/"
          cp -a /build/b/simdisk "$out/libexec/rockbox-yp3-sim/"
          makeBinaryWrapper "$out/libexec/rockbox-yp3-sim/rockboxui" "$out/bin/rockbox-yp3-sim" \
            --add-flags "--root" \
            --add-flags "$out/libexec/rockbox-yp3-sim/simdisk"
        ''
      else
        ''
          mkdir -p "$out/flash" "$out/card"
          cp /build/b/rockbox.elf "$out/rockbox.elf"
          cp /build/b/lib/rbcodec/codecs/xip/codecs.flash "$out/codecs.flash"
          cp "/build/rockbox-yp3-${variantName}.tar.xz" "$out/"
          (cd "$out" && sha256sum "rockbox-yp3-${variantName}.tar.xz" > "rockbox-yp3-${variantName}.tar.xz.sha256")
          cp /build/pkg-extract/flash/0x0000e000.bin "$out/flash/0x0000e000.bin"
          cp -a /build/card/.rockbox "$out/card/.rockbox"
        ''
    }

    runHook postInstall
  '';

  meta = {
    description =
      if simulator then
        "Native SDL simulator for the Smartlink SL6801 Rockbox port (${variantName})"
      else
        "Smartlink SL6801 Rockbox firmware variant (${variantName})";
    homepage = "https://github.com/jaydens-tasty-slop/rockbox";
    license = lib.licenses.gpl2Plus;
    platforms = lib.platforms.linux;
  }
  // lib.optionalAttrs simulator {
    mainProgram = "rockbox-yp3-sim";
  };
}
