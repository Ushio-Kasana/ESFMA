# ESFMA — External Storage for Mac Applications

**Move an app's data to a USB drive. Keep using the app. The app stays on your Mac.**

[English](README.md) · [简体中文](docs/README.zh-Hans.md) · [日本語](docs/README.ja.md) · [한국어](docs/README.ko.md) · [हिन्दी](docs/README.hi.md) · [Deutsch](docs/README.de.md) · [Русский](docs/README.ru.md)

<a href="releases/latest"><img src="https://img.shields.io/badge/Download%20for%20macOS-Releases-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS"></a>

macOS 13 or later. Free. Works best with an APFS USB drive.

![ESFMA main window](docs/screenshots/app.png)

## What it does

- Shows every app on your Mac and where it keeps its data.
- Moves the data folders you choose to a USB drive.
- Has two ways to move data: **Transfer to USB** (links) and **Mount on USB** (APFS volumes).
- Marks the best button for the app with **(Recommended)**.
- **Bring back to Mac** puts the data back and cleans the USB copy.
- **Move app to USB** moves the app itself to the drive.
- **Re-sign App** removes the App Store sandbox from a Mac app.
- Shows a short guide on first launch. The **How it works** button opens it again.

## How to use

1. Plug in the USB drive and quit the app you want to move.
2. Pick the app in the list on the left.
3. Select the folders you want to move in the folder list. If you select none, ESFMA uses all local folders.
4. Press the button marked **(Recommended)**.

![How ESFMA works](docs/screenshots/how-it-works.png)

## Transfer or Mount?

| | Transfer to USB | Mount on USB |
| --- | --- | --- |
| What it does | Copies the folders to the drive and puts a link at the old place. | Makes one new APFS volume on the drive for each folder and mounts it at the same folder path. |
| Best for | Normal Mac apps. | Sandboxed apps: App Store apps and PlayCover games. |
| Drive format | Any. | APFS only. |
| If you unplug the drive | The app cannot find those folders. | Eject the drive first, or data can be damaged. |

A link points outside a sandboxed app's container, so macOS blocks writes and deletes. A mounted volume sits at the same path, so the sandbox allows it.

## Good to know

- Quit the app before you move its data.
- Keep the drive plugged in while the app uses it. Eject it before you unplug it.
- If a game opens but shows an error about reading or deleting data, use **Mount on USB**.
- Some folders need Full Disk Access. If ESFMA cannot read app data, turn on ESFMA in System Settings → Privacy & Security → Full Disk Access.
- The app is signed locally (ad-hoc, not notarized). On first open, right-click the app and choose **Open**, or allow it in System Settings → Privacy & Security.

## Download

Get the latest app from **[Releases](releases/latest)**.

1. Download `ESFMA-macOS.zip` from the latest release.
2. Unzip it.
3. Move `ESFMA.app` to Applications and open it.

Releases are built by GitHub Actions when a version tag (for example `v0.1.0`) is pushed.

## Build from source

You need macOS 13 or later and the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/Ushio-Kasana/ESFMA.git
cd ESFMA
scripts/build.sh
open dist/ESFMA.app
```

The build prints `Built .../dist/ESFMA.app` on success. A failed build never replaces the working app.

## Good to know for developers

- Written in Objective-C with AppKit. No third-party libraries.
- Settings are stored in `~/Library/Application Support/ESFMA/config.json`.
- Linked data goes to `<USB>/ESFMA/<AppName>/<original path>`. Mounted data goes on APFS volumes named `ESFMA <AppName>` (or `ESFMA <AppName> <Folder>`).
- `README.md` and the translated copies in `docs/` are simple pages for users.

## Languages

- [English](README.md)
- [简体中文 (Mandarin)](docs/README.zh-Hans.md)
- [日本語 (Japanese)](docs/README.ja.md)
- [한국어 (Korean)](docs/README.ko.md)
- [हिन्दी (Hindi)](docs/README.hi.md)
- [Deutsch (German)](docs/README.de.md)
- [Русский (Russian)](docs/README.ru.md)
