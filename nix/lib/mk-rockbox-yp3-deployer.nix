{
  pkgs,
  firmware,
  rockslopSrc,
  name ? "deploy-${firmware.pname}",
}:

let
  inherit (pkgs) lib;

  firmwareImage = "${firmware}/flash/0x0000e000.bin";
  cardDir = "${firmware}/card/.rockbox";
  svcBin = "${rockslopSrc}/payloads/yp3/svc.bin";
  pythonWithUsb = pkgs.python3.withPackages (ps: [ ps.pyusb ]);

  yp3SvcFlashSrc = pkgs.writeText "yp3-svc-flash.py" ''
    #!${pythonWithUsb.interpreter}
    """SL6801 (YP3) ROM-recovery flasher using rockslop payloads/yp3/svc.bin.

    Uses only ROM CMD_WRITERAM (9) and CMD_RUNRAM (10) over USB BOT so flashing
    works in both direct (Down+RESET) and watchdog-return ROM states, where the
    ROM's own flash commands (CMD_SL_INIT / write_flash) hang.
    """

    import struct
    import sys
    import time
    import zlib
    import usb.backend.libusb1
    import usb.core
    import usb.util

    VID = 0x301A
    PID_ROM = 0x2800

    CBW_SIG = 0x43425355
    CSW_SIG = 0x53425355

    CMD_WRITERAM = 9
    CMD_RUNRAM = 10

    LOAD = 0x806000
    ENTRY = 0x806001
    ARGS = 0x806C00
    RESULT = 0x806C40
    STAGE = 0x807000
    TINY_AT = 0x800DE8 + 8 + 64

    SVC_MAGIC = 0x56533359
    REPLY_MAGIC = 0x50523359
    CPUID_EXPECTED = 0x410FC241

    SECTOR = 4096
    FW_BASE = 0xE000
    FLASH_MAX = 0x1FC000
    BOOT_SECTORS = 13  # 0x0000..0xd000

    TINY_CODE = struct.pack(
        "<10H",
        0xF8D4, 0x2210, 0xF8D4, 0x1219, 0x80E2,
        0xF640, 0x332B, 0xF104, 0x0008, 0x4718,
    )

    OP_INFO = 0
    OP_BOOT = 5
    OP_FLASH_CRC = 7
    OP_FLASH_SECTOR = 8
    OP_JEDEC = 10

    STATUS = (
        "ok",
        "bad_args",
        "spi_busy",
        "spi_timeout",
        "flash_state",
        "wel",
        "wip_timeout",
        "verify",
        "stage_crc",
        "pmu",
        "pmu_flags",
        "unchanged",
    )


    def get_backend():
        backend = usb.backend.libusb1.get_backend(
            find_library=lambda _name: "${pkgs.libusb1}/lib/libusb-1.0.so.0"
        )
        if backend is None:
            raise RuntimeError("failed to load libusb-1.0 backend")
        return backend


    def make_cdb(cmd, length, addr):
        cdb = bytearray(16)
        cdb[0] = 0xC0
        cdb[1] = cmd & 0xFF
        struct.pack_into("<II", cdb, 2, length & 0xFFFFFFFF, addr & 0xFFFFFFFF)
        return bytes(cdb)


    class Yp3RomSession:
        def __init__(self, backend):
            self.backend = backend
            self.dev = None
            self.iface = None
            self.ep_in = None
            self.ep_out = None
            self.mps = 64
            self.pending = bytearray()
            self.tag = 1
            self.tiny_loaded = False
            self.svc_loaded = False

        def open(self):
            dev = usb.core.find(
                idVendor=VID, idProduct=PID_ROM, backend=self.backend
            )
            if dev is None:
                raise RuntimeError(f"{VID:04x}:{PID_ROM:04x} not connected")

            try:
                cfg = dev.get_active_configuration()
            except usb.core.USBError:
                dev.set_configuration()
                cfg = dev.get_active_configuration()

            found = None
            for intf in cfg:
                ep_in = None
                ep_out = None
                mps = 64
                for ep in intf:
                    if usb.util.endpoint_type(ep.bmAttributes) == usb.util.ENDPOINT_TYPE_BULK:
                        if usb.util.endpoint_direction(ep.bEndpointAddress) == usb.util.ENDPOINT_IN:
                            ep_in = ep.bEndpointAddress
                            mps = max(ep.wMaxPacketSize, 64)
                        else:
                            ep_out = ep.bEndpointAddress
                if ep_in is not None and ep_out is not None:
                    found = (intf.bInterfaceNumber, ep_in, ep_out, mps)
                    break

            if found is None:
                raise RuntimeError("no bulk IN/OUT endpoints on 301a:2800")

            iface, ep_in, ep_out, mps = found
            try:
                if dev.is_kernel_driver_active(iface):
                    dev.detach_kernel_driver(iface)
            except (NotImplementedError, usb.core.USBError):
                pass
            usb.util.claim_interface(dev, iface)

            self.dev = dev
            self.iface = iface
            self.ep_in = ep_in
            self.ep_out = ep_out
            self.mps = mps
            self.pending.clear()
            self.tag = 1
            self.tiny_loaded = False
            self.svc_loaded = False
            self.drain()

        def close(self):
            if self.dev is not None:
                try:
                    if self.iface is not None:
                        usb.util.release_interface(self.dev, self.iface)
                except usb.core.USBError:
                    pass
                try:
                    usb.util.dispose_resources(self.dev)
                except usb.core.USBError:
                    pass
                self.dev = None
                self.iface = None

        def reset_bus(self):
            if self.dev is not None:
                try:
                    self.dev.reset()
                except usb.core.USBError:
                    pass
                self.close()

        def drain(self):
            self.pending.clear()
            for _ in range(16):
                try:
                    data = self.dev.read(self.ep_in, 4096, timeout=50)
                    if not data:
                        break
                except usb.core.USBError:
                    break

        def write_raw(self, data, timeout_ms):
            written = self.dev.write(self.ep_out, data, timeout=timeout_ms)
            if written != len(data):
                raise RuntimeError(f"short USB write: {written}/{len(data)}")

        def read_raw(self, n, timeout_ms):
            deadline = time.monotonic() + (timeout_ms / 1000.0)
            while len(self.pending) < n:
                rem_ms = int((deadline - time.monotonic()) * 1000)
                if rem_ms <= 0:
                    raise usb.core.USBTimeoutError("USB read timed out")
                need = n - len(self.pending) + 13
                req = ((need + self.mps - 1) // self.mps) * self.mps + self.mps * 8
                chunk = self.dev.read(self.ep_in, req, timeout=rem_ms)
                if not chunk:
                    raise RuntimeError("empty USB bulk read")
                self.pending.extend(chunk)
            out = bytes(self.pending[:n])
            del self.pending[:n]
            return out

        def bot_exec(self, cdb, cdb_len, data_in=0, data_out=None, timeout_ms=2000):
            want_tag = self.tag
            self.tag = (self.tag + 1) & 0xFFFFFFFF
            if self.tag == 0:
                self.tag = 1

            if data_out is not None:
                data_len = len(data_out)
                flags = 0x00
            else:
                data_len = data_in
                flags = 0x80 if data_in > 0 else 0x00

            cbw = bytearray(31)
            struct.pack_into(
                "<IIIBBB", cbw, 0, CBW_SIG, want_tag, data_len, flags, 0, cdb_len
            )
            cbw[15 : 15 + len(cdb)] = cdb[:16]

            self.write_raw(cbw, timeout_ms)
            if data_out is not None and len(data_out) > 0:
                self.write_raw(data_out, timeout_ms)
                out = b""
            elif data_in > 0:
                out = self.read_raw(data_in, timeout_ms)
            else:
                out = b""

            csw = self.read_raw(13, timeout_ms)
            sig, tag, residue, status = struct.unpack("<IIIB", csw)
            if sig != CSW_SIG or tag != want_tag:
                raise RuntimeError(
                    f"bad CSW (sig=0x{sig:08x}, tag={tag}, expected={want_tag})"
                )
            if status != 0 or residue != 0:
                raise RuntimeError(
                    f"ROM command failed (status={status}, residue={residue})"
                )
            return out

        def write_mem(self, addr, data):
            for off in range(0, len(data), 1024):
                chunk = data[off : off + 1024]
                self.bot_exec(
                    make_cdb(CMD_WRITERAM, len(chunk), addr + off),
                    16,
                    data_out=chunk,
                    timeout_ms=2000,
                )

        def read_mem(self, addr, n):
            if not self.tiny_loaded:
                self.write_mem(TINY_AT, TINY_CODE)
                self.tiny_loaded = True
            out = bytearray()
            while len(out) < n:
                k = min(64, n - len(out))
                a = addr + len(out)
                chunk = self.bot_exec(
                    make_cdb(CMD_RUNRAM, a, TINY_AT | 1),
                    16,
                    data_in=k,
                    timeout_ms=2000,
                )
                out.extend(chunk)
            return bytes(out)

        def load_svc(self, svc_bytes):
            if self.svc_loaded:
                return
            self.write_mem(LOAD, svc_bytes)
            back = self.read_mem(LOAD, len(svc_bytes))
            if back != svc_bytes:
                raise RuntimeError("svc.bin readback mismatch in SRAM")
            self.svc_loaded = True

        def call_svc(self, op, a0=0, a1=0, a2=0, stage=None, timeout_ms=5000):
            args = bytearray(128)
            struct.pack_into("<5I", args, 0, SVC_MAGIC, op, a0, a1, a2)
            self.write_mem(ARGS, args)
            if stage is not None:
                self.write_mem(STAGE, stage)
            raw = self.bot_exec(
                make_cdb(CMD_RUNRAM, 0, ENTRY),
                16,
                data_in=64,
                timeout_ms=timeout_ms,
            )
            words = struct.unpack("<16I", raw)
            if words[0] != REPLY_MAGIC or words[1] != op:
                raw = self.read_mem(RESULT, 64)
                words = struct.unpack("<16I", raw)
                if words[0] != REPLY_MAGIC or words[1] != op:
                    raise RuntimeError(
                        f"svc op {op}: bad reply magic=0x{words[0]:08x} op={words[1]}"
                    )
            st_idx = words[2]
            st = STATUS[st_idx] if st_idx < len(STATUS) else f"unknown({st_idx})"
            return st, words

        def flash_crcs(self, start_sector, count):
            crcs = []
            sec = start_sector
            end = start_sector + count
            while sec < end:
                n = min(256, end - sec)
                st, _ = self.call_svc(
                    OP_FLASH_CRC, sec * SECTOR, n, 0, timeout_ms=8000
                )
                if st != "ok":
                    raise RuntimeError(f"OP_FLASH_CRC(0x{sec * SECTOR:06x}, {n}) failed: {st}")
                raw = self.read_mem(STAGE, n * 4)
                crcs.extend(struct.unpack(f"<{n}I", raw))
                sec += n
            return crcs

        def boot_into_flash(self):
            args = bytearray(128)
            struct.pack_into("<5I", args, 0, SVC_MAGIC, OP_BOOT, 0, 0, 0)
            self.write_mem(ARGS, args)
            try:
                raw = self.bot_exec(
                    make_cdb(CMD_RUNRAM, 0, ENTRY),
                    16,
                    data_in=64,
                    timeout_ms=2500,
                )
            except (usb.core.USBError, RuntimeError):
                return
            words = struct.unpack("<16I", raw)
            st_idx = words[2]
            st = STATUS[st_idx] if st_idx < len(STATUS) else f"unknown({st_idx})"
            raise RuntimeError(f"OP_BOOT refused reset: {st}")


    def open_loaded_session(svc_bytes):
        backend = get_backend()
        last_err = None
        for attempt in (1, 2):
            sess = Yp3RomSession(backend)
            try:
                sess.open()
                sess.load_svc(svc_bytes)
                return sess
            except Exception as exc:
                last_err = exc
                if attempt == 1:
                    print(
                        f"    ROM USB initial handshake failed ({exc}); resetting bus and retrying...",
                        file=sys.stderr,
                    )
                    sess.reset_bus()
                    time.sleep(0.6)
                else:
                    sess.close()
        raise RuntimeError(f"unable to communicate with SL6801 ROM bootloader: {last_err}")


    def cmd_boot(svc_path):
        with open(svc_path, "rb") as f:
            svc_bytes = f.read()
        sess = open_loaded_session(svc_bytes)
        try:
            print("    Rebooting player out of ROM bootloader via OP_BOOT...")
            sess.boot_into_flash()
        finally:
            sess.close()


    def cmd_flash(svc_path, fw_path, fw_name):
        with open(svc_path, "rb") as f:
            svc_bytes = f.read()
        with open(fw_path, "rb") as f:
            fw_bytes = f.read()

        if len(fw_bytes) == 0 or (len(fw_bytes) % SECTOR) != 0:
            raise RuntimeError(f"firmware size 0x{len(fw_bytes):x} is not a 4 KiB multiple")
        if FW_BASE + len(fw_bytes) > FLASH_MAX:
            raise RuntimeError(
                f"firmware end 0x{FW_BASE + len(fw_bytes):x} exceeds safe limit 0x{FLASH_MAX:x}"
            )

        num_sectors = len(fw_bytes) // SECTOR
        want_crcs = [
            zlib.crc32(fw_bytes[i * SECTOR : (i + 1) * SECTOR]) & 0xFFFFFFFF
            for i in range(num_sectors)
        ]

        sess = open_loaded_session(svc_bytes)
        try:
            st, info = sess.call_svc(OP_INFO)
            if st != "ok":
                raise RuntimeError(f"OP_INFO failed: {st}")
            cpuid = info[8]
            if cpuid != CPUID_EXPECTED:
                raise RuntimeError(
                    f"unexpected CPUID 0x{cpuid:08x} (expected 0x{CPUID_EXPECTED:08x})"
                )

            st, jedec_w = sess.call_svc(OP_JEDEC)
            if st != "ok":
                raise RuntimeError(f"OP_JEDEC failed: {st}")
            jb = jedec_w[3].to_bytes(4, "little")[:3]
            if jb in (b"\x00\x00\x00", b"\xff\xff\xff"):
                raise RuntimeError(f"invalid SPI flash JEDEC ID: {jb.hex(' ')}")
            print(f"    SL6801 CPUID 0x{cpuid:08x}, SPI flash JEDEC {jb.hex(' ')}")

            print("")
            print("==> Reading bootloader CRC-32 (0x0000..0xd000) before flashing...")
            boot_before = sess.flash_crcs(0, BOOT_SECTORS)
            boot_before_crc = zlib.crc32(struct.pack(f"<{BOOT_SECTORS}I", *boot_before)) & 0xFFFFFFFF
            print(f"    Bootloader CRC-32 digest before write: 0x{boot_before_crc:08x}")

            print("")
            print(f"==> Scanning {num_sectors} sectors at 0x{FW_BASE:x} for {fw_name}...")
            cur_crcs = sess.flash_crcs(FW_BASE // SECTOR, num_sectors)
            dirty = [i for i in range(num_sectors) if cur_crcs[i] != want_crcs[i]]

            if not dirty:
                print(f"    All {num_sectors} sectors already match {fw_name}; nothing to write.")
            else:
                print(
                    f"==> Flashing {len(dirty)} changed sectors out of {num_sectors} "
                    f"({num_sectors - len(dirty)} unchanged, skipped)..."
                )
                for done, idx in enumerate(dirty, start=1):
                    addr = FW_BASE + idx * SECTOR
                    sector_data = fw_bytes[idx * SECTOR : (idx + 1) * SECTOR]
                    st, _ = sess.call_svc(
                        OP_FLASH_SECTOR,
                        addr,
                        want_crcs[idx],
                        0,
                        stage=sector_data,
                        timeout_ms=8000,
                    )
                    if st not in ("ok", "unchanged"):
                        raise RuntimeError(
                            f"sector 0x{addr:06x} write failed: {st}"
                        )
                    if done == len(dirty) or done % 16 == 0:
                        print(f"    [{done}/{len(dirty)}] 0x{addr:06x} verified", flush=True)

            print("")
            print("==> Verifying firmware and bootloader CRCs in flash...")
            fw_after = sess.flash_crcs(FW_BASE // SECTOR, num_sectors)
            mismatches = [
                FW_BASE + i * SECTOR
                for i in range(num_sectors)
                if fw_after[i] != want_crcs[i]
            ]
            if mismatches:
                raise RuntimeError(
                    f"firmware verify mismatch at {len(mismatches)} sector(s), "
                    f"first at 0x{mismatches[0]:06x}; refusing to reboot"
                )

            boot_after = sess.flash_crcs(0, BOOT_SECTORS)
            if boot_after != boot_before:
                raise RuntimeError(
                    "bootloader region 0x0000..0xd000 CRC changed! Refusing to reboot."
                )

            fw_digest = zlib.crc32(struct.pack(f"<{num_sectors}I", *fw_after)) & 0xFFFFFFFF
            print(
                f"    Verified OK: firmware ({num_sectors} sectors, digest 0x{fw_digest:08x}), "
                f"bootloader unchanged (0x{boot_before_crc:08x})."
            )
            print("    Rebooting player out of ROM bootloader via OP_BOOT...")
            sess.boot_into_flash()
        finally:
            sess.close()


    def main():
        if len(sys.argv) < 3:
            print("usage: yp3-svc-flash <boot svc.bin | flash svc.bin fw.bin fw_name>", file=sys.stderr)
            sys.exit(2)
        mode = sys.argv[1]
        try:
            if mode == "boot" and len(sys.argv) == 3:
                cmd_boot(sys.argv[2])
            elif mode == "flash" and len(sys.argv) == 5:
                cmd_flash(sys.argv[2], sys.argv[3], sys.argv[4])
            else:
                print("invalid arguments", file=sys.stderr)
                sys.exit(2)
        except Exception as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            sys.exit(1)


    if __name__ == "__main__":
        main()
  '';

  yp3SvcFlash = pkgs.runCommand "yp3-svc-flash" { } ''
    ${pythonWithUsb.interpreter} -m py_compile "${yp3SvcFlashSrc}"
    install -Dm755 "${yp3SvcFlashSrc}" "$out/bin/yp3-svc-flash"
  '';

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
      yp3SvcFlash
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
        udevadm settle --timeout=3 2>/dev/null || true
        if [[ -w "$usb_dev/power/control" ]]; then
          echo on > "$usb_dev/power/control" 2>/dev/null || true
        fi
        sleep 0.2
        echo "    Detected ROM bootloader at $usb_dev (301a:2800)."
      }

      do_flash_phase() {
        enable_rom_quirks
        wait_for_rom_usb

        if [[ "$MODE" == "boot-only" ]]; then
          yp3-svc-flash boot "$SVC_BIN"
          restore_quirks
          echo "Done. Player rebooted into Rockbox."
          return 0
        fi

        yp3-svc-flash flash "$SVC_BIN" "$FW_IMAGE" "$FW_NAME"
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
