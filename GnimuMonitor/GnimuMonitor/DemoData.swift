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

#if DEBUG
import SwiftUI

/// Sample data for exercising the connected screen without a device: Xcode
/// previews at several window sizes, and a debug launch mode. Compiled into
/// debug builds only.
///
/// Launch arguments (Edit Scheme > Run > Arguments):
///   -demoMonitor        show the connected screen with sample data
///   -demoNotice         show the picker with the "device is restarting" notice
///   GNIMU_FAKE_LOCATION=1   (environment variable; preferred)
///   -fakeLocation           keep the real, live device data but report a made-up
///                           position, so screenshots don't show where you are.
///                           Set the variable to "36.5844,-121.7534" (or pass
///                           -fakeLat and -fakeLon) to choose the spot.
///   -demoSize 744x1133  also pin the screen to that size, in points, to see
///                       how a layout looks without resizing a window
///   -replay /path/to/capture.jsonl   play a capture back as if a device were
///                       connected (-replaySpeed 4 for faster, -replayLoop to
///                       repeat); see ReplayCapture
///   -demoDevice can      with -demoMonitor, show a Gnimu-CAN with the car running
///                       (can-waiting for one waiting for the car; can-unpaired
///                       for one not paired with this phone, pairing open)
///   -startPanel vehicle  open on that panel (map, data, fixRate, streamHealth,
///                       capture, device, control or vehicle) instead of the map
enum DemoLaunch {
    static var isDemo: Bool { CommandLine.arguments.contains("-demoMonitor") }

    /// The position shown by `-fakeLocation` and by the sample packet: a public
    /// place (a racetrack), never anywhere the author has been testing.
    static let defaultLatitude = 36.5844
    static let defaultLongitude = -121.7534

    /// The made-up position to report in place of the device's, if requested.
    /// Asked for with the GNIMU_FAKE_LOCATION environment variable ("1" for the
    /// default spot, or "lat,lon"), or with the -fakeLocation launch argument.
    /// The variable is the more reliable of the two when launching on a device.
    static var fakeLocation: (latitude: Double, longitude: Double)? {
        if let raw = ProcessInfo.processInfo.environment["GNIMU_FAKE_LOCATION"],
           !raw.isEmpty, raw != "0" {
            let parts = raw.split(separator: ",").compactMap {
                Double($0.trimmingCharacters(in: .whitespaces))
            }
            return parts.count == 2 ? (parts[0], parts[1]) : (defaultLatitude, defaultLongitude)
        }

        let args = CommandLine.arguments
        guard args.contains("-fakeLocation") || args.contains("-fakeLat") || args.contains("-fakeLon") else {
            return nil
        }
        func value(after flag: String) -> Double? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return Double(args[i + 1])
        }
        return (value(after: "-fakeLat") ?? defaultLatitude,
                value(after: "-fakeLon") ?? defaultLongitude)
    }

    /// The state with its latitude and longitude swapped for the made-up
    /// position, when one is requested. Everything else stays live.
    static func relocated(_ state: TelemetryState) -> TelemetryState {
        guard let fake = fakeLocation, var gnss = state.gnss else { return state }
        gnss.latitude = fake.latitude
        gnss.longitude = fake.longitude
        var moved = state
        moved.gnss = gnss
        return moved
    }

    /// The size requested with `-demoSize WxH`, if any.
    static var size: CGSize? {
        guard let i = CommandLine.arguments.firstIndex(of: "-demoSize"),
              i + 1 < CommandLine.arguments.count else { return nil }
        let parts = CommandLine.arguments[i + 1].split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }

    /// Which sample device `-demoMonitor` shows, from `-demoDevice <name>`.
    static var demoDevice: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-demoDevice"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// The panel to open on, from `-startPanel <name>`.
    static var startPanel: MonitorPanel? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-startPanel"), i + 1 < args.count else { return nil }
        return MonitorPanel(rawValue: args[i + 1])
    }

    /// The capture to replay, from `-replay <path>`.
    static var replayURL: URL? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-replay"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
    }

    static var replaySpeed: Double {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-replaySpeed"), i + 1 < args.count,
              let speed = Double(args[i + 1]), speed > 0 else { return 1 }
        return speed
    }

    static var replayLoops: Bool { CommandLine.arguments.contains("-replayLoop") }

    static func makeBLE() -> BLEManager {
        if let url = replayURL {
            let ble = BLEManager()
            do {
                ble.startReplay(try ReplayCapture.load(url: url), speed: replaySpeed, loop: replayLoops)
            } catch {
                print("Replay: \(error.localizedDescription)")
            }
            return ble
        }
        if CommandLine.arguments.contains("-demoNotice") {
            // The picker as it looks just after a restart command.
            let ble = BLEManager()
            ble.deviceNotice = DeviceNotice(reason: .restart, deviceName: "Gnimu-RB 1120954722")
            return ble
        }
        guard isDemo else { return BLEManager() }
        switch demoDevice {
        case "can": return .demoCAN()
        case "can-waiting": return .demoCAN(waiting: true)
        case "can-unpaired": return .demoCAN(paired: false)
        default: return .demo()
        }
    }
}

