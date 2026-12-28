# Camera Control Desk

A Mac app that does the job of the JVC RM-LP5G controller for JVC PTZ cameras, runs a Blackmagic ATEM switcher, and finds JVC cameras and changes their IP addresses, all over the network. It brings together two earlier apps, JVC-PTZ-Control and JVC IP Setup, and adds the switcher.

The camera controls are written for the KY-PZ200N, and JVC documents the same commands for the KY-PZ400N and KY-PZ510 series. The switcher controls are written for the ATEM SDI Pro ISO. The app is meant to work alongside a real RM-LP5G: every 2 seconds it asks the selected camera for its current settings, so changes made on the controller show up in the app.

## Setting up

If you used JVC-PTZ-Control on this Mac, Camera Control Desk copies its cameras and settings the first time it opens, so skip to step 3. The two apps keep separate settings after that, and both can stay installed.

1. Open **Camera Control Desk** and click **Camera Setup…**.
2. Type each camera's IP address next to CAM1 to CAM5, then click **Save**. A new KY-PZ200N starts at 192.168.0.10. If you don't know an address, click **Find Cameras…** (see [Camera IP addresses](#camera-ip-addresses)).
3. If macOS asks whether the app can find devices on your local network, click **Allow**. If you clicked Don't Allow, turn the app on in System Settings > Privacy & Security > Local Network.

The dot on each CAM key is green when that camera is connected, yellow while connecting, red when it can't be reached, and gray when it isn't set up.

Your Mac needs an address on the same network as the cameras. If it doesn't have one, the screen says so. The app keeps trying, and connects by itself once the cameras are reachable.

You don't need the camera's web password. The app uses the camera's control port (TCP 5678), which doesn't ask for one.

## Camera IP addresses

Choose **Camera > Camera IP Addresses…**, or click **Find Cameras…** in Camera Setup. A second window opens and lists every JVC camera on the network. It finds cameras even when they're on a different subnet from your Mac, such as a new camera still on its factory address.

1. Click a camera in the list. Its current settings appear below the list.
2. Change the **Mode** (Static or DHCP), **IP Address**, **Netmask**, **Gateway** or **DNS**, then click **Apply…**. The app shows you the new settings to confirm before it sends anything, and warns you if that camera is live on the switcher. After the camera answers, the app searches again to check that the change took.

If a CAM key uses that camera, the key follows it to its new address. The one exception is when two cameras had the same address, because the app can't tell which one the key was for.

- **Use as** puts the camera under one of the CAM keys, so you don't have to type its address in Camera Setup.
- **Blink** flashes the camera's light so you can tell which camera is which. It stops after 30 seconds, when you click **Stop Blinking**, or when you close the window.
- **Restart…** restarts the camera. A camera usually takes a minute or two to come back.
- **Open Web Page** opens the camera's own settings page in your browser. This only works when your Mac is on the camera's subnet.
- **Search**, or ⌘R, looks for cameras again. The **Search on** menu limits the search to one of your Mac's network connections, such as Ethernet.

If DNS was set to the same address as the gateway, changing the gateway changes DNS to match. You can still type a different DNS address yourself. The app won't send a change unless the camera has reported its own MAC address, because the camera expects that address back unchanged.

## Mouse control

Click **MOUSE CONTROL**, above the joystick, or press M. The camera then follows your mouse: move it slowly for a slow pan or tilt and quickly for a fast one, up to the top speed set by the speed slider. When the mouse stops, the camera stops. The pointer is hidden while this is on.

**Click the left mouse button to end it.** Esc, switching cameras, opening the camera menu and switching to another app also end it. The keyboard's zoom, focus and preset keys keep working while it's on.

## Advanced view

Click **ADVANCED VIEW**, under the speed slider, to show live video above the controls. The selected camera has the large picture, and your other cameras have small ones beside it. Click a small picture to select that camera. Click **ADVANCED VIEW** again to go back to the controls alone. In the advanced view you can resize the window to make the pictures bigger, and the app remembers the size.

The video is NDI, so this needs [NDI Tools](https://ndi.video/tools/) on the Mac, and NDI turned on in the camera. The app finds each camera's video by the IP address in Camera Setup. If it shows the wrong picture or none, choose the source yourself under **NDI Video** in Camera Setup. A picture that stops arriving for 2 seconds is hidden, so you don't mistake a frozen picture for a live one.

## ATEM switcher

To add your switcher, open **Camera Setup…** and type its IP address next to **ATEM switcher**. ATEM Setup or ATEM Software Control shows you the address. Then choose the switcher input that each camera is plugged into, and click **Save**. Without an address, the window looks the way it did before.

The switcher's keys appear to the right of the joystick. The **SWITCHER** key, under the speed slider, hides and shows them.

| Keys | What they do |
| --- | --- |
| 1, 2, 3 and 4 | Put that input straight on air, with no preview step, like the switcher's own keys in Cut Bus mode. The one on air is red. The one on its way is orange. |
| STILL and BLACK | Put the media player's picture, or black, straight on air |
| FTB | Fades everything to black, and back |
| CUT and AUTO | Whether the keys above switch at once, or with a transition. The app starts with AUTO and remembers your choice. It's separate from the CUT and AUTO choice on the switcher itself. |
| MIX, DIP, WIPE, DVE and RATE | The transition that AUTO uses, and how many video frames it takes |
| REC and STREAM | Hold for 1 second to start or stop, so that a stray click can't end a recording or a stream |

If you click another key during a transition, the switcher goes there as soon as the transition ends.

The keys show what the switcher says it's doing, so they also follow changes made on the switcher itself or in ATEM Software Control. If the connection is lost, the lights go out until it's back.

**A camera's key and picture get a red outline while that camera is live.** The screen also says LIVE next to the selected camera's name, so you can tell before you move it.

### Program and preview

If you'd rather line up the next picture first, choose **Program and preview** next to **Switcher keys** in Camera Setup, or in the View menu. The panel then has these keys instead, and the next camera gets a green outline:

| Keys | What they do |
| --- | --- |
| PROGRAM | What's on air, in red. Clicking another source puts it on air at once. |
| PREVIEW | What's next, in green |
| CUT and AUTO | Swap preview and program, at once or with a transition |
| NEXT TRANSITION: BKGD and KEY 1 | What CUT and AUTO change: the picture, key 1, or both |
| ON AIR: KEY 1 and DSK 1 | Turn key 1 on or off, and fade the downstream key in or out |

The app doesn't set up keys, audio, media, macros or where the stream goes. Use ATEM Software Control for those. Both can be connected at the same time.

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
| M | Start or end mouse control |
| Space and Return | CUT and AUTO, while the program and preview keys are showing. They're off if macOS Full Keyboard Access is on, because it uses the same keys. While the camera menu is open, Return is OK. |
| ⇧⌘H | Home position |
| ⇧⌘V | Show or hide the advanced view |
| ⇧⌘S | Show or hide the switcher's keys |
| ⇧⌘I | Open the Camera IP Addresses window |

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

This creates `Camera Control Desk.app` in this folder. It runs on both Apple Silicon and Intel Macs with macOS 13 or later. Drag the app to Applications.

If this folder is in an iCloud-synced place such as Documents, macOS may add Finder attributes to the copy you install. If `codesign --verify --deep --strict` then complains about the installed app, clear them with `xattr -cr "/Applications/Camera Control Desk.app"`.

## Testing

`Tests/fake_camera.py` pretends to be a camera on your Mac and prints every command it gets. Run it, then enter 127.0.0.1 in Camera Setup.

```
python3 Tests/fake_camera.py
```

`Tests/fake_video.py` sends three pretend NDI pictures from your Mac. Run it too, then choose them under NDI Video in Camera Setup.

`Tests/fake_atem.py` pretends to be an ATEM SDI Pro ISO and prints every change it's asked to make. Run it, then enter 127.0.0.1 as the ATEM switcher in Camera Setup.

`Tests/fake_ip_camera.py` puts three pretend cameras on your network for the Camera IP Addresses window, and prints every change they're asked to make. The second one only takes a new address after a restart, and the third refuses every change.

`Tests/run_tests.py` uses every control in the built app against the pretend camera, over each kind of connection, and checks what the camera received. It does the same with the switcher's keys and the pretend switcher, and with the addresses of the three pretend cameras. If NDI Tools is installed, it also checks that the app receives video.

```
./build.sh && python3 Tests/run_tests.py
```

To see whether a real camera answers, and what it reports, without changing anything on it:

```
"Camera Control Desk.app/Contents/MacOS/CameraControlDesk" --check 192.168.0.10
```

To see whether a real switcher answers, and what it's doing, without changing anything on it:

```
"Camera Control Desk.app/Contents/MacOS/CameraControlDesk" --switcher 192.168.0.240
```

To list the cameras on the network with their addresses, without changing anything on them:

```
"Camera Control Desk.app/Contents/MacOS/CameraControlDesk" --find-cameras
```

To list the NDI sources on the network and see whether pictures arrive from each one:

```
"Camera Control Desk.app/Contents/MacOS/CameraControlDesk" --video
```

The camera controls and the address changes were tried on real cameras in December 2026, in JVC-PTZ-Control and JVC IP Setup, and worked. That test didn't go through every control one by one, so if something seems wrong, check these first:

- **Preset numbers.** JVC doesn't say which camera preset the RM-LP5G's key 1 uses. The app uses preset 1. If presets saved on the RM-LP5G come up under the wrong keys, change **Key 1 is camera preset** to 0 in Camera Setup.
- **The camera menu's OK key.** It sends the message that JVC's table calls "Save".
- **The ATEM switcher.** It's new in this app and has only been tried with the pretend switcher.
- **Live video.** The detailed tests used pretend NDI sources. If a camera's picture is missing, the `--video` command above shows whether the Mac receives it.

## Where the commands come from

The app controls the cameras with VISCA. The bytes are from JVC's [Standard Command support table](https://www.jvc.com/content/dam/jvc/usa/pro/professional-video/documents/manuals/pdf/Standard_Command_List.pdf), the control descriptions from the [RM-LP5G manual](https://www.jvc.com/content/dam/jvc/usa/pro/professional-video/documents/manuals/pdf/RM-LP5G-User-Manual-V1.pdf), and the ports and modes from the [KY-PZ200/KY-PZ400 manual](https://manuals.jvckenwood.com/download/files/B5A-4109-10.pdf).

Blackmagic doesn't publish how its switchers talk over the network. The app's messages follow the open-source [atem-connection](https://github.com/Sofie-Automation/sofie-atem-connection) library, which is part of the Sofie TV automation system. The app contains none of its code. The switcher needs software version 8.1.1 or later.

| Connection | Port | Notes |
| --- | --- | --- |
| TCP | 5678 | The app's default |
| UDP | 1259 | |
| VISCA over IP | 52381 | The RM-LP5G's own default. JVC's camera manual doesn't list this port. |
| ATEM switcher | UDP 9910 | |
| Camera IP addresses | UDP 8005 and 8006 | Multicast, only while the Camera IP Addresses window is open |

### Changing a camera's address

JVC doesn't publish these messages. They come from reading JVC's Windows Upgrade tool (v2.9.6.3), and the app sends the same ones. Requests go to multicast group 239.255.255.251, UDP port 8005, sent from local port 8005. Replies are read on port 8005 (group 239.255.255.251) and on port 8006 (group 239.255.255.252).

```
Search  -> SEARCH * UPGRADE\r\nClient ID:<id>
Set IP  -> CONFIGNET\nDevice ID:<dev>\nClient ID:<id>\ndhcp=<0|1>\nipaddr=<ip>\nnetmask=<mask>\ngateway=<gw>\nfdns=<dns>\nmacaddr=<aa:bb:cc:dd:ee:ff>
Blink   -> CAMERA_FLICKER\nDevice ID:<dev>\nClient ID:<id>\nstatus=open   (status=close to stop)
Restart -> CAMERA_REBOOT\nDevice ID:<dev>\nClient ID:<id>
```

`<id>` is a random UUID written as 32 hex digits with no dashes. `<dev>` is the Device ID from the camera's search reply. In a search reply, the camera reports these fields: `VERSION:`, `DEVICE_MODEL:`, `Client ID:`, `Device ID:`, `Uptime=`, `DHCP=`, `IP=`, `MASK`, `GATEWAY`, `MAC` and `FDNS`. It answers a settings change with `SUCCEED` or `FAILED`.

## Files

- `Sources/Visca.swift`: every message the app sends, and the ranges of each setting.
- `Sources/CameraLink.swift`: the connection to one camera. `LocalNetwork.swift` checks which networks the Mac is on.
- `Sources/ControllerStore.swift`: what each control does.
- `Sources/ControllerView.swift`, `Controls.swift`, `SetupView.swift`: the window.
- `Sources/KeyboardControl.swift`: the keyboard.
- `Sources/MouseControl.swift`: mouse control.
- `Sources/VideoWall.swift`: the pictures in the advanced view. `VideoStore.swift` finds each camera's video, and `VideoFeed.swift` receives it.
- `Sources/SwitcherView.swift`: the switcher's keys. `SwitcherStore.swift` is what each one does.
- `Sources/SwitcherLink.swift`: the connection to the switcher. `AtemSession.swift` makes it reliable, `AtemMessages.swift` has every message the app sends, and `SwitcherState.swift` reads the answers.
- `Sources/CameraIPView.swift`: the Camera IP Addresses window. `CameraIPStore.swift` is what it does, `CameraIPLink.swift` the networking, and `CameraIPMessages.swift` the messages and answers.
- `Sources/NDILibrary.swift` and `NDITypes.h`: the parts of the NDI library that the app uses.
- `Sources/CommandLineTools.swift`: the `--check`, `--drive`, `--video`, `--switcher`, `--drive-switcher`, `--find-cameras` and `--drive-camera-ip` modes.
- `Sources/FirstApp.swift`: copies the settings of JVC-PTZ-Control.
- `scripts/make_icon.py`: draws the icon.

NDI® is a registered trademark of Vizrt NDI AB. [ndi.video](https://ndi.video/)
