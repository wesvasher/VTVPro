# VTVPro

A native Mac app for capturing video from any capture device, webcam or camera your Mac can see.

- **Every mode your device offers.** Choose resolution, frame rate and color format, up to 4K and beyond. VTVPro takes the device's own pixels with no scaling.
- **What's really arriving.** The live size, frame rate and dropped frames are measured from the video itself.
- **Hardware image controls.** Brightness, contrast, saturation, hue and more, adjusted inside USB (UVC) devices that support them.
- **Recording.** HEVC, H.264 or ProRes 422 (Standard, LT, Proxy), in `.mov` or `.mp4`, with adjustable bit rate and AAC or uncompressed audio.
- **True 24 fps.** Recovers the real frames of a 24 fps camera or player from a 30 or 60 fps signal and leaves out the repeats.
- **Sound.** The matching audio input is picked for you. Level meters and live listening are built in.
- **Snapshots.** Save the current frame as a full-size PNG.
- **Careful with your footage.** Recording stops and saves if the disk is nearly full, the device is unplugged, or you quit.

## Build

Requires macOS 15 or later, Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/wesvasher/VTVPro.git
cd VTVPro
scripts/build.sh
```

The first launch asks for camera and microphone access; macOS treats capture devices as cameras. To keep that permission across rebuilds, set up signing as described in `Config/Signing.xcconfig`.

## Shortcuts

| | |
|---|---|
| ⌘R | Start or stop recording |
| ⇧⌘S | Take a snapshot |
| ⇧⌘M | Listen to the sound, or mute it |
| ⌥⌘I | Show or hide settings |

## Why is my 4K device slower than its box says?

Many inexpensive "4K" USB capture devices accept a 4K signal over HDMI but send less than that to the computer. VTVPro lists only what the device really offers over USB. For example, the MacroSilicon-based device VTVPro was first tested with (USB ID `345f:2131`) offers 3840 × 2160 at 18 fps only, 2560 × 1440 at up to 30 fps and 1920 × 1080 at up to 60 fps.

With a 24 fps camera, that device drops about one frame in four at 4K, so motion looks uneven. At 1440p30 or 1080p60 every camera frame gets through, with some repeated to fill the gaps.

### Recording true 24 fps

Pick a mode of 30 fps or more, then set **24 fps source** to 23.976 (what most cameras mean by 24p) or 24. VTVPro compares each frame with the one before, drops the repeats, and writes the rest at an even rate. If a new frame doesn't arrive in time, the last one is shown again so sound stays in sync; the count appears as “filled” when you stop. A few filled frames every couple of minutes means the other rate is probably the right one.

## License

[PolyForm Noncommercial 1.0.0](LICENSE). You may use, change and share VTVPro for any noncommercial purpose. Selling it, or using it commercially, isn't allowed without permission.

The source is public, but because commercial use is restricted this isn't an "open source" license by the Open Source Initiative's definition.