extension BLEManager {
    /// A manager that looks connected to a device with a 3D fix, for previews
    /// and the demo launch mode.
    static func demo() -> BLEManager {
        let ble = BLEManager()
        ble.selectedDeviceName = "Gnimu-RB 1120954722"
        ble.telemetry = .demo
        // A RaceBox-mode Gnimu carries the Gnimu service without Frame and
        // Schema: Device info, Console and Control.
        ble.deviceIdentity = DeviceIdentity(manufacturer: "Gnimu Labs", model: "Gnimu-RB", serial: "1120954722",
                                            firmware: "3.3", hardware: "1")
        ble.gnimuDeviceInfo = GnimuDeviceInfo.parse(Data(
            #"{"v":1,"build":{"rev":"48c22c7e04c5","utc":"2026-12-15T21:04:57Z","target":"nrf52840"},"cfg":{"hardware":"V2","gnss":"GPS+Galileo","nav_hz":20,"dyn_model":"automotive","min_elev":5,"imu_axes":"X=+x Y=+y Z=+z","accel_alpha":0.33,"gyro_alpha":0.33,"tx_dbm":-12,"batt_cutoff_v":3.30,"batt_critical_v":3.35,"batt_warn_v":3.40,"batt_full_v":4.10,"batt_charged_v":4.10},"console":["D","E","E 10","V","P","S","20"],"control":["R","O","C","B","U","T","G"]}"#.utf8))
        ble.hasGnimuService = true
        ble.control.presentDemo(commands: ble.gnimuDeviceInfo?.controlCommands ?? [],
                                status: BondStatus(isBonded: true, bondsKept: 1, maxBonds: 3))
        ble.isConnected = true
        return ble
    }
}

extension TelemetryState {
    /// The sample packet as live state.
    static let demo: TelemetryState = {
        var state = TelemetryState()
        state.apply(RaceBoxPacket.demo.telemetryUpdate, at: Date())
        return state
    }()
}

extension BLEManager {
    /// A manager that looks connected to a Gnimu-CAN, for previews and the demo
    /// launch mode: the car running, or (`waiting`) the device up with no car
    /// answering. Paired with this phone, or (not `paired`) not, with pairing
    /// open.
    static func demoCAN(waiting: Bool = false, paired: Bool = true) -> BLEManager {
        let ble = BLEManager()
        ble.presentAs(.gnimu)
        ble.selectedDeviceName = "Gnimu-CAN 1958745094"
        ble.telemetry = waiting ? .demoCANWaiting : .demoCAN
        ble.deviceIdentity = DeviceIdentity(manufacturer: "Gnimu Labs", model: "Gnimu-CAN", serial: "1958745094",
                                            firmware: "0.1.0", hardware: "XIAO ESP32C6, 12V carrier v1.0")
        ble.gnimuSchema = GnimuSchema.parse(Data(
            #"{"v":1,"d":"Gnimu-CAN","r":20,"fill":{"vehicle":3,"power":1}}"#.utf8))
        ble.gnimuDeviceInfo = GnimuDeviceInfo.parse(Data(
            #"{"v":1,"build":{"rev":"9c1e4a7","utc":"2026-11-10T18:22:05Z","target":"esp32c6"},"cfg":{"vehicle":"obd2","can":"auto 500/250","emit_hz":20},"console":["D","E","E 10","V","P","PROFILE","S","20"],"control":["R","C","B","U","PROFILE obd2","PROFILE bmw-f87"]}"#.utf8))
        ble.control.presentDemo(
            commands: ble.gnimuDeviceInfo?.controlCommands ?? [],
            status: paired ? BondStatus(isBonded: true, bondsKept: 1, maxBonds: 3)
                           : BondStatus(isBonded: false, windowSeconds: 104, bondsKept: 0, maxBonds: 3))
        ble.streamHealth = StreamHealthReading(
            hz: 20, nominalHz: 20, arrivalJitterMs: 18.4, status: .onRate,
            sessionFrames: 2_412, sessionLost: 0)
        ble.channelRates = ["engine_speed": 14.2, "throttle_position": 9.6, "coolant_temp": 0, "vehicle_speed": 6.1]
        ble.isConnected = true
        return ble
    }
}

extension TelemetryState {
    /// A Gnimu-CAN with the car running, mid-run.
    static let demoCAN: TelemetryState = {
        var v = VehicleBlock()
        v.engineSpeedRpm = 3250
        v.throttlePercent = 42.7
        v.acceleratorPedalPercent = 44.0
        v.speedKmh = 88.3
        v.gear = 3
        v.coolantTempC = 88.5
        v.oilTempC = 104.2
        v.intakeAirTempC = 38.0
        v.ambientTempC = 21.0
        v.boostKpa = 55.3
        v.oilPressureKpa = 310
        v.fuelLevelPercent = 62
        v.brakePressed = false
        v.clutchPressed = false
        v.steeringAngleDeg = 12.3
        v.lateralG = 0.83
        v.longitudinalG = 0.02
        var state = TelemetryState()
        state.apply(TelemetryUpdate(
            header: DeviceHeader(deviceTimeMs: 734_120, sequence: 201, stateRaw: 2),
            vehicle: v,
            power: PowerBlock(supplyVolts: 13.82)), at: Date())
        return state
    }()

    /// A Gnimu-CAN that is up but has no car answering: nothing but the supply.
    static let demoCANWaiting: TelemetryState = {
        var state = TelemetryState()
        state.apply(TelemetryUpdate(
            header: DeviceHeader(deviceTimeMs: 1_500, sequence: 0, stateRaw: 3),
            vehicle: VehicleBlock(),
            power: PowerBlock(supplyVolts: 12.48)), at: Date())
        return state
    }()
}

extension RaceBoxPacket {
    /// A stationary 3D fix with sixteen satellites.
    static let demo = RaceBoxPacket(
        iTOW: 1_000_000, year: 2026, month: 10, day: 16, hour: 9, minute: 30, second: 0,
        validityFlags: 0x03, timeAccuracy: 25, nanoseconds: 0,
        fixType: 3, fixStatusFlags: 0x01, dateTimeFlags: 0, numSV: 16,
        longitude: DemoLaunch.defaultLongitude, latitude: DemoLaunch.defaultLatitude,
        heightEllipsoid: 100, heightMSL: 78.4,
        hAcc: 0.48, vAcc: 0.70, groundSpeed: 0, headingOfMotion: 326.25,
        speedAccuracy: 0.13, headingAccuracy: 32.26, pDOP: 1.2, latLonFlags: 0,
        battery: 91, accelX: 0, accelY: 0, accelZ: 1,
        gyroX: 0, gyroY: 0, gyroZ: 0)
}

#Preview("iPad landscape", traits: .fixedLayout(width: 1180, height: 820)) {
    MonitorView(ble: .demo())
}

#Preview("iPad portrait", traits: .fixedLayout(width: 820, height: 1180)) {
    MonitorView(ble: .demo())
}

#Preview("Narrow window", traits: .fixedLayout(width: 640, height: 780)) {
    MonitorView(ble: .demo())
}

#Preview("iPhone", traits: .fixedLayout(width: 393, height: 852)) {
    MonitorView(ble: .demo())
}

#Preview("CAN iPad landscape", traits: .fixedLayout(width: 1180, height: 820)) {
    MonitorView(ble: .demoCAN())
}

#Preview("CAN iPhone", traits: .fixedLayout(width: 393, height: 852)) {
    MonitorView(ble: .demoCAN())
}

#Preview("CAN iPhone, waiting for the car", traits: .fixedLayout(width: 393, height: 852)) {
    MonitorView(ble: .demoCAN(waiting: true))
}
#endif
