import CoreVideo
import Foundation
import Testing
@testable import VTVPro

private let yuvs = kCVPixelFormatType_422YpCbCr8_yuvs
private let nv12 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
private let uhd = Resolution(width: 3840, height: 2160)
private let hd = Resolution(width: 1920, height: 1080)

@Suite struct ModeTests {
    let modes = [(hd, 60.0), (hd, 30), (uhd, 18)].flatMap { size, fps in
        [nv12, yuvs].map { VideoMode(resolution: size, pixelFormat: $0, fps: fps) }
    }

    @Test func bestIsLargestWithMostColor() {
        #expect(modes.best == VideoMode(resolution: uhd, pixelFormat: yuvs, fps: 18))
    }

    @Test func closestKeepsResolution() {
        #expect(modes.closest(uhd, fps: 60, pixelFormat: nv12) == VideoMode(resolution: uhd, pixelFormat: nv12, fps: 18))
        #expect(modes.closest(hd, fps: 29.97, pixelFormat: yuvs)?.fps == 30)
    }

    @Test func listsAreSortedLargestFirst() {
        #expect(modes.resolutions == [uhd, hd])
        #expect(modes.rates(at: hd) == [60, 30])
    }

    @Test func rates() {
        #expect(VideoMode.rates(from: 60.00024, to: 60.00024) == [60])
        #expect(VideoMode.rates(from: 15, to: 30) == [30, 25, 24, 15])
        #expect(VideoMode.rates(from: 29.97, to: 29.97) == [29.97])
    }
}

@Suite struct DeviceTests {
    @Test func readsUSBAddress() throws {
        let usb = try #require(USBAddress(uniqueID: "0x1200000345f2131"))
        #expect(usb.location == 0x0120_0000 && usb.vendor == 0x345F && usb.product == 0x2131)
        #expect(usb.matchesAudio(modelID: "USB3 Digital Audio:345F:2131"))
        #expect(!usb.matchesAudio(modelID: "Bumblebee II USB Microphone:3066:2244"))
        #expect(USBAddress(uniqueID: "47B4B64B-7067-4B9C-AD2B-AE273A71F4B5") == nil)
    }

    @Test func silenceIsAFiniteLevel() {
        #expect(CaptureStatus.level(-.infinity) == -100)
        #expect(CaptureStatus.level(.nan) == -100)
        #expect(CaptureStatus.level(-12) == -12)
    }

    @Test func signedControls() {
        #expect(ImageControlKind.hue.decode(ImageControlKind.hue.encode(-10)) == -10)
        #expect(ImageControlKind.contrast.encode(-5) == 0)
    }
}

@Suite struct SettingsTests {
    @Test func proResAlwaysUsesQuickTime() {
        var settings = RecordingSettings()
        settings.container = .mp4
        settings.losslessAudio = true
        #expect(settings.effectiveContainer == .mp4 && !settings.effectiveLosslessAudio)
        settings.codec = .proRes422
        #expect(settings.effectiveContainer == .mov && settings.effectiveLosslessAudio)
    }

    @Test func bitRates() {
        var settings = RecordingSettings()
        #expect((25_000_000...35_000_000).contains(settings.bitRate(uhd, fps: 18)))
        settings.quality = .custom
        settings.customMegabits = 80
        #expect(settings.bitRate(uhd, fps: 18) == 80_000_000)
    }

    @Test func fileNames() {
        let name = RecordingSettings.fileName(date: .now, extension: "mov")
        #expect(name.hasPrefix("VTVPro 20") && name.hasSuffix(".mov") && !name.contains(":"))
    }
}
