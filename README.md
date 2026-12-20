# PID Lab

**A native macOS lab for Betaflight blackbox logs.** Decode a flight, see the noise, measure the step response, and turn the numbers into a short list of tuning changes — all on your Mac.

PID Lab is built for FPV pilots who are tired of guessing. It reads `.bbl` and `.bfl` files directly, computes the same kind of spectrum and step-response views that tuning tools have popularised, and keeps the AI layer optional and bring-your-own-key.

![PID Lab overview](docs/screenshots/overview.jpg)

## Why another tuning tool?

- **Native and fast.** Swift + Accelerate. A 17-second log analyzes in well under a second; a multi-minute log stays interactive.
- **Local first.** Logs are copied into the app's own library and decoded on-device. Nothing leaves your Mac unless you explicitly run the AI tuner, and even then only a compact JSON summary is sent.
- **Honest about confidence.** If a flight had no deliberate stick movement, the step response is marked low confidence instead of showing a made-up number.
- **Explainable.** Every issue and suggestion points at a measurement: a peak in hertz, a rise time in milliseconds, a spread in motor output.

## Features

### Blackbox decoder
- Native parser for the Betaflight / Cleanflight blackbox binary format: header properties, `I`, `P`, `S`, `G`, `H` and `E` frames, delta predictors, `TAG8_8SVB`, `TAG2_3S32`, `TAG8_4S16`, `TAG2_3SVARIABLE`, high-resolution logs and multi-session files.
- Handles corrupt frames by resynchronising instead of giving up.
- Extracts PIDs, filter settings, firmware, craft name, sample rate and flight duration from the header.

### Analysis
- **Gyro spectrum** — Welch-averaged amplitude spectrum with Hann windowing, a log-frequency axis, a noise-floor estimate and peak detection.
- **Noise knee** — the frequency where broadband noise climbs out of the control band, measured against the 30–60 Hz reference and ignoring narrow resonances. This is what the filter advice is based on.
- **Step response** — regularised Wiener deconvolution of setpoint against gyro, weighted towards segments with real stick input, with rise time, latency and overshoot.
- **Flight score and findings** — noise, resonances, prop wash, motor balance, overshoot and slow response. A resonance seen on several axes is reported once, with the axes listed.
- **Motor view** — normalised motor outputs over the flight to spot imbalance.

### AI Tuner
- Works with any OpenAI-compatible chat-completions endpoint (OpenAI, OpenRouter, a local gateway…).
- The API key is stored in the macOS Keychain.
- Without a key, a deterministic rule engine still produces suggestions from the same measurements.
- **Every suggestion names the value to change, shows current → suggested, and ships with the Betaflight CLI commands.** The CLI block ends with `save` and copies with one click.

### Learn and share
- Six in-app tutorials covering logging, spectra, filters, step response, PID terms, prop wash and resonance.
- A community page with GitHub Discussions, issue templates and an anonymised report export.

![Analyzer](docs/screenshots/analyzer.jpg)
![AI Tuner](docs/screenshots/tuner.jpg)

## Requirements

- macOS 26 or later (the UI uses the current Liquid Glass APIs).
- Xcode 26 / Swift 6 toolchain to build from source.
- No account, no subscription.

## Build

```bash
git clone https://github.com/AeroCrafter/PIDLab.git
cd PIDLab

# Run from the terminal
swift run

# Or build a signed-for-local-use .app bundle in dist/
./Scripts/build-app.sh release
open dist/PIDLab.app
```

The app stores its library in `~/Library/Application Support/PIDLab/`.

## Check the parser without a flight log

Run `swift test` to decode tiny Blackbox recordings built in memory. One fixture has three samples at 1, 2 and 3 ms. The two intervals cover 2 ms, so the measured rate must be 1,000 Hz. The tests also cover a two-sample log and repeated timestamps.

Run `swift run PIDLab --selftest` to check rise time and overshoot against a synthetic first-order system. Both checks run on macOS for each pull request.

## Headless commands

Useful for CI, scripting or checking a log without the UI:

```bash
# Print the analysis summary
.build/debug/PIDLab --analyze path/to/log.bbl

# Print the suggested values, then a Betaflight CLI block you can paste
.build/debug/PIDLab --tune path/to/log.bbl

# Same, using the built-in synthetic flight — no log file needed
.build/debug/PIDLab --tune demo

# Add a log to the app library
.build/debug/PIDLab --import path/to/log.bbl

# Validate the step-response estimator against a known system
.build/debug/PIDLab --selftest
```

## How it works

| Area | Implementation |
| --- | --- |
| Binary decoding | [`BlackboxParser.swift`](Sources/PIDLab/Blackbox/BlackboxParser.swift) follows the reference frame/predictor/encoding model, including multi-session files and error recovery. |
| Spectrum | [`SpectrumAnalyzer.swift`](Sources/PIDLab/Analysis/SpectrumAnalyzer.swift) — 50% overlapped Hann-windowed segments, averaged amplitude spectrum in dB relative to 1 °/s. |
| Step response | [`StepResponseAnalyzer.swift`](Sources/PIDLab/Analysis/StepResponseAnalyzer.swift) — Wiener deconvolution with Tikhonov-style regularisation, energy-weighted segment averaging, smoothing and limited confidence marking. |
| Findings | [`FlightAnalyzer.swift`](Sources/PIDLab/Analysis/FlightAnalyzer.swift) — peak prominence, broadband noise above the control band, overshoot/rise thresholds and motor spread, with multi-axis resonances merged. |
| AI | [`TunerService.swift`](Sources/PIDLab/AI/TunerService.swift) — strict JSON prompt, OpenAI-compatible request, tolerant parsing, local fallback and Betaflight CLI generation. |
| Local rules | `LocalTuner` places the dynamic notch around the measured resonance, the gyro lowpass just below the measured noise knee, and only touches gains when the step response is reliable. |

## Project layout

```
Sources/PIDLab/
├── App/          app entry, sidebar, theme, headless commands
├── Blackbox/     binary reader and frame parser
├── Analysis/     FFT, spectrum, step response, scoring
├── AI/           Keychain, model client, local rules
├── Models/       flight data and metadata
├── Store/        library, demo flight, app model
└── Views/        overview, analyzer, tuner, tutorials, community
```

## Accuracy and limits

- PID Lab is a measurement assistant, not an autopilot. Every suggestion is a hypothesis to verify with a test flight.
- Step response is only meaningful when the log contains sharp stick inputs. Hover logs are reported as low confidence.
- The parser is tested against Betaflight and Cleanflight logs from the public test corpus. Unusual firmware or custom debug fields may need a new field mapping.
- The AI tuner receives summary statistics only — never raw samples, video or GPS.

## Privacy

- Decoding, analysis and the library are fully local.
- The API key lives in the macOS Keychain.
- The network is only used when you press **Generate suggestions** with a configured endpoint.

## License

MIT. See [LICENSE](LICENSE).

PID Lab is not affiliated with or endorsed by Betaflight. Betaflight is a separate open-source project.
