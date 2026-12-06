{
  pkgs,
  rockboxConfigLib,
  builtFirmware,
}:
let
  inherit (pkgs) lib;

  # 1. Verify defaults module evaluation and exact config.cfg serialization.
  defaultsEval = rockboxConfigLib.evalRockboxConfig [ rockboxConfigLib.yp3DefaultsModule ];
  defaultsCfg = defaultsEval.config.renderedConfig;

  # 2. Verify multi-module composition and priority override semantics.
  composedEval = rockboxConfigLib.evalRockboxConfig [
    rockboxConfigLib.yp3DefaultsModule
    {
      display = {
        brightness = 7;
        backlightTimeout = "on";
        backlightTimeoutPlugged = 60;
        listSeparatorColor = "ff8800";
      };
      sound = {
        perceptualVolumeStepCount = 40;
        eqEnabled = true;
        eqFilter0 = {
          cutoff = 60;
          q = 7;
          gain = 35;
          type = "LOW_SHELF";
        };
      };
      bluetooth = {
        enable = true;
        autoConnect = false;
      };
      extraConfig = {
        "custom debug key" = "42";
      };
    }
  ];
  composedMap = composedEval.config.settingsMap;

  # 3. Verify rockboxConfigType embeds cleanly as a typed option in another evalModules call.
  outerEval = lib.evalModules {
    modules = [
      {
        options.rockbox = lib.mkOption {
          type = rockboxConfigLib.rockboxConfigType;
          default = { };
        };
      }
      {
        rockbox = {
          imports = [ rockboxConfigLib.yp3DefaultsModule ];
          display.brightness = 5;
        };
      }
    ];
  };

  # 4. Negative type-check assertions: invalid values must fail module evaluation.
  expectInvalid =
    mod:
    let
      res = builtins.tryEval (
        builtins.deepSeq (rockboxConfigLib.evalRockboxConfig [ mod ]).config.renderedConfig true
      );
    in
    !res.success;

  nixAssertions = [
    {
      name = "defaults battery display numeric";
      ok = defaultsEval.config.settingsMap."battery display" == "numeric";
    }
    {
      name = "defaults volume display numeric";
      ok = defaultsEval.config.settingsMap."volume display" == "numeric";
    }
    {
      name = "defaults perceptual 25 steps";
      ok =
        defaultsEval.config.settingsMap."volume adjustment mode" == "perceptual"
        && defaultsEval.config.settingsMap."perceptual volume step count" == "25";
    }
    {
      name = "defaults cabbiev2 theme";
      ok =
        defaultsEval.config.settingsMap.wps == "cabbiev2"
        && defaultsEval.config.settingsMap.backdrop == "/.rockbox/backdrops/cabbiev2.bmp";
    }
    {
      name = "composed overrides and types";
      ok =
        composedMap."perceptual volume step count" == "40"
        && composedMap."backlight timeout" == "on"
        && composedMap."backlight timeout plugged" == "60"
        && composedMap."list separator color" == "ff8800"
        && composedMap."eq enabled" == "on"
        && composedMap."eq filter 0" == "60, 7, 35, LOW_SHELF"
        && composedMap.bluetooth == "on"
        && composedMap."bluetooth auto-connect" == "off"
        && composedMap."custom debug key" == "42";
    }
    {
      name = "embedded rockboxConfigType submodule";
      ok =
        outerEval.config.rockbox.settingsMap.brightness == "5"
        && outerEval.config.rockbox.settingsMap."battery display" == "numeric";
    }
    {
      name = "rejects invalid choice enum";
      ok = expectInvalid { display.batteryDisplay = "percentage"; };
    }
    {
      name = "rejects out-of-range integer";
      ok = expectInvalid { display.brightness = 99; };
    }
    {
      name = "rejects invalid step integer";
      ok = expectInvalid { sound.perceptualVolumeStepCount = 23; };
    }
    {
      name = "rejects invalid RGB hex";
      ok = expectInvalid { theme.foregroundColor = "zzzzzz"; };
    }
    {
      name = "rejects overlong string";
      ok = expectInvalid { theme.wps = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"; };
    }
    {
      name = "rejects non-table integer when allowArbitrary is false";
      ok = expectInvalid { sound.surroundEnabled = 7; };
    }
    {
      name = "rejects unknown option name";
      ok = expectInvalid { display.doesNotExist = true; };
    }
  ];

  failedAssertions = builtins.filter (a: !a.ok) nixAssertions;

  schemaJson = pkgs.writeText "rockbox-settings-schema.json" (
    builtins.toJSON rockboxConfigLib.schema
  );
  renderedDefaultsFile = pkgs.writeText "defaults-config.cfg" defaultsCfg;
in
assert lib.assertMsg (failedAssertions == [ ]) (
  "rockbox-config-tests failed assertions: "
  + lib.concatMapStringsSep ", " (a: a.name) failedAssertions
);
pkgs.runCommand "rockbox-config-tests"
  {
    nativeBuildInputs = [
      (pkgs.python3.withPackages (p: [ p.pyelftools ]))
    ];
  }
  ''
    set -euo pipefail

    # Verify built firmware card includes the rendered typed config.cfg.
    diff -u ${renderedDefaultsFile} ${builtFirmware}/card/.rockbox/config.cfg

    # Cross-check Nix settings schema against the compiled rockbox.elf settings[] table.
    python3 - << 'EOF'
    import json, struct
    from elftools.elf.elffile import ELFFile

    with open("${schemaJson}", "r") as sf:
        schema = json.load(sf)

    by_cfg_name = {}
    for cat, opts in schema.items():
        for opt, spec in opts.items():
            name = spec["cfgName"]
            assert name not in by_cfg_name, f"duplicate cfgName {name!r}"
            by_cfg_name[name] = (cat, opt, spec)

    with open("${builtFirmware}/rockbox.elf", "rb") as ef:
        elf = ELFFile(ef)
        symtab = elf.get_section_by_name(".symtab")
        syms = {s.name: (s["st_value"], s["st_size"]) for s in symtab.iter_symbols()}
        secs = [
            (s["sh_addr"], s["sh_size"], s.data())
            for s in elf.iter_sections()
            if s["sh_addr"] and s["sh_type"] == "SHT_PROGBITS" and s["sh_size"]
        ]

        def read_mem(addr, size):
            if not addr:
                return None
            for v, sz, data in secs:
                if v <= addr and addr + size <= v + sz:
                    return data[addr - v : addr - v + size]
            return None

        def read_cstr(addr):
            if not addr:
                return None
            for v, sz, data in secs:
                if v <= addr < v + sz:
                    off = addr - v
                    end = data.find(b"\x00", off)
                    return data[off : (end if end != -1 else len(data))].decode("latin1")
            return None

        nb = struct.unpack("<I", read_mem(syms["nb_settings"][0], 4))[0]
        base, total_sz = syms["settings"]
        stride = total_sz // nb

        elf_names = set()
        for i in range(nb):
            flags, _ptr, _lang, _def_val, cfg_name_p, meta_p = struct.unpack_from(
                "<IIiiII", read_mem(base + i * stride, stride)
            )
            name = read_cstr(cfg_name_p)
            if not name or (flags & 0x40000000) or (flags & 0x40000):
                continue
            elf_names.add(name)
            assert name in by_cfg_name, f"missing ELF setting {name!r} in rockbox-settings-schema.nix"
            _cat, _opt, spec = by_cfg_name[name]

            if (flags & 0x17) == 0x13:
                assert spec["kind"] == "bool", f"{name}: expected bool, got {spec['kind']}"
                _cb, _ly, _ln, cv_p = struct.unpack("<IiiI", read_mem(meta_p, 16))
                assert spec["cfgVals"] == read_cstr(cv_p).split(","), f"{name}: bool cfgVals mismatch"
            elif flags & 0x100:
                assert spec["kind"] == "choice", f"{name}: expected choice, got {spec['kind']}"
                _cb, cnt, cv_p, _ = struct.unpack("<IiII", read_mem(meta_p, 16))
                assert spec["cfgVals"] == read_cstr(cv_p).split(",")[:cnt], f"{name}: choice cfgVals mismatch"
            elif flags & 0x2000:
                assert spec["kind"] == "table", f"{name}: expected table, got {spec['kind']}"
                _cb, _fmt, _gti, _unit, cnt, cv_p, vals_p = struct.unpack("<IIIiiII", read_mem(meta_p, 28))
                nums = list(struct.unpack(f"<{cnt}i", read_mem(vals_p, cnt * 4)))
                cvals = [v for v in (read_cstr(cv_p) or "").split(",") if v]
                assert spec["cfgVals"] == cvals, f"{name}: table cfgVals mismatch"
                assert spec["values"] == nums, f"{name}: table values mismatch"
                assert spec["allowArbitrary"] == bool(flags & 0x4000), f"{name}: table allowArbitrary mismatch"
            elif flags & 0x80:
                assert spec["kind"] == "int", f"{name}: expected int, got {spec['kind']}"
                _cb, _unit, step, mn, mx, _fmt, _gti = struct.unpack("<IhhiiII", read_mem(meta_p, 24))
                lo, hi = (mn, mx) if mn <= mx else (mx, mn)
                assert spec["min"] == lo and spec["max"] == hi, f"{name}: int range mismatch"
                assert spec["step"] == (abs(step) if step != 0 else 1), f"{name}: int step mismatch"
            elif flags & 0x20:
                assert spec["kind"] == "rgb", f"{name}: expected rgb, got {spec['kind']}"

        extra = set(by_cfg_name.keys()) - elf_names
        assert not extra, f"schema contains unknown settings absent from rockbox.elf: {sorted(extra)}"
        print(f"Verified 100% schema parity for {len(elf_names)} compiled YP3 Rockbox settings.")
    EOF

    touch "$out"
  ''
