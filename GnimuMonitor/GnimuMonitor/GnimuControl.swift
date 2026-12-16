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

import Combine
import Foundation

/// The connected device's Control: whether this phone is paired with it, and
/// the commands that change it.
///
/// Control needs an encrypted, bonded link, and touching it (turning on its
/// notifications or writing to it) is what makes the phone offer to pair. So
/// nothing here touches it until the user asks: whether the phone is bonded
/// comes from the Console's `S`, which never prompts. BLEManager passes bytes
/// and supplies the hooks below.
final class GnimuControl: ObservableObject {
    /// How long a `confirm` stays good on the device, less a margin for the
    /// user's tap to reach it.
    static let confirmWindow: TimeInterval = 9
    /// How long after a command that may end the connection a disconnect is
    /// taken to be its doing.
    static let disconnectGrace: TimeInterval = 5

    /// A line for the user about the last thing done.
    struct Message: Equatable {
        let text: String
        let isError: Bool
    }

    /// The commands the device lists in its Device info; nil before it is read
    /// or when it has no Control.
    @Published var listedCommands: [String]? { didSet { checkStatusIfReady() } }
    /// True when the Console lists `S`, so pairing can be checked without a prompt.
    @Published var offersStatus = false { didSet { checkStatusIfReady() } }
    /// The Control characteristic was found on the connected device.
    @Published private(set) var isFound = false

    @Published private(set) var bondStatus: BondStatus?
    /// When the bonding window closes, from the last `S`.
    @Published private(set) var windowClosesAt: Date?
    @Published private(set) var isCheckingStatus = false
    /// Control's notifications are on: the link is encrypted.
    @Published private(set) var isAttached = false
    @Published private(set) var isPairing = false
    /// The command written, or waiting to be.
    @Published private(set) var pendingCommand: String?
    /// A command the device wants sent again before it goes ahead.
    @Published private(set) var awaitingConfirmation: String?
    @Published private(set) var message: Message?

    /// Hooks into the connection. `askStatus` sends the Console's `S`.
    var askStatus: (() -> Void)?
    private var enableNotifications: (() -> Void)?
    private var write: ((Data) -> Void)?

    private var session = ControlSession()
    /// A command waiting for Control's notifications to come on.
    private var queuedCommand: String?
    private var checkedOnConnect = false
    /// Why turning on Control failed while pairing, until `S` says whether the
    /// pairing was kept regardless.
    private var pairingError: String?
    private var confirmDeadline: TimeInterval?
    private var disconnectExpected: (command: ControlCommand, until: TimeInterval)?
    private var wake: Task<Void, Never>?
    private var windowWake: Task<Void, Never>?

