# Bluetooth file transfer on SL6801 Rockbox

The `rockbox-yp3-bt-obex` firmware variants add an OBEX Object Push Profile (`OPP`, `UUID 0x1105`) server on top of the SL6801 Rockbox Bluetooth stack (`firmware/bluetooth/`).

## Implementation

Patch: `patches/bt-obex/0001-bluetooth-add-obex-object-push-server.patch` (enabled by `-DHAVE_BLUETOOTH_OBEX`).

- **SDP (`firmware/bluetooth/sdp.c`):** Publishes an OBEX Object Push service record (`HANDLE_OPP = 0x00010005`, `UUID 0x1105`, OPP 1.2) on RFCOMM server channel 2 with OBEX (`0x0008`) and supported formats `0xFF` (all formats). Expands `LIST_SIZE` to 416 bytes so full `PublicBrowseRoot` queries fit cleanly.
- **RFCOMM (`firmware/bluetooth/rfcomm.c`):** Accepts inbound DLCs on channel 2 (`OBEX_OPP_CHANNEL`) alongside HFP on channel 1, keeping credit-based flow control active so SD card writes back-pressure the sender.
- **OBEX server (`firmware/bluetooth/obex.c`):** Implements `CONNECT (0x80)`, single and multi-packet `PUT (0x02 / 0x82)`, `ABORT (0xFF)`, and `DISCONNECT (0x81)` with a 1024-byte packet buffer inside `struct bt_state`.
  - Decodes UTF-16BE `NAME` headers to UTF-8, strips path separators, replaces FAT32-illegal characters, and disambiguates duplicate names (`_1`..`_999`).
  - Streams incoming data to `/Music/Bluetooth/.obex_rx.part` and renames atomically into place on `PUT_FINAL`, deleting the `.part` file on `ABORT`, I/O error, or disconnect.
  - Rejects transfers with `SERVICE_UNAVAILABLE (0xD3)` while USB Mass Storage is active (`bt->usb`).
- **HCI and AVDTP (`firmware/bluetooth/hci.c`, `firmware/bluetooth/avdtp.c`):** Enables Inquiry + Page scan (`0x03`) when idle, sets the Object Transfer CoD bit (`0x30041c`), and skips outbound AVDTP probing for inbound phone or computer connections (`major 0x01 / 0x02`) or active OBEX sessions.
- **Debug view (`firmware/bluetooth/debug.c`):** Displays live receive byte counts and the last received filename.

## Verification

- `nix build .#checks.x86_64-linux.bt-obex-tests` compiles `tests/bt-obex/test_obex.c` directly against the patched `obex.c`, `rfcomm.c`, and `sdp.c` with `-Wall -Wextra -Werror -fsanitize=address,undefined` and verifies multi-packet transfers, filename sanitization, deduplication, `ABORT`, USB-active rejection, oversized-packet recovery, SDP `0x1105` discovery, and RFCOMM channel 2 dispatch.
- `nix build .#rockbox-yp3-bt-obex` and `nix build .#rockbox-yp3-bt-obex-sim` verify both ARMv7-M firmware and SDL simulator builds.

## Sending files from Linux or Android

1. Turn on Bluetooth on the player. It advertises as `Rockbox YP3` with OBEX Object Push.
2. Pair from Android or Linux (`bluetoothctl`), then send an audio file with Android Share → Bluetooth or Linux `obexctl`:

   ```console
   obexctl
   connect <PLAYER_BT_ADDR> opp
   send "/path/to/track.mp3"
   ```

3. Received files appear under `/Music/Bluetooth/` on the SD card.
