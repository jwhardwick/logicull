# Logicull

A tiny, open-source replacement for Logi Options+ on macOS. It handles the part of Options+ most
people actually use: making the **MX Master's thumb button** (and the other buttons) do what you
want.

- **Thumb button:** a click action plus four **hold-and-swipe** gestures (up / down / left / right),
  like Options+. The cursor stays put while you hold it.
- **Back, forward, middle click, wheel-mode button:** remap any of them, or leave them alone.
- **Actions:** Mission Control, App Exposé, Show Desktop, previous/next Space, back/forward, middle
  click, any keyboard shortcut, or open an app.
- A menu-bar app of about 1 MB. No daemons, no network access, no telemetry, no account.

Default gestures match Options+: click = Mission Control, swipe up = Mission Control,
down = App Exposé, left/right = previous/next Space.

## Supported hardware

Only the MX Master 3 has been tested on real hardware. The other models are supported from the button
tables in [Solaar's device dumps](https://github.com/pwr-Solaar/Solaar/tree/master/docs/devices). If
you have one, please open an issue saying whether it works.

| Mouse | Status |
|---|---|
| MX Master 3 | Tested over Bluetooth and a Unifying receiver |
| MX Master 2S, 3 for Business, 3S | Untested. Same buttons as the MX Master 3 |
| MX Master 4 | Untested. The gesture button is the thumb button here, and the Haptic Sense Panel can be remapped too (no haptic feedback, and no swipes on the panel) |
| MX Master (2015) | Untested. The first version can't report movement while the button is held, so the cursor moves during a swipe |

Bluetooth should work for all of them. **Unifying** receivers can be paired from Logicull (see below).
**Logi Bolt** receivers are untested and can't be paired from Logicull: pair with another tool first.

### macOS versions

macOS 13 or later, Apple Silicon or Intel. It has only been used on macOS 15.

## Pairing with a Unifying receiver

1. Plug in the receiver and choose **Pair Mouse with USB Receiver…** from the menu-bar icon.
2. Pick a channel with the mouse's Easy-Switch button, then hold the button for 3 seconds until the
   light flashes quickly. This clears that channel.
3. Switch the mouse off, click **Start Pairing** (or press Return), then switch the mouse back on.

## Build and install

You need macOS 13 or later and Xcode or the Command Line Tools (Swift 5.9+).

```sh
git clone https://github.com/jwhardwick/logicull.git
cd logicull
./build.sh            # builds, signs, installs to ~/Applications/Logicull.app and launches
```

Run the tests with `swift test`.

`./release.sh` builds a signed and notarized universal zip. It needs a paid Apple Developer account; see the
comments at the top of the script.

### Permissions

On first launch macOS asks for two permissions (System Settings → Privacy & Security):

| Permission | Why |
|---|---|
| **Input Monitoring** | to receive button presses from the mouse. Quit and reopen Logicull after granting it. |
| **Accessibility** | to send keystrokes (shortcuts, switching Spaces, back/forward, middle click). Mission Control, App Exposé, Show Desktop and opening apps work without it. |

### A note on code signing

macOS ties these permissions to the app's code signature. `build.sh` signs with, in order:

1. `$SIGN_IDENTITY`, if set (e.g. `SIGN_IDENTITY="Apple Development: Jane Doe (ABCDE12345)" ./build.sh`)
2. the first **Developer ID Application** certificate in your keychain
3. the first **Apple Development** certificate in your keychain (any free Apple ID gets one through
   Xcode → Settings → Accounts)
4. an ad-hoc signature, as a last resort

With an ad-hoc signature the signature changes on every build, so macOS forgets the Accessibility
permission each time you rebuild. You'll have to remove Logicull from the list and add it again.

The same happens whenever the certificate changes, for example when you switch from your own build to a
downloaded release. System Settings still shows Logicull as on, but macOS ignores it: turn both
permissions off and on again, then reopen Logicull. Keep only one copy of the app on your Mac.

## Using it

Click the mouse icon in the menu bar:

- **Settings…** opens the button configuration. Changes apply immediately.
- **Re-apply** re-sends the configuration to the mouse, in case it ever stops responding.
- **Open at Login** starts Logicull automatically.

Quitting Logicull hands every button back to the mouse, so it behaves exactly as it did before.

## How it works

Logitech mice speak a vendor protocol called **HID++ 2.0**. Feature `0x1B04` (REPROG_CONTROLS_V4)
lets software *divert* a button: instead of performing its built-in action, the mouse sends the
press to the host as a HID++ notification. For the thumb button Logicull also asks for *raw XY*
diversion, so while the button is held the mouse reports movement to Logicull instead of moving the
cursor. That's how the swipe gestures work.

Only buttons you've changed from **Default** are diverted. Diversion isn't persisted on the mouse,
so if Logicull crashes, turning the mouse off and on restores normal behaviour.

| Button | Control ID |
|---|---|
| Thumb / gesture | `0x00C3` |
| Back | `0x0053` |
| Forward | `0x0056` |
| Middle | `0x0052` |
| Wheel mode (behind the scroll wheel) | `0x00C4` |
| Haptic Sense Panel (MX Master 4) | `0x01A0` |

To support another mouse, check its control IDs (Solaar's `solaar show` lists them) and add them to
`MouseButton` in `Sources/LogicullCore/Buttons.swift`.

## Troubleshooting

- **Nothing happens:** check that the menu shows "connected", that Input Monitoring is granted, and
  that you reopened Logicull after granting it.
- **Mission Control works but shortcuts and Spaces don't:** grant Accessibility. If it's already on, turn it
  off and on again (see the note on code signing).
- **Stopped working after the mouse slept:** choose **Re-apply** or turn the mouse off and on.
  Please open an issue if this happens.
- **Spaces don't respond:** the Space actions press ⌃← and ⌃→, so those need to be on in
  System Settings → Keyboard → Keyboard Shortcuts → Mission Control.
- **Logs:** quit Logicull, then run `open --stderr /tmp/logicull.log ~/Applications/Logicull.app`
  and read `/tmp/logicull.log`. Launching the binary directly from a terminal makes macOS check the
  terminal's permissions instead of Logicull's.

## License

MIT
