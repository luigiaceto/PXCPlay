# PXCPlay

> [!WARNING]
> **Work in progress.** PXCPlay is an early personal project. Expect bugs and missing features.

A native PlayStation Remote Play client for Apple Silicon Macs, written in Swift.
It uses [libchiaki](https://github.com/streetpea/chiaki-ng) for the Remote Play protocol and Apple
frameworks for everything else.

## Features

- Finds your consoles on the local network, wakes them from rest mode, registers with a PIN
- Hardware HEVC/H.264 decoding (VideoToolbox) and Metal rendering paced to the display
- **MetalFX upscaling** of the stream to your window or screen resolution
- **Frame generation** (optional): games running at 30 fps are shown at 60 fps with VideoToolbox interpolation
- Audio, DualSense input (touchpad, gyro), rumble, adaptive triggers and light bar
- Streaming statistics overlay (⌘I)

Not there yet: Remote Play over the internet, HDR, microphone, on-screen keyboard.

## Requirements

- A Mac with Apple Silicon running **macOS 27.2** or later
- A PS5 (or PS4) on the same network, with Remote Play enabled
  (*Settings → System → Remote Play*)
- Your PSN account ID (see below)
- A controller connected to the Mac (DualSense recommended)

## Install

1. Download `PXCPlay.dmg` from [Releases](../../releases) and drag PXCPlay to Applications.
2. PXCPlay isn't notarized by Apple, so the first launch is blocked: open
   *System Settings → Privacy & Security* and click **Open Anyway** next to PXCPlay.
3. Allow **Local Network** access when asked, otherwise no console will be found.

## First use

1. **PSN account ID.** Remote Play registration needs your account ID (not your username).
   One way to get it is chiaki-ng's script: `python3 scripts/psn-account-id.py`
   ([source](https://github.com/streetpea/chiaki-ng/blob/main/scripts/psn-account-id.py)).
   Paste it in *PXCPlay → Settings → PlayStation Network*.
2. **Register.** Turn the console on and open *Settings → System → Remote Play → Link Device*.
   In PXCPlay click **Register…** next to the console and enter the PIN.
3. **Play.** Click **Play**: a console in rest mode is woken up first.

The controller must be connected to the Mac: using a controller on the console itself ends the
Remote Play session.

## Build from source

Requires Xcode, Homebrew and Python 3.

```sh
git clone --recursive https://github.com/luigiaceto/PXCPlay.git
cd PXCPlay
brew install cmake ninja pkgconf protobuf openssl@4 curl opus json-c libevent miniupnpc
./scripts/build-chiaki.sh   # builds libchiaki
./scripts/make-app.sh       # builds build/PXCPlay.app
./scripts/make-dmg.sh       # self-contained build/PXCPlay.dmg
```

There's also a command-line tool for testing: `swift run pxcplay` lists its commands.

## Disclaimer

This is an unofficial project, not affiliated with or endorsed by Sony Interactive Entertainment.
"PlayStation", "PS5", "PS4" and "DualSense" are trademarks of Sony Interactive Entertainment Inc.

## License

[AGPL-3.0](LICENSE) with the OpenSSL linking exception, as required by libchiaki.

Release builds bundle these unmodified libraries from Homebrew, under their own licenses:
[OpenSSL](https://github.com/openssl/openssl) (Apache-2.0), [curl](https://curl.se) and its dependencies,
[Opus](https://opus-codec.org) (BSD), [json-c](https://github.com/json-c/json-c) (MIT),
[libevent](https://libevent.org) (BSD), [miniupnpc](https://github.com/miniupnp/miniupnp) (BSD).
