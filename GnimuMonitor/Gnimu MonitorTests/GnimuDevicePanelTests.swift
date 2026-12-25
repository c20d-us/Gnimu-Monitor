//
//  GnimuDevicePanelTests.swift
//  Gnimu MonitorTests
//
//  The read-only Device panel for Gnimu-protocol devices: what its summary
//  holds for a full device, a sparse one and none at all, and when the tab is
//  offered.
//

import Foundation
import Testing
@testable import Gnimu_Monitor

struct GnimuDeviceSummaryTests {
    private let identity = DeviceIdentity(manufacturer: "Gnimu Labs", model: "Gnimu-CAN", serial: "1958745094",
                                          firmware: "0.1.0", hardware: "XIAO ESP32C6, 12V carrier v1.0")
    private let schema = GnimuSchema.parse(Data(
        #"{"v":1,"d":"Gnimu-CAN","r":20,"fill":{"vehicle":3,"power":1}}"#.utf8))
    private let info = GnimuDeviceInfo.parse(Data(
        #"{"v":1,"build":{"rev":"9c1e4a7","utc":"2026-11-10T18:22:05Z","target":"esp32c6"},"cfg":{"frame_rate_hz":20,"obd_polling":true,"can_bitrate":500000}}"#.utf8))

    private func section(_ title: String, in summary: GnimuDeviceSummary) -> GnimuDeviceSummary.Section? {
        summary.sections.first { $0.title == title }
    }

    @Test func aFullDeviceFillsEverySection() throws {
        let s = GnimuDeviceSummary(identity: identity, schema: schema, info: info)
        #expect(s.sections.map(\.title) == ["Device", "Firmware", "Output", "Configuration"])

        let device = try #require(section("Device", in: s))
        #expect(device.rows.map(\.label) == ["Product", "Manufacturer", "Model", "Serial Number", "Hardware"])
        #expect(device.rows.first?.value == "Gnimu-CAN")

        let firmware = try #require(section("Firmware", in: s))
        #expect(firmware.rows.map(\.value) == ["0.1.0", "9c1e4a7", "2026-11-10T18:22:05Z", "esp32c6"])

        let output = try #require(section("Output", in: s))
        #expect(output.rows.first == .init(label: "Frame Rate", value: "20 Hz"))
        #expect(output.rows.last?.label == "Provides")
        #expect(output.rows.last?.value.contains("Vehicle") == true)
        #expect(output.rows.last?.value.contains("Power") == true)
        #expect(output.rows.last?.value.contains("GNSS") == false)
    }

    @Test func settingsAreListedByNameWithReadableLabels() throws {
        let s = GnimuDeviceSummary(identity: identity, schema: schema, info: info)
        let config = try #require(section("Configuration", in: s))
        #expect(config.rows == [.init(label: "Can bitrate", value: "500000"),
                                .init(label: "Frame rate hz", value: "20"),
                                .init(label: "Obd polling", value: "true")])
    }

    @Test func gnimuSettingsGetLabelsUnitsAndOrder() throws {
        // Keys as the Gnimu firmware sends them (Gnimu docs/gnimu-protocol.md),
        // here out of order: the panel shows them in its own order.
        let info = try #require(GnimuDeviceInfo.parse(Data(
            #"{"v":1,"build":{},"cfg":{"tx_dbm":-12,"batt_cutoff_v":3.30,"batt_critical_v":3.35,"batt_warn_v":3.40,"batt_full_v":4.10,"batt_charged_v":4.10,"hardware":"V2","gnss":"GPS+Galileo","nav_hz":20,"dyn_model":"automotive","min_elev":5,"imu_axes":"X=+x Y=+y Z=+z","accel_alpha":0.33,"gyro_alpha":0.33}}"#.utf8)))
        let rows = GnimuDeviceSummary.configurationRows(info.settings)
        #expect(rows == [
            .init(label: "Hardware Profile", value: "V2"),
            .init(label: "GNSS Constellations", value: "GPS+Galileo"),
            .init(label: "GNSS Dynamic Mode", value: "Automotive"),
            .init(label: "GNSS Fix Rate", value: "20 Hz"),
            .init(label: "GNSS Minimum SV Elevation", value: "5°"),
            .init(label: "IMU Axes Orientation", value: "X=+x Y=+y Z=+z"),
            .init(label: "IMU Accel Smoothing", value: "0.33"),
            .init(label: "IMU Gyro Smoothing", value: "0.33"),
            .init(label: "BLE Tx Power", value: "-12 dBm"),
            .init(label: "Battery Cutoff", value: "3.30V"),
            .init(label: "Battery Critical", value: "3.35V"),
            .init(label: "Battery Warning", value: "3.40V"),
            .init(label: "Battery Full", value: "4.10V"),
            .init(label: "Battery Charged", value: "4.10V"),
        ])
    }

