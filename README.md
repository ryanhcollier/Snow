# Snow Clock Wallpaper (macOS)

A lightweight native macOS live desktop wallpaper that replicates minimalist white snow falling against a pure black sky, where each landing snowflake stacks onto the snowpack so the screen fills from **empty at 12:00 AM (midnight)** to **completely full at 11:59 PM**.

## Features

- **Native macOS Desktop Layer**: Renders directly behind your desktop icons across all displays and Spaces without interfering with clicks or window switching (`LSUIElement` menu-bar-only app, no Dock icon).
- **Per-Snowflake Stacking Physics**: Individual flakes land on a 2pt-resolution heightfield with angle-of-repose relaxation so snow builds organic drifts, calibrated continuously to the 24-hour clock.
- **Midnight Reset**: Smoothly clears at 12:00 AM and begins accumulating again for the new day.
- **Menu Bar Controls** (`❄` icon):
  - View live fill percentage & time of day
  - **Preview: 24h Timelapse (30s)** to watch a full day's snowfall in 30 seconds
  - **Jump to Time…** presets (`12:00 AM`, `6:00 AM`, `12:00 PM`, `6:00 PM`, `11:45 PM`)
  - **Pause / Resume**
  - **Launch at Login** (manages `~/Library/LaunchAgents/com.snowclock.wallpaper.plist`)

## Install & Run on Your Mac

Requires macOS 11+ and Xcode Command Line Tools (`xcode-select --install` if you don't already have `swiftc`).

```bash
cd SnowClockWallpaper
chmod +x install.sh
./install.sh
```

This compiles `SnowClockWallpaper.swift`, bundles `SnowClockWallpaper.app`, installs it to `~/Applications/SnowClockWallpaper.app`, and launches it immediately.

## Uninstall

1. Click the snowflake icon in the menu bar and uncheck **Launch at Login**, then click **Quit Snow Clock**.
2. Delete `~/Applications/SnowClockWallpaper.app`.
