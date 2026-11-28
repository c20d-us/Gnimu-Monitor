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

/// What may be typed to a device's Console, in the form it is sent.
nonisolated enum ConsoleCommandText {
    /// The longest command a device echoes in full.
    static let maxBytes = 32

    enum Rejection: Error, Equatable {
        case empty
        case tooLong
        case notPlainText

        var message: String {
            switch self {
            case .empty:        return "Type a command first."
            case .tooLong:      return "A command can be at most \(ConsoleCommandText.maxBytes) characters."
            case .notPlainText: return "A command can only use plain letters, digits, spaces and punctuation."
            }
        }
    }

    /// The command as it is written to the device: trimmed and upper-cased, so
    /// the device's echo of it can be compared exactly.
    static func prepare(_ typed: String) -> Result<String, Rejection> {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .failure(.empty) }
        if !trimmed.utf8.allSatisfy({ (0x20...0x7E).contains($0) }) { return .failure(.notPlainText) }
        if trimmed.utf8.count > maxBytes { return .failure(.tooLong) }
        return .success(trimmed.uppercased())
    }

    /// The number of live status lines `command` asks for (zero stops them), or
    /// nil if it isn't a number.
    static func liveCount(of command: String) -> Int? {
        guard !command.isEmpty, command.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return Int(command)
    }
}

