# Bluetooth file transfer design for SL6801 Rockbox

The SL6801 Rockbox Bluetooth stack (`firmware/bluetooth/`) already implements HCI, L2CAP (672-byte MTU), SDP server, and RFCOMM with credit-based flow control.

## Target profile: OBEX Object Push (OPP)

OBEX Object Push (`UUID 0x1105`) runs directly over RFCOMM. Phones (Android) and Linux (`obexctl`, `bluetooth-sendto`) support OPP natively without a custom client app.

## Required changes in a firmware variant

1. **SDP record (`firmware/bluetooth/sdp.c`):**
   Add one static service record for OBEX Object Push (`0x1105`) on RFCOMM server channel 2, with OBEX protocol (`0x0008`) and supported formats `0xFF` (any format).
2. **RFCOMM channel dispatch (`firmware/bluetooth/rfcomm.c`):**
   Extend the server multiplexer to accept DLCI for channel 2 alongside `HFP_AG_CHANNEL` (channel 1), routing channel 2 frames to the OBEX handler.
3. **OBEX server (`firmware/bluetooth/obex.c`):**
   Implement a small state machine for `CONNECT (0x80)`, `PUT (0x02 / 0x82)`, `DISCONNECT (0x81)`, and `ABORT (0xFF)`.
   - Parse `NAME (0x01)` (UTF-16BE to UTF-8, basename sanitized to reject path separators), `LENGTH (0xC3)`, `BODY (0x48)`, and `END_OF_BODY (0x49)`.
   - Stream incoming chunks directly to `/Music/Bluetooth/<filename>` on the SD card using Rockbox's file API (`open`, `write`, `close`), using a small 2–4 KiB sector-aligned write buffer to stay inside the SL6801 SRAM budget.
   - Reply with `CONTINUE (0x90)` on intermediate `PUT` packets and `SUCCESS (0xA0)` on `PUT_FINAL`.
4. **Playback/disk coordination:**
   Pause active audio playback or reject `PUT` with `SERVICE_UNAVAILABLE (0xD3)` if the SD card is mounted over USB, so FAT writes never race with host USB Mass Storage.

## Iteration workflow

Add patches under `patches/bt-obex/` and define a `rockbox-yp3-bt-obex` package with `mkRockboxYp3Variant`:

- Validate SDP/RFCOMM/OBEX packet parsing in the native SDL simulator (`nix run .#rockbox-yp3-sim`).
- Build the firmware image (`nix build .#rockbox-yp3-bt-obex`) and test transfers from Linux (`obexctl`) or Android.
