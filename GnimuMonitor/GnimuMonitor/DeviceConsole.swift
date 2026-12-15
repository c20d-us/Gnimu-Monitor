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

/// One of the Console views: a command every Gnimu device gives the same
/// meaning, or whatever was typed.
nonisolated enum ConsoleSlot: String, CaseIterable, Identifiable {
    case report, events, version, appSetup, live, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .report:   return "Report"
        case .events:   return "Events"
        case .version:  return "Version"
        case .appSetup: return "App Setup"
        case .live:     return "Live"
        case .custom:   return "Custom"
        }
    }

    /// The command the slot's button sends. Live asks for a number of lines, and
    /// Custom has none of its own.
    var command: String? {
        switch self {
        case .report:   return "D"
        case .events:   return "E"
        case .version:  return "V"
        case .appSetup: return "P"
        case .live, .custom: return nil
        }
    }

    /// Whether a device that lists `commands` in its Device info accepts the
    /// slot's command. Live status is listed as a number, such as `"20"`.
    private func isListed(in commands: [String]) -> Bool {
        if self == .live { return commands.contains { ConsoleCommandText.liveCount(of: $0) != nil } }
        guard let command else { return false }
        return commands.contains(command)
    }

    /// The buttons for a device that lists `commands` as its Console commands.
    /// A device that lists none is offered them all.
    static func buttons(for commands: [String]?) -> [ConsoleSlot] {
        allCases.filter { slot in
            guard slot != .custom else { return false }
            return commands.map { slot.isListed(in: $0) } ?? true
        }
    }

    /// Where the reply to `command` is shown.
    static func showing(_ command: String) -> ConsoleSlot {
        if ConsoleCommandText.liveCount(of: command) != nil { return .live }
        return allCases.first { $0.command == command } ?? .custom
    }
}

/// The latest reply shown in a slot.
nonisolated struct ConsoleReplyRecord: Equatable {
    let command: String
    let text: String
    let date: Date
}

/// One live status line, as the device wrote it.
nonisolated struct ConsoleLiveLine: Identifiable, Equatable {
    let id: Int
    let text: String
}

/// Several replies gathered into one text, to be shared as a file.
nonisolated struct ConsoleBundle {
    struct Section: Equatable {
        let title: String
        let command: String
        let text: String
    }

    /// The commands a bundle gathers, in the order they appear in it: the event
    /// log last, being much the longest.
    static let slots: [ConsoleSlot] = [.version, .appSetup, .report, .events]

    let date: Date
    let deviceName: String?
    let firmware: String?
    let appVersion: String
    let sections: [Section]

    var text: String {
        var lines = ["Gnimu Monitor console report",
                     "Time: \(date.formatted(.iso8601))"]
        if let deviceName { lines.append("Device: \(deviceName)") }
        if let firmware { lines.append("Firmware: \(firmware)") }
        lines.append("Monitor: \(appVersion)")
        for section in sections {
            lines += ["", "=== \(section.title) (> \(section.command)) ===", section.text]
        }
        return lines.joined(separator: "\n") + "\n"
    }

    var fileName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let device = (deviceName ?? "Gnimu")
            .map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "-" }
        return "\(String(device))-console-\(f.string(from: date)).txt"
    }
}

/// The connected device's Console: what has been asked, what came back, and the
/// command in progress. BLEManager hands it the bytes and a way to write; it
/// keeps what it has fetched after a disconnect, so a report can still be read
/// and shared.
final class DeviceConsole: ObservableObject {
    /// The lines the Live button asks for, so a forgotten run ends by itself.
    static let liveRunLength = 60
    /// The most status lines kept.
    static let maxLiveLines = 300

    /// True while connected to a device whose Console is ready for commands.
    @Published private(set) var isReady = false
    /// The commands the device lists in its Device info.
    @Published var listedCommands: [String]?
    @Published private(set) var replies: [ConsoleSlot: ConsoleReplyRecord] = [:]
    @Published var selected: ConsoleSlot = .report
    /// The command waiting for its reply.
    @Published private(set) var pendingCommand: String?
    @Published private(set) var errorMessage: String?
    /// True from asking for live status until it ends or is told to stop.
    @Published private(set) var isLive = false
    /// The current or last live run, oldest first.
    @Published private(set) var liveLines: [ConsoleLiveLine] = []
    /// Which of how many commands "All Reports" is fetching.
    @Published private(set) var bundleProgress: (step: Int, of: Int)?
    /// The file "All Reports" last made.
    @Published private(set) var bundleURL: URL?
    /// Whether the viewer is up, where it covers the screen (iOS).
    @Published var isPresented = false

    @Published private(set) var deviceName: String?
    var firmware: String?

