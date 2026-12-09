{
  description = "Nix flake for Smartlink SL6801 Rockbox firmware variants, SDL simulator, and flashing tools";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    flake-parts = {
      url = "github:hercules-ci/flake-parts";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    rockbox-yp3 = {
      url = "github:jaydens-tasty-slop/rockbox/822b9f5e999122bc25738fc9746bb7a17bb48fa6";
      flake = false;
    };

    smartlink-flash = {
      url = "github:ilyakurdyukov/smartlink_flash";
      flake = false;
    };

    rockslop = {
      url = "github:jaydens-tasty-slop/rockslop/c8d94fd1f3a7e2136ea8106cd71cc509fd08941a";
      flake = false;
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      imports = [ inputs.flake-parts.flakeModules.partitions ];

      partitionedAttrs = {
        checks = "dev";
        devShells = "dev";
        formatter = "dev";
      };

      partitions.dev = {
        extraInputsFlake = ./dev;
        module = import ./nix/flake/dev-partition.nix;
      };

      flake =
        let
          rockboxConfigLib = import ./nix/lib/rockbox-config.nix {
            lib = inputs.nixpkgs.lib;
          };
        in
        {
          lib = {
            mkRockboxYp3Variant = import ./nix/lib/mk-rockbox-yp3-variant.nix;
            mkRockboxYp3Deployer = import ./nix/lib/mk-rockbox-yp3-deployer.nix;
            inherit (rockboxConfigLib)
              rockboxConfigModule
              rockboxConfigType
              evalRockboxConfig
              mkRockboxConfigFile
              ;
            rockboxModules = {
              default = rockboxConfigLib.rockboxConfigModule;
              yp3Defaults = rockboxConfigLib.yp3DefaultsModule;
            };
          };
        };

      perSystem =
        { pkgs, ... }:
        let
          rockboxConfigLib = import ./nix/lib/rockbox-config.nix {
            inherit (pkgs) lib;
          };
          basePatches = [
            ./patches/lcd-wake/0001-yp3-lcd-restart-panel-on-wake.patch
            ./patches/volume/0001-yp3-enable-perceptual-volume-25-steps.patch
            ./patches/theme/0001-cabbiev2-numeric-battery.patch
            ./patches/reloc-plugins/0001-yp3-relocatable-plugins-background-audio.patch
            ./patches/bg-audio-nav/0001-yp3-background-audio-navigation.patch
            ./patches/luks2/0001-yp3-luks2-vault.patch
            ./patches/battery-ui/0001-yp3-adaptive-battery-model-and-bv-ui.patch
          ];
          mkVariant =
            args:
            import ./nix/lib/mk-rockbox-yp3-variant.nix (
              {
                inherit pkgs;
                rockboxSrc = inputs.rockbox-yp3;
                rockslopSrc = inputs.rockslop;
                rockboxConfig = [ rockboxConfigLib.yp3DefaultsModule ];
              }
              // args
              // {
                patches = basePatches ++ (args.patches or [ ]);
              }
            );
          mkDeployer =
            args:
            import ./nix/lib/mk-rockbox-yp3-deployer.nix (
              {
                inherit pkgs;
                rockslopSrc = inputs.rockslop;
              }
              // args
            );
          mkApp = pkg: {
            type = "app";
            program = pkgs.lib.getExe pkg;
            inherit (pkg) meta;
          };
        in
        rec {
          packages = rec {
            smtlink-dump = pkgs.callPackage ./nix/packages/smtlink-dump.nix {
              src = inputs.smartlink-flash;
            };

            fwhelper = pkgs.callPackage ./nix/packages/fwhelper.nix {
              src = inputs.smartlink-flash;
            };

            rockbox-yp3-config = rockboxConfigLib.mkRockboxConfigFile pkgs [
              rockboxConfigLib.yp3DefaultsModule
            ];

            rockbox-yp3-firmware = mkVariant {
              variantName = "release";
              enableRecoveryWatchdog = true;
            };

            rockbox-yp3-firmware-dev = mkVariant {
              variantName = "dev";
              enableRecoveryWatchdog = true;
              enableDevLog = true;
            };

            rockbox-yp3-sim = mkVariant {
              variantName = "sim";
              simulator = true;
            };

            rockbox-yp3-bt-obex = mkVariant {
              variantName = "bt-obex";
              enableRecoveryWatchdog = true;
              extraDefines = [ "-DHAVE_BLUETOOTH_OBEX" ];
              patches = [ ./patches/bt-obex/0001-bluetooth-add-obex-object-push-server.patch ];
            };

            rockbox-yp3-bt-obex-dev = mkVariant {
              variantName = "bt-obex-dev";
              enableRecoveryWatchdog = true;
              enableDevLog = true;
              extraDefines = [ "-DHAVE_BLUETOOTH_OBEX" ];
              patches = [ ./patches/bt-obex/0001-bluetooth-add-obex-object-push-server.patch ];
            };

            rockbox-yp3-bt-obex-sim = mkVariant {
              variantName = "bt-obex-sim";
              simulator = true;
              extraDefines = [ "-DHAVE_BLUETOOTH_OBEX" ];
              patches = [ ./patches/bt-obex/0001-bluetooth-add-obex-object-push-server.patch ];
            };

            deploy-yp3-firmware = mkDeployer {
              name = "deploy-yp3-firmware";
              firmware = rockbox-yp3-firmware;
            };

            deploy-yp3-bt-obex = mkDeployer {
              name = "deploy-yp3-bt-obex";
              firmware = rockbox-yp3-bt-obex;
            };

            deploy-yp3 = deploy-yp3-bt-obex;

            default = rockbox-yp3-firmware;
          };

          apps = {
            deploy-yp3 = mkApp packages.deploy-yp3;
            deploy-yp3-bt-obex = mkApp packages.deploy-yp3-bt-obex;
            deploy-yp3-firmware = mkApp packages.deploy-yp3-firmware;
          };
        };
    };
}
