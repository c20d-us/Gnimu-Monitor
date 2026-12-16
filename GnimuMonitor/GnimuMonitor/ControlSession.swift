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

/// The Console's `S` reply: whether the device keeps a bond for this phone,
/// whether it is taking new bonds, and how many it holds. The line has fixed
/// wording, such as
/// `not bonded - bonding window open for 87 s, 1 of 3 bonds kept`.
nonisolated struct BondStatus: Equatable, Sendable {
    /// The device's side of the bond. The phone may have deleted its own half.
    var isBonded: Bool
    /// Seconds left in the bonding window when the reply was written; nil when
    /// the window is closed.
    var windowSeconds: Int?
    /// Bonds the device holds, and the most it can hold. Nil if not said.
    var bondsKept: Int?
    var maxBonds: Int?

    var isWindowOpen: Bool { windowSeconds != nil }

    /// False only when the device says every bond slot is taken.
    var hasRoom: Bool {
        guard let kept = bondsKept, let most = maxBonds else { return true }
        return kept < most
    }

    /// The status in `text`, the reply without its echo line. Nil if it isn't
    /// a bond status a BLE client gets (one with the bond part).
    static func parse(_ text: String) -> BondStatus? {
        guard let line = text.split(whereSeparator: \.isNewline).first?
            .trimmingCharacters(in: .whitespaces) else { return nil }

        let isBonded: Bool
        let rest: Substring
        if line.hasPrefix("bonded - ") {
            isBonded = true
            rest = line.dropFirst("bonded - ".count)
        } else if line.hasPrefix("not bonded - ") {
            isBonded = false
            rest = line.dropFirst("not bonded - ".count)
        } else {
            return nil
        }

        var status = BondStatus(isBonded: isBonded)
        if let match = rest.firstMatch(of: /open for (\d+) s/) {
            status.windowSeconds = Int(match.1)
        } else if !rest.contains("closed") {
            return nil
        }
        if let match = rest.firstMatch(of: /(\d+) of (\d+) bonds kept/) {
            status.bondsKept = Int(match.1)
            status.maxBonds = Int(match.2)
        }
        return status
    }
}

/// What a Control command's reply says. `busy` is dealt with by the session.
nonisolated enum ControlResult: Equatable, Sendable {
    case ok
    /// Send the same command again within ten seconds to go ahead.
    case confirm
    /// Refused. The reason is for people; act only on the fact of refusal.
    case error(String)

    static func parse(_ text: String) -> ControlResult {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed == "ok" { return .ok }
        if trimmed == "confirm" { return .confirm }
        if trimmed.hasPrefix("error") {
            return .error(trimmed.dropFirst("error".count).trimmingCharacters(in: .whitespaces))
        }
        // Not one of the protocol's results: treat it as a refusal and show it.
        return .error(trimmed)
    }
}

