# How Glowcap talks to the keyboard

Notes for anyone working on the code. Everything here was measured on one Strix Scope II 96 and one Omni receiver, except "Other models", which was read elsewhere and is not tried yet.

## What the keyboard allows (firmware 8.00.05, 2.4 GHz receiver and USB cable)

- Your own per-key colors are drawn by the Mac, so they show only while Glowcap runs. The receiver ignores them until `73 00 00 00 01` is sent; then the standard lamp array interface takes over.
- Built-in effects, changed keys and the sleep timer live in the keyboard. "Save to keyboard" writes the active profile to its memory.
- Changed keys can't be read back, so the app keeps its own record in `~/Library/Application Support/Glowcap/library.json`.
- The wheel's mode can be read but not set; only the button beside it changes it. Every profile keeps its own, so after switching with the wheel Glowcap stays in custom and blocks the volume and track keys too.
- In custom mode the wheel also sends an ordinary mouse scroll (receiver interface page 01 usage 02) and no known command stops it. macOS refuses to seize that interface without a privacy permission, so `WheelFilter.swift` drops the matching scroll events instead, which needs Accessibility (called "System & App Protection Override" since macOS 27).
- The keyboard announces things on the media interface (page 0C), report 4 on the receiver: `72 01`/`72 04` wheel up/down, `91 00 00 n` new wheel mode (0 volume, 1 media, 2 brightness, 3 custom), `81 03 00 1/0` awake/asleep. `71` on the same channel lists the keys that are down: it is dropped unread.
- Any question resets its sleep timer, so the app only talks to it while keys are being pressed.
- After a power-off it comes back dark until the app paints again, which happens on the first key.
- The keyboard can take its lights back by itself and then ignores every color, without an error. `keepLights` in `AppModel` asks (`12 08`) when a theme is chosen, on the first key after a pause and every 2 s while motion plays, and logs "the keyboard had taken its lights back" (category `lights`). To try it: `kbctl release` while the app runs.
- Ready-made themes are in `Starters.swift` and are added to the library once; after that they are ordinary themes. "Add ready-made" appears in the Themes panel when some are missing.
- Themes from other brands: `ThemeImport.swift` reads them, `Layers.swift` plays them (`Motion.Kind.layers`; first layer on top).
  - iCUE `.cueprofile`: XML of C++ objects. Types and shared objects are named once (top bit set) and then referred to by number. The keyboard's layers are under "AggregatedLightings", before 2018 under "AdvancedLightings"; the list that names keys is the user's own. Wave: angle counted from the right against the clock, first color in front, lengths in mm.
  - Razer Synapse 3 `.ChromaEffects`: zip of XML, **bottom layer first**, keys as our own key numbers or a place in Razer's grid. Synapse 4: JSON, top layer first, keys as PC scan codes. Wave: angle clockwise from up, last color in front.
  - Not played, and named in the message after an import: key-press reactions, ripples, sound, screen colors, visor. Razer wave speeds and iCUE "speed 1 to 3" are guesses by eye.
  - To try real files: `SAMPLES=<list of paths or repo|path> SHEET=<png> swift test --filter testRealFiles` draws them all.
- Key combos (`51 18 01 00 key`, then `53`) do nothing until saved. The `01` plays the combo once; `02`, which g-helper sends, repeats it every 8 ms.

Over the USB cable (1AAE, page FF00, no report ID) every message works the same. Only the version moves: bytes 4-6 of the `12 00` answer instead of 11-13.

## Other models (not tried yet)

What differs per model is in `Models.swift`; the shapes and light numbers are in `Board.swift`. The facts come from reading g-helper and OpenRGB, checked against each other where both know a model.

