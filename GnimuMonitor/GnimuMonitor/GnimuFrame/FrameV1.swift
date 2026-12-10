// Copied from Gnimu-protocol 40873fa (spec v1) by scripts/update-gnimu-frame.sh.
// Don't edit here: change the protocol repo and copy again.
// Gnimu protocol - one telemetry frame for the Gnimu family
// Copyright 2026 Chris Halstead
// SPDX-License-Identifier: Apache-2.0

// Reference decoder for the Gnimu protocol frame, v1, in plain Swift with no
// platform dependencies. The layout itself (offsets, types, scales) is in
// LayoutV1.swift, which is generated from spec/frame-v1.json.
//
// Types are marked `nonisolated` so the files also work copied into an app that
// defaults its own code to the main actor. That needs Swift 6.1 or later.
//
// A frame is accepted if it is exactly the spec's length. The version is the
// frame characteristic's UUID, not a byte in the frame: a client that
// subscribed to the v1 frame reads v1. Reserved state values are tolerated.

extension GnimuFrameV1.WireType {
    /// Bytes the type takes on the wire.
    public nonisolated var width: Int {
        switch self {
        case .u8: return 1
        case .i16, .u16: return 2
        case .i32: return 4
        case .f64: return 8
        }
    }
}

extension GnimuFrameV1 {

    /// The device's own condition, meaning the same on every Gnimu device.
    public nonisolated enum DeviceState: UInt8, Sendable {
        case unknown = 0
        case starting = 1
        case running = 2
        case waiting = 3
        case fault = 4
    }

    public nonisolated enum DecodeError: Error, Equatable, Sendable {
        /// Not exactly `frameBytes` long. Carries the length received.
        case wrongLength(Int)
    }

    /// One received frame. Fields are read by `Field`, in the units the spec
    /// lists (degrees, km/h, g, and so on). A field the device doesn't have
    /// reads 0; the schema's fill masks say which fields it provides.
    public nonisolated struct Frame: Sendable {
        /// Milliseconds since the device booted, from its monotonic clock. Wraps
        /// after 2^31 ms.
        public let deviceTimeMs: Int32
        /// Counts up by one per frame, wrapping at 255. A gap means a lost frame.
        public let sequence: UInt8
        /// The state byte as received, including reserved values.
        public let stateRaw: UInt8

        private let bytes: [UInt8]

        /// The state, or `.unknown` for a value this decoder doesn't know.
        public var state: DeviceState { DeviceState(rawValue: stateRaw) ?? .unknown }

        public init<Bytes: Collection>(_ received: Bytes) throws where Bytes.Element == UInt8 {
            guard received.count == GnimuFrameV1.frameBytes else {
                throw DecodeError.wrongLength(received.count)
            }
            let b = Array(received)
            bytes = b
            deviceTimeMs = Int32(bitPattern: UInt32(truncatingIfNeeded:
                Frame.littleEndian(b, at: GnimuFrameV1.deviceTimeMsOffset, count: 4)))
            sequence = b[GnimuFrameV1.sequenceOffset]
            stateRaw = b[GnimuFrameV1.stateOffset]
        }

        /// The field in the spec's units.
        public func value(_ field: Field) -> Double {
            let info = GnimuFrameV1.fields[field.rawValue]
            let u = Frame.littleEndian(bytes, at: info.offset, count: info.type.width)
            let raw: Double
            switch info.type {
            case .f64: return Double(bitPattern: u)
            case .u8: raw = Double(UInt8(truncatingIfNeeded: u))
            case .u16: raw = Double(UInt16(truncatingIfNeeded: u))
            case .i16: raw = Double(Int16(bitPattern: UInt16(truncatingIfNeeded: u)))
            case .i32: raw = Double(Int32(bitPattern: UInt32(truncatingIfNeeded: u)))
            }
            return raw / Double(info.scale)
        }

        private static func littleEndian(_ b: [UInt8], at offset: Int, count: Int) -> UInt64 {
            var v: UInt64 = 0
            for i in 0..<count { v |= UInt64(b[offset + i]) << UInt64(8 * i) }
            return v
        }
    }
}
