<p align="center"><img src="docs/icon.png" width="160" alt="Monitor Pilot icon"></p>

# Monitor Pilot

A small menu bar app for macOS that controls an external monitor from the Mac: brightness,
contrast, input switching and more, over DDC/CI. Built and tested with a Dell U4025QW on Apple
Silicon, and works with most monitors that support DDC/CI.

## What it does

- **Controls**: brightness, contrast, volume, colour, and any other setting the monitor exposes.
- **Reduce White Point**: dims bright whites inside the monitor, like the iPhone setting of the same
  name. It stays on when the monitor switches to another computer.
- **Warmth** (like f.lux): the screen follows the sun. Normal colours by day, warm light after
  sunset, warmest at bedtime, set from your wake time. Sunrise and sunset come from your city or
  your Mac's location. Seven presets (Recommended, Classic, Working late, Colour fidelity, Reduce
  eyestrain, Cave painting, Darkest), colours from 500K Deep red to 10000K, fast or slow
  transitions, and sleep-in on weekends.
  - **Colour slider** (menu bar and the top of the Warmth page): drag right for yellow, orange,
    then a dark red. Your colour holds until the schedule's next change (sunset, bedtime, wake or
    sunrise), like a brightness set by hand, with a **Resume schedule** button.
  - **Darkroom**: red on black for night vision, by hand or automatically at bedtime.
  - **Darkest**: one click for Darkroom at 5% light, below the monitor's own lowest brightness.
  - **Extra dimming** and **bedtime dimming**, **Movie mode** (2.5 hours), **Soft white**, and
    **dark theme at sunset**.
  - **Turn off for a while**: for an hour, until sunrise, while chosen apps are in front, or
    while any app is full screen.
  - Shortcuts: ⌃⌥⌘↓/↑ warmer/cooler (held like the slider), ⌃⌥⇧⌘↓/↑ dimmer/brighter, ⌃⌥⌘D Darkroom, ⌃⌥⌘M Movie mode,
    ⌃⌥⌘W off for an hour.
  - It works on the Mac's colour tables, so it covers every screen (the MacBook's too) and the
    other computer on the KVM is not affected.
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

Releases publish themselves. Every change to the app that lands on `main` is built, tested,
signed and published by the **Release** workflow on GitHub, and installed copies offer it within
the hour. A `feat` change raises the minor version (1.5 → 1.6), anything else the patch (1.5 → 1.5.1).
Add `[skip release]` to a commit message to hold one back.

The workflow signs with the `MP_RELEASE_KEY` secret, the same Ed25519 key as before. It was put
there once from the Mac's Keychain with
`build/release-sign export | gh secret set MP_RELEASE_KEY --repo hsznzas/monitor-pilot`,
so the key was never shown or stored anywhere else.

`./release.sh 1.6 "What changed"` still works on the Mac as a fallback.

## Tests

```bash
./Tests/run.sh
```

The Warmth tests (schedule, sun times, colours) only need Foundation, so they also run on Linux.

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
/Applications/MonitorPilot.app/Contents/MacOS/MonitorPilot warmth
```

Run it with no arguments to see every command.

## Links

`monitorpilot://switch`, `toggle`, `home`, `window`, `update`, `whitepoint/on|off|toggle|<percent>`,
`warmth/on|off|toggle|darkroom|darkest|movie|hour|sunrise|resume|warmer|cooler|schedule|dim/<percent>|<kelvin>` and
`input/<hex>` work from Raycast,
Shortcuts or a Stream Deck.

## Notes

DDC/CI on Apple Silicon uses private macOS calls. They have been stable for years, but a future
macOS update could break them.