    private let clock: () -> TimeInterval
    private let schedulesWakes: Bool

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedulesWakes: Bool = true) {
        self.clock = clock
        self.schedulesWakes = schedulesWakes
    }

    // MARK: - What the UI reads

    /// The device has Control, and lists something to send over it.
    var isAvailable: Bool { isFound && !(listedCommands ?? []).isEmpty }

    /// The device keeps a bond for this phone. Without `S` to ask, a link that
    /// came up encrypted is the best sign there is.
    var isPaired: Bool {
        if let bondStatus { return bondStatus.isBonded }
        return !offersStatus && isAttached
    }

    /// Whether Pair is worth trying now: the window is open, or there is no way
    /// to tell.
    var canPair: Bool {
        guard isAvailable, !isPaired, !isPairing else { return false }
        guard let bondStatus else { return !isCheckingStatus }
        return bondStatus.isWindowOpen
    }

    var commands: [ControlCommand] { (listedCommands ?? []).map(ControlCommand.init) }
    var isBusy: Bool { pendingCommand != nil || isPairing }

    // MARK: - Connection

    func beginConnection() {
        detach()
        listedCommands = nil
        offersStatus = false
        bondStatus = nil
        windowClosesAt = nil
        message = nil
        pairingError = nil
        checkedOnConnect = false
        disconnectExpected = nil
    }

    /// The Control characteristic is there. `enableNotifications` turns them on,
    /// which is what may bring up the pairing prompt.
    func found(enableNotifications: @escaping () -> Void) {
        self.enableNotifications = enableNotifications
        isFound = true
        checkStatusIfReady()
    }

    /// Notifications are on, so the link is encrypted: commands can go.
    func attached(write: @escaping (Data) -> Void) {
        self.write = write
        isAttached = true
        if isPairing {
            // Whether a bond was kept is the device's to say.
            if offersStatus {
                checkStatus()
            } else {
                isPairing = false
                message = Message(text: "Paired.", isError: false)
            }
        }
        if let command = queuedCommand {
            queuedCommand = nil
            start(command)
        }
    }

    /// Turning on notifications failed: the user cancelled the prompt, or the
    /// device wouldn't pair.
    func attachFailed(_ error: Error) {
        let wasPairing = isPairing
        isPairing = false
        queuedCommand = nil
        pendingCommand = nil
        message = Message(text: wasPairing
                          ? "Pairing didn't complete (\(error.localizedDescription)). Try again while pairing is open."
                          : "Control couldn't be used: \(error.localizedDescription)",
                          isError: true)
        pairingError = wasPairing ? error.localizedDescription : nil
        checkStatus()
    }

    /// A write to Control was refused by the link (not by the device's reply).
    func writeFailed(_ error: Error) {
        session.reset()
        pendingCommand = nil
        message = Message(text: "The command didn't reach the device: \(error.localizedDescription)",
                          isError: true)
    }

    /// The connection is gone.
    func detach() {
        session.reset()
        write = nil
        enableNotifications = nil
        isFound = false
        isAttached = false
        isPairing = false
        isCheckingStatus = false
        queuedCommand = nil
        pendingCommand = nil
        awaitingConfirmation = nil
        confirmDeadline = nil
        wake?.cancel()
        wake = nil
        windowWake?.cancel()
        windowWake = nil
    }

    /// The command that likely ended the connection, if one did just now.
    func expectedDisconnect() -> ControlCommand? {
        defer { disconnectExpected = nil }
        guard let expected = disconnectExpected, clock() <= expected.until else { return nil }
        return expected.command
    }

    // MARK: - Bond status

    /// Asks the Console for `S`, if it offers it.
    func checkStatus() {
        guard offersStatus, isFound else {
            if isPairing { isPairing = false }
            return
        }
        isCheckingStatus = true
        askStatus?()
    }

    /// The Console's reply to `S`.
    func takeStatus(_ text: String) {
        isCheckingStatus = false
        guard let status = BondStatus.parse(text) else { return }
        bondStatus = status
        windowClosesAt = status.windowSeconds.map { Date().addingTimeInterval(TimeInterval($0)) }
        if let error = pairingError {
            pairingError = nil
            // The pairing was kept, but the device refused Control's
            // notifications: saying pairing failed would be wrong.
            if status.isBonded {
                message = Message(text: "Paired, but the device refused to turn on Control (\(error)). "
                                  + "Disconnect and connect again.", isError: true)
            }
        }
        if isPairing {
            isPairing = false
            message = status.isBonded
                ? Message(text: "Paired.", isError: false)
                : Message(text: "The device didn't keep the pairing: pairing closed before it finished. "
                          + "Open pairing again and retry.", isError: true)
        }
        scheduleWindowCheck(status)
    }

    /// `S` got no answer.
    func statusFailed() {
        isCheckingStatus = false
        if isPairing {
            isPairing = false
            message = Message(text: "Couldn't check whether pairing finished.", isError: true)
        }
    }

    /// Once the device is known to have Control and to answer `S`, asks once.
    private func checkStatusIfReady() {
        guard !checkedOnConnect, isAvailable, offersStatus else { return }
        checkedOnConnect = true
        checkStatus()
    }

    /// Asks again when the window should have closed, so the card doesn't go
    /// on offering Pair.
    private func scheduleWindowCheck(_ status: BondStatus) {
        windowWake?.cancel()
        windowWake = nil
        guard schedulesWakes, !status.isBonded, let seconds = status.windowSeconds else { return }
        windowWake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(seconds) + 1))
            guard !Task.isCancelled else { return }
            self?.checkStatus()
        }
    }

    // MARK: - Pairing and commands

    /// Turns on Control's notifications, which makes the phone offer to pair.
    func pair() {
        guard isAvailable, !isPairing else { return }
        message = nil
        isPairing = true
        if isAttached {
            // Already encrypted: just find out whether it was kept.
            attached(write: write ?? { _ in })
        } else {
            enableNotifications?()
        }
    }

    /// Sends a command, turning on Control first if it isn't yet.
    func send(_ command: String) {
        guard isAvailable, pendingCommand == nil else { return }
        message = nil
        if awaitingConfirmation != nil { cancelConfirmation() }
        if isAttached {
            start(command)
        } else {
            queuedCommand = command
            pendingCommand = command
            enableNotifications?()
        }
    }

    /// The user agreed: the same command again, which the device now carries out.
    func confirm() {
        guard let command = awaitingConfirmation else { return }
        awaitingConfirmation = nil
        if let deadline = confirmDeadline, clock() > deadline {
            confirmDeadline = nil
            message = Message(text: "That took too long to confirm. Try again.", isError: true)
            return
        }
        confirmDeadline = nil
        start(command)
    }

    /// The user declined. The device drops it after ten seconds anyway.
    func cancelConfirmation() {
        awaitingConfirmation = nil
        confirmDeadline = nil
    }

    func receive(_ bytes: Data) {
        handle(session.receive(bytes, at: clock()))
        advance()
    }

    /// Does whatever is due: sends a waiting command, gives up on a late reply,
    /// lets a confirmation lapse.
    func advance() {
        let now = clock()
        if let event = session.expire(at: now) { handle([event]) }
        if let deadline = confirmDeadline, now > deadline, awaitingConfirmation != nil {
            awaitingConfirmation = nil
            confirmDeadline = nil
        }
        if let data = session.dataToSend(at: now) { write?(data) }
        if pendingCommand != session.pendingCommand && queuedCommand == nil {
            pendingCommand = session.pendingCommand
        }
        scheduleWake()
    }

    private func start(_ command: String) {
        _ = session.request(command)
        pendingCommand = command
        advance()
    }

    private func scheduleWake() {
        wake?.cancel()
        wake = nil
        let deadlines = [session.nextDeadline, awaitingConfirmation != nil ? confirmDeadline : nil]
        guard schedulesWakes, let next = deadlines.compactMap({ $0 }).min() else { return }
        let delay = max(next - clock(), 0)
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay + 0.02))
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func handle(_ events: [ControlSession.Event]) {
        for event in events {
            switch event {
            case .result(let text, let result):
                pendingCommand = nil
                take(result, for: ControlCommand(text), sent: text)
            case .failed(let text, let failure):
                pendingCommand = nil
                let title = ControlCommand(text).title
                message = Message(text: failure == .busy
                                  ? "The device is busy. Try \(title) again in a moment."
                                  : "No reply to \(title). Try again.", isError: true)
            }
        }
    }

    private func take(_ result: ControlResult, for command: ControlCommand, sent text: String) {
        switch result {
        case .confirm:
            awaitingConfirmation = text
            confirmDeadline = clock() + Self.confirmWindow
        case .ok:
            if command.mayEndConnection {
                disconnectExpected = (command, clock() + Self.disconnectGrace)
            }
            message = Message(text: Self.doneMessage(for: command), isError: false)
            if command == .allowAnotherPhone || command == .forgetOtherPhones { checkStatus() }
        case .error(let reason):
            if reason == "not bonded" {
                // The device has no bond for this phone, whatever `S` said
                // before: the phone may have forgotten its half and re-paired.
                if var status = bondStatus { status.isBonded = false; bondStatus = status }
                message = Message(text: "Not paired with the device any more. Pair again to use Control.",
                                  isError: true)
                checkStatus()
            } else {
                message = Message(text: Self.refusalMessage(for: command, reason: reason), isError: true)
            }
        }
    }

    static func doneMessage(for command: ControlCommand) -> String {
        switch command {
        case .restart:           return "Restarting."
        case .systemOff:         return "Turning off."
        case .clearCounters:     return "Counters cleared. The next report covers only what happens from now on."
        case .allowAnotherPhone: return "Pairing is open for 2 minutes. Disconnect here, then pair the other device."
        case .forgetOtherPhones: return "Every other device was forgotten. Each one must remove the Gnimu device in its Bluetooth settings before it can pair again."
        case .retrim:            return "Re-trim requested. The IMU measures a new trim at the next stop, so stop on level ground."
        case .resetGNSS:         return "Resetting the GNSS receiver. The device restarts, and the first fix will take longer than usual."
        case .profile(let name): return "Profile \(name) is set. If the binding changed, the device restarts now."
        case .other(let text):   return "\(text): done."
        }
    }

    static func refusalMessage(for command: ControlCommand, reason: String) -> String {
        switch reason {
        case "no room for another bond":
            return "The device has no room for another pairing. Use Forget Other Devices first."
        case "imu not running":
            return "The IMU isn't running, so there's nothing to re-trim."
        case "re-trim already in progress":
            return "A re-trim is already waiting for the next stop."
        case "no trim locked yet":
            return "No trim has locked yet, so there's nothing to redo. The first one locks at the next stop."
        case "no car found":
            return "No car found. Plug into the car, wait until it's polling, and try again."
        case "no vin":
            return "The car gave no VIN, so the profile can't be bound to it."
        case "vin not for this profile":
            return "This car's VIN isn't one that profile is for."
        case "unknown profile":
            return "The device doesn't have that profile."
        default:
            return "The device refused \(command.title): \(reason)."
        }
    }

    #if DEBUG
    /// Sets the state shown by the demo mode, which has no device.
    func presentDemo(commands: [String], status: BondStatus) {
        listedCommands = commands
        offersStatus = true
        isFound = true
        checkedOnConnect = true
        bondStatus = status
        windowClosesAt = status.windowSeconds.map { Date().addingTimeInterval(TimeInterval($0)) }
    }
    #endif
}