    private var session = ConsoleSession()
    private var write: ((Data) -> Void)?
    private var wake: Task<Void, Never>?
    private var bundleQueue: [ConsoleSlot] = []
    private var bundleSections: [ConsoleBundle.Section] = []
    private var bundleTotal = 0
    /// A command waiting for live status to stop.
    private var queuedCommand: String?
    /// Set when a stop is asked for before the run has started.
    private var stopsWhenStarted = false
    private var nextLineID = 0
    /// Commands the app sends for itself (`S`), whose replies go to `onReply`
    /// rather than a slot. They wait for the Console to be free.
    private var quietQueue: [String] = []
    private var quietPending: String?

    /// Every reply, by command, including those sent quietly.
    var onReply: ((_ command: String, _ text: String) -> Void)?
    /// A quiet command that got no usable reply.
    var onQuietFailure: ((_ command: String) -> Void)?

    private let clock: () -> TimeInterval
    /// False in tests, which move the clock and call `advance` themselves.
    private let schedulesWakes: Bool

    init(clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         schedulesWakes: Bool = true) {
        self.clock = clock
        self.schedulesWakes = schedulesWakes
    }

    var buttons: [ConsoleSlot] { ConsoleSlot.buttons(for: listedCommands) }
    var canSend: Bool { isReady && pendingCommand == nil && bundleProgress == nil }
    var visibleReply: ConsoleReplyRecord? { replies[selected] }
    /// What is on screen, for copying and sharing.
    var visibleText: String? {
        guard selected == .live else { return visibleReply?.text }
        return liveLines.isEmpty ? nil : liveLines.map(\.text).joined(separator: "\n")
    }

    // MARK: - Connection

    /// A new connection: nothing fetched from an earlier one still applies.
    func beginConnection(deviceName: String?) {
        detach()
        session.reset()
        self.deviceName = deviceName
        firmware = nil
        listedCommands = nil
        replies = [:]
        selected = .report
        errorMessage = nil
        bundleURL = nil
        liveLines = []
    }

    /// The device is listening: commands can be written.
    func attach(write: @escaping (Data) -> Void) {
        self.write = write
        isReady = true
        if !quietQueue.isEmpty { advance() }
    }

    /// The connection is gone. What was fetched stays.
    func detach() {
        // A live run just ends: its lines are already here.
        let awaitsReply = pendingCommand.map { ConsoleCommandText.liveCount(of: $0) == nil } ?? false
        let interrupted = awaitsReply || bundleProgress != nil
        write = nil
        isReady = false
        session.reset()
        queuedCommand = nil
        stopsWhenStarted = false
        let unanswered = quietQueue + (quietPending.map { [$0] } ?? [])
        quietQueue = []
        quietPending = nil
        endBundle()
        sync()
        for command in unanswered { onQuietFailure?(command) }
        wake?.cancel()
        wake = nil
        if interrupted { errorMessage = "Disconnected before the reply arrived." }
    }

    func receive(_ bytes: Data) {
        handle(session.receive(bytes, at: clock()))
        advance()
    }

    // MARK: - Commands

    /// A slot's button: shows what it holds, and fetches if it holds nothing or
    /// was already showing. Live's starts a run, or stops the one going. Moving
    /// to another slot stops live status.
    func choose(_ slot: ConsoleSlot) {
        let again = selected == slot
        selected = slot
        errorMessage = nil
        if slot == .live {
            if isLive {
                if again { stopLive() }
            } else if canSend, again || liveLines.isEmpty {
                start(String(Self.liveRunLength))
            }
        } else if let command = slot.command, canSend, again || replies[slot] == nil {
            start(command)
        } else {
            stopLive()
        }
    }

    /// Tells the device to stop sending status lines, if it is or is about to.
    func stopLive() {
        if let pending = session.pendingCommand {
            if (ConsoleCommandText.liveCount(of: pending) ?? 0) > 0 { stopsWhenStarted = true }
            sync()
        } else if session.isLive {
            request("0")
            advance()
        }
    }

    /// Sends a typed command. False if it wasn't sent.
    @discardableResult
    func send(typed: String) -> Bool {
        guard canSend else { return false }
        switch ConsoleCommandText.prepare(typed) {
        case .failure(let rejection):
            errorMessage = rejection.message
            return false
        case .success(let command):
            errorMessage = nil
            selected = ConsoleSlot.showing(command)
            start(command)
            return true
        }
    }

    /// Fetches every bundle command the device offers, then writes them to one
    /// file for sharing.
    func fetchBundle() {
        guard canSend else { return }
        let offered = buttons
        let slots = ConsoleBundle.slots.filter(offered.contains)
        guard let first = slots.first, let command = first.command else { return }
        errorMessage = nil
        bundleURL = nil
        bundleQueue = Array(slots.dropFirst())
        bundleSections = []
        bundleTotal = slots.count
        bundleProgress = (1, slots.count)
        start(command)
    }

