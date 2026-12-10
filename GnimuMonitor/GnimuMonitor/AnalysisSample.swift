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

import Foundation

/// One recorded frame in the form the capture analyzer reads, whichever
/// protocol it came from. A field the protocol or the device doesn't provide
/// is `nil`, and the checks that need it are skipped.
nonisolated struct AnalysisSample {
    /// The device's own clock for this frame, in ms: RaceBox's iTOW, or the
    /// Gnimu protocol's device time. Cadence is measured on it.
    var clockMs: UInt32
    /// The frame counter (Gnimu protocol only).
    var sequence: UInt8?
    /// The receiver's stamp for the GNSS epoch the frame carries: its time of
    /// week (iTOW), in ms, for both protocols.
    var gnssEpochMs: UInt32?

    /// The device has a GNSS block in this frame (a receiver, whether or not it
    /// has resolved a time or a position yet).
    var hasGnssBlock = false
    var hasFix = false
    var latitude: Double?
    var longitude: Double?
    var speedKmh: Double?
    /// Speed with receiver noise at standstill suppressed, for the track.
    var movingSpeedKmh: Double?
    var groundSpeedMs: Double?
    var speedAccuracyMs: Double?
    var numSV: Int?
    var pDOP: Double?
    var hAcc: Double?
    var vAcc: Double?
    var fixType: UInt8?

    var accelG: (x: Double, y: Double, z: Double)?
    var gyroDps: (x: Double, y: Double, z: Double)?

    var batteryPercent: Int?
    var isCharging: Bool?

    /// What is wrong with a field's range, if anything.
    var rangeProblem: String?

    /// Whether the frame's UTC time agrees with its iTOW, decided per frame.
    /// `nil` when the frame has no valid UTC time or iTOW.
    var clockFieldResult: ClockFieldResult?

    enum ClockFieldResult {
        case agrees
        case mismatch(String)
    }
}

// MARK: - RaceBox

nonisolated extension AnalysisSample {
    /// GPS-UTC offset, constant at 18 s since 2017.
    static let gpsUtcLeapSeconds = 18.0

    init(_ packet: RaceBoxPacket) {
        self.init(clockMs: packet.iTOW)
        hasGnssBlock = true
        sequence = nil
        gnssEpochMs = packet.iTOW
        hasFix = packet.hasValidFix
        latitude = packet.latitude
        longitude = packet.longitude
        speedKmh = packet.speedKmh
        movingSpeedKmh = packet.movingSpeedKmh
        groundSpeedMs = packet.groundSpeed
        speedAccuracyMs = packet.speedAccuracy
        numSV = Int(packet.numSV)
        pDOP = packet.pDOP
        hAcc = packet.hAcc
        vAcc = packet.vAcc
        fixType = packet.fixType
        accelG = (packet.accelX, packet.accelY, packet.accelZ)
        gyroDps = (packet.gyroX, packet.gyroY, packet.gyroZ)
        batteryPercent = packet.batteryPercent
        isCharging = packet.isCharging

        // The packet reports both a time-of-week and a broken-out clock; they
        // should describe the same instant.
        if packet.dateTimeFlags & 0x03 != 0 {
            let secondsOfDay = (Double(packet.iTOW) / 1000).truncatingRemainder(dividingBy: 86_400)
            let expected = (secondsOfDay - Self.gpsUtcLeapSeconds + 86_400)
                .truncatingRemainder(dividingBy: 86_400)
            let actual = Double(packet.hour) * 3600 + Double(packet.minute) * 60 + Double(packet.second)
            var diff = abs(expected - actual)
            if diff > 43_200 { diff = 86_400 - diff }   // wrap at midnight
            if diff > 2 {
                clockFieldResult = .mismatch(String(
                    format: "iTOW implies %02d:%02d:%02.0f UTC, packet says %02d:%02d:%02d",
                    Int(expected / 3600),
                    Int(expected.truncatingRemainder(dividingBy: 3600) / 60),
                    expected.truncatingRemainder(dividingBy: 60),
                    Int(packet.hour), Int(packet.minute), Int(packet.second)))
            } else {
                clockFieldResult = .agrees
            }
        }

        if packet.latitude < -90 || packet.latitude > 90 {
            rangeProblem = String(format: "latitude %.6f out of range", packet.latitude)
        } else if packet.longitude < -180 || packet.longitude > 180 {
            rangeProblem = String(format: "longitude %.6f out of range", packet.longitude)
        } else if packet.headingOfMotion < -360 || packet.headingOfMotion > 360 {
            rangeProblem = String(format: "heading %.2f° out of range", packet.headingOfMotion)
        } else if packet.pDOP < 0 || packet.pDOP > 100 {
            rangeProblem = String(format: "pDOP %.2f out of range", packet.pDOP)
        } else if packet.batteryPercent > 100 {
            rangeProblem = "battery \(packet.batteryPercent)% out of range"
        } else if packet.numSV > 64 {
            rangeProblem = "\(packet.numSV) satellites is implausible"
        }
    }
}

