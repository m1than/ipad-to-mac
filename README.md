<p align="center"><img src="Support/AppIcon.png" width="160" alt="Sidecar 120 icon"></p>

# Sidecar 120

[![CI](https://github.com/m1than/ipad-to-mac/actions/workflows/ci.yml/badge.svg)](https://github.com/m1than/ipad-to-mac/actions/workflows/ci.yml)
[![CodeQL](https://github.com/m1than/ipad-to-mac/actions/workflows/codeql.yml/badge.svg)](https://github.com/m1than/ipad-to-mac/actions/workflows/codeql.yml)

A small macOS menu bar app with two features:

- it runs an iPad connected through Sidecar at up to 120 Hz instead of 60;
- it raises the brightness of a MacBook Pro's XDR display above the normal maximum, up to about 1000 nits.

Every display mode Sidecar offers is 60 Hz. The app creates a 120 Hz HiDPI virtual display and makes the iPad mirror it, so the Sidecar stream carries up to 120 new frames per second. It needs no third-party software and no root access.

**[Download the latest version](https://github.com/m1than/ipad-to-mac/releases/latest/download/Sidecar-120.dmg)** · [All releases](https://github.com/m1than/ipad-to-mac/releases)

The app is in English, with Russian as an option.

## Sidecar results

Measured on an M5 Max running macOS 27.2, with a 13" iPad Pro (2752×2064) connected by cable:

| Mode | Sent by the Mac, fps | Shown by the iPad, fps |
|---|---|---|
| Stock Sidecar | 60 | 60 |
| Sidecar 120 at 120 Hz | 118–119 | 97–115 |
| Sidecar 120 at 90 Hz | 90 | 90 |

At 120 Hz the iPad receives nearly every frame but does not display all of them. At 90 Hz it displayed every frame in a single run, so try that if you prefer even pacing. The numbers come from the Mac's encoder log and the iPad's own frame counters while a full-screen test pattern was moving.

## Requirements

- Apple silicon Mac with macOS 14 or later (tested only on macOS 27.2)
- An iPad with a 120 Hz (ProMotion) display
- A cable is recommended; Wi-Fi has not been tested

## Install

1. Download [`Sidecar-120.dmg`](https://github.com/m1than/ipad-to-mac/releases/latest/download/Sidecar-120.dmg), open it and drag **Sidecar 120** to **Applications**.
2. Open the app. It is not notarized by Apple, so macOS blocks it the first time. Go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.
3. Choose English or Russian. You can change the language later in the panel.

Then connect the iPad through Sidecar as usual.

To update, quit the app, replace it in Applications and open it again. To remove it, turn off "Start at login", quit the app and move it to the Trash.

### Build from source

This needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/m1than/ipad-to-mac.git
cd ipad-to-mac
./install.sh
```

The script builds the app, signs it locally, copies it to `/Applications` and starts it. Run it again to update. `./uninstall.sh` removes the app and its settings.

`./build-app.sh` only builds `dist/Sidecar 120.app`, and `./make-dmg.sh` also packs it into `dist/Sidecar-120.dmg`.

## What it does

- Starts at login, and launchd restarts it after a crash.
- Picks up the iPad when it connects, and removes the virtual display when it disconnects.
- Checks the mirror every minute and after wake, and repairs it if needed.
- Remembers the display arrangement separately for each set of monitors.
- Restores your original display setup when it quits, even after `kill -9`.

## Panel

The menu bar icon is solid while the iPad is running through the app, faded while it is waiting or turned off, and a warning triangle if something went wrong.

Click the icon to open the panel, which uses Liquid Glass on macOS 26 and later.

| Control | Meaning |
|---|---|
| iPad (switch) | Turn the Sidecar feature on or off |
| Resolution | Resolution profiles, including custom sizes |
| Refresh, Hz | Refresh rate: 60, 90 or 120 Hz |
| Quality | Bitrate: standard (Apple's own), high (up to 80 Mbit/s), maximum (up to 120 Mbit/s) |
| More → Request a 120 fps stream | Experimental: ask Sidecar for a 120 fps stream |
| More → Low latency | Experimental: Sidecar's low latency mode |
| More → Change the stream over Wi-Fi too | Also apply the stream settings over Wi-Fi |
| Mac brightness | One slider from dark to about 1000 nits. It moves the macOS brightness and, past its maximum, adds the extra. It also follows the brightness keys and the light sensor |
| Start at login | Open the app when you log in |
| EN / RU | App language |
| Document button | Open the log, `~/Library/Logs/sidecar120.log` |
| Power button | Quit until the next login |

Stream settings only take effect on connection, so the iPad blinks for a moment when you change them. Sidecar accepts the two experimental settings, but on the test setup neither clearly improved frame rate or encoding time. Actual latency was not measured. The 120 fps request may help on other Macs, where a ceiling of about 100 fps has been reported without it.

Resolution profiles include the iPad's own scales plus larger ones Sidecar does not offer, up to 1920 points wide. The profile that matches the iPad's pixels exactly is the sharpest: 1376×1032 on the current 13" iPad Pro.

## Extra brightness

macOS keeps part of an XDR display's brightness for HDR content. The app places a click-through HDR layer over the built-in display that multiplies everything below it, which moves ordinary content into that range. It works without a connected iPad and is off by default.

- Up to the macOS maximum, the slider changes the ordinary system brightness. Beyond that it adds extra, up to about 1000 nits for white.
- The brightness keys keep working: with extra brightness on, they dim or brighten the whole picture and the slider follows.
- The nits shown in the panel are calculated from the system brightness, taking 600 nits as the display's normal maximum. They are not a light meter reading.
- It pauses in Low Power Mode and when the Mac is overheating.
- It needs a MacBook Pro with a Liquid Retina XDR display and the "Apple XDR Display" preset in System Settings. Tested only on an M5 Max with macOS 27.2.
- Expect more heat and a shorter battery life. HDR highlights can clip, so turn it off for colour-critical work.
- A brief flash is possible when switching desktops, and a full-screen layer may [reportedly](https://github.com/nicholaspsmith/panes-menubar/issues/28) block some Touch ID prompts. If that happens, turn the brightness off for a moment.

## Command line

```sh
swift build -c release
.build/release/sidecar120 status            # stream settings and displays
.build/release/sidecar120 profile           # list resolution profiles
.build/release/sidecar120 profile 1600x1200 # select one, or any custom size
.build/release/sidecar120 set               # list refresh rate and stream settings
.build/release/sidecar120 set quality max   # change one
.build/release/sidecar120 set brightness 800 # Mac brightness in nits: off or 100-1000
.build/release/sidecar120 set language ru   # app language: en or ru
.build/release/sidecar120 check             # 20-second test pattern and frame count
.build/release/sidecar120 --help
```

To let `check` read the iPad's own frame counters, connect by cable and run `brew install libimobiledevice`.

## Limitations

- **No HDR.** Sidecar rejects the request: the session comes back with HDR off and the stream stays SDR (tested on macOS 27.2).
- It relies on private Apple APIs (`CGVirtualDisplay`, `SidecarCore`), so any macOS update may break it. It cannot be distributed through the App Store.
- Do not use it together with a BetterDisplay virtual screen linked to the same iPad.
- Anything iPadOS draws over the Sidecar picture can reportedly drop the iPad to about 60 fps.
- While mirroring, the gesture for switching desktops reportedly may act on the main display.

## Development

Every push and pull request runs SwiftLint, ShellCheck, actionlint, the Clang static analyzer, a build with warnings treated as errors, a smoke test of the app bundle, and CodeQL. Dependabot keeps the pinned actions up to date.

To publish a release, raise the version in `Support/Info.plist`, then push a matching tag such as `v1.5`. GitHub Actions builds the disk image and attaches it to the release.

The icon source is `Support/AppIcon.svg`. After editing it, run `sips -s format png Support/AppIcon.svg --out Support/AppIcon.png`.

## Credits

The multiplying HDR layer is a technique known from [BrightIntosh](https://github.com/niklasr22/BrightIntosh) and [BetterDisplay](https://github.com/waydabber/BetterDisplay). No code was taken from either.

The virtual display trick and the `SidecarCore` stream configuration were documented in [BetterDisplay discussion #5609](https://github.com/waydabber/BetterDisplay/discussions/5609), which is also the source of the two "reportedly" notes above.

This project is not affiliated with Apple.

## License

[MIT](LICENSE)
