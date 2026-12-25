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

import SwiftUI

/// What a Gnimu device says about itself, arranged as the sections the Device
/// panel shows. Built from what the Monitor read after connecting (the Device
/// Information Service, the Schema and the Device info), so it is plain
/// data and can be checked without a device. A section with nothing to say is
/// left out, and so is a row the device didn't report.
nonisolated struct GnimuDeviceSummary: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        let label: String
        let value: String
    }

    struct Section: Equatable, Sendable {
        let title: String
        let rows: [Row]
    }

    let sections: [Section]

    var isEmpty: Bool { sections.isEmpty }

    /// `deviceProtocol` is the mode the device is in. In RaceBox mode its
    /// Device Information Service carries RaceBox's own firmware and hardware
    /// revisions, for RaceBox apps, so those two are left out: the Device info
    /// says what the firmware really is.
    init(identity: DeviceIdentity, schema: GnimuSchema?, info: GnimuDeviceInfo?,
         deviceProtocol: DeviceProtocol = .gnimu) {
        var sections: [Section] = []
        let ownRevisions = deviceProtocol == .gnimu

        func rows(_ pairs: [(String, String?)]) -> [Row] {
            pairs.compactMap { label, value in
                guard let value, !value.isEmpty else { return nil }
                return Row(label: label, value: value)
            }
        }
        func add(_ title: String, _ pairs: [(String, String?)]) {
            let r = rows(pairs)
            if !r.isEmpty { sections.append(Section(title: title, rows: r)) }
        }

        add("Device", [
            ("Product", schema?.product),
            ("Manufacturer", identity.manufacturer),
            ("Model", identity.model),
            ("Serial Number", identity.serial),
            ("Hardware", ownRevisions ? identity.hardware : nil),
            ("Protocol", deviceProtocol == .raceBox ? "RaceBox" : nil),
        ])

        add("Firmware", [
            ("Version", ownRevisions ? identity.firmware : nil),
            ("Build Revision", info?.build.revision),
            ("Build Time (UTC)", info?.build.utc),
            ("Target", info?.build.target),
        ])

        if let schema {
            let blocks = Self.blockNames(in: schema)
            add("Output", [
                ("Frame Rate", schema.rateHz.map { String(format: "%g Hz", $0) }),
                ("Provides", blocks.isEmpty ? nil : blocks.joined(separator: ", ")),
            ])
        }

        if let settings = info?.settings {
            let rows = Self.configurationRows(settings)
            if !rows.isEmpty { sections.append(Section(title: "Configuration", rows: rows)) }
        }

        self.sections = sections
    }

    /// The blocks the schema says the device fills, in frame order, with the
    /// vehicle channel count where there is one.
    private static func blockNames(in schema: GnimuSchema) -> [String] {
        let order: [(key: String, name: String)] = [
            ("gnss", "GNSS"), ("imu", "IMU"), ("vehicle", "Vehicle"), ("power", "Power"),
        ]
        return order.compactMap { block in
            guard let mask = schema.fill[block.key], mask != 0 else { return nil }
            if block.key == "vehicle", let keys = VehicleChannel.filledKeys(in: schema) {
                let count = VehicleChannel.all.filter { keys.contains($0.key) }.count
                return count > 0 ? "Vehicle (\(count) channel\(count == 1 ? "" : "s"))" : "Vehicle"
            }
            return block.name
        }
    }

    /// How one known `cfg` key is shown: its label, and its value with units.
    private struct KnownSetting {
        let key: String
        let label: String
        var format: @Sendable (String) -> String = { $0 }
    }

    /// The `cfg` keys the Gnimu and Gnimu-CAN firmware send, in the order they
    /// are shown (see each firmware's docs/gnimu-protocol.md). A key not listed
    /// here, as from newer firmware, follows these, by name, with a label made
    /// from the key.
    private static let knownSettings: [KnownSetting] = [
        // Both
        KnownSetting(key: "hardware", label: "Hardware Profile"),
        KnownSetting(key: "hw", label: "Hardware Profile"),
        // Gnimu
        KnownSetting(key: "gnss", label: "GNSS Constellations"),
        KnownSetting(key: "dyn_model", label: "GNSS Dynamic Mode", format: capitalized),
        KnownSetting(key: "nav_hz", label: "GNSS Fix Rate", format: { unit($0, "Hz") }),
        KnownSetting(key: "min_elev", label: "GNSS Minimum SV Elevation", format: { $0 + "°" }),
        KnownSetting(key: "imu_axes", label: "IMU Axes Orientation"),
        KnownSetting(key: "accel_alpha", label: "IMU Accel Smoothing"),
        KnownSetting(key: "gyro_alpha", label: "IMU Gyro Smoothing"),
        KnownSetting(key: "tx_dbm", label: "BLE Tx Power", format: { unit($0, "dBm") }),
        KnownSetting(key: "batt_cutoff_v", label: "Battery Cutoff", format: volts),
        KnownSetting(key: "batt_critical_v", label: "Battery Critical", format: volts),
        KnownSetting(key: "batt_warn_v", label: "Battery Warning", format: volts),
        KnownSetting(key: "batt_full_v", label: "Battery Full", format: volts),
        KnownSetting(key: "batt_charged_v", label: "Battery Charged", format: volts),
        // Gnimu-CAN
        KnownSetting(key: "vehicle", label: "Vehicle Profile"),
        KnownSetting(key: "emit_hz", label: "Frame Rate", format: { unit($0, "Hz") }),
        KnownSetting(key: "can", label: "CAN Bit Rates", format: { unit($0, "kbit/s") }),
        KnownSetting(key: "probe_kbps", label: "Gateway Probe Bit Rate", format: { unit($0, "kbit/s") }),
        KnownSetting(key: "run_v", label: "Engine Running Threshold", format: volts),
        KnownSetting(key: "supply_cal", label: "Supply Calibration"),
        KnownSetting(key: "pids", label: "OBD PIDs"),
        KnownSetting(key: "dids", label: "UDS DIDs"),
    ]

    /// The Configuration rows: known settings in table order with their labels
    /// and units, then any others by name. A setting with an empty value (a
    /// Gnimu-CAN's `dids` on the `obd2` profile) is left out.
    static func configurationRows(_ settings: [GnimuDeviceInfo.Setting]) -> [Row] {
        let reported = settings.filter { !$0.value.isEmpty }
        let values = Dictionary(reported.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        let known = knownSettings.compactMap { setting in
            values[setting.key].map { Row(label: setting.label, value: setting.format($0)) }
        }
        let knownKeys = Set(knownSettings.map(\.key))
        let others = reported.filter { !knownKeys.contains($0.key) }
            .map { Row(label: humanized($0.key), value: $0.value) }
        return known + others
    }

    /// "automotive" reads "Automotive".
    private static func capitalized(_ value: String) -> String {
        value.prefix(1).uppercased() + value.dropFirst()
    }

    /// A value with its unit after a space: "20 Hz".
    private static func unit(_ value: String, _ unit: String) -> String {
        "\(value) \(unit)"
    }

    /// A voltage to two places, as the firmware's docs give it: "3.30V".
    private static func volts(_ value: String) -> String {
        guard let v = Double(value) else { return value }
        return String(format: "%.2fV", v)
    }

    /// A setting name as a label: "frame_rate" reads "Frame rate".
    static func humanized(_ key: String) -> String {
        let spaced = key.replacingOccurrences(of: "_", with: " ")
        guard let first = spaced.first else { return key }
        return first.uppercased() + spaced.dropFirst()
    }
}

