<p align="center"><img src="docs/icon.png" width="160" alt="Monitor Pilot icon"></p>

# Monitor Pilot

A small menu bar app for macOS that controls an external monitor from the Mac: brightness,
contrast, input switching and more, over DDC/CI. Built and tested with a Dell U4025QW on Apple
Silicon, and works with most monitors that support DDC/CI.

## What it does

- **Controls**: brightness, contrast, volume, colour, and any other setting the monitor exposes.
- **Reduce White Point**: dims bright whites inside the monitor, like the iPhone setting of the same
  name. It stays on when the monitor switches to another computer.
- **Scenes**: save a set of settings and bring it back in one click.
- **KVM**: switch the monitor (and its USB hub) between two computers, from the menu bar,
  a keyboard shortcut, or a link.
- **Refresh rate**: checks whether a high refresh rate (like 120 Hz) is really active. It asks the
  monitor what it is receiving, not just what macOS thinks it is sending.
- **USB map**: shows what is plugged into what through the monitor's hub, which mic macOS is using,
  and logs real USB disconnects, so you can tell a hub problem from a wireless one.
- **Ethernet**: shows whether the monitor's Ethernet port is on this Mac, its link speed and
  address, and whether the monitor has it locked to one computer.
- **Updates**: the app checks GitHub and updates itself in place. Every download is checked against
  a signature before it is installed.
- **Connections, Arrange, Automation**: cable checks, window layouts, and rules that run on their own.

## Install

[Download Monitor Pilot](https://github.com/hsznzas/monitor-pilot/releases/latest/download/MonitorPilot.zip),
unzip it, and drag **Monitor Pilot** into Applications. It runs on Apple Silicon and Intel Macs with
macOS 14 or later.

The app is not notarised by Apple, so the first launch is blocked. Open it once, then go to
**System Settings › Privacy & Security** and click **Open Anyway**.

## Updating

Version 1.2 and later update themselves. Open **Overview › App version & updates** and click
**Check now** / **Update now**, or let it check on its own. You can also run
`/Applications/MonitorPilot.app/Contents/MacOS/MonitorPilot update install` or open
`monitorpilot://update`.

Coming from 1.1 or earlier, install 1.2 once by hand (download, unzip, replace the old app).

## Releasing (maintainer)

```bash
./release.sh 1.3 "What changed"
```

It builds, zips, signs the zip with the release key in the Keychain, tags, pushes, and publishes the
GitHub release. Installed copies pick it up from there. Without the key (`tools/release-sign.swift`)
a release can't be signed, and the app refuses unsigned updates.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`). No Xcode project is required.
The app icon is drawn by `swift tools/make-icon.swift`.

```bash
./build.sh
cp -R build/MonitorPilot.app /Applications/
```

## Command line

The app binary doubles as a command line tool:

```bash
/Applications/MonitorPilot.app/Contents/MacOS/MonitorPilot refresh
/Applications/MonitorPilot.app/Contents/MacOS/MonitorPilot usb-map
```

Run it with no arguments to see every command.

## Links

`monitorpilot://switch`, `toggle`, `home`, `window`, `update`, `whitepoint/on|off|toggle|<percent>` and
`input/<hex>` work from Raycast,
Shortcuts or a Stream Deck.

## Notes

DDC/CI on Apple Silicon uses private macOS calls. They have been stable for years, but a future
macOS update could break them.
