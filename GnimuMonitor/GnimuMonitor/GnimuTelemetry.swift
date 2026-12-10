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

extension GnimuFrameV1.Frame {
    /// This frame in the protocol-neutral form the panels read.
    ///
    /// The frame has no validity flags: a value the device doesn't have is 0.
    /// So the device's schema decides what's there: a block is present when
    /// `fill` has a mask for it, and a field whose fill bit is clear is `nil`.
    /// Within the GNSS block the fix type and the zero timestamps say which of
    /// the rest are real, as the spec lays out. A field the device provides but
    /// is missing right now reads 0, as the spec has it. Values are already in
    /// the model's units; the protocol's speeds are km/h.
    nonisolated func telemetryUpdate(fill: GnimuFill) -> TelemetryUpdate {
        func v(_ field: GnimuFrameV1.Field) -> Double? { value(field, fill: fill) }
        func i(_ field: GnimuFrameV1.Field) -> Int? { v(field).map { Int($0.rounded()) } }
        func flag(_ field: GnimuFrameV1.Field) -> Bool? { v(field).map { $0 != 0 } }

        var update = TelemetryUpdate(
            header: DeviceHeader(deviceTimeMs: deviceTimeMs, sequence: sequence, stateRaw: stateRaw))

        if fill[.gnss] != nil {
            let fix = gnssHasFix
            func positional(_ field: GnimuFrameV1.Field) -> Double? { fix ? v(field) : nil }
            let utc = v(.utcTimestamp).flatMap { $0 != 0 ? UTCInstant(unixMilliseconds: $0) : nil }
            update.gnss = GnssBlock(
                hasFix: fix,
                fixType: i(.fixType).map { UInt8(max(0, min($0, 255))) },
                satellites: i(.satellites),
                latitude: positional(.latitude),
                longitude: positional(.longitude),
                altitudeMSL: positional(.altitudeMsl),
                speedKmh: positional(.groundSpeed),
                speedAccuracyKmh: positional(.speedAccuracy),
                headingDeg: positional(.heading),
                headingAccuracyDeg: nil,      // the protocol has no heading accuracy
                horizontalAccuracy: v(.horizontalAccuracy),
                verticalAccuracy: v(.verticalAccuracy),
                pdop: v(.pdop),
                date: utc?.date,
                time: utc?.time,
                timeAccuracyNs: utc != nil ? v(.timeAccuracy).map { UInt32($0) } : nil,
                timeOfWeekMs: v(.gnssTimeOfWeek) != nil ? gnssTimeOfWeekMs : nil)
        }

        if fill[.imu] != nil {
            update.imu = ImuBlock(
                longitudinalG: v(.accelX), lateralG: v(.accelY), verticalG: v(.accelZ),
                rollRate: v(.rollRate), pitchRate: v(.pitchRate), yawRate: v(.yawRate))
        }

        if fill[.vehicle] != nil {
            update.vehicle = VehicleBlock(
                engineSpeedRpm: v(.engineSpeed),
                throttlePercent: v(.throttlePosition),
                acceleratorPedalPercent: v(.acceleratorPedal),
                speedKmh: v(.vehicleSpeed),
                coolantTempC: v(.coolantTemp),
                intakeAirTempC: v(.intakeAirTemp),
                ambientTempC: v(.ambientTemp),
                oilTempC: v(.oilTemp),
                transmissionTempC: v(.transmissionTemp),
                chargeAirCoolerTempC: v(.chargeAirCoolerTemp),
                oilPressureKpa: v(.oilPressure),
                boostKpa: v(.boost),
                fuelLevelPercent: v(.fuelLevel),
                brakePressureKpa: v(.brakePressure),
                brakePressed: flag(.brakeSwitch),
                clutchPressed: flag(.clutchSwitch),
                steeringAngleDeg: v(.steeringAngle),
                yawRateDegPerSec: v(.carYawRate),
                lateralG: v(.carLateralAccel),
                longitudinalG: v(.carLongitudinalAccel),
                wheelSpeedFrontLeftKmh: v(.wheelSpeedFl),
                wheelSpeedFrontRightKmh: v(.wheelSpeedFr),
                wheelSpeedRearLeftKmh: v(.wheelSpeedRl),
                wheelSpeedRearRightKmh: v(.wheelSpeedRr),
                gear: i(.gear))
        }

        if fill[.power] != nil {
            update.power = PowerBlock(
                batteryPercent: i(.batteryCharge),
                isCharging: flag(.charging),
                supplyVolts: v(.supplyVoltage))
        }
        return update
    }

    /// The field in the spec's units, or nil if `fill` says the device
    /// doesn't provide it.
    nonisolated func value(_ field: GnimuFrameV1.Field, fill: GnimuFill) -> Double? {
        let info = GnimuFrameV1.fields[field.rawValue]
        guard let mask = fill[info.block], mask & (1 << UInt32(info.bit)) != 0 else { return nil }
        return value(field)
    }

    /// Whether the position fields carry the receiver's values: they're sent
    /// only with a 2D, 3D or GNSS + dead-reckoning fix, and are 0 otherwise.
    nonisolated var gnssHasFix: Bool {
        (2...4).contains(value(.fixType))
    }

    /// The receiver's GNSS time of week (iTOW), in ms, or nil when the device
    /// sent 0 because the receiver's time isn't valid. A real 0 (the first
    /// millisecond of the GPS week) is told apart by a UTC timestamp beside it.
    nonisolated var gnssTimeOfWeekMs: UInt32? {
        let tow = value(.gnssTimeOfWeek)
        guard tow > 0 || value(.utcTimestamp) != 0 else { return nil }
        return UInt32(max(0, tow))
    }
}

/// A UTC instant split into the calendar date and time of day the panels show.
nonisolated struct UTCInstant {
    let date: UTCDate
    let time: UTCTime

    /// From milliseconds since 1970-01-01 00:00 UTC (the protocol's UTC
    /// timestamp, which counts no leap seconds). Nil if it isn't a usable time.
    init?(unixMilliseconds ms: Double) {
        guard ms.isFinite, ms >= 0, ms < 253_402_300_800_000 else { return nil }   // year 1970...9999
        let seconds = Int((ms / 1000).rounded(.down))
        let days = seconds / 86_400
        let secondOfDay = seconds % 86_400

        // Civil date from a day count (Howard Hinnant's algorithm).
        let z = days + 719_468
        let era = z / 146_097
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)

        date = UTCDate(year: year, month: month, day: day)
        time = UTCTime(hour: secondOfDay / 3600, minute: (secondOfDay % 3600) / 60, second: secondOfDay % 60)
    }
}
