# VTVPro

Native macOS (15+) SwiftUI and AVFoundation video capture app. Public repo, MIT with the Commons Clause (any use, including paid work, but not selling the app).

- The Xcode project is generated from `project.yml` by XcodeGen. Never edit or commit `VTVPro.xcodeproj`.
- `scripts/build.sh` builds Debug and launches (`--no-open`, `--release`). `scripts/test.sh` runs the tests.
- Releases: bump `MARKETING_VERSION` in `project.yml`, commit, run `scripts/make-dmg.sh`, then `gh release create vX.Y.Z dist/VTVPro-X.Y.Z.dmg`. Builds are ad-hoc signed, not notarized (no Developer ID yet).
- `Config/Local.xcconfig` (gitignored) holds this Mac's signing identity, which keeps camera permission across rebuilds.

## Layout
- `VTVPro/App`: `CaptureModel` (all UI state, main actor) and the app entry point.
- `VTVPro/Capture`: `CaptureEngine` (session and frames, on two queues), `Recorder` (one AVAssetWriter file), `VideoMode`, `RecordingSettings`.
- `VTVPro/Capture/FrameCadence`: `RepeatDetector` compares each frame with the one before (the MS2131's repeats are bit-exact); `FrameCadence` puts new frames on an even timeline that follows the real clock. `Recorder` applies it, and goes back to every frame if a Source recording speeds up.
- `VTVPro/Capture/SourceRate`: `SourceRateDetector` works out the source's rate, and `FrameRateChoice` is the frame rate menu (Source by default).
- `VTVPro/UVC`: hardware image controls through USB control requests. The app isn't sandboxed, partly for this.
- `VTVPro/Views`: SwiftUI.

## Gotchas
- `activeFormat` only sticks on macOS if the device stays locked through `startRunning()`.
- Fixed-rate formats accept only the exact frame duration the device reports.
- New fields in `RecordingSettings` must be optional, or people's saved settings stop loading.
- Silent audio channels report minus infinity dB; pass levels through `CaptureStatus.level`.
