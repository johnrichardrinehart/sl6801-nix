{ lib }:
let
  schema = import ./rockbox-settings-schema.nix;

  eqFilterType = lib.types.submodule {
    options = {
      cutoff = lib.mkOption {
        type = lib.types.ints.between 0 24000;
        description = "Filter cutoff or center frequency in Hz.";
      };
      q = lib.mkOption {
        type = lib.types.ints.between 5 64;
        description = "Filter Q factor scaled by 10 (e.g. 7 means 0.7).";
      };
      gain = lib.mkOption {
        type = lib.types.ints.between (-240) 240;
        description = "Filter gain in tenths of a dB (-24.0 dB to +24.0 dB).";
      };
      type = lib.mkOption {
        type = lib.types.enum [
          "LOW_SHELF"
          "PEAK"
          "HIGH_SHELF"
        ];
        default = "PEAK";
        description = "Biquad filter response shape.";
      };
    };
  };

  minOfList =
    xs: builtins.foldl' (a: b: if b < a then b else a) (builtins.head xs) (builtins.tail xs);
  maxOfList =
    xs: builtins.foldl' (a: b: if b > a then b else a) (builtins.head xs) (builtins.tail xs);

  mkSettingType =
    spec:
    if spec.kind == "bool" then
      lib.types.bool
    else if spec.kind == "choice" then
      lib.types.enum spec.cfgVals
    else if spec.kind == "int" then
      let
        base = lib.types.ints.between spec.min spec.max;
      in
      if spec.step > 1 then lib.types.addCheck base (v: lib.mod (v - spec.min) spec.step == 0) else base
    else if spec.kind == "table" then
      let
        symType = lib.types.enum spec.cfgVals;
        numType =
          if spec.allowArbitrary then
            lib.types.ints.between (minOfList spec.numValues) (maxOfList spec.numValues)
          else
            lib.types.enum spec.numValues;
      in
      if spec.cfgVals == [ ] then numType else lib.types.either symType numType
    else if spec.kind == "rgb" then
      lib.types.strMatching "[0-9a-fA-F]{6}"
    else if spec.kind == "string" then
      lib.types.addCheck lib.types.str (s: builtins.stringLength s < spec.maxLen)
    else if spec.kind == "eqFilter" then
      eqFilterType
    else
      lib.types.str;

  renderValue =
    spec: val:
    if spec.kind == "bool" then
      if val then builtins.elemAt spec.cfgVals 1 else builtins.elemAt spec.cfgVals 0
    else if spec.kind == "eqFilter" then
      "${toString val.cutoff}, ${toString val.q}, ${toString val.gain}, ${val.type}"
    else
      toString val;

  mkDescription =
    spec:
    let
      base = "Rockbox `${spec.cfgName}` setting.";
      detail =
        if spec.kind == "int" then
          " Integer in [${toString spec.min}, ${toString spec.max}]"
          + lib.optionalString (spec.step > 1) " (step ${toString spec.step})"
          + ", Rockbox default `${toString spec.default}`."
        else if spec.kind == "choice" then
          " Rockbox default `${spec.default}`."
        else if spec.kind == "bool" then
          " Rockbox default `${if spec.default then "true" else "false"}`."
        else if spec.kind == "rgb" then
          " 6-digit hex RGB color, Rockbox default `${spec.default}`."
        else if spec.kind == "string" then
          " Maximum length ${toString (spec.maxLen - 1)} bytes"
          + lib.optionalString (spec ? prefix && spec.prefix != null) ", stored relative to `${spec.prefix}`"
          + lib.optionalString (spec ? suffix && spec.suffix != null) " without `${spec.suffix}`"
          + "."
        else if spec.kind == "table" then
          " Symbolic choice or numeric value from Rockbox table."
        else if spec.kind == "eqFilter" then
          " Equalizer band `{ cutoff, q, gain, type }`."
        else
          "";
    in
    base + detail;

  categoryOptions = lib.mapAttrs (
    _catName: catSchema:
    lib.mapAttrs (
      _optName: spec:
      lib.mkOption {
        type = lib.types.nullOr (mkSettingType spec);
        default = null;
        description = mkDescription spec;
      }
    ) catSchema
  ) schema;

  rockboxConfigModule =
    { config, ... }:
    let
      renderedFromSchema = lib.concatMapAttrs (
        catName: catSchema:
        let
          catCfg = config.${catName};
        in
        lib.concatMapAttrs (
          optName: spec:
          let
            val = catCfg.${optName};
          in
          lib.optionalAttrs (val != null) {
            ${spec.cfgName} = renderValue spec val;
          }
        ) catSchema
      ) schema;

      mergedMap = renderedFromSchema // config.extraConfig;
      sortedKeys = builtins.sort builtins.lessThan (builtins.attrNames mergedMap);
      lines = map (k: "${k}: ${mergedMap.${k}}") sortedKeys;
    in
    {
      options = categoryOptions // {
        extraConfig = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          default = { };
          description = "Raw Rockbox `config.cfg` key-value overrides merged on top of typed options.";
        };

        settingsMap = lib.mkOption {
          type = lib.types.attrsOf lib.types.str;
          readOnly = true;
          internal = true;
          description = "Evaluated map of Rockbox config.cfg keys to serialized values.";
        };

        renderedLines = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          readOnly = true;
          internal = true;
          description = "Sorted list of rendered `key: value` lines.";
        };

        renderedConfig = lib.mkOption {
          type = lib.types.str;
          readOnly = true;
          description = "Complete rendered Rockbox `config.cfg` file content.";
        };

        schema = lib.mkOption {
          type = lib.types.raw;
          readOnly = true;
          internal = true;
          description = "Compiled Rockbox YP3 settings schema used by this module.";
        };
      };

      config = {
        settingsMap = mergedMap;
        renderedLines = lines;
        renderedConfig =
          "# .cfg file generated by sl6801-nix\n"
          + lib.concatStringsSep "\n" lines
          + lib.optionalString (lines != [ ]) "\n";
        inherit schema;
      };
    };

  rockboxConfigType = lib.types.submoduleWith {
    modules = [ rockboxConfigModule ];
    shorthandOnlyDefinesConfig = false;
  };

  evalRockboxConfig =
    modules:
    lib.evalModules {
      modules = [ rockboxConfigModule ] ++ (if builtins.isList modules then modules else [ modules ]);
    };

  mkRockboxConfigFile =
    pkgs: modules: pkgs.writeText "config.cfg" (evalRockboxConfig modules).config.renderedConfig;

  yp3DefaultsModule =
    { lib, ... }:
    {
      display = {
        batteryDisplay = lib.mkDefault "numeric";
        volumeDisplay = lib.mkDefault "numeric";
        statusbar = lib.mkDefault "top";
      };
      sound = {
        volumeAdjustmentMode = lib.mkDefault "perceptual";
        perceptualVolumeStepCount = lib.mkDefault 25;
      };
      theme = {
        wps = lib.mkDefault "cabbiev2";
        font = lib.mkDefault "12-Adobe-Helvetica";
        backdrop = lib.mkDefault "/.rockbox/backdrops/cabbiev2.bmp";
        iconset = lib.mkDefault "tango_icons.12x12";
        viewersIconset = lib.mkDefault "tango_icons_viewers.12x12";
      };
    };
in
{
  inherit
    schema
    rockboxConfigModule
    rockboxConfigType
    evalRockboxConfig
    mkRockboxConfigFile
    yp3DefaultsModule
    ;
}
