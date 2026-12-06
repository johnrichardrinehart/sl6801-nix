{
  pkgs,
  firmware,
  smtlink-dump,
  rockslopSrc,
  name ? "deploy-${firmware.pname}",
}:

let
  inherit (pkgs) lib;

  firmwareImage = "${firmware}/flash/0x0000e000.bin";
  cardDir = "${firmware}/card/.rockbox";
  svcBin = "${rockslopSrc}/payloads/yp3/svc.bin";

  firmwareMeta =
    pkgs.runCommand "${name}-meta"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      ''
        python3 - "${firmwareImage}" "${svcBin}" "$out/env" <<'PY'
        import binascii
        import os
        import sys

        fw_path, svc_path, out_path = sys.argv[1:4]

        if not os.path.isfile(svc_path):
            sys.exit(f"missing OP_BOOT payload: {svc_path}")

        with open(fw_path, "rb") as f:
            data = f.read()

        size = len(data)
        if size == 0 or (size % 0x1000) != 0:
            sys.exit(f"firmware image size 0x{size:x} is not a non-zero multiple of 0x1000")
        if 0xE000 + size > 0x1FC000:
            sys.exit(
                f"firmware image end 0x{0xE000 + size:x} exceeds safe flash limit 0x1fc000"
            )

        crc16 = binascii.crc_hqx(data, 0xFFFF)

        os.makedirs(os.path.dirname(out_path), exist_ok=True)
        with open(out_path, "w", encoding="utf-8") as f:
            f.write(f"FW_IMAGE_SIZE=0x{size:x}\n")
            f.write(f"FW_EXPECTED_CRC=0x{crc16:04x}\n")
        PY
      '';

  deployer = pkgs.writeShellApplication {
    inherit name;

    runtimeInputs = [
      smtlink-dump
      pkgs.coreutils
      pkgs.cryptsetup
      pkgs.findutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.systemdMinimal
      pkgs.util-linux
    ];

    text = ''
      # shellcheck source=/dev/null
      source "${firmwareMeta}/env"

      readonly FW_NAME="${firmware.pname}"
      readonly FW_IMAGE="${firmwareImage}"
      readonly CARD_DIR="${cardDir}"
      readonly SVC_BIN="${svcBin}"
      readonly QUIRKS_FILE="/sys/module/usb_storage/parameters/quirks"
      readonly QUIRKS_ADD="301a:2801:i,301a:2800:i"

      MODE="full"
      TIMEOUT=0

      usage() {
        cat <<EOF
      Usage: ${name} [OPTIONS]

      Flash ${firmware.pname} to a Smartlink SL6801 (Rockbox YP3) and install
      /.rockbox onto its SD card (plain FAT32 or LUKS2).

      Firmware image:
        Size:   $FW_IMAGE_SIZE bytes (flash offset 0xe000)
        CRC-16: $FW_EXPECTED_CRC (CCITT-FALSE)

      Options:
        --flash-only     Flash and verify firmware, reboot the player, then exit.
        --card-only      Skip flashing; wait for Rockbox USB storage and install /.rockbox.
        --boot-only      Reboot a player stuck in ROM USB mode (301a:2800) into Rockbox.
        --timeout SEC    Stop waiting for USB after SEC seconds (default: 0, wait forever).
        -h, --help       Show this help text.
      EOF
      }

      while [[ $# -gt 0 ]]; do
        case "$1" in
          --flash-only)
            MODE="flash-only"
            shift
            ;;
          --card-only)
            MODE="card-only"
            shift
            ;;
          --boot-only)
            MODE="boot-only"
            shift
            ;;
          --timeout)
            if [[ $# -lt 2 ]] || ! [[ "$2" =~ ^[0-9]+$ ]]; then
              echo "ERROR: --timeout requires a non-negative integer in seconds." >&2
              exit 2
            fi
            TIMEOUT="$2"
            shift 2
            ;;
          -h|--help)
            usage
            exit 0
            ;;
          *)
            echo "ERROR: Unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
        esac
      done

      if [[ "''${EUID:-$(id -u)}" -ne 0 ]]; then
        SUDO_BIN=""
        if [[ -x /run/wrappers/bin/sudo ]]; then
          SUDO_BIN="/run/wrappers/bin/sudo"
        else
          SUDO_BIN="$(command -v sudo || true)"
        fi
        if [[ -z "$SUDO_BIN" ]]; then
          echo "ERROR: Root privileges are required and sudo was not found." >&2
          exit 1
        fi
        echo "Elevating with sudo for USB flashing and disk mounting..."
        sudo_args=(--timeout "$TIMEOUT")
        if [[ "$MODE" != "full" ]]; then
          sudo_args+=("--$MODE")
        fi
        exec "$SUDO_BIN" -- "$0" "''${sudo_args[@]}"
      fi

      TMP_DIR="$(mktemp -d -t yp3-deploy.XXXXXX)"
      MNT_DIR="$TMP_DIR/mnt"
      ARGS_FILE="$TMP_DIR/svc-boot-args.bin"
      MAPPER_NAME="yp3_deploy_$$"
      MOUNTED=0
      LUKS_OPENED=0
      QUIRKS_MODIFIED=0
      SAVED_QUIRKS=""

      restore_quirks() {
        if [[ "$QUIRKS_MODIFIED" -eq 1 && -w "$QUIRKS_FILE" ]]; then
          printf '%s' "$SAVED_QUIRKS" > "$QUIRKS_FILE" 2>/dev/null || true
          QUIRKS_MODIFIED=0
        fi
      }

      close_luks_mapper() {
        local _attempt
        if [[ "$LUKS_OPENED" -ne 1 ]]; then
          return 0
        fi
        udevadm settle --timeout=5 2>/dev/null || true
        for _attempt in 1 2 3 4 5 6 7 8 9 10; do
          if cryptsetup luksClose "$MAPPER_NAME" 2>/dev/null; then
            LUKS_OPENED=0
            return 0
          fi
          sleep 0.3
          udevadm settle --timeout=2 2>/dev/null || true
        done
        cryptsetup luksClose "$MAPPER_NAME"
        LUKS_OPENED=0
      }

      cleanup() {
        local rc=$?
        set +e
        if [[ "$MOUNTED" -eq 1 ]]; then
          sync
          umount "$MNT_DIR" 2>/dev/null || true
          MOUNTED=0
        fi
        if [[ "$LUKS_OPENED" -eq 1 ]]; then
          close_luks_mapper 2>/dev/null || true
        fi
        restore_quirks
        if [[ -n "$TMP_DIR" && -d "$TMP_DIR" ]]; then
          rm -rf "$TMP_DIR"
        fi
        exit "$rc"
      }
      trap cleanup EXIT

      enable_rom_quirks() {
        if [[ ! -w "$QUIRKS_FILE" ]]; then
          return 0
        fi
        SAVED_QUIRKS="$(cat "$QUIRKS_FILE" 2>/dev/null || true)"
        local next_quirks="$QUIRKS_ADD"
        if [[ -n "$SAVED_QUIRKS" ]]; then
          if [[ "$SAVED_QUIRKS" == *"$QUIRKS_ADD"* ]]; then
            return 0
          fi
          next_quirks="$SAVED_QUIRKS,$QUIRKS_ADD"
        fi
        printf '%s' "$next_quirks" > "$QUIRKS_FILE"
        QUIRKS_MODIFIED=1
      }

      find_usb_device() {
        local want_vid="$1"
        local want_pid="$2"
        local dev vid pid
        for dev in /sys/bus/usb/devices/*; do
          [[ -r "$dev/idVendor" && -r "$dev/idProduct" ]] || continue
          vid="$(cat "$dev/idVendor" 2>/dev/null || true)"
          pid="$(cat "$dev/idProduct" 2>/dev/null || true)"
          if [[ "$vid" == "$want_vid" && "$pid" == "$want_pid" ]]; then
            echo "$dev"
            return 0
          fi
        done
        return 1
      }

      wait_for_rom_usb() {
        local start_ts now_ts usb_dev
        start_ts="$(date +%s)"
        if ! usb_dev="$(find_usb_device 301a 2800)"; then
          echo ""
          echo "==> Step 1: Put the player into ROM USB bootloader mode (301a:2800)"
          echo "    - Connect USB and hold Play/Pause for ~10 s (hard reset), or hold the"
          echo "      bootloader key while plugging in USB."
          echo "    - Waiting for USB device 301a:2800..."
          while ! usb_dev="$(find_usb_device 301a 2800)"; do
            if [[ "$TIMEOUT" -gt 0 ]]; then
              now_ts="$(date +%s)"
              if (( now_ts - start_ts >= TIMEOUT )); then
                echo "ERROR: Timed out after ''${TIMEOUT}s waiting for 301a:2800." >&2
                exit 1
              fi
            fi
            sleep 0.25
          done
        fi
        if [[ -w "$usb_dev/power/control" ]]; then
          echo on > "$usb_dev/power/control" 2>/dev/null || true
        fi
        sleep 0.4
        echo "    Detected ROM bootloader at $usb_dev (301a:2800)."
      }

      extract_flash_crcs() {
        grep -Eo 'flash_crc: 0x[0-9a-fA-F]{4}' | sed -E 's/^flash_crc: //' | tr '[:upper:]' '[:lower:]'
      }

      reboot_via_op_boot() {
        local with_init="$1"
        printf '\x59\x33\x53\x56\x05\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00' > "$ARGS_FILE"
        echo "    Rebooting player out of ROM bootloader via OP_BOOT..."
        if [[ "$with_init" == "yes" ]]; then
          smtlink-dump init \
            write_mem 0x806000 0 0 "$SVC_BIN" \
            write_mem 0x806c00 0 0 "$ARGS_FILE" \
            exec_ret 0x806001 64 >/dev/null 2>&1 || true
        else
          smtlink-dump \
            write_mem 0x806000 0 0 "$SVC_BIN" \
            write_mem 0x806c00 0 0 "$ARGS_FILE" \
            exec_ret 0x806001 64 >/dev/null 2>&1 || true
        fi
      }

      do_flash_phase() {
        enable_rom_quirks
        wait_for_rom_usb

        if [[ "$MODE" == "boot-only" ]]; then
          reboot_via_op_boot yes
          restore_quirks
          echo "Done. Player rebooted into Rockbox."
          return 0
        fi

        echo ""
        echo "==> Reading bootloader CRC (0x0000..0xd000) before flashing..."
        local pre_out boot_crc_before
        pre_out="$(smtlink-dump init flash_id check_flash 0 0xd000 2>&1)"
        echo "$pre_out"
        boot_crc_before="$(printf '%s\n' "$pre_out" | extract_flash_crcs | head -n1 || true)"
        if [[ -z "$boot_crc_before" ]]; then
          echo "ERROR: Failed to read bootloader CRC before flashing." >&2
          exit 1
        fi
        echo "    Bootloader CRC before write: $boot_crc_before"

        echo ""
        echo "==> Flashing $FW_NAME ($FW_IMAGE_SIZE bytes at 0xe000, expected CRC $FW_EXPECTED_CRC)..."
        local flash_out actual_fw_crc boot_crc_after
        local -a crcs
        flash_out="$(
          smtlink-dump init \
            write_flash 0xe000 0 "$FW_IMAGE_SIZE" "$FW_IMAGE" \
            check_flash 0xe000 "$FW_IMAGE_SIZE" \
            check_flash 0 0xd000 2>&1
        )"
        echo "$flash_out"

        mapfile -t crcs < <(printf '%s\n' "$flash_out" | extract_flash_crcs)
        actual_fw_crc="''${crcs[0]:-}"
        boot_crc_after="''${crcs[1]:-}"

        if [[ "$actual_fw_crc" != "$FW_EXPECTED_CRC" ]]; then
          echo "ERROR: Firmware CRC mismatch! Expected $FW_EXPECTED_CRC, got ''${actual_fw_crc:-<missing>}." >&2
          echo "       Refusing to reboot. Re-run to retry flashing." >&2
          exit 1
        fi
        if [[ "$boot_crc_after" != "$boot_crc_before" ]]; then
          echo "ERROR: Bootloader CRC changed! Before=$boot_crc_before, after=''${boot_crc_after:-<missing>}." >&2
          echo "       Refusing to reboot. Inspect flash immediately." >&2
          exit 1
        fi

        echo "    Verified OK: firmware=$actual_fw_crc, bootloader=$boot_crc_after."
        reboot_via_op_boot no
        restore_quirks
      }

      block_dev_is_rockbox_usb() {
        local blk_name="$1"
        local size_val dev_path cur vid pid
        size_val="$(cat "/sys/block/$blk_name/size" 2>/dev/null || echo 0)"
        if ! [[ "$size_val" =~ ^[0-9]+$ ]] || (( size_val <= 0 )); then
          return 1
        fi
        dev_path="$(readlink -f "/sys/block/$blk_name/device" 2>/dev/null || true)"
        cur="$dev_path"
        while [[ -n "$cur" && "$cur" != "/" ]]; do
          if [[ -r "$cur/idVendor" && -r "$cur/idProduct" ]]; then
            vid="$(cat "$cur/idVendor" 2>/dev/null || true)"
            pid="$(cat "$cur/idProduct" 2>/dev/null || true)"
            [[ "$vid" == "1209" && "$pid" == "0001" ]] && return 0
            return 1
          fi
          cur="$(dirname "$cur")"
        done
        return 1
      }

      find_rockbox_block_dev() {
        local blk blk_name
        for blk in /sys/block/sd*; do
          [[ -d "$blk" ]] || continue
          blk_name="$(basename "$blk")"
          if block_dev_is_rockbox_usb "$blk_name"; then
            echo "/dev/$blk_name"
            return 0
          fi
        done
        return 1
      }

      ROCKBOX_DEV=""

      wait_for_rockbox_storage() {
        local start_ts now_ts dev
        start_ts="$(date +%s)"
        if ! dev="$(find_rockbox_block_dev)"; then
          echo ""
          echo "==> Step 2: Unlock the player and expose USB Mass Storage (1209:0001)"
          echo "    - Keep the USB cable connected."
          echo "    - On the player, enter your knock and passphrase (or hold Up on LOCKED"
          echo "      for Raw USB Mode)."
          echo "    - Waiting for Rockbox USB storage (1209:0001) with media present..."
          while ! dev="$(find_rockbox_block_dev)"; do
            if [[ "$TIMEOUT" -gt 0 ]]; then
              now_ts="$(date +%s)"
              if (( now_ts - start_ts >= TIMEOUT )); then
                echo "ERROR: Timed out after ''${TIMEOUT}s waiting for Rockbox USB storage." >&2
                exit 1
              fi
            fi
            sleep 0.25
          done
        fi

        udevadm settle --timeout=5 2>/dev/null || true
        sleep 0.5
        if ! block_dev_is_rockbox_usb "$(basename "$dev")"; then
          echo "ERROR: $dev disappeared while settling." >&2
          exit 1
        fi
        ROCKBOX_DEV="$dev"
      }

      do_card_phase() {
        local dev blk_info existing_mnt mount_target
        wait_for_rockbox_storage
        dev="$ROCKBOX_DEV"
        blk_info="$(lsblk -dn -o PATH,SIZE,MODEL "$dev" 2>/dev/null || echo "$dev")"
        echo "    Detected Rockbox storage: $blk_info"

        existing_mnt="$(findmnt -rn -o TARGET "$dev" 2>/dev/null || findmnt -rn -o TARGET "''${dev}1" 2>/dev/null || true)"
        if [[ -n "$existing_mnt" ]]; then
          echo "ERROR: $dev is already mounted at $existing_mnt. Unmount it first and re-run with --card-only." >&2
          exit 1
        fi

        if cryptsetup isLuks "$dev" 2>/dev/null; then
          echo ""
          echo "==> LUKS2 volume detected on $dev."
          echo "    Enter your SD card passphrase to unlock:"
          cryptsetup luksOpen "$dev" "$MAPPER_NAME"
          LUKS_OPENED=1
          udevadm settle --timeout=5 2>/dev/null || true

          if [[ -b "/dev/mapper/''${MAPPER_NAME}p1" ]]; then
            mount_target="/dev/mapper/''${MAPPER_NAME}p1"
          elif [[ -b "/dev/mapper/''${MAPPER_NAME}1" ]]; then
            mount_target="/dev/mapper/''${MAPPER_NAME}1"
          else
            mount_target="/dev/mapper/$MAPPER_NAME"
          fi
        else
          echo ""
          echo "==> Plain FAT32 volume detected on $dev."
          if [[ -b "''${dev}1" ]]; then
            mount_target="''${dev}1"
          else
            mount_target="$dev"
          fi
        fi

        mkdir -p "$MNT_DIR"
        local fs_type
        fs_type="$(blkid -o value -s TYPE "$mount_target" 2>/dev/null || true)"
        if [[ "$fs_type" == "vfat" ]]; then
          # Preserve and update FAT32 FSInfo free-cluster count so Rockbox does
          # not have to scan the full FAT on the next boot.
          mount -t vfat -o usefree "$mount_target" "$MNT_DIR" || mount "$mount_target" "$MNT_DIR"
        else
          mount "$mount_target" "$MNT_DIR"
        fi
        MOUNTED=1

        echo "==> Installing /.rockbox from $FW_NAME..."
        cp -rL --no-preserve=mode,ownership -T "$CARD_DIR" "$MNT_DIR/.rockbox"
        sync

        if [[ -f "$MNT_DIR/.rockbox/config.cfg" ]]; then
          echo ""
          echo "==> Installed /.rockbox/config.cfg:"
          sed 's/^/    /' "$MNT_DIR/.rockbox/config.cfg"
        fi

        echo ""
        echo "==> Flushing and unmounting..."
        sync
        umount "$MNT_DIR"
        MOUNTED=0
        if [[ "$LUKS_OPENED" -eq 1 ]]; then
          close_luks_mapper
        fi

        echo ""
        echo "Done! /.rockbox ($FW_NAME) is installed. Safe to unplug USB."
      }

      echo "Rockbox YP3 turnkey deployer ($FW_NAME, mode=$MODE)"
      case "$MODE" in
        full)
          do_flash_phase
          do_card_phase
          ;;
        flash-only|boot-only)
          do_flash_phase
          if [[ "$MODE" == "flash-only" ]]; then
            echo ""
            echo "Done! $FW_NAME flashed and verified. Re-run with --card-only to update /.rockbox."
          fi
          ;;
        card-only)
          do_card_phase
          ;;
      esac
    '';
  };
in
deployer.overrideAttrs (old: {
  meta = (old.meta or { }) // {
    description = "Turnkey USB flasher and SD card installer for ${firmware.pname}";
    mainProgram = name;
    platforms = lib.platforms.linux;
  };
})
