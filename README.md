# Glowcap

A Mac app for the lights and keys of the **ASUS ROG Strix Scope II 96 Wireless**. It lives in the menu bar, so there is no browser tab to keep open.

Free and open source. Not made by, or connected with, ASUS.

![Glowcap's window with the Moonglade theme painted on the keys](docs/images/keys.jpg)

## What it does

- **Paint every key**, or use the keyboard's own effects: static, breathing, color cycle, wave, ripple, reactive, starry night and rain.
- **Themes that move.** Thirteen come with the app. Save your own, share them as files, and pick one from the menu bar.
- **Bring your old themes.** Import Corsair iCUE (`.cueprofile`) and Razer Synapse (`.ChromaEffects`) files.
- **Change what keys do:** another key, a combo, media keys or mouse buttons, in six profiles saved in the keyboard.
- **Give the wheel a job** in its custom mode: switch themes, profiles or effects.
- **Battery, sleep and brightness**, with a low battery alert.
- **Firmware.** Shows when ASUS has something newer for the keyboard or the receiver, and can install it. Read the warning below first.

![Some of the themes, standing still and at two moments of their motion](docs/images/themes.png)

## This is a test version

So far it has been used on one keyboard and one Mac. What is known:

| | |
|---|---|
| Keyboard | ROG Strix Scope II 96 Wireless only, US layout. Other layouts should connect, but the picture of the keys won't match. Other ROG keyboards are not supported. |
| Connection | The 2.4 GHz receiver or the USB cable. Not Bluetooth. |
| Mac | Tested on Apple silicon with macOS 27. Built for Intel and macOS 15 or later too, not yet tried there. |

> **Firmware updates.** The receiver's update has been done once on a real receiver and worked. **The keyboard's update has never been run on a real keyboard.** There is no way back to the old version, and a failed update could leave the keyboard unusable. If you don't want to be the first, use [ASUS's own Windows tool](https://www.asus.com/support/faq/1054795/). Nothing is ever installed unless you press Update and confirm.

## Install

1. Download the zip from [Releases](https://github.com/Nelnamara/Glowcap/releases) and open it.
2. Move Glowcap to your Applications folder and open it.
3. Plug in the receiver or the cable. If you use the receiver, press a key to wake the keyboard.

Quit Glowcap from the menu bar. Your own colors are drawn by the Mac, so they show only while it runs. The built-in effects and changed keys stay in the keyboard once you press **Save to keyboard**.

### What it asks for

- **Accessibility**, only if you give the wheel a job. Without it the wheel would also scroll the window you're in. Since macOS 27 the list is called System & App Protection Override. Glowcap uses it only to hold back the wheel's own scrolling, volume and track changes.
- **Notifications**, only if you turn on the battery alert.

Glowcap doesn't record what you type and sends nothing about you anywhere. Its only connection is to ASUS's public firmware list, once a day, which you can turn off in the Firmware window. Your themes stay in `~/Library/Application Support/Glowcap`.

## Something wrong?

Choose Help, then **Report a Problem**, or [open an issue](https://github.com/Nelnamara/Glowcap/issues/new/choose). If the lights or keys end up in a state you don't want, quit Glowcap; a changed key goes back with **Reset all**, then **Save to keyboard**.

## Building it

Built with Xcode 27. No outside libraries.

```bash
scripts/make-app.sh
```

- `Sources/KeyboardKit`: layout, messages and connection. `Command` lists every message the app can send in normal use; reset and calibration commands are left out on purpose. Firmware messages are separate, in `FirmwareUpdater`, and only the Update button leads there.
- `Sources/Glowcap`: the window and the menu bar item.
- `Sources/kbctl`: a small tool for checking the keyboard from Terminal (`swift run kbctl status`).
- [docs/PROTOCOL.md](docs/PROTOCOL.md): how the keyboard talks, and how ASUS's updater works.

## License

[MIT](LICENSE). ASUS, ROG, Corsair, iCUE, Razer and Synapse are trademarks of their owners and are named only to say what Glowcap works with.
