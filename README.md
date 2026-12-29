<div align="center">

<img src="assets/icon.png" width="128" alt="Camera Control icon: a lens inside green focus corners">

# Fujifilm Mac Camera Control

**See through your Fujifilm camera, choose the focus and take photos, wirelessly from your Mac.**

[![Build](https://github.com/kelashry/fujifilm-mac-camera-control/actions/workflows/build.yml/badge.svg)](https://github.com/kelashry/fujifilm-mac-camera-control/actions/workflows/build.yml)
![macOS 14 or later](https://img.shields.io/badge/macOS-14%2B-black)
![Tested on the X100VI only](https://img.shields.io/badge/tested%20on-X100VI%20only-orange)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[Download](https://github.com/kelashry/fujifilm-mac-camera-control/releases) · [Get started](#get-started) · [Use it with Claude](#use-it-with-claude) · [What has been tested](#what-has-been-tested) · [Other cameras](#other-cameras-that-might-work)

<img src="docs/live-view.png" width="820" alt="The live view, with a green square showing where the photo is in focus. The picture comes from the built-in simulated camera.">

</div>

Fujifilm's wireless remote app runs on phones and tablets. This is a native remote for the Mac: a large live picture, the main settings around it, and a shutter that can wait until the right thing is in focus.

> [!IMPORTANT]
> **This app has only been tested on the Fujifilm X100VI** (firmware 1.31). [Some other Fujifilm cameras might work](#other-cameras-that-might-work), but none has been tried. This is an early version and an unofficial project, not made or endorsed by Fujifilm.

> [!WARNING]
> **Use at your own risk.** This app controls your camera through a connection Fujifilm doesn't document. It comes with no warranty, and the authors aren't liable for any damage, lost photos or other problems. Back up photos you care about before using it.

## Features

- **Live view** in a large window, with an optional grid and histogram.
- **Spot focus:** place a square, and the photo is taken only once the camera confirms that square is in focus.
- **Face focus:** your Mac finds and follows a face, and the photo is taken only once it's in focus. Click another face to switch.
- **Metal dials** for shutter, aperture, exposure compensation and ISO. Drag them, slide two fingers over them, or click either side.
- **Other settings:** film simulation, white balance, flash and self-timer.
- **Presets:** save your current settings under a name, then come back to them with one click.
- **Enlarged view:** the picture fills the window, with only a see-through shutter button on it.
- **Downloads:** copy photos from the camera to a folder you choose.
- **Voice:** say "take picture". It's off until you turn it on.
- **Shutter only:** a Bluetooth remote that leaves your Mac's Wi-Fi alone.
- **Claude:** let Claude check the camera, change settings and take photos when you ask.
- **Simulated camera:** try the whole app without a camera.

## Get started

You need a Mac with macOS 14 or later.

1. Download `Camera-Control.zip` from [Releases](https://github.com/kelashry/fujifilm-mac-camera-control/releases), open it, and move **Camera Control** to Applications.
2. Open it. macOS will refuse the first time, because the app isn't notarized by Apple. Go to **System Settings → Privacy & Security** and choose **Open Anyway**.
3. On the camera, open **MENU → Network/USB setting → Bluetooth/smartphone setting → Pairing registration**.
4. In the app, choose **Find camera**, then your camera. You only pair once.
5. Choose **Live view**, **Shutter only** or **Photos**.

macOS asks for Bluetooth and Location the first time. It needs Location before any app can see Wi-Fi names, and the app uses it only to find your camera's network.

## Three modes

| Mode | What it's for | Your Mac's internet |
| --- | --- | --- |
| **Live view** | See the picture, choose the focus, change settings and shoot | Pauses |
| **Shutter only** | Take photos over Bluetooth | Stays on |
| **Photos** | Copy photos from the camera to your Mac | Pauses |

Change mode at the top of the window at any time. The app closes one connection and opens the next, which takes about half a minute, and shows each step as it goes.

Live view and Photos use the camera's own Wi-Fi, which is why the internet pauses. The app switches back when you disconnect.

## Focus

| Choice | What happens when you take a photo |
| --- | --- |
| **Auto** | The camera decides, as if you pressed its own shutter button. |
| **Spot** | The camera focuses on your square. If it can't, no photo is taken and the app says so. |
| **Face** | The camera focuses on the face being followed. If the face moves, it focuses again before shooting. |

The camera must be set to autofocus. If its own face detection is on, it may prefer a face over your square.

## Presets

Set the camera the way you like, then click **+** next to Presets and give it a name. Click a preset to switch to it. A tick shows which one matches the camera now. The **⋯** menu updates, renames or deletes one.

A preset holds film simulation, white balance, flash, self-timer, ISO, shutter, aperture and exposure compensation. Anything the camera is choosing by itself is left out. If a dial on the camera decides a setting, the app tells you which one it couldn't change.

Presets are separate from the camera's own C1–C7. The app can't switch those, or change grain, colour, highlights, shadows and similar settings, because the camera doesn't offer them over this connection.

## Enlarged view

Click the arrows in the corner of the picture, or press **F**. Move the pointer to see the way back, or press **Esc**. For full screen, use the window's green button as well.

<img src="docs/enlarged.png" width="820" alt="The enlarged view: the picture fills the window, with a see-through shutter button on the right.">

## Download photos

1. Choose **Photos**. The photos you've just taken with the app are already selected.
2. Click any others you want, then choose **Download**.

Photos go to **Pictures → Camera Control**. Use **Change folder** to pick another, and the app remembers it. It never replaces a file, and it skips photos that are already in the folder.

Raw files may not appear: at least one other Fujifilm model doesn't share them over Wi-Fi. For those, use a USB cable or a card reader.

## Shortcuts

| Key | Action |
| --- | --- |
| Space | Take a photo |
| 1, 2, 3 | Auto, Spot or Face focus |
| Arrow keys | Move the focus square |
| ⌘1, ⌘2, ⌘3 | Live view, Shutter only or Photos |
| F | Enlarge the picture, or go back |
| G, H | Show or hide the grid or histogram |
| V | Turn Voice on or off |

## Use it with Claude

1. In the app, click **Claude off** at the top, then **Add to Claude**.
2. The Claude desktop app opens. Choose **Install** there.
3. Ask for something like *"Take three photos in Classic Neg., each a little brighter."* You can also name one of your presets.

For Claude Code, use **Copy Claude Code command** in the same window.

Claude needs the internet, which live view pauses. So for live view, Claude opens the camera, takes up to 10 photos, then goes back online and shows you the previews. It can use the Bluetooth shutter at any time. To keep talking while live view stays open, connect your Mac by Ethernet or to a phone over USB.

The connection is a private file on your Mac that only your user account can open. Nothing listens on the network, and you can turn it off at any time.

## What has been tested

On a real X100VI, firmware 1.31, in December 2026:

| Part | Real X100VI | Simulated camera |
| --- | :---: | :---: |
| Pairing and joining its Wi-Fi | ✅ | – |
| Live view | ✅ | ✅ |
| Reading settings, battery and shots left | ✅ | ✅ |
| Click to focus | ✅ | ✅ |
| Taking photos over Wi-Fi, with a preview | ✅ | ✅ |
| Taking a photo only once in focus | ✅ | ✅ |
| Following a moving face | Not yet | ✅ |
| Voice command | ✅ | – |
| Changing aperture, exposure compensation, ISO and flash | ✅ | ✅ |
| Changing the other settings | Not yet | ✅ |
| Presets | Not yet | ✅ |
| Listing and downloading JPEG photos | ✅ | ✅ |
| Changing mode while connected | Not yet | ✅ |
| Bluetooth shutter | Not yet | – |
| Claude | Not yet | ✅ |

## Other cameras that might work

**None of these has been tested with this app.** The list is an educated guess, not a promise.

The app needs the Bluetooth pairing method Fujifilm introduced around July 2025. All the cameras below are on [Fujifilm's list for its own phone app](https://www.fujifilm-x.com/global/support/compatibility/software/xapp/), so they have wireless control of some kind. What differs is the pairing.

| Chance | Cameras | Why |
| --- | --- | --- |
| **Might work** | X-T5, X-T50, X-H2, X-H2S, X-S20, X-M5, X-E5, GFX100S II, GFX100RF | Reported to use the newer pairing, once their firmware is up to date |
| **Unknown** | X-T6, X-T30 III, GFX100 II | Recent models, but we haven't confirmed how they pair |
| **Probably not yet** | X-T3, X-T4, X-T30, X-T30 II, X-S10, X-E4, X-Pro3, X100V, GFX 50R, GFX50S II, GFX100, GFX100S | Older models that probably use the earlier pairing, which this app doesn't support |

Even where pairing works, live view, settings or downloads may behave differently. Update your camera's firmware first. If it uses the older pairing, the app tells you so.

The pairing details come from [reports to the furble project](https://github.com/gkoh/furble/issues/208).

If you try another camera, please [open an issue](https://github.com/kelashry/fujifilm-mac-camera-control/issues) and say what worked. **Help → Show Log in Finder** has the details.

## Safety and privacy

- **It can't delete photos, format a card or change firmware.** Those commands don't exist in the app, and a second check refuses anything outside a [short list](Sources/CameraCore/Orders.swift).
- **Faces and speech are handled on your Mac.** The microphone is closed whenever Voice is off.
- **There are no accounts, analytics or servers.** Pictures leave your Mac only if you turn on Claude and it asks for one.
- **Presets stay on your Mac.** They aren't part of the app or its downloads. Claude can see them only while you have it turned on.
- **Logs stay on your Mac** and never contain the camera's Wi-Fi name or password, or the names of your presets.

## Build it yourself

You need Xcode 26 or later.

```bash
git clone https://github.com/kelashry/fujifilm-mac-camera-control.git
cd fujifilm-mac-camera-control
./scripts/build.sh
open "Camera Control.app"
```

Run the tests with `swift test`. They use the simulated camera, so you don't need a real one.

| Folder | What's in it |
| --- | --- |
| `Sources/CameraCore` | The camera connection, focus logic, face following and simulated camera |
| `Sources/CameraControl` | The Mac app |
| `Sources/CameraMCP` | The small helper Claude talks to |
| `Tests` | Automated tests |

GitHub builds and tests every change. Pushing a tag such as `v0.4.0` publishes a release.

## Thanks

Fujifilm doesn't document this connection. These open-source projects worked it out, and this app relies on what they learned:

- [libfuji](https://github.com/petabyt/libfuji) (MIT)
- [Fujilink](https://github.com/cedarcreeks/Fujilink) (MIT), for how photos are copied
- [furble](https://github.com/gkoh/furble) (MIT)
- [fuji-cam-wifi-tool](https://github.com/hkr/fuji-cam-wifi-tool)
- [libgphoto2](https://github.com/gphoto/libgphoto2), for setting names

## License

Released under the [MIT License](LICENSE): you're free to use, change and share it, as long as you keep the copyright and license notice. It's provided "as is", without warranty of any kind, so you use it at your own risk.

Fujifilm and X100VI are trademarks of FUJIFILM Corporation. Claude is a trademark of Anthropic.
