// Gnimu Monitor
// Copyright (C) 2026 Chris Halstead
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see <https://www.gnu.org/licenses/>.

import CoreBluetooth
import Foundation

/// A BLE telemetry protocol the Monitor can read: where its data arrives and
/// how the notification bytes become telemetry. Everything protocol-specific
/// about a live connection lives behind this, so BLEManager only moves bytes.
nonisolated enum DeviceProtocol: String, CaseIterable {
    /// The RaceBox data protocol: 88-byte UBX-framed packets over the Nordic
    /// UART service. The raw value is what captures record as their protocol.
    case raceBox = "racebox"
    /// The Gnimu protocol: one fixed 115-byte frame for every Gnimu device,
    /// on its own service. See the Gnimu-protocol repository.
    case gnimu = "gnimu"

    var serviceUUID: CBUUID {
        switch self {
        case .raceBox: return CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
        case .gnimu: return CBUUID(string: GnimuFrameV1.serviceUUID)
        }
    }

    /// The characteristics the device notifies its data on. Every notification
    /// from one of them goes to the protocol's session.
    var notifyCharacteristicUUIDs: [CBUUID] {
        switch self {
        case .raceBox: return [CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")]
        case .gnimu: return [Self.gnimuFrameCharacteristicUUID]
        }
    }

    // The Gnimu service's UUIDs come from the protocol's own layout
    // (GnimuFrame/LayoutV1.swift).
    /// The Gnimu protocol frame characteristic (v1).
    static let gnimuFrameCharacteristicUUID = CBUUID(string: GnimuFrameV1.frameUUID)
    /// Readable once after connecting: what the device fills, and how it is set up.
    static let gnimuSchemaCharacteristicUUID = CBUUID(string: GnimuFrameV1.schemaUUID)
    static let gnimuDeviceInfoCharacteristicUUID = CBUUID(string: GnimuFrameV1.deviceInfoUUID)
    /// Optional: text commands that report, with replies notified back.
    static let gnimuConsoleCharacteristicUUID = CBUUID(string: GnimuFrameV1.consoleUUID)
    /// Commands that change the device; needs a bonded, encrypted link.
    static let gnimuControlCharacteristicUUID = CBUUID(string: GnimuFrameV1.controlUUID)

    /// The protocol's name as the device picker shows it.
    var displayName: String {
        switch self {
        case .raceBox: return "RaceBox"
        case .gnimu: return "Gnimu"
        }
    }

    /// One stream of frames a protocol sends, as a capture file names it.
    struct CaptureStream: Equatable {
        /// What the capture calls the stream: short, stable, readable in the file.
        let name: String
        let characteristic: CBUUID
        /// Size of one recorded frame.
        let frameBytes: Int
    }

    /// The streams a capture of this protocol holds. Both protocols send one
    /// stream of frames today; a protocol that splits its data across several
    /// characteristics lists one per characteristic it records.
    var captureStreams: [CaptureStream] {
        switch self {
        case .raceBox:
            return [CaptureStream(name: "frame", characteristic: notifyCharacteristicUUIDs[0],
                                  frameBytes: frameBytes)]
        case .gnimu:
            return [CaptureStream(name: "frame", characteristic: Self.gnimuFrameCharacteristicUUID,
                                  frameBytes: frameBytes)]
        }
    }

    /// The capture stream a notification on `characteristic` belongs to.
    func captureStreamName(for characteristic: CBUUID) -> String? {
        captureStreams.first { $0.characteristic == characteristic }?.name
    }

    /// Size of one frame as captures store it.
    var frameBytes: Int {
        switch self {
        case .raceBox: return RaceBoxFrameDecoder.frameBytes
        case .gnimu: return GnimuFrameV1.frameBytes
        }
    }

    func makeSession() -> any ProtocolSession {
        switch self {
        case .raceBox: return RaceBoxFrameDecoder()
        case .gnimu: return GnimuFrameSession()
        }
    }

    // MARK: Identification

    /// Which protocol a scanned device appears to speak, and how sure that is.
    struct Identification: Equatable {
        let deviceProtocol: DeviceProtocol
        /// True when an advertised service says so. False when it's a guess from
        /// the name, which can be overridden: that is only ever a first label,
        /// replaced when a later advertisement carries a service, and settled
        /// for good by the services the device exposes once connected.
        let isConfirmed: Bool
    }

    /// Advertised-name prefixes that suggest a protocol, most specific first.
    /// `Gnimu-RB` is a Gnimu in RaceBox mode, `Gnimu-CAN` is Gnimu-CAN, and a
    /// bare `Gnimu` followed by its ID is a Gnimu in its own protocol.
    private static let namePrefixes: [(prefix: String, deviceProtocol: DeviceProtocol)] = [
        ("RaceBox", .raceBox),
        ("Gnimu-RB", .raceBox),
        ("Gnimu-CAN", .gnimu),
        ("Gnimu", .gnimu),
    ]

    /// Identifies a scanned device, or returns nil if it isn't one the Monitor
    /// reads. The advertised service is the reliable signal, so it is tried
    /// first, for every protocol, before the name is looked at.
    static func identify(name: String?, advertisedServices: [CBUUID]) -> Identification? {
        if let proto = resolve(discoveredServices: advertisedServices) {
            return Identification(deviceProtocol: proto, isConfirmed: true)
        }
        guard let name else { return nil }
        for (prefix, proto) in namePrefixes where name.hasPrefix(prefix) {
            return Identification(deviceProtocol: proto, isConfirmed: false)
        }
        return nil
    }

    /// The protocol of a connected device, from the services it exposes. This is
    /// final, over anything the scan or the name suggested.
    ///
    /// A device in RaceBox mode also carries the Gnimu service (without Frame
    /// and Schema) for Device info, Console and Control, so the Gnimu service
    /// alone doesn't mean the Gnimu protocol: the Nordic UART service means
    /// RaceBox whatever else is there, and only the Gnimu service on its own
    /// means Gnimu.
    static func resolve(discoveredServices: [CBUUID]) -> DeviceProtocol? {
        if discoveredServices.contains(DeviceProtocol.raceBox.serviceUUID) { return .raceBox }
        if discoveredServices.contains(DeviceProtocol.gnimu.serviceUUID) { return .gnimu }
        return nil
    }

    /// The characteristics of the Gnimu service to discover on a device of
    /// this protocol. A Gnimu-protocol device has all of them; a RaceBox-mode
    /// device carries the service without Frame and Schema.
    var gnimuServiceCharacteristicUUIDs: [CBUUID] {
        let shared = [Self.gnimuDeviceInfoCharacteristicUUID,
                      Self.gnimuConsoleCharacteristicUUID,
                      Self.gnimuControlCharacteristicUUID]
        switch self {
        case .raceBox: return shared
        case .gnimu: return [Self.gnimuFrameCharacteristicUUID, Self.gnimuSchemaCharacteristicUUID] + shared
        }
    }

    /// Every protocol's service, so a connection can look for all of them and
    /// find the right one even if the scan guessed wrong.
    static var allServiceUUIDs: [CBUUID] { allCases.map(\.serviceUUID) }
}

extension DeviceProtocol.Identification {
    /// The label after another advertisement from the same device. A guess from
    /// the name gives way to a service the advertisement carries; a confirmed
    /// label is never revisited, since a later advertisement may omit the
    /// service an earlier one carried (or, rarely, carry another).
    func refined(byAdvertisedServices services: [CBUUID]) -> DeviceProtocol.Identification {
        guard !isConfirmed,
              let found = DeviceProtocol.identify(name: nil, advertisedServices: services) else { return self }
        return found
    }
}

/// One frame pulled out of the notification stream: the bytes as they arrived
/// (what a capture records) and what they decode to.
nonisolated struct DecodedFrame {
    let raw: Data
    let update: TelemetryUpdate
    /// A stamp for the GNSS epoch this frame carries, in ms: the receiver's
    /// time of week (iTOW), which both protocols carry. The fix-rate tracker
    /// reads it.
    let gnssEpochMs: UInt32?
}

/// Turns what a device notifies into frames. It is told which characteristic
/// each notification came from, so a protocol with several can keep state
/// across them, and it buffers across calls because notifications needn't line
/// up with frames.
nonisolated protocol ProtocolSession {
    /// Adds the bytes of one notification and returns every frame they
    /// completed, oldest first.
    mutating func receive(_ bytes: Data, from characteristic: CBUUID) -> [DecodedFrame]

    /// Drops buffered state, for a new connection.
    mutating func reset()

    /// Notifications dropped as not being valid frames, this connection. Zero
    /// for a protocol that doesn't count them.
    var rejectedNotifications: Int { get }

    /// Takes the device's Gnimu schema (or nil while it hasn't been read), for
    /// a protocol whose frames need it to be read. Others ignore it.
    mutating func use(_ schema: GnimuSchema?)
}

extension ProtocolSession {
    nonisolated var rejectedNotifications: Int { 0 }
    nonisolated mutating func use(_ schema: GnimuSchema?) {}
}

/// The Gnimu protocol's session. Each notification on the frame characteristic
/// is exactly one frame, so there is nothing to reassemble; one that isn't a
/// valid frame (the wrong length) is dropped and counted.
///
/// The frame doesn't say which fields the device fills; its schema does. Until
/// the schema has been read, frames carry only their header.
nonisolated struct GnimuFrameSession: ProtocolSession {
    /// Notifications dropped as not valid frames, this connection.
    private(set) var rejected = 0
    /// The device's fill masks, from its schema.
    private(set) var fill: GnimuFill = [:]

    mutating func receive(_ bytes: Data, from characteristic: CBUUID) -> [DecodedFrame] {
        guard characteristic == DeviceProtocol.gnimuFrameCharacteristicUUID else { return [] }
        do {
            let frame = try GnimuFrameV1.Frame(bytes)
            return [DecodedFrame(raw: bytes, update: frame.telemetryUpdate(fill: fill),
                                 gnssEpochMs: Self.epochMs(of: frame, fill: fill))]
        } catch {
            rejected += 1
            return []
        }
    }

    mutating func reset() { rejected = 0 }

    mutating func use(_ schema: GnimuSchema?) { fill = schema?.fillMasks ?? [:] }

    var rejectedNotifications: Int { rejected }

    /// The GNSS epoch this frame carries: the receiver's time of week, in ms.
    /// The receiver steps it by exactly one period per solution, as RaceBox's
    /// iTOW does, whereas the frame's device time is stamped as it is sent and
    /// wobbles. Nil when the device doesn't provide the time of week or the
    /// receiver's time isn't valid yet.
    static func epochMs(of frame: GnimuFrameV1.Frame, fill: GnimuFill) -> UInt32? {
        frame.value(.gnssTimeOfWeek, fill: fill) != nil ? frame.gnssTimeOfWeekMs : nil
    }
}

/// Reassembles RaceBox packets: finds the B5 62 sync, takes 88 bytes, and
/// keeps it only if the checksum holds. A failed candidate costs one byte, so
/// a stray sync pattern inside garbage doesn't swallow a real frame behind it.
nonisolated struct RaceBoxFrameDecoder: ProtocolSession {
    static let frameBytes = 88

    private var buffer: [UInt8] = []

    mutating func feed(_ bytes: Data) -> [DecodedFrame] {
        buffer.append(contentsOf: bytes)
        var frames: [DecodedFrame] = []
        while buffer.count >= Self.frameBytes {
            guard let syncOffset = findSync() else { buffer.removeAll(); break }
            if syncOffset > 0 { buffer.removeFirst(syncOffset) }
            guard buffer.count >= Self.frameBytes else { break }
            let candidate = Data(buffer[0..<Self.frameBytes])
            if let packet = RaceBoxPacket.parse(from: candidate) {
                frames.append(DecodedFrame(raw: candidate, update: packet.telemetryUpdate,
                                           gnssEpochMs: packet.iTOW))
                buffer.removeFirst(Self.frameBytes)
            } else {
                buffer.removeFirst(1)
            }
        }
        return frames
    }

    mutating func receive(_ bytes: Data, from characteristic: CBUUID) -> [DecodedFrame] {
        feed(bytes)
    }

    mutating func reset() {
        buffer.removeAll()
    }

    private func findSync() -> Int? {
        for i in 0..<(buffer.count - 1) where buffer[i] == 0xB5 && buffer[i + 1] == 0x62 {
            return i
        }
        return nil
    }
}