    /// Sends `command` for the app's own use, once the Console is free: its
    /// reply goes to `onReply` and isn't shown. Not while live status runs.
    func requestQuietly(_ command: String) {
        guard quietPending != command, !quietQueue.contains(command) else { return }
        quietQueue.append(command)
        if isReady { advance() }
    }

    /// Does whatever is due: gives up on a late reply, sends a waiting command.
    func advance() {
        if let event = session.expire(at: clock()) { handle([event]) }
        if isReady, !quietQueue.isEmpty, session.pendingCommand == nil, !session.isLive,
           bundleProgress == nil, queuedCommand == nil {
            let command = quietQueue.removeFirst()
            if session.request(command) { quietPending = command }
        }
        if let data = session.dataToSend(at: clock()) { write?(data) }
        sync()
        scheduleWake()
    }

    private func start(_ command: String) {
        request(command)
        advance()
    }

    /// Queues `command` in the session, stopping live status first so that its
    /// lines don't collide with the reply.
    private func request(_ command: String) {
        let count = ConsoleCommandText.liveCount(of: command)
        if session.isLive, count != 0 {
            if session.request("0") { queuedCommand = command }
        } else if session.request(command), (count ?? 0) > 0 {
            liveLines = []
            stopsWhenStarted = false
        }
    }

    /// Publishes where the session stands.
    private func sync() {
        let pending = session.pendingCommand
        if pendingCommand != pending { pendingCommand = pending }
        let starting = (pending.flatMap(ConsoleCommandText.liveCount(of:)) ?? 0) > 0
        let stopping = pending.flatMap(ConsoleCommandText.liveCount(of:)) == 0
        let live = !stopping && !stopsWhenStarted && (starting || session.isLive)
        if isLive != live { isLive = live }
    }

    private func scheduleWake() {
        wake?.cancel()
        wake = nil
        guard schedulesWakes, let deadline = session.nextDeadline else { return }
        let delay = max(deadline - clock(), 0)
        wake = Task { [weak self] in
            // A touch late, so the deadline has certainly passed.
            try? await Task.sleep(for: .seconds(delay + 0.02))
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func handle(_ events: [ConsoleSession.Event]) {
        for event in events {
            switch event {
            case .reply(let command, let text):
                onReply?(command, text)
                if command == quietPending {
                    quietPending = nil
                    continue
                }
                let slot = ConsoleSlot.showing(command)
                replies[slot] = ConsoleReplyRecord(command: command, text: text, date: Date())
                continueBundle(slot: slot, command: command, text: text)
            case .failed(let command, let failure):
                if command == quietPending {
                    quietPending = nil
                    onQuietFailure?(command)
                    continue
                }
                endBundle()
                queuedCommand = nil
                stopsWhenStarted = false
                if ConsoleCommandText.liveCount(of: command) == 0 {
                    errorMessage = "Couldn't confirm that live status stopped."
                } else if failure == .busy {
                    errorMessage = "The device is busy. Try again in a moment."
                } else {
                    errorMessage = "No reply to \(command). Try again."
                }
            case .liveStarted:
                if stopsWhenStarted {
                    stopsWhenStarted = false
                    _ = session.request("0")
                }
            case .statusLine(let text):
                liveLines.append(ConsoleLiveLine(id: nextLineID, text: text))
                nextLineID += 1
                if liveLines.count > Self.maxLiveLines {
                    liveLines.removeFirst(liveLines.count - Self.maxLiveLines)
                }
            case .liveEnded(let end):
                if case .noLines(let reply) = end {
                    errorMessage = "No status lines arrived. The device said: \(reply)"
                }
                if end == .stopped, let next = queuedCommand {
                    queuedCommand = nil
                    request(next)
                }
            }
        }
    }

    // MARK: - All reports

    private func continueBundle(slot: ConsoleSlot, command: String, text: String) {
        guard bundleProgress != nil else { return }
        bundleSections.append(.init(title: slot.label, command: command, text: text))
        if let next = bundleQueue.first, let nextCommand = next.command {
            bundleQueue.removeFirst()
            bundleProgress = (bundleTotal - bundleQueue.count, bundleTotal)
            // Not `start`: the caller's `advance` sends it.
            if session.request(nextCommand) { pendingCommand = nextCommand }
            return
        }
        let bundle = ConsoleBundle(date: Date(), deviceName: deviceName, firmware: firmware,
                                   appVersion: Self.appVersion, sections: bundleSections)
        endBundle()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(bundle.fileName)
        do {
            try Data(bundle.text.utf8).write(to: url, options: .atomic)
            bundleURL = url
        } catch {
            errorMessage = "Couldn't write the file: \(error.localizedDescription)"
        }
    }

    private func endBundle() {
        bundleQueue = []
        bundleSections = []
        bundleProgress = nil
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
