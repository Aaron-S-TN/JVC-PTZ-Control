# JVC-PTZ-Control

A Mac app that does the job of the JVC RM-LP5G controller for JVC PTZ cameras, over the network. It's written for the KY-PZ200N, and JVC documents the same commands for the KY-PZ400N and KY-PZ510 series. It's meant to work alongside a real RM-LP5G: every 2 seconds it asks the selected camera for its current settings, so changes made on the controller show up in the app.

## Setting up

1. Open **JVC-PTZ-Control** and click **Camera Setup…**.
2. Type each camera's IP address next to CAM1 to CAM5, then click **Save**. A new KY-PZ200N starts at 192.168.0.10. The JVC IP Setup app can show you the addresses of your cameras.
3. If macOS asks whether the app can find devices on your local network, click **Allow**. If you clicked Don't Allow, turn the app on in System Settings > Privacy & Security > Local Network.

The dot on each CAM key is green when that camera is connected, yellow while connecting, red when it can't be reached, and gray when it isn't set up.

Your Mac needs an address on the same network as the cameras. If it doesn't have one, the screen says so. The app keeps trying, and connects by itself once the cameras are reachable.

You don't need the camera's web password. The app uses the camera's control port (TCP 5678), which doesn't ask for one.

## What each control does

| On the RM-LP5G | In the app |
| --- | --- |
| CAM1 to CAM5 | The same keys |
| Joystick | Drag the joystick. The farther you drag, the faster the camera moves. It stops when you let go. |
| TELE / WIDE zoom key | Push the zoom key up or down. The farther you push, the faster it zooms. |
| PTZ / FOCUS SPEED knob | The speed slider, with the same 7 levels |
| FOCUS knob | Push the focus key toward NEAR or FAR. This also switches the camera to manual focus. |
| AUTO and OPT | The same keys. AUTO is lit while the camera focuses by itself, and OPT focuses once. |
| Preset keys 1 to 5 | Click to recall a preset. Hold for 2 seconds to save one. |
| RESET, then a preset key | The same: click RESET, then the preset you want to clear. |
| Presets 6 to 10 (RESET + CAM keys) | A second row of keys. Turn it on in Camera Setup. |
| Knobs 1, 2 and 3 with their displays | The same knobs. What they do depends on the exposure mode, as on the RM-LP5G. |
| Knobs 1 and 2 as red and blue gain | Two extra knobs that appear when white balance is Manual |
| AE MODE and WB MODE | Click the key and choose a mode, instead of stepping through them |
| MENU | Opens or closes the camera's own menu. Arrows, OK and BACK take the joystick's place while it's open. |
| Fn (short press: camera submenu) | OK, while the camera menu is open |
| Fn (hold 3 seconds: home position) | HOME |
| The screen | The screen in the middle |
| Holding MENU for the keyboard's own setup menu | Camera Setup |

### Keyboard

| Key | Does |
| --- | --- |
| Arrow keys | Joystick, or the menu arrows while the camera menu is open |
| + and - | Zoom in and out |
| , and . | Focus nearer and farther |
| 1 to 9, and 0 for 10 | Recall a preset |
| ⌘1 to ⌘5 | Select a camera |
| Return and Esc | OK and BACK in the camera menu |
| ⇧⌘H | Home position |

### Differences from the RM-LP5G

- The app only works over the network. The RM-LP5G's serial connections (RS-232, RS-422 and RS-485, with PELCO) aren't included.
- In Bright exposure mode, knob 1 sets the camera's Bright level. The RM-LP5G manual lists iris and gain there, but the camera's own manual only offers Bright in that mode.
- JVC's camera manual only mentions exposure compensation in Auto. The RM-LP5G manual also puts it on knob 3 in the other automatic modes, so the app does too. If the camera refuses it, the screen says so.
- If you use One Push white balance, a **SET WHITE BALANCE** key appears.
- The camera stops moving when you switch cameras or switch to another app.

## Building it (only needed once, or after code changes)

You need Apple's Command Line Tools. Xcode isn't needed. If `xcode-select -p` prints nothing, install the tools with `xcode-select --install`.

```
./build.sh
```

This creates `JVC-PTZ-Control.app` in this folder. It runs on both Apple Silicon and Intel Macs with macOS 13 or later. Drag the app to Applications.

If this folder is in an iCloud-synced place such as Documents, macOS may add Finder attributes to the copy you install. If `codesign --verify --deep --strict` then complains about the installed app, clear them with `xattr -cr "/Applications/JVC-PTZ-Control.app"`.

## Testing

`Tests/fake_camera.py` pretends to be a camera on your Mac and prints every command it gets. Run it, then enter 127.0.0.1 in Camera Setup.

```
python3 Tests/fake_camera.py
```

`Tests/run_tests.py` uses every control in the built app against the pretend camera, over each kind of connection, and checks what the camera received.

```
./build.sh && python3 Tests/run_tests.py
```

To see whether a real camera answers, and what it reports, without changing anything on it:

```
"JVC-PTZ-Control.app/Contents/MacOS/JVCPTZControl" --check 192.168.0.10
```

The app hasn't been tried on a real JVC camera yet. Things to check first on a real one:

- **Preset numbers.** JVC doesn't say which camera preset the RM-LP5G's key 1 uses. The app uses preset 1. If presets saved on the RM-LP5G come up under the wrong keys, change **Key 1 is camera preset** to 0 in Camera Setup.
- **The camera menu's OK key.** It sends the message that JVC's table calls "Save".

## Where the commands come from

The app speaks VISCA. The bytes are from JVC's [Standard Command support table](https://www.jvc.com/content/dam/jvc/usa/pro/professional-video/documents/manuals/pdf/Standard_Command_List.pdf), the control descriptions from the [RM-LP5G manual](https://www.jvc.com/content/dam/jvc/usa/pro/professional-video/documents/manuals/pdf/RM-LP5G-User-Manual-V1.pdf), and the ports and modes from the [KY-PZ200/KY-PZ400 manual](https://manuals.jvckenwood.com/download/files/B5A-4109-10.pdf).

| Connection | Port | Notes |
| --- | --- | --- |
| TCP | 5678 | The app's default |
| UDP | 1259 | |
| VISCA over IP | 52381 | The RM-LP5G's own default. JVC's camera manual doesn't list this port. |

## Files

- `Sources/Visca.swift`: every message the app sends, and the ranges of each setting.
- `Sources/CameraLink.swift`: the connection to one camera. `LocalNetwork.swift` checks which networks the Mac is on.
- `Sources/ControllerStore.swift`: what each control does.
- `Sources/ControllerView.swift`, `Controls.swift`, `SetupView.swift`: the window.
- `Sources/KeyboardControl.swift`: the keyboard.
- `Sources/CommandLineTools.swift`: the `--check` and `--drive` modes.
- `scripts/make_icon.py`: draws the icon.