/// The client's side of the Gnimu protocol's Console: one command at a time,
/// its reply put together from notifications until the end byte. Plain data
/// with the time passed in, so it can be checked without a device or a clock.
///
/// A reply's first line is `> ` and the command it answers. A number starts live
/// status: after its reply, lines marked `> n` follow until there have been that
/// many, they stop coming, or `0` is answered. Anything else that arrives (a
/// late reply, a status line nobody asked for) is ignored.
nonisolated struct ConsoleSession {
    /// The byte every reply ends with.
    static let endByte: UInt8 = 0x04
    /// The device refuses commands closer together than half a second; this
    /// leaves a margin for the link's own timing.
    static let commandSpacing: TimeInterval = 0.6
    /// How long the device may send nothing before a command is given up on.
    static let silenceTimeout: TimeInterval = 3
    /// The longest a command may take altogether, however much arrives.
    static let replyTimeout: TimeInterval = 20
    /// How long live status may go without a line before it is taken to be over.
    static let liveSilenceTimeout: TimeInterval = 4
    /// How often a command refused as busy is sent again. Stopping live status
    /// gets more tries, since it can keep colliding with the lines it stops.
    static let busyRetries = 1
    static let stopRetries = 5
    /// More than any reply a device sends; past this the bytes are discarded.
    static let maxReplyBytes = 64 * 1024

    enum Failure: Equatable {
        case timedOut
        case busy
    }

    enum LiveEnd: Equatable {
        /// `0` was answered.
        case stopped
        /// The lines asked for have come, or no more are coming.
        case finished
        /// Not one line followed the reply, whose text may say why.
        case noLines(reply: String)
    }

    enum Event: Equatable {
        /// The reply's text, without its echo line.
        case reply(command: String, text: String)
        case failed(command: String, Failure)
        /// A number was answered: status lines should follow.
        case liveStarted
        case statusLine(String)
        case liveEnded(LiveEnd)
    }

    private struct Live {
        let count: Int
        let reply: String
        var received = 0
        var deadline: TimeInterval
    }

    private struct Pending {
        let command: String
        /// True once written, until its reply or a retry.
        var isSent = false
        var retries = 0
        var silenceDeadline: TimeInterval = 0
        var finalDeadline: TimeInterval = 0
    }

    private var pending: Pending?
    private var live: Live?
    private var buffer = Data()
    private var lastSent: TimeInterval?

    /// The command waiting to be sent or answered.
    var pendingCommand: String? { pending?.command }
    /// True while status lines are expected.
    var isLive: Bool { live != nil }

    /// Takes a command, already in the form it is sent. False if one is still
    /// outstanding.
    mutating func request(_ command: String) -> Bool {
        guard pending == nil else { return false }
        pending = Pending(command: command)
        return true
    }

    /// The bytes to write now, if a command is due to go.
    mutating func dataToSend(at now: TimeInterval) -> Data? {
        guard var p = pending, !p.isSent, now >= earliestSend else { return nil }
        p.isSent = true
        p.silenceDeadline = now + Self.silenceTimeout
        p.finalDeadline = now + Self.replyTimeout
        pending = p
        lastSent = now
        // Whatever is left over belongs to an earlier command, unless it is the
        // start of a status line still arriving.
        if live == nil { buffer.removeAll() }
        return Data(p.command.utf8)
    }

    /// Adds one notification's bytes.
    mutating func receive(_ bytes: Data, at now: TimeInterval) -> [Event] {
        if pending?.isSent == true { pending?.silenceDeadline = now + Self.silenceTimeout }
        var events: [Event] = []
        var rest = bytes[...]
        // Decoded only once a reply is whole: a notification can end in the
        // middle of a character.
        while let end = rest.firstIndex(of: Self.endByte) {
            buffer.append(contentsOf: rest[..<end])
            rest = rest[rest.index(after: end)...]
            let reply = String(decoding: buffer, as: UTF8.self)
            buffer.removeAll()
            events += take(reply, at: now)
        }
        buffer.append(contentsOf: rest)
        if buffer.count > Self.maxReplyBytes { buffer.removeAll() }
        return events
    }

    /// Gives up on a command that has waited too long, or on status lines that
    /// have stopped coming.
    mutating func expire(at now: TimeInterval) -> Event? {
        if let p = pending, p.isSent, now >= p.silenceDeadline || now >= p.finalDeadline {
            buffer.removeAll()
            return fail(p.command, .timedOut)
        }
        // While a command is outstanding, its own deadlines apply.
        if pending == nil, let l = live, now >= l.deadline {
            live = nil
            buffer.removeAll()
            return .liveEnded(l.received == 0 ? .noLines(reply: l.reply) : .finished)
        }
        return nil
    }

    /// When something next needs doing: a command to send or give up on, or
    /// status lines to stop waiting for.
    var nextDeadline: TimeInterval? {
        if let p = pending {
            return p.isSent ? min(p.silenceDeadline, p.finalDeadline) : earliestSend
        }
        return live?.deadline
    }

    /// Forgets everything, for a new connection.
    mutating func reset() {
        pending = nil
        live = nil
        buffer.removeAll()
        lastSent = nil
    }

    private var earliestSend: TimeInterval {
        lastSent.map { $0 + Self.commandSpacing } ?? 0
    }

    private mutating func fail(_ command: String, _ failure: Failure) -> Event {
        pending = nil
        // A stop that failed leaves nothing worth waiting for.
        if ConsoleCommandText.liveCount(of: command) == 0 { live = nil }
        return .failed(command: command, failure)
    }

    private mutating func take(_ reply: String, at now: TimeInterval) -> [Event] {
        let parts = reply.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let echo = parts.first else { return [] }
        var text = parts.count > 1 ? String(parts[1]) : ""
        while text.last?.isNewline == true { text.removeLast() }

        // The lower-case n can't be a command's echo, which is upper-cased.
        if echo == "> n" { return takeStatusLine(text, at: now) }

        guard var p = pending, p.isSent, echo == "> \(p.command)" else { return [] }
        let count = ConsoleCommandText.liveCount(of: p.command)

        if text == "busy" {
            let limit = count == 0 ? Self.stopRetries : Self.busyRetries
            if p.retries >= limit { return [fail(p.command, .busy)] }
            // Again, after the usual spacing.
            p.retries += 1
            p.isSent = false
            pending = p
            return []
        }
        pending = nil
        guard let count else { return [.reply(command: p.command, text: text)] }
        if count == 0 {
            live = nil
            return [.liveEnded(.stopped)]
        }
        live = Live(count: count, reply: text, deadline: now + Self.liveSilenceTimeout)
        return [.liveStarted]
    }

    private mutating func takeStatusLine(_ line: String, at now: TimeInterval) -> [Event] {
        guard var l = live else { return [] }
        l.received += 1
        l.deadline = now + Self.liveSilenceTimeout
        if l.received >= l.count {
            live = nil
            return [.statusLine(line), .liveEnded(.finished)]
        }
        live = l
        return [.statusLine(line)]
    }
}
