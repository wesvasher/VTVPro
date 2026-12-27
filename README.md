# VTVPro

A native Mac app for capturing video from any capture device, webcam or camera your Mac can see.

- **Every mode your device offers.** Choose resolution, frame rate and color format, up to 4K and beyond. VTVPro takes the device's own pixels with no scaling.
- **What's really arriving.** The live size, frame rate and dropped frames are measured from the video itself.
- **Hardware image controls.** Brightness, contrast, saturation, hue and more, adjusted inside USB (UVC) devices that support them.
- **Recording.** HEVC, H.264 or ProRes 422 (Standard, LT, Proxy), in `.mov` or `.mp4`, with adjustable bit rate and AAC or uncompressed audio.
- **Records at the source's frame rate.** Works out what your camera or player really sends and leaves out the frames the device repeats, so 24p comes out as true 24p.
- **Sound.** The matching audio input is picked for you. Level meters and live listening are built in.
- **Snapshots.** Save the current frame as a full-size PNG.
- **Careful with your footage.** Recording stops and saves if the disk is nearly full, the device is unplugged, or you quit.

## Download

Get the latest `.dmg` from [Releases](https://github.com/wesvasher/VTVPro/releases/latest), open it and drag VTVPro to Applications. It needs macOS 15 or later and runs on Apple silicon and Intel Macs.

VTVPro isn't notarized by Apple yet, so macOS blocks it the first time. Open it once, then go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**.

## Build

Requires macOS 15 or later, Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
git clone https://github.com/wesvasher/VTVPro.git
cd VTVPro
scripts/build.sh
```

The first launch asks for camera and microphone access; macOS treats capture devices as cameras. To keep that permission across rebuilds, set up signing as described in `Config/Signing.xcconfig`.

Recordings and snapshots go to your Desktop unless you choose another folder under **Save to**. macOS asks for permission the first time.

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

### Recording at the source's own frame rate

**Frame rate** starts on **Source**. VTVPro captures at the fastest rate the chosen size allows, works out what the source really runs at from which frames are new, and records at that rate without the repeats. It knows 23.976, 24, 25, 29.97, 30, 50, 59.94 and 60 fps; anything else is recorded frame for frame.

- 23.976 and 24 fps differ by one frame in 1,000, so telling them apart can take up to a minute of video. Until then VTVPro uses 23.976, which is what most cameras mean by 24p.
- The rate is set when recording starts. If the source later speeds up, VTVPro switches to recording every frame. If a frame doesn't arrive in time, the last one is shown again so sound stays in sync; the count appears as “filled” when you stop.
- You can also choose a fixed rate, or 23.976 or 24 fps film.

## License

[MIT with the Commons Clause](LICENSE). Use VTVPro for anything you like, including paid work, and share or change it freely. The recordings you make are yours. The one thing you can't do is sell VTVPro itself, or a product or service that is mostly VTVPro.

The source is public, but because selling is restricted this isn't an "open source" license by the Open Source Initiative's definition. Version 0.1.0 came with a stricter noncommercial license; you may use it under these terms instead.