- Same messages on every model listed. On the cable and on a model's own receiver: page FF00, no report ID. On the Omni receiver (1ACE): page FF02, report 2.
- **Which keyboard is behind the Omni receiver:** ask `A0 00 00` on report 1. The answer lists what is paired from byte 4, four bytes each, product number first with the low byte in front; 0 ends it. It can list mice too.
- **Shape:** byte 5 of the `12 12` answer. `isISO` has the numbers that mean a tall Enter.
- **Colors on the Omni receiver:** the lamp array, as on the Scope II 96. The keyboard describes each of its lights (place and key number), and `Lamps.swift` puts them on the layout. If they don't fit, or there is no lamp array, the message below is used.
- **Colors on the cable or a model's own receiver:** `C0 81 count 00`, then light number, red, green, blue for each, at most 14 at a time. A light's number is its column times 8 plus its row. The first message takes the lights over; only sending an effect (`51 2C`) hands them back: choosing the same or another profile leaves the painted colors on. The Scope II 96 goes on naming its own effect in `12 00` while painted, where g-helper expects `F1`. Tried on the Scope II 96 on 28 Dec 2026: over the cable the colors show (a full repaint takes 17 ms) and the answer starts `C0 82`, not `C0 81`. Over the Omni receiver, on 25 Dec, it answered and ignored them, so there the lamp array is used. `12 08` says nothing about this route. Not known yet: whether other models answer the same way, and whether a model's own receiver takes the message.
- **Effects:** newer models want wave, ripple and quicksand in parts, others in one message. The number for normal speed is 30, 8 or 1 depending on the model. The TUF K1 and K5 have zones and their own arrangement (`zoneEffect`).
- **Version:** bytes 6, 5, 4 on newer models, 5, 6, 7 on older ones. **Battery:** byte 5, on the Falchion and Falchion RX Low Profile byte 10.
- A keyboard can show several interfaces that look alike; the real one answers `12 00` and doesn't have FA in byte 4.
- The wheel's announcements and the lamp array are only opened on the Scope II 96 family. Another model may carry typing there.
- **Themes on another shape:** `Fit.swift`. A key the theme's own keyboard doesn't have copies the nearest one it does.

`kbctl lamps` reads the lights a keyboard describes and, on a Scope II 96, compares them with the measured table. `kbctl direct` paints a Scope II 96 the way the other models are painted, and `kbctl release direct` hands the lights back.

## Motion

`Motion.swift` turns the painted colors into frames; `AppModel` sends them at up to 25 a second, only the keys that changed. On the receiver it pauses after 30 s without a key so the keyboard can sleep (not when sleep is set to never, nor on the cable).

## Firmware

Glowcap can update the keyboard and the receiver (`FirmwareUpdater`), from the Firmware window. The receiver only has to be plugged in; the keyboard has to be on its cable. **Receiver: done on real hardware, 6.00.25 to 7.00.08, 26 Dec 2026. Keyboard: not yet tried on a real one**, since ours is newer than ASUS's list. Both tested against a simulated bootloader and ASUS's real files. It downloads ASUS's package when asked, never runs the program in it, and refuses a file whose layout, checksum, product number or version is not as expected. An interrupted update shows as "Update not finished" and can be finished from the same window. Optional tests: `ASUS_ZIP=<path>`, `DOWNLOAD=1`, `KEYBOARD=1` (the last only reads the receiver's version).

ASUS lists versions at `gearlink.asus.com/api/v1/firmware-update-tools/manifests?pids[]=6830&os=Windows` (26 Dec 2026: keyboard 8.00.04, receiver 7.00.08); the update itself is a Windows program in a zip. There is no Mac version.

`Firmware.swift` reads that list at most once a day (switchable) or on request and compares. The receiver answers with its own version in bytes 4 to 6 of `12 00`, which matches its USB record.

### How ASUS's updater works (read from its code, 26 Dec 2026)

Tool 1.00.02, zip SHA-256 `77d0c4360c52d2637edd59b7aaacbae4994e8894bea43f0e171cfc184076a058`, at `gearlink.asus.com/firmware-update-tools/6830/windows/<filename>`. Files are plain, not encrypted. Receiver: `m 1ACE 1ACF 48 64 FF02 FF00 4`, so boot 48K, program 64K, page 4K.

1. To the running receiver: `7B AA 41 53 55 53 AA`. It comes back as product 1ACF, page FF00.
2. `82` reads the bootloader version; `10` + "ASUSHIDFWU" unlocks; `8F` until bit 7 is set.
3. Erase each page from 0xC000 to 0x1C000: `20 addr32`, `1F 01`, 50 ms, `8F` until bit 0 clears.
4. Write each page: `20 addr32`, `21 len16`, `22 n off16 data`, `1F 51`, `8F` until bit 0 clears.
5. `8E` checks: FA good, FE bad (ASUS retries 3 times). `11 FF` restarts.

Replies repeat the question without its top bit (`8F` gives `0F`): byte 1 is the status, byte 2 the error (1 address, 2 locked, 3 length). Never send `2A`/`AA`, `7C` or `FB`. Keyboard: `m 1AAE 1AAF 112 200 FF00 FF00 4`, same messages, cable only.

The last word of the program is the sum of all its other 32-bit words (0xCAE24A10 for 7.00.08; verified). The bootloader in ASUS's file refuses writes below 0xC000 and only starts a program whose sum matches, so an interrupted update should stay in the bootloader and can be tried again (simulated only). The bootloader in a 6.00.25 receiver took the same messages. The keyboard stayed paired and typed wirelessly right after it.
