{
  pkgs,
  rockboxSrc,
  luks2Patch,
  testSrc,
}:

pkgs.stdenv.mkDerivation {
  pname = "luks2-tests";
  version = "1";

  src = rockboxSrc;
  patches = [ luks2Patch ];

  # ASan/UBSan require unhardened host compilation.
  hardeningDisable = [ "all" ];

  nativeBuildInputs = [
    pkgs.cryptsetup
    pkgs.dosfstools
  ];

  buildPhase = ''
    runHook preBuild

    mkdir -p work
    cp firmware/target/arm/sl6801/yp3/luks2_crypto.h work/
    cp firmware/target/arm/sl6801/yp3/luks2_crypto.c work/
    cp firmware/target/arm/sl6801/yp3/luks2_format.h work/
    cp firmware/target/arm/sl6801/yp3/luks2_format.c work/
    cp firmware/target/arm/sl6801/yp3/luks2_words.h work/
    cp firmware/target/arm/sl6801/yp3/luks2_words.c work/
    cp ${testSrc} work/test_luks2.c

    "$CC" -O2 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
      -DLUKS2_HOST_TEST=1 -Iwork \
      work/luks2_crypto.c work/luks2_format.c work/luks2_words.c work/test_luks2.c \
      -o work/test_luks2

    # 1. Create real Linux cryptsetup LUKS2 images (128 KiB userspace default and
    #    256 KiB high-memory) with a 7-word (77-bit) hyphen-separated passphrase
    #    and verify our embedded code unlocks both.
    PASS7="coral-maple-orbit-velvet-spark-lunar-cedar"
    truncate -s 32M work/ref-luks2-128k.img
    printf '%s' "$PASS7" | cryptsetup luksFormat --batch-mode --type luks2 \
      --cipher aes-xts-plain64 --key-size 256 --sector-size 512 \
      --pbkdf argon2id --pbkdf-memory 128 --pbkdf-parallel 1 --pbkdf-force-iterations 4 \
      --luks2-metadata-size 16k --luks2-keyslots-size 256k \
      --offset 8192 --hash sha256 \
      --key-file - work/ref-luks2-128k.img

    ASAN_OPTIONS=detect_leaks=0 ./work/test_luks2 --unlock work/ref-luks2-128k.img "$PASS7"

    truncate -s 32M work/ref-luks2.img
    printf '%s' "$PASS7" | cryptsetup luksFormat --batch-mode --type luks2 \
      --cipher aes-xts-plain64 --key-size 256 --sector-size 512 \
      --pbkdf argon2id --pbkdf-memory 256 --pbkdf-parallel 1 --pbkdf-force-iterations 4 \
      --luks2-metadata-size 16k --luks2-keyslots-size 256k \
      --offset 8192 --hash sha256 \
      --key-file - work/ref-luks2.img

    ASAN_OPTIONS=detect_leaks=0 ./work/test_luks2 --unlock work/ref-luks2.img "$PASS7"

    # 2. Format a LUKS2 volume (with yp3-knock token + 7-word hyphenated key)
    #    + encrypted FAT32 and verify real cryptsetup + fsck.fat accept both.
    ASAN_OPTIONS=detect_leaks=0 ./work/test_luks2 --format work/our-luks2.img work/our-fat32.img "$PASS7"

    cryptsetup luksDump work/our-luks2.img | grep -q "yp3-knock"
    printf '%s' "$PASS7" | cryptsetup open --type luks2 --test-passphrase --key-file - work/our-luks2.img
    if printf 'wrong-pass-words' | cryptsetup open --type luks2 --test-passphrase --key-file - work/our-luks2.img 2>/dev/null; then
      echo "ERROR: cryptsetup accepted wrong passphrase"
      exit 1
    fi

    fsck.fat -n work/our-fat32.img

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    echo "ok" > "$out/result"
    runHook postInstall
  '';
}
