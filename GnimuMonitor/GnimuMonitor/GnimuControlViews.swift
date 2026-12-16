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
#if os(iOS)
import UIKit
#endif

/// What the Control panel says about pairing, from the last `S`. Plain data, so
/// each case can be checked without a device.
nonisolated struct PairingSummary: Equatable {
    enum Tone: Equatable { case neutral, good, warning }

    let text: String
    let tone: Tone

    /// `me` names the device the app runs on, such as "this iPhone".
    static func make(status: BondStatus?, isChecking: Bool, offersStatus: Bool, isPaired: Bool,
                     windowClosesAt: Date?, now: Date, me: String) -> PairingSummary {
        guard let status else {
            if isChecking { return .init(text: "Checking whether \(me) is paired…", tone: .neutral) }
            if !offersStatus {
                return isPaired
                    ? .init(text: "Paired.", tone: .good)
                    : .init(text: "To use Control, tap Pair, then Pair in the prompt that appears. "
                            + "The device takes a new pairing only while pairing is open.", tone: .neutral)
            }
            return .init(text: "Couldn't tell whether \(me) is paired.", tone: .warning)
        }
        if status.isBonded { return .init(text: "Paired with \(me).", tone: .good) }

        if status.isWindowOpen {
            let left = max(0, Int((windowClosesAt ?? now).timeIntervalSince(now).rounded(.down)))
            if left == 0 { return .init(text: "Not paired. Pairing has just closed.", tone: .warning) }
            let clock = String(format: "%d:%02d", left / 60, left % 60)
            return .init(text: "Not paired. Pairing is open for \(clock): tap Pair, then Pair in the prompt.",
                         tone: .neutral)
        }
        if !status.hasRoom {
            let most = status.maxBonds.map { "\($0) pairings" } ?? "as many pairings as it can"
            return .init(text: "Not paired. The device already keeps \(most). On a paired device, "
                         + "use Forget Other Devices, then Pair Another Device.", tone: .warning)
        }
        // The bonding window opens for 2 minutes each time the device powers
        // up, so a restart always opens it while there's room.
        if status.bondsKept == 0 {
            return .init(text: "Not paired, and pairing is closed. Restart the device: it takes a new "
                         + "pairing for 2 minutes after it starts.", tone: .warning)
        }
        return .init(text: "Not paired, and pairing is closed. Restart the device, or use Pair Another "
                     + "Device on a device already paired with it: either opens pairing for 2 minutes.",
                     tone: .warning)
    }
}

/// The name the pairing text gives the device the app runs on.
private var thisDevice: String {
    #if os(macOS)
    return "this Mac"
    #else
    return UIDevice.current.userInterfaceIdiom == .pad ? "this iPad" : "this iPhone"
    #endif
}

/// The Device panel's top card: the way into the console.
struct DiagnosticsCard: View {
    @ObservedObject var console: DeviceConsole

