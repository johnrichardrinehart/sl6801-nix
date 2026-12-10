# sl6801-nix

Reproducible Nix flake for building Smartlink SL6801 (`yp3`) Rockbox firmware variants, the native SDL simulator, and USB flashing tools.

## Hardware target

- **SoC:** Smartlink SL6801 (dual ARM Cortex-M4, 512 KiB SRAM, 2 MiB XIP SPI NOR flash)
- **Display:** 128x160 RGB565 (`GC9106`)
- **Stock firmware family:** `yp3_2.0.43` (board `T90026`)
- **Features in the `yp3` Rockbox port:** Bluetooth (A2DP, SBC, HID), FM radio with RDS, microphone and FM recording, USB Mass Storage (`1209:0001`), video playback (`videoplayer.rock`), and XIP audio codecs

## Outputs

```console
nix build .#rockbox-yp3-firmware      # release firmware, XIP codecs, card tree, and rockslop package
nix build .#rockbox-yp3-firmware-dev  # development firmware with dev log and recovery hooks
nix run   .#rockbox-yp3-sim           # native Linux SDL simulator (128x160)
nix build .#rockbox-yp3-bt-obex       # release firmware with Bluetooth OBEX Object Push file transfer
nix build .#rockbox-yp3-bt-obex-dev   # development firmware with Bluetooth OBEX and dev log
nix run   .#rockbox-yp3-bt-obex-sim   # native Linux SDL simulator with Bluetooth OBEX enabled
nix build .#rockbox-yp3-config        # typed Rockbox config.cfg built from flake.lib.rockboxModules.yp3Defaults
nix run   .#deploy-yp3                # turnkey flash + SD card installer (rockbox-yp3-bt-obex)
nix run   .#deploy-yp3-firmware       # turnkey flash + SD card installer (rockbox-yp3-firmware)
nix build .#smtlink-dump              # USB flash dumper and flasher (301a:2800 / 301a:2801)
nix build .#fwhelper                  # flash image scanner and dump2fw converter
```

## Turnkey deployment

Run one command to flash firmware, verify checksums, reboot the player, wait for Rockbox USB storage, and install `/.rockbox`:

```console
nix run .#deploy-yp3                  # full flash + /.rockbox install (rockbox-yp3-bt-obex)
nix run .#deploy-yp3 -- --flash-only  # flash changed sectors, verify CRCs, and reboot without touching SD
nix run .#deploy-yp3 -- --card-only   # wait for USB storage and install /.rockbox without flashing
nix run .#deploy-yp3 -- --boot-only   # reboot a player stuck in ROM USB mode (301a:2800) into Rockbox
```

The deployer elevates with `sudo` when needed, sets and restores `usb_storage` quirks automatically, flashes changed 4 KiB sectors via the `svc.bin` ROM service payload (working in both direct and watchdog-return ROM states), verifies firmware and bootloader sector CRC-32 checksums before reboot, and installs `/.rockbox` onto Partition 1 (plain FAT32) while leaving any Partition 2 LUKS2 Vault intact. Use `flake.lib.mkRockboxYp3Deployer` to build a deployer for a custom firmware variant.

## Userspace LUKS2 Vault

The device boots directly from an unencrypted FAT32 Partition 1 without a boot lock screen. Optional encrypted storage lives in a secondary LUKS2 partition (for example Partition 2, minimum 36.52 MiB) that you unlock on demand from the Main Menu **Vault** app.