// MARK: - Gnimu protocol

nonisolated extension AnalysisSample {
    /// GPS time's epoch, 1980-01-06 00:00 UTC, in Unix ms.
    private static let gpsEpochUnixMs = 315_964_800_000.0
    private static let gpsWeekMs = 604_800_000.0
    /// How far a frame's UTC timestamp may stray from the instant its iTOW
    /// describes, in ms. Both come from the same solution, so they should agree
    /// to within rounding; the margin leaves room for how a device builds its
    /// UTC timestamp, while still catching a wrong leap-second count or week.
    static let utcItowToleranceMs = 50.0

    /// The device time is read as unsigned: the protocol's counter wraps after
    /// 2^31 ms, and the analyzer measures differences on it. `fill` is the
    /// capture's schema's fill masks; the frame itself doesn't say what the
    /// device provides, and sends what it lacks as 0.
    init(_ frame: GnimuFrameV1.Frame, fill: GnimuFill) {
        self.init(clockMs: UInt32(bitPattern: frame.deviceTimeMs))
        sequence = frame.sequence
        func v(_ field: GnimuFrameV1.Field) -> Double? { frame.value(field, fill: fill) }

        if fill[.gnss] != nil {
            hasGnssBlock = true
            hasFix = frame.gnssHasFix
            if hasFix {
                latitude = v(.latitude)
                longitude = v(.longitude)
                speedKmh = v(.groundSpeed)
                movingSpeedKmh = speedKmh
                groundSpeedMs = speedKmh.map { $0 / 3.6 }
                speedAccuracyMs = v(.speedAccuracy).map { $0 / 3.6 }
            }
            numSV = v(.satellites).map { Int($0.rounded()) }
            pDOP = v(.pdop)
            hAcc = v(.horizontalAccuracy)
            vAcc = v(.verticalAccuracy)
            fixType = v(.fixType).map { UInt8(max(0, min($0, 255))) }
            gnssEpochMs = GnimuFrameSession.epochMs(of: frame, fill: fill)

            // The UTC timestamp and the time of week describe the same instant.
            if let utc = v(.utcTimestamp), utc != 0, let tow = gnssEpochMs {
                let expected = (utc + Self.gpsUtcLeapSeconds * 1000 - Self.gpsEpochUnixMs)
                    .truncatingRemainder(dividingBy: Self.gpsWeekMs)
                var diff = abs(expected - Double(tow))
                if diff > Self.gpsWeekMs / 2 { diff = Self.gpsWeekMs - diff }   // wrap at week start
                clockFieldResult = diff > Self.utcItowToleranceMs
                    ? .mismatch(String(format: "iTOW %u ms, UTC timestamp implies %.0f ms", tow, expected))
                    : .agrees
            }

            if let lat = latitude, lat < -90 || lat > 90 {
                rangeProblem = String(format: "latitude %.6f out of range", lat)
            } else if let lon = longitude, lon < -180 || lon > 180 {
                rangeProblem = String(format: "longitude %.6f out of range", lon)
            } else if hasFix, let heading = v(.heading), heading < 0 || heading > 360 {
                rangeProblem = String(format: "heading %.2f° out of range", heading)
            } else if let pDOP, pDOP < 0 || pDOP > 100 {
                rangeProblem = String(format: "pDOP %.2f out of range", pDOP)
            } else if let numSV, numSV > 64 {
                rangeProblem = "\(numSV) satellites is implausible"
            }
        }

        if let x = v(.accelX), let y = v(.accelY), let z = v(.accelZ) {
            accelG = (x, y, z)
            if let rx = v(.rollRate), let ry = v(.pitchRate), let rz = v(.yawRate) {
                gyroDps = (rx, ry, rz)
            }
        }

        batteryPercent = v(.batteryCharge).map { Int($0.rounded()) }
        isCharging = v(.charging).map { $0 != 0 }
        if rangeProblem == nil, let batteryPercent, batteryPercent > 100 {
            rangeProblem = "battery \(batteryPercent)% out of range"
        }
    }
}
