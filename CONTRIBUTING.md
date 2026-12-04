# Contributing to PID Lab

Thanks for taking a look. PID Lab is a small, native macOS project; the most valuable contributions are unusual blackbox logs, parser fixes and measured tuning insight.

## Development setup

- macOS 26+, Xcode 26 or the matching Swift 6 toolchain.
- `swift run` launches the app from the terminal.
- `./Scripts/build-app.sh release` produces `dist/PIDLab.app`.

There is no package dependency to fetch; everything is SwiftUI, Charts, Accelerate and Security.

## Useful commands

```bash
swift build
swift run
.build/debug/PIDLab --analyze path/to/log.bbl   # headless summary
.build/debug/PIDLab --selftest                  # step response sanity check
```

## What to test with

Betaflight 4.x logs are the primary target because they include setpoint and motor fields. Logs that are especially useful:

- Multi-session `.bbl` files (several flights in one file).
- High-resolution logging enabled.
- GPS/home frames present.
- Logs with intentional corruption or a slow SD card.
- Firmware older than Betaflight 4 (Cleanflight, INAV) — please say so in the issue.

Please do not upload a raw log publicly without removing the craft name and any GPS traces. An anonymised report from the Community tab is usually enough for an analysis discussion.

## Pull requests

- Keep the parser and the analysis engine free of UI code.
- Add a short comment only where the format or the maths is not obvious.
- If you change the analysis, include before/after numbers from a real log in the PR description.
- Run `swift build` and `--selftest` before opening the PR.
- Keep the app macOS-native: no Electron, no web views for core UI.

## Reporting a bug

Include:

1. macOS version and how you built the app.
2. Firmware version and file extension (`.bbl` / `.bfl`).
3. What you expected versus what happened.
4. If relevant, the output of `--analyze` (it contains no raw flight samples).

## Code map

| Path | Purpose |
| --- | --- |
| `Sources/PIDLab/Blackbox` | byte reader and frame parser |
| `Sources/PIDLab/Analysis` | FFT helpers, spectrum, step response, scoring |
| `Sources/PIDLab/AI` | Keychain, model client, local rule engine |
| `Sources/PIDLab/Views` | SwiftUI screens |
| `Sources/PIDLab/Store` | library persistence and demo flight |

By contributing you agree that your changes are licensed under the MIT license.