/// The client's side of the Gnimu protocol's Control: one command at a time,
/// written as text, answered by a reply framed as on the Console. Plain data with
/// the time passed in, like `ConsoleSession`.
nonisolated struct ControlSession {
    /// The device's half-second rule, with a margin. Counted apart from the
    /// Console's.
    static let commandSpacing: TimeInterval = ConsoleSession.commandSpacing
    /// Control replies are one short line: anything slower has gone astray.
    static let replyTimeout: TimeInterval = 5
    /// How often a command refused as busy is sent again.
    static let busyRetries = 2

    enum Failure: Equatable {
        case timedOut
        case busy
    }

    enum Event: Equatable {
        case result(command: String, ControlResult)
        case failed(command: String, Failure)
    }

    private struct Pending {
        let command: String
        var isSent = false
        var retries = 0
        var deadline: TimeInterval = 0
    }

    private var pending: Pending?
    private var buffer = Data()
    private var lastSent: TimeInterval?

    var pendingCommand: String? { pending?.command }

    /// Takes a command, in the form it is sent. False if one is still outstanding.
    mutating func request(_ command: String) -> Bool {
        guard pending == nil else { return false }
        pending = Pending(command: command)
        return true
    }

    mutating func dataToSend(at now: TimeInterval) -> Data? {
        guard var p = pending, !p.isSent, now >= earliestSend else { return nil }
        p.isSent = true
        p.deadline = now + Self.replyTimeout
        pending = p
        lastSent = now
        buffer.removeAll()
        return Data(p.command.utf8)
    }

    mutating func receive(_ bytes: Data, at now: TimeInterval) -> [Event] {
        var events: [Event] = []
        var rest = bytes[...]
        while let end = rest.firstIndex(of: ConsoleSession.endByte) {
            buffer.append(contentsOf: rest[..<end])
            rest = rest[rest.index(after: end)...]
            let reply = String(decoding: buffer, as: UTF8.self)
            buffer.removeAll()
            if let event = take(reply) { events.append(event) }
        }
        buffer.append(contentsOf: rest)
        if buffer.count > 4096 { buffer.removeAll() }
        return events
    }

    mutating func expire(at now: TimeInterval) -> Event? {
        guard let p = pending, p.isSent, now >= p.deadline else { return nil }
        pending = nil
        buffer.removeAll()
        return .failed(command: p.command, .timedOut)
    }

    var nextDeadline: TimeInterval? {
        guard let p = pending else { return nil }
        return p.isSent ? p.deadline : earliestSend
    }

    mutating func reset() {
        pending = nil
        buffer.removeAll()
        lastSent = nil
    }

    private var earliestSend: TimeInterval {
        lastSent.map { $0 + Self.commandSpacing } ?? 0
    }

    private mutating func take(_ reply: String) -> Event? {
        let parts = reply.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let echo = parts.first, var p = pending, p.isSent,
              // The device upper-cases its echo; a profile name is sent as listed.
              echo.uppercased() == "> \(p.command.uppercased())" else { return nil }
        let text = parts.count > 1 ? String(parts[1]) : ""

        if text.trimmingCharacters(in: .whitespacesAndNewlines) == "busy" {
            if p.retries >= Self.busyRetries {
                pending = nil
                return .failed(command: p.command, .busy)
            }
            p.retries += 1
            p.isSent = false
            pending = p
            return nil
        }
        pending = nil
        return .result(command: p.command, ControlResult.parse(text))
    }
}

/// A Control command as the app presents it. Device info lists commands as the
/// text sent, such as `"R"` or `"PROFILE obd2"`.
nonisolated enum ControlCommand: Equatable, Sendable {
    case restart
    case systemOff
    case clearCounters
    case allowAnotherPhone
    case forgetOtherPhones
    /// Drop the locked IMU trim and measure a new one at the next stop.
    case retrim
    /// Erase the GNSS receiver's saved settings and satellite data, then restart.
    case resetGNSS
    case profile(String)
    case other(String)

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let words = trimmed.split(separator: " ", maxSplits: 1)
        switch words.first?.uppercased() {
        case "R" where words.count == 1: self = .restart
        case "O" where words.count == 1: self = .systemOff
        case "C" where words.count == 1: self = .clearCounters
        case "B" where words.count == 1: self = .allowAnotherPhone
        case "U" where words.count == 1: self = .forgetOtherPhones
        case "T" where words.count == 1: self = .retrim
        case "G" where words.count == 1: self = .resetGNSS
        case "PROFILE" where words.count == 2: self = .profile(String(words[1]))
        default: self = .other(trimmed)
        }
    }

    var title: String {
        switch self {
        case .restart:           return "Restart"
        case .systemOff:         return "Turn Off"
        case .clearCounters:     return "Clear Counters"
        case .allowAnotherPhone: return "Pair Another Device"
        case .forgetOtherPhones: return "Forget Other Devices"
        case .retrim:            return "Re-trim IMU"
        case .resetGNSS:         return "Reset GNSS"
        case .profile(let name): return "Profile \(name)"
        case .other(let text):   return text
        }
    }

    /// Ends the connection when it succeeds (a profile only if it changes the
    /// binding), so a capture in progress would be cut short.
    var mayEndConnection: Bool {
        switch self {
        case .restart, .systemOff, .resetGNSS, .profile: return true
        default: return false
        }
    }

    /// Would spoil a capture in progress: one that ends the connection, or a
    /// re-trim, which changes the IMU's zero partway through it.
    var disturbsRecording: Bool { mayEndConnection || self == .retrim }
}
