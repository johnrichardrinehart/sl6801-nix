# Bluetooth file transfer on SL6801 Rockbox

The `rockbox-yp3-bt-obex` firmware variants add an OBEX Object Push Profile (`OPP`, `UUID 0x1105`) server on top of the SL6801 Rockbox Bluetooth stack (`firmware/bluetooth/`).

## Implementation

Patch: `patches/bt-obex/0001-bluetooth-add-obex-object-push-server.patch` (enabled by `-DHAVE_BLUETOOTH_OBEX`).

- **SDP (`firmware/bluetooth/sdp.c`):** Publishes an OBEX Object Push record (`HANDLE_OPP = 0x00010005`, `UUID 0x1105`, OPP 1.2) on RFCOMM channel 2 with OBEX (`0x0008`) and formats `0xFF`. Sets `LIST_SIZE` to 416 bytes so full `PublicBrowseRoot` queries fit.
- **RFCOMM (`firmware/bluetooth/rfcomm.c`):** Accepts inbound DLCs on channel 2 (`OBEX_OPP_CHANNEL`) alongside HFP on channel 1. Negotiates 1011-byte frames inside a 1021-byte L2CAP MTU (`BT_MTU`), expands `BT_RX_RING` to 9 KiB, and maintains a 7-frame credit window (`OBEX_RX_CREDITS`, refilled every 3 frames) that cannot overflow `BT_RX_RING`.
- **OBEX server (`firmware/bluetooth/obex.c`):** Implements `CONNECT (0x80)`, single and multi-packet `PUT (0x02 / 0x82)`, `ABORT (0xFF)`, and `DISCONNECT (0x81)`. Advertises 65,534-byte (`0xFFFE`) OBEX packets and boosts the CPU to 192 MHz during transfers.
  - Decodes UTF-16BE `NAME` headers to UTF-8, strips path separators, replaces illegal FAT32 characters, and disambiguates duplicate names (`_1`..`_999`).
  - Allocates up to a 3×16 KiB write ring and `obex_io` stack (`PRIORITY_BACKGROUND`) via `core_alloc_top()` while an OBEX session is open. Steps down to 2 slots, 1 sync slot, or direct writes under memory pressure, and frees the buffer on close so audio playback retains full RAM headroom.
  - Drains the write queue and renames the temporary file atomically on `PUT_FINAL`. Deletes `.obex_rx.part` on `ABORT`, USB attach, I/O error, or disconnect.
  - Rejects transfers with `SERVICE_UNAVAILABLE (0xD3)` while USB Mass Storage is active (`bt->usb`).
- **HCI, baseband, and AVDTP (`firmware/bluetooth/hci.c`, `firmware/bluetooth/avdtp.c`, `bt-ctrl-yp3.c`, `bt-hci-yp3.c`):** Enables Inquiry + Page scan (`0x03`) when idle and sets the Object Transfer CoD bit (`0x30041c`). Enables 3 Mbps EDR ACL (`3-DH5`) with 1024-byte `ACL_RX_FRAG`, and requests a 3.75 ms `T_POLL` via `HCI_QoS_Setup` (`0x0807`) on OBEX open. Skips outbound AVDTP probing for inbound phone or computer links (`major 0x01 / 0x02`) and active OBEX sessions.
- **Debug view (`firmware/bluetooth/debug.c`):** Displays live receive byte counts and the last received filename.

## Verification

- `nix build .#checks.x86_64-linux.bt-obex-tests` compiles `tests/bt-obex/test_obex.c` against the patched `obex.c`, `rfcomm.c`, and `sdp.c` with `-Wall -Wextra -Werror -fsanitize=address,undefined`. The suite verifies streaming transfers, 3-slot async ring wrap-around, filename sanitization, deduplication, `ABORT`, USB attach/rejection, oversized-packet recovery, SDP `0x1105`, and RFCOMM channel 2 dispatch.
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
