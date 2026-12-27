# VTVPro

Native macOS (15+) SwiftUI and AVFoundation video capture app. Public repo, PolyForm Noncommercial 1.0.0.

- The Xcode project is generated from `project.yml` by XcodeGen. Never edit or commit `VTVPro.xcodeproj`.
- `scripts/build.sh` builds Debug and launches (`--no-open`, `--release`). `scripts/test.sh` runs the tests.
- `Config/Local.xcconfig` (gitignored) holds this Mac's signing identity, which keeps camera permission across rebuilds.

## Layout
- `VTVPro/App`: `CaptureModel` (all UI state, main actor) and the app entry point.
- `VTVPro/Capture`: `CaptureEngine` (session and frames, on two queues), `Recorder` (one AVAssetWriter file), `VideoMode`, `RecordingSettings`.
- `VTVPro/Capture/FilmCadence`: true 24 fps recording. `RepeatDetector` compares sampled rows with the previous frame (the MS2131's repeats are bit-exact); `FilmCadence` puts new frames on an even 24 or 23.976 timeline that follows the real clock. `Recorder` applies it.
- `VTVPro/UVC`: hardware image controls through USB control requests. The app isn't sandboxed, partly for this.
- `VTVPro/Views`: SwiftUI.

## Gotchas
- `activeFormat` only sticks on macOS if the device stays locked through `startRunning()`.
- Fixed-rate formats accept only the exact frame duration the device reports.
- New fields in `RecordingSettings` must be optional, or people's saved settings stop loading.
- Silent audio channels report minus infinity dB; pass levels through `CaptureStatus.level`.