    @Test func gnimuCANSettingsGetLabelsAndUnknownKeysFollow() throws {
        // Keys as Gnimu-CAN sends them (Gnimu-CAN docs/gnimu-protocol.md), plus
        // one this build doesn't know. The empty `dids` is left out.
        let info = try #require(GnimuDeviceInfo.parse(Data(
            #"{"v":1,"build":{},"cfg":{"hw":"12v","vehicle":"obd2","can":"auto 500/250","probe_kbps":500,"emit_hz":20,"run_v":13.20,"supply_cal":1.028,"pids":"0C,11","dids":"","new_thing":7}}"#.utf8)))
        let rows = GnimuDeviceSummary.configurationRows(info.settings)
        #expect(rows == [
            .init(label: "Hardware Profile", value: "12v"),
            .init(label: "Vehicle Profile", value: "obd2"),
            .init(label: "Frame Rate", value: "20 Hz"),
            .init(label: "CAN Bit Rates", value: "auto 500/250 kbit/s"),
            .init(label: "Gateway Probe Bit Rate", value: "500 kbit/s"),
            .init(label: "Engine Running Threshold", value: "13.20V"),
            .init(label: "Supply Calibration", value: "1.028"),
            .init(label: "OBD PIDs", value: "0C,11"),
            .init(label: "New thing", value: "7"),
        ])
    }

    @Test func aSparseDeviceShowsOnlyWhatItReported() throws {
        // Identity only, as from a device that has no schema or device info.
        let s = GnimuDeviceSummary(identity: DeviceIdentity(manufacturer: "Gnimu Labs", serial: "42"),
                                   schema: nil, info: nil)
        #expect(s.sections.map(\.title) == ["Device"])
        #expect(s.sections[0].rows.map(\.label) == ["Manufacturer", "Serial Number"])
    }

    @Test func aDeviceWithNothingToReportIsEmpty() {
        let s = GnimuDeviceSummary(identity: DeviceIdentity(), schema: nil, info: nil)
        #expect(s.isEmpty)
    }

    @Test func emptyValuesAreLeftOut() {
        let s = GnimuDeviceSummary(identity: DeviceIdentity(manufacturer: "", model: "M"), schema: nil, info: nil)
        #expect(s.sections.first?.rows.map(\.label) == ["Model"])
    }

    @Test func aGnssAllInOneNamesItsBlocks() throws {
        let schema = GnimuSchema.parse(Data(#"{"v":1,"r":20,"fill":{"gnss":8191,"imu":127,"power":7}}"#.utf8))
        let s = GnimuDeviceSummary(identity: DeviceIdentity(), schema: schema, info: nil)
        let output = try #require(section("Output", in: s))
        #expect(output.rows.last?.value == "GNSS, IMU, Power")
    }

    @Test func aBlockWithAnEmptyFillMaskIsNotListed() throws {
        let schema = GnimuSchema.parse(Data(#"{"v":1,"fill":{"gnss":0,"power":1}}"#.utf8))
        let s = GnimuDeviceSummary(identity: DeviceIdentity(), schema: schema, info: nil)
        let output = try #require(section("Output", in: s))
        #expect(output.rows.map(\.value) == ["Power"])
    }

    @Test func aRaceBoxModeDeviceHasNoOutputAndHidesRaceBoxRevisions() throws {
        // No Schema in RaceBox mode, and the Device Information Service carries
        // RaceBox's revisions, for RaceBox apps, rather than Gnimu's.
        let identity = DeviceIdentity(manufacturer: "Gnimu Labs", model: "Gnimu-RB", serial: "1120954722",
                                      firmware: "3.3", hardware: "1")
        let s = GnimuDeviceSummary(identity: identity, schema: nil, info: info, deviceProtocol: .raceBox)
        #expect(s.sections.map(\.title) == ["Device", "Firmware", "Configuration"])
        let device = try #require(section("Device", in: s))
        #expect(device.rows.map(\.label) == ["Manufacturer", "Model", "Serial Number", "Protocol"])
        let firmware = try #require(section("Firmware", in: s))
        #expect(firmware.rows.map(\.label) == ["Build Revision", "Build Time (UTC)", "Target"])
    }

    @Test func settingNamesBecomeLabels() {
        #expect(GnimuDeviceSummary.humanized("frame_rate") == "Frame rate")
        #expect(GnimuDeviceSummary.humanized("name") == "Name")
        #expect(GnimuDeviceSummary.humanized("") == "")
    }
}

@MainActor
struct DeviceTabOfferTests {
    @Test func aConnectedGnimuProtocolDeviceGetsTheDeviceTab() {
        let ble = BLEManager()
        ble.presentAs(.gnimu)
        #expect(!ble.hasDevicePanel)            // not connected yet
        ble.isConnected = true
        #expect(ble.hasDevicePanel)
        #expect(MonitorPanel.stripTabs(profile: DeviceProfile(), hasDevice: ble.hasDevicePanel).contains(.device))
    }

    @Test func theControlTabNeedsControlWithCommands() {
        let ble = BLEManager()
        ble.isConnected = true
        #expect(!ble.hasControlPanel)
        // Shown unpaired too: the Control panel is where pairing is done.
        ble.control.presentDemo(commands: ["R", "B"],
                                status: BondStatus(isBonded: false, windowSeconds: 60, bondsKept: 0, maxBonds: 3))
        #expect(ble.hasControlPanel)
        ble.isConnected = false
        #expect(!ble.hasControlPanel)
    }

    @Test func aRaceBoxDeviceGetsItOnlyWithTheGnimuService() {
        let ble = BLEManager()
        ble.isConnected = true
        #expect(!ble.hasDevicePanel)            // older firmware: no Gnimu service
        ble.hasGnimuService = true
        #expect(ble.hasDevicePanel)
        ble.isConnected = false
        #expect(!ble.hasDevicePanel)
    }
}
