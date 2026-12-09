{ inputs, ... }:
{
  imports = [
    inputs.git-hooks.flakeModule
    inputs.treefmt-nix.flakeModule
  ];

  perSystem =
    {
      config,
      pkgs,
      self',
      ...
    }:
    {
      treefmt = {
        projectRootFile = "flake.nix";
        flakeCheck = false;
        programs = {
          actionlint.enable = true;
          deadnix.enable = true;
          nixfmt.enable = true;
          prettier.enable = true;
          shellcheck.enable = true;
          shfmt.enable = true;
          statix.enable = true;
          taplo.enable = true;
        };
        settings.formatter = {
          shellcheck.includes = [
            "*.sh"
            ".envrc"
          ];
          shfmt.includes = [
            "*.sh"
            ".envrc"
          ];
        };
      };

      pre-commit.settings.hooks = {
        treefmt.enable = true;
        check-added-large-files.enable = true;
        check-merge-conflicts.enable = true;

        flake-check-before-push = {
          enable = true;
          name = "authoritative Nix checks";
          entry = "${pkgs.nix}/bin/nix flake check --print-build-logs";
          always_run = true;
          pass_filenames = false;
          require_serial = true;
          stages = [ "pre-push" ];
        };
      };

      checks = {
        inherit (self'.packages)
          smtlink-dump
          fwhelper
          rockbox-yp3-sim
          rockbox-yp3-firmware
          rockbox-yp3-bt-obex
          rockbox-yp3-bt-obex-sim
          deploy-yp3-firmware
          deploy-yp3-bt-obex
          ;

        bt-obex-tests = import ../checks/bt-obex-tests.nix {
          inherit pkgs;
          rockboxSrc = inputs.rockbox-yp3;
          obexPatch = ../../patches/bt-obex/0001-bluetooth-add-obex-object-push-server.patch;
          testSrc = ../../tests/bt-obex/test_obex.c;
        };

        reloc-plugin-tests = import ../checks/reloc-plugin-tests.nix {
          inherit pkgs;
          rockboxSrc = inputs.rockbox-yp3;
          relocPatch = ../../patches/reloc-plugins/0001-yp3-relocatable-plugins-background-audio.patch;
          testSrc = ../../tests/reloc-plugins/test_reloc.c;
          builtFirmware = self'.packages.rockbox-yp3-bt-obex;
        };

        luks2-tests = import ../checks/luks2-tests.nix {
          inherit pkgs;
          rockboxSrc = inputs.rockbox-yp3;
          luks2Patch = ../../patches/luks2/0001-yp3-luks2-vault.patch;
          testSrc = ../../tests/luks2/test_luks2.c;
        };

        batt-model-tests = import ../checks/batt-model-tests.nix {
          inherit pkgs;
          rockboxSrc = inputs.rockbox-yp3;
          basePatches = [
            ../../patches/lcd-wake/0001-yp3-lcd-restart-panel-on-wake.patch
            ../../patches/volume/0001-yp3-enable-perceptual-volume-25-steps.patch
            ../../patches/theme/0001-cabbiev2-numeric-battery.patch
            ../../patches/reloc-plugins/0001-yp3-relocatable-plugins-background-audio.patch
            ../../patches/bg-audio-nav/0001-yp3-background-audio-navigation.patch
            ../../patches/luks2/0001-yp3-luks2-vault.patch
          ];
          battPatch = ../../patches/battery-ui/0001-yp3-adaptive-battery-model-and-bv-ui.patch;
          testSrc = ../../tests/batt-model/test_batt_model.c;
        };

        rockbox-config-tests = import ../checks/rockbox-config-tests.nix {
          inherit pkgs;
          rockboxConfigLib = import ../lib/rockbox-config.nix { inherit (pkgs) lib; };
          builtFirmware = self'.packages.rockbox-yp3-bt-obex;
        };
      };

      devShells.default = pkgs.mkShell {
        packages = [
          pkgs.gcc-arm-embedded
          pkgs.gnumake
          pkgs.libusb1
          pkgs.nixd
          pkgs.perl
          pkgs.pkg-config
          pkgs.python3
          pkgs.SDL2
          self'.packages.smtlink-dump
          self'.packages.fwhelper
        ];
        shellHook = config.pre-commit.installationScript;
      };
    };
}