/// The Device panel for a Gnimu device, in either protocol: the console when the
/// device has one, then what it is, what firmware it runs, and how it is set
/// up. Pairing and Control have their own panel (see `ControlPanel`).
struct GnimuDevicePanel: View {
    @ObservedObject var ble: BLEManager

    private var summary: GnimuDeviceSummary {
        GnimuDeviceSummary(identity: ble.deviceIdentity, schema: ble.gnimuSchema,
                           info: ble.gnimuDeviceInfo, deviceProtocol: ble.deviceProtocol)
    }

    var body: some View {
        let summary = summary
        ScrollView {
            VStack(spacing: 12) {
                // First, so it isn't below a long list of settings.
                DiagnosticsCard(console: ble.console)
                if summary.isEmpty {
                    section("Device") {
                        Text("No device information yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(summary.sections, id: \.title) { s in
                    section(s.title) {
                        ForEach(Array(s.rows.enumerated()), id: \.offset) { _, r in
                            row(r.label, r.value)
                        }
                    }
                }
            }
            .padding(12)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Layout (matches the other panels' cards)

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content)
        -> some View
    {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)

            VStack(spacing: 3) {
                content()
            }
            .frame(maxWidth: .infinity)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .foregroundStyle(.secondary)
                .font(.caption)
            Spacer(minLength: 12)
            Text(value)
                .font(.caption)
                .fontDesign(.monospaced)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// The Device tab's content. Both modes carry the Gnimu service, so it is the
/// same panel for either; a RaceBox-mode device has no Schema, so its summary
/// simply leaves out what the Schema would say.
struct DeviceTab: View {
    @ObservedObject var ble: BLEManager

    var body: some View {
        GnimuDevicePanel(ble: ble)
    }
}
