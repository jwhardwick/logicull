# Logicull

A tiny, open-source replacement for Logi Options+ on macOS.

I consistently experienced bugs with that the bloated Logitech app, especially when my device woke up.

But you need it to get anything out of the thumb button, which is great for desktop switching. This app solves that problem.

<img src="Resources/screenshot.png" width="520" alt="Logicull's settings window: actions for the thumb button's click and four swipes, the other buttons, and permission status">

- **Thumb button:** one action for a click and four for **hold-and-swipe** (up, down, left, right). The
  cursor stays put while you hold it.
- **Back, forward, middle and wheel-mode buttons:** remap any of them, or leave them alone.
- **Actions:** Mission Control, App Exposé, Show Desktop, previous/next Space, back/forward, middle click,
  any keyboard shortcut, or open an app.
- A 2 MB menu-bar app. No background services, network access, telemetry or account.

## Install

1. Download `Logicull-<version>.zip` from the [latest release](https://github.com/jwhardwick/logicull/releases/latest),
   unzip it and move **Logicull** to your Applications folder. It's signed and notarized by Apple.
2. Quit Logi Options+ and any other app that remaps mouse buttons.
3. Open Logicull and allow the two permissions macOS asks for, in System Settings → Privacy & Security:

   | Permission | Why |
   |---|---|
   | **Input Monitoring** | to receive button presses from the mouse |
   | **Accessibility** | to send keystrokes (shortcuts, switching Spaces, back/forward, middle click). The other actions work without it. |

4. Quit and reopen Logicull, so it picks up the permissions.

Requires macOS 13 or later, on Apple Silicon or Intel. It has only been used on macOS 15; the tests also
run on macOS 26.

## Use

Click the mouse icon in the menu bar:

- **Settings…** sets what each button does. Changes apply immediately.
- **Re-apply** sets the mouse up again, in case it ever stops responding.
- **Pair Mouse with USB Receiver…** appears when a receiver is plugged in (see below).
- **Open at Login** starts Logicull automatically.

Out of the box the thumb button does what it does in Options+: click or swipe up for Mission Control, down
for App Exposé, left and right to switch Spaces. The other buttons are left alone.

Quitting Logicull hands every button back to the mouse.

**To uninstall,** turn off Open at Login, quit Logicull and delete the app.

## Supported mice

Only the MX Master 3 has been tested on real hardware. The other models are supported from the button
tables in [Solaar's device dumps](https://github.com/pwr-Solaar/Solaar/tree/master/docs/devices). If
you have one, please open an issue saying whether it works.

| Mouse | Status |
|---|---|
| MX Master 3 | Tested over Bluetooth and a Unifying receiver |
| MX Master 2S, 3 for Business, 3S | Untested. Same buttons as the MX Master 3 |
| MX Master 4 | Untested. The gesture button is the thumb button here, and the Haptic Sense Panel can be remapped too (no haptic feedback, and no swipes on the panel) |
| MX Master (2015) | Untested. The first version can't report movement while the button is held, so the cursor moves during a swipe |

Bluetooth should work for all of them. **Unifying** receivers can be paired from Logicull. **Logi Bolt**
receivers are untested and can't be paired from Logicull: pair with another tool first.

### Pairing with a Unifying receiver

1. Plug in the receiver and choose **Pair Mouse with USB Receiver…** from the menu-bar icon.
2. Pick a channel with the mouse's Easy-Switch button, then hold the button for 3 seconds until the
   light flashes quickly. This clears that channel.
3. Switch the mouse off, click **Start Pairing** (or press Return), then switch the mouse back on.

## Troubleshooting

- **Nothing happens:** check that the menu says "connected" and that Input Monitoring is on, then quit and
  reopen Logicull.
- **Mission Control works but shortcuts and Spaces don't:** turn on Accessibility.
- **A permission is on but Logicull says it isn't:** macOS ties permissions to the app's signature, so this
  happens when you switch between your own build and a download. Keep one copy of the app, remove Logicull
  from both permission lists with the **−** button, then reopen it and allow both again.
- **Spaces don't respond:** those actions press ⌃← and ⌃→, so they need to be on in System Settings →
  Keyboard → Keyboard Shortcuts → Mission Control.
- **The thumb button's click does nothing:** "Default" has no effect on the click while a swipe is set.
  Pick an action for it.
- **Stopped working after the mouse slept:** choose **Re-apply** or turn the mouse off and on. Please open
  an issue if this happens.
- **Logs:** quit Logicull, run `open --stderr /tmp/logicull.log -a Logicull`, then read
  `/tmp/logicull.log`.

## Build from source

You need Xcode or the Command Line Tools (Swift 5.9 or later).

```sh
git clone https://github.com/jwhardwick/logicull.git
cd logicull
./build.sh
```

This builds the app, installs it (over the copy in `/Applications` if there is one, otherwise in
`~/Applications`) and opens it. Run the tests with `swift test`.

`build.sh` signs with `$SIGN_IDENTITY` if set, otherwise the first **Developer ID Application** or **Apple
Development** certificate in your keychain. Any free Apple ID can create the second kind in Xcode →
Settings → Accounts. With neither, it uses an ad-hoc signature, and you'll have to allow the permissions
again after every build.

`release.sh` makes the notarized download. It needs a paid Apple Developer account; see the comments at the
top of the script.

## How it works

Logitech mice speak a vendor protocol called **HID++ 2.0**. Feature `0x1B04` (REPROG_CONTROLS_V4)
lets software *divert* a button: instead of performing its built-in action, the mouse sends the
press to the host as a HID++ notification. For the thumb button Logicull also asks for *raw XY*
diversion, so while the button is held the mouse reports movement to Logicull instead of moving the
cursor. That's how the swipes work.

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

To add a button, find its control ID (Solaar's `solaar show` lists them) and add it to `MouseButton` in
`Sources/LogicullCore/Buttons.swift`. Then give it a default in `Mapping.defaults` and a row in
`SettingsView.swift`.

## License

MIT. Logicull isn't affiliated with or endorsed by Logitech.