    var body: some View {
        if console.isReady {
            VStack(alignment: .leading, spacing: 8) {
                Text("Diagnostics")
                    .font(.caption)
                    .fontWeight(.semibold)
                OpenConsoleButton(console: console)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

/// The Control panel: whether this phone is paired and a way to pair it, then
/// the commands once it is.
struct ControlPanel: View {
    @ObservedObject var ble: BLEManager

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                PairingCard(control: ble.control)
                ControlCard(control: ble.control, recorder: ble.recorder,
                            currentProfile: ble.gnimuDeviceInfo?.settings.first { $0.key == "vehicle" }?.value)
            }
            .padding(12)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// The Control panel's top card: whether this phone is paired, and a way to
/// pair it.
struct PairingCard: View {
    @ObservedObject var control: GnimuControl

    var body: some View {
        if control.isAvailable {
            VStack(alignment: .leading, spacing: 8) {
                Text("Pairing")
                    .font(.caption)
                    .fontWeight(.semibold)
                statusLine
                if !control.isPaired {
                    pairButton
                    if let message = control.message {
                        ControlMessageLine(message: message)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var pairButton: some View {
        Button { control.pair() } label: {
            HStack(spacing: 6) {
                if control.isPairing {
                    ProgressView().controlSize(.small)
                    Text("Pairing…")
                } else {
                    Label("Pair", systemImage: "lock")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!control.canPair)
    }

    /// Ticks once a second, for the countdown while pairing is open.
    private var statusLine: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let summary = PairingSummary.make(
                status: control.bondStatus, isChecking: control.isCheckingStatus,
                offersStatus: control.offersStatus, isPaired: control.isPaired,
                windowClosesAt: control.windowClosesAt, now: context.date, me: thisDevice)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: icon(summary.tone))
                    .foregroundStyle(color(summary.tone))
                Text(summary.text)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.caption)
        }
    }

    private func icon(_ tone: PairingSummary.Tone) -> String {
        switch tone {
        case .good: return "checkmark.seal.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .neutral: return "lock.open"
        }
    }

    private func color(_ tone: PairingSummary.Tone) -> Color {
        switch tone {
        case .good: return .green
        case .warning: return .orange
        case .neutral: return .secondary
        }
    }
}

/// The last thing Control did, or why it didn't.
private struct ControlMessageLine: View {
    let message: GnimuControl.Message

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            Text(message.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .foregroundStyle(message.isError ? Color.orange : Color.secondary)
    }
}

/// The commands that change the device, once this phone is paired with it.
struct ControlCard: View {
    @ObservedObject var control: GnimuControl
    @ObservedObject var recorder: SessionRecorder
    /// The profile the device runs now, from Device info.
    let currentProfile: String?

    /// A command the app asks about before sending: the device itself asks
    /// only about the ones that erase something.
    @State private var askingFirst: String?

    private var isRecording: Bool { recorder.isRecording || recorder.isFinishing }

    /// Listed commands with their meaning, in the device's order.
    private var listed: [(text: String, command: ControlCommand)] {
        (control.listedCommands ?? []).map { ($0, ControlCommand($0)) }
    }

    private var tiles: [(text: String, command: ControlCommand)] {
        listed.filter { if case .profile = $0.command { return false } else { return true } }
    }

    private var profiles: [(text: String, name: String)] {
        listed.compactMap { if case .profile(let name) = $0.command { return ($0.text, name) } else { return nil } }
    }

    var body: some View {
        if control.isAvailable && control.isPaired {
            VStack(alignment: .leading, spacing: 10) {
                Text("Control")
                    .font(.caption)
                    .fontWeight(.semibold)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                          spacing: 8) {
                    ForEach(tiles, id: \.text) { tile($0.text, $0.command) }
                }

                if !profiles.isEmpty { profileRow }

                statusLine
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.gray.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            .confirmationDialog(askTitle, isPresented: asking, titleVisibility: .visible) {
                if let text = askingFirst {
                    Button(ControlCommand(text).title, role: .destructive) { control.send(text) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(askMessage)
            }
            // An alert, not a dialog: it has to be answered within seconds.
            .alert(confirmTitle, isPresented: confirming) {
                Button(confirmButton, role: .destructive) { control.confirm() }
                Button("Cancel", role: .cancel) { control.cancelConfirmation() }
            } message: {
                Text(confirmMessage)
            }
        }
    }

    // MARK: - Commands

    private func tile(_ text: String, _ command: ControlCommand) -> some View {
        Button {
            switch command {
            case .restart, .systemOff: askingFirst = text
            default: control.send(text)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    // Kept in place under the spinner, so the tile keeps its size.
                    Image(systemName: command.systemImage)
                        .font(.title)
                        .opacity(control.pendingCommand == text ? 0 : 1)
                    if control.pendingCommand == text {
                        ProgressView()
                    }
                }
                .frame(height: 32)
                Text(command.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 72)
        }
        .buttonStyle(CommandTileStyle(tint: tint(command)))
        .accessibilityLabel(command.title)
        .disabled(control.isBusy || (command.disturbsRecording && isRecording))
    }

    private func tint(_ command: ControlCommand) -> Color {
        switch command {
        case .systemOff: return .red
        case .forgetOtherPhones, .resetGNSS: return .orange
        default: return .accentColor
        }
    }

    private var profileRow: some View {
        HStack(spacing: 8) {
            Text("Vehicle Profile")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Menu {
                ForEach(profiles, id: \.text) { profile in
                    Button {
                        control.send(profile.text)
                    } label: {
                        if profile.name == currentProfile {
                            Label(profile.name, systemImage: "checkmark")
                        } else {
                            Text(profile.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if let pending = control.pendingCommand, profiles.contains(where: { $0.text == pending }) {
                        ProgressView().controlSize(.small)
                    }
                    Text(currentProfile ?? "Choose")
                        .fontDesign(.monospaced)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.bordered)
            .fixedSize()
            .disabled(control.isBusy || isRecording)
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        if isRecording && listed.contains(where: { $0.command.disturbsRecording }) {
            Text(listed.contains { $0.command == .retrim }
                 ? "Commands that restart the device or re-trim the IMU are disabled while data recording is in progress."
                 : "Commands that restart the device are disabled while data recording is in progress.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        if let message = control.message {
            ControlMessageLine(message: message)
        }
    }

    // MARK: - Asking first (the app's own question)

    private var asking: Binding<Bool> {
        Binding(get: { askingFirst != nil }, set: { if !$0 { askingFirst = nil } })
    }

    private var askTitle: String {
        askingFirst.map(ControlCommand.init) == .systemOff ? "Turn off the device?" : "Restart the device?"
    }

    private var askMessage: String {
        askingFirst.map(ControlCommand.init) == .systemOff
            ? "The connection will drop and the device will turn off. It stays off until its switch or USB power is cycled."
            : "The connection will drop while the device restarts. Reconnect once it is advertising again."
    }

    // MARK: - Confirming (the device's `confirm`)

    /// Shown while the device waits for the second write. Dismissing it does
    /// nothing by itself: Cancel says so, and a lapsed confirmation closes it.
    private var confirming: Binding<Bool> {
        Binding(get: { control.awaitingConfirmation != nil }, set: { _ in })
    }

    private var pendingConfirmation: ControlCommand? {
        control.awaitingConfirmation.map(ControlCommand.init)
    }

    private var confirmTitle: String {
        switch pendingConfirmation {
        case .forgetOtherPhones: return "Forget other devices?"
        case .resetGNSS: return "Reset the GNSS receiver?"
        case .profile("obd2"): return "Clear the vehicle profile?"
        case .profile(let name): return "Bind profile \(name) to this car?"
        case let command?: return "Go ahead with \(command.title)?"
        case nil: return ""
        }
    }

    private var confirmMessage: String {
        switch pendingConfirmation {
        case .forgetOtherPhones:
            return "The device will forget every pairing except \(thisDevice). Each forgotten device must "
                + "remove the Gnimu device in its Bluetooth settings before it can pair again."
        case .resetGNSS:
            return "The receiver's saved settings and satellite data are erased, and the device restarts. "
                + "The first fix afterwards takes longer than usual."
        case .profile("obd2"):
            return "The device goes back to plain OBD-II in every car. If a profile was bound, it restarts."
        case .profile:
            return "The device binds the profile to the car it's plugged into now, by its VIN, and restarts."
        default:
            return "The device asks to be sure."
        }
    }

    private var confirmButton: String {
        switch pendingConfirmation {
        case .forgetOtherPhones: return "Forget"
        case .resetGNSS: return "Reset"
        case .profile("obd2"): return "Clear"
        case .profile: return "Bind"
        default: return "Go Ahead"
        }
    }
}

extension ControlCommand {
    /// The tile's pictogram.
    var systemImage: String {
        switch self {
        case .restart:           return "arrow.clockwise"
        case .systemOff:         return "power"
        case .clearCounters:     return "gauge.with.dots.needle.0percent"
        case .allowAnotherPhone: return "plus.circle"
        case .forgetOtherPhones: return "minus.circle"
        case .retrim:            return "level"
        case .resetGNSS:         return "location.slash"
        case .profile:           return "car"
        case .other:             return "terminal"
        }
    }
}

/// A tinted rounded tile drawn the same on every platform. The system's
/// bordered style renders a paler fill and smaller type on macOS than on iOS.
struct CommandTileStyle: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(tint)
            .background(tint.opacity(configuration.isPressed ? 0.30 : 0.18),
                        in: RoundedRectangle(cornerRadius: 12))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}