- **On-device MBR provisioning:** Leave unallocated space after Partition 1 on an MBR SD card. Open **Vault** in the Main Menu and select **Provision Vault (Part 2)**. The size picker defaults to `512.00 MiB` (clamped to free space) and accepts floating-point values with `KiB`, `MiB`, or `GiB` prefix selection. Choose either a generated 7-word BIP-39 passphrase or a custom passphrase (`a-z`, `A-Z`, `0-9`, `-`). After passphrase verification, the app writes the Partition 2 MBR entry and formats it with LUKS2 (Argon2id `m=128 KiB, t=24, p=1`, AES-128-XTS `plain64`), an optional knock gate, and an inner FAT32 filesystem.
- **Existing secondary partition:** If Partition 2 already exists, select **Format Part 2 as Vault** in **Vault** to initialize LUKS2 and inner FAT32 on it.
- **Host creation:** Format Partition 2 with `cryptsetup luksFormat --type luks2 --cipher aes-xts-plain64 --key-size 256 --sector-size 512 --pbkdf argon2id --pbkdf-memory 128 --pbkdf-parallel 1 --pbkdf-force-iterations 24 /dev/sdX2`, open it, and run `mkfs.vfat -F 32 /dev/mapper/vault`.
- **Unlock and lock:** Open **Vault -> Unlock Vault (Words)** or **Vault -> Unlock (Custom Key)** (hold **Up** when empty to switch modes) to mount the decrypted partition at `/<Vault1>`. Open **Vault -> Lock Vault** to unmount `/<Vault1>` and scrub the XTS key from RAM. Entering USB Mass Storage or powering off also locks the Vault and scrubs keys from RAM.

## Background audio navigation

- On the Now Playing (WPS) or FM Radio screen, hold **Up (`M`)** to return to the Main Menu while audio continues in the background.
- Press **Up + Left** on Now Playing to jump directly to the File Browser or Database while audio plays.
- In menus and browsers, hold **Left** (or press **Up + Left**) to return to the Main Menu, and press **Up + Right** to jump back to Now Playing.
- To stop playback completely, press **Up + Right** on Now Playing or hold **Select** and choose **Stop Playback**.

## Typed Rockbox configuration

All 206 non-resume YP3 Rockbox settings are exposed as a typed Nix module system (`lib.evalModules`) under `flake.lib`:

- `flake.lib.rockboxConfigType` (`lib.types.submoduleWith`) embeds Rockbox settings as a typed option in any NixOS, Home Manager, or custom `evalModules` configuration.
- `flake.lib.evalRockboxConfig` evaluates one or more modules and outputs `config.renderedConfig` and `config.settingsMap`.
- `flake.lib.mkRockboxConfigFile` writes the evaluated `config.cfg` derivation.
- `flake.lib.rockboxModules.yp3Defaults` sets numeric battery and volume displays, 25-step perceptual volume, and the `cabbiev2` theme with `lib.mkDefault`.

Pass `rockboxConfig` to `flake.lib.mkRockboxYp3Variant` to bundle a custom `/.rockbox/config.cfg` into `card/.rockbox` and the release package:

```nix
mkRockboxYp3Variant {
  inherit pkgs rockboxSrc rockslopSrc;
  variantName = "custom";
  rockboxConfig = [
    sl6801-nix.lib.rockboxModules.yp3Defaults
    {
      display.brightness = 5;
      bluetooth.enable = true;
    }
  ];
}
```

## Development workflow

```console
nix fmt                               # format and lint all tracked files
nix flake check                       # run sandboxed checks, OBEX tests, and firmware builds
nix develop                           # enter the development shell
```

## Defining firmware variants

Use `flake.lib.mkRockboxYp3Variant` to build custom variants with extra C preprocessor defines or source patches:

```nix
mkRockboxYp3Variant {
  inherit pkgs rockboxSrc rockslopSrc;
  variantName = "custom";
  extraDefines = [ "-DMY_FEATURE" ];
  patches = [ ./patches/my-change.patch ];
}
```

## Backing up stock flash

Always dump the original 2 MiB internal SPI NOR flash twice and compare checksums before flashing custom firmware.

1. If Linux `usb-storage` triggers a watchdog loop on stock `301a:2801`, ignore it temporarily:

   ```console
   echo "301a:2801:i,301a:2800:i" | sudo tee /sys/module/usb_storage/parameters/quirks
   ```

2. Dump and verify the flash in bootloader mode (`301a:2800`):

   ```console
   sudo smtlink-dump init flash_id read_flash 0 2M stock-pass1.bin read_flash 0 2M stock-pass2.bin check_flash 0 2M
   cmp stock-pass1.bin stock-pass2.bin
   ```

## Bluetooth file transfer

See [docs/bluetooth-transfer.md](docs/bluetooth-transfer.md) for the OBEX Object Push (`0x1105`) implementation and usage.
