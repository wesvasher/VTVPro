import Foundation

/// An adjustment made inside the capture device, before video reaches the Mac.
enum ImageControlKind: String, CaseIterable, Sendable, Identifiable {
    case brightness, contrast, saturation, hue, sharpness, gamma, gain, backlight

    var id: Self { self }

    var label: String { self == .backlight ? "Backlight" : rawValue.capitalized }

    /// UVC 1.5 table A-13.
    var selector: UInt8 {
        switch self {
        case .backlight: 0x01
        case .brightness: 0x02
        case .contrast: 0x03
        case .gain: 0x04
        case .hue: 0x06
        case .saturation: 0x07
        case .sharpness: 0x08
        case .gamma: 0x09
        }
    }

    /// Bit in the processing unit's bmControls.
    var bit: UInt32 {
        switch self {
        case .brightness: 0
        case .contrast: 1
        case .hue: 2
        case .saturation: 3
        case .sharpness: 4
        case .gamma: 5
        case .backlight: 8
        case .gain: 9
        }
    }

    var isSigned: Bool { self == .brightness || self == .hue }

    func decode(_ raw: UInt16) -> Int { isSigned ? Int(Int16(bitPattern: raw)) : Int(raw) }

    func encode(_ value: Int) -> UInt16 {
        isSigned ? UInt16(bitPattern: Int16(clamping: value)) : UInt16(clamping: value)
    }
}

struct ImageControl: Equatable, Sendable, Identifiable {
    let kind: ImageControlKind
    let range: ClosedRange<Int>
    let defaultValue: Int
    var value: Int
    var id: ImageControlKind { kind }
}

/// Where a USB camera sits, read from the IDs AVFoundation gives it.
struct USBAddress: Equatable, Sendable {
    let location: UInt32
    let vendor: UInt16
    let product: UInt16

    /// `uniqueID` is "0x" + location + vendor (4 hex digits) + product (4 hex digits).
    init?(uniqueID: String) {
        guard uniqueID.hasPrefix("0x") else { return nil }
        let hex = uniqueID.dropFirst(2)
        guard hex.count > 8, let all = UInt64(hex, radix: 16) else { return nil }
        location = UInt32(truncatingIfNeeded: all >> 32)
        vendor = UInt16(truncatingIfNeeded: all >> 16)
        product = UInt16(truncatingIfNeeded: all)
    }

    /// USB audio devices carry "VID:PID" in hex at the end of their model ID.
    func matchesAudio(modelID: String) -> Bool {
        let parts = modelID.split(separator: ":").suffix(2)
        guard parts.count == 2, let v = UInt16(parts.first!, radix: 16), let p = UInt16(parts.last!, radix: 16) else { return false }
        return v == vendor && p == product
    }
}

/// Talks to the device off the main thread; USB requests can take a while.
actor ImageControlService {
    // Only touched by this actor.
    private nonisolated(unsafe) var handle: OpaquePointer?

    deinit { uvc_close(handle) }

    func connect(uniqueID: String?) -> [ImageControl] {
        uvc_close(handle)
        handle = nil
        guard let uniqueID, let usb = USBAddress(uniqueID: uniqueID) else { return [] }
        handle = uvc_open(usb.location, usb.vendor, usb.product)
        guard let handle else { return [] }
        let available = uvc_controls(handle)
        return ImageControlKind.allCases.filter { available & (1 << $0.bit) != 0 }.compactMap { kind in
            guard let low = read(kind, UInt8(UVC_GET_MIN)), let high = read(kind, UInt8(UVC_GET_MAX)), low < high,
                  let current = read(kind, UInt8(UVC_GET_CUR)) else { return nil }
            return ImageControl(kind: kind, range: low...high, defaultValue: read(kind, UInt8(UVC_GET_DEF)) ?? current, value: current)
        }
    }

    func set(_ kind: ImageControlKind, to value: Int) -> Bool {
        guard let handle else { return false }
        return uvc_set(handle, kind.selector, kind.encode(value))
    }

    private func read(_ kind: ImageControlKind, _ request: UInt8) -> Int? {
        guard let handle else { return nil }
        var raw: UInt16 = 0
        return uvc_get(handle, request, kind.selector, &raw) ? kind.decode(raw) : nil
    }
}
