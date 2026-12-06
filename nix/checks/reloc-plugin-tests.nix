{
  pkgs,
  rockboxSrc,
  relocPatch,
  testSrc,
  builtFirmware,
}:

pkgs.stdenv.mkDerivation {
  pname = "reloc-plugin-tests";
  version = "1";

  src = rockboxSrc;
  patches = [ relocPatch ];

  hardeningDisable = [ "all" ];

  nativeBuildInputs = [ pkgs.python3 ];

  buildPhase = ''
        runHook preBuild

        mkdir -p work
        cp firmware/lc-rock.c work/lc-rock.c
        cp firmware/include/lc_reloc.h work/lc_reloc.h
        cp ${testSrc} work/test_reloc.c

        "$CC" -O2 -g -Wall -Wextra -Werror -fsanitize=address,undefined \
          -Iwork work/test_reloc.c -o work/test_reloc

        ASAN_OPTIONS=detect_leaks=0 ./work/test_reloc

        # Verify real ARMv7-M built .rock games carry valid RRLC relocation footers
        python3 - "${builtFirmware}/card/.rockbox/rocks" <<'PY'
    import pathlib, struct, sys

    root = pathlib.Path(sys.argv[1])
    MAGIC = 0x434C5252

    def has_valid_rrlc(p: pathlib.Path):
        data = p.read_bytes()
        if len(data) < 44:
            return False, None
        magic, tid, api, load_addr, end_addr = struct.unpack_from("<IHHII", data, 0)
        f_magic, img_sz, nwords, mem_sz = struct.unpack_from("<IIII", data, len(data) - 16)
        if f_magic != MAGIC:
            return False, None
        assert img_sz >= 28 and (img_sz & 3) == 0, f"{p}: bad img_sz"
        assert mem_sz >= img_sz and mem_sz == (end_addr - load_addr), f"{p}: bad mem_sz"
        assert img_sz + nwords * 4 + 16 == len(data), f"{p}: size mismatch"
        return True, (img_sz, nwords, mem_sz)

    must_be_reloc = [
        "games/pong.rock",
        "games/snake.rock",
        "games/maze.rock",
        "games/reversi.rock",
        "games/flipit.rock",
        "games/chopper.rock",
        "games/wormlet.rock",
        "games/sokoban.rock",
        "games/sudoku.rock",
        "games/brickmania.rock",
        "games/celeste.rock",
        "games/rockblox.rock",
        "games/solitaire.rock",
        "games/2048.rock",
    ]
    for rel in must_be_reloc:
        p = root / rel
        assert p.exists(), f"missing {rel}"
        ok, info = has_valid_rrlc(p)
        assert ok, f"expected valid RRLC footer on {rel}"
        print(f"OK reloc: {rel} img={info[0]}B reloc_words={info[1]} mem={info[2]}B")

    imgv = root / "viewers/imageviewer.rock"
    if imgv.exists():
        ok, _ = has_valid_rrlc(imgv)
        assert not ok, "imageviewer.rock must stay fixed-address for .ovl decoders"

    all_rocks = list(root.rglob("*.rock"))
    reloc_cnt = sum(1 for p in all_rocks if has_valid_rrlc(p)[0])
    print(f"Total .rock plugins: {len(all_rocks)}, relocatable: {reloc_cnt}")
    assert reloc_cnt >= 50, f"too few relocatable plugins: {reloc_cnt}"
    PY

        runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    echo "ok" > "$out/result"
    runHook postInstall
  '';
}
