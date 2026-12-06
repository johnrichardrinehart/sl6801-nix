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
          ;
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
