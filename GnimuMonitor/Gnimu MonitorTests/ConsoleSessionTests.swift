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
import Testing
@testable import Gnimu_Monitor

/// A reply as the device sends it: the echo line, the text, the end byte.
private func reply(_ command: String, _ text: String) -> Data {
    Data("> \(command)\n\(text)\n".utf8) + Data([0x04])
}

/// A session with `command` requested and written at time zero.
private func sent(_ command: String) -> ConsoleSession {
    var session = ConsoleSession()
    _ = session.request(command)
    _ = session.dataToSend(at: 0)
    return session
}

struct ConsoleCommandTextTests {

    @Test(arguments: [("d", "D"), (" e 20 \n", "E 20"), ("V", "V"), ("0", "0"), ("help me", "HELP ME")])
    func aCommandIsTrimmedAndUpperCased(typed: String, command: String) {
        #expect(ConsoleCommandText.prepare(typed) == .success(command))
    }

    @Test func numbersAreRecognisedAsLiveStatus() {
        #expect(ConsoleCommandText.liveCount(of: "60") == 60)
        #expect(ConsoleCommandText.liveCount(of: "007") == 7)
        #expect(ConsoleCommandText.liveCount(of: "0") == 0)
        #expect(ConsoleCommandText.liveCount(of: "E 20") == nil)
        #expect(ConsoleCommandText.liveCount(of: "-1") == nil)
        #expect(ConsoleCommandText.liveCount(of: String(repeating: "9", count: 32)) == nil)
    }

    @Test func emptyLongAndNonASCIIInputAreRefused() {
        #expect(ConsoleCommandText.prepare("  ") == .failure(.empty))
        #expect(ConsoleCommandText.prepare(String(repeating: "x", count: 33)) == .failure(.tooLong))
        #expect(ConsoleCommandText.prepare("é") == .failure(.notPlainText))
        #expect(ConsoleCommandText.prepare("a\nb") == .failure(.notPlainText))
    }
}

struct ConsoleSessionTests {

    @Test func aRequestedCommandIsWrittenOnce() {
        var session = ConsoleSession()
        let taken = session.request("D")
        let first = session.dataToSend(at: 0)
        let second = session.dataToSend(at: 5)
        #expect(taken)
        #expect(first == Data("D".utf8) && second == nil)
    }

    @Test func onlyOneCommandIsOutstanding() {
        var session = sent("D")
        let taken = session.request("V")
        #expect(!taken)
        #expect(session.pendingCommand == "D")
    }

    @Test func aReplyLosesItsEchoLineAndEndByte() {
        var session = sent("D")
        let events = session.receive(reply("D", "one\ntwo"), at: 0.1)
        #expect(events == [.reply(command: "D", text: "one\ntwo")])
        #expect(session.pendingCommand == nil)
    }

    @Test func aReplyIsAssembledFromNotificationsThatSplitCharacters() {
        var session = sent("D")
        let whole = reply("D", "max μs ✅")
        var events: [ConsoleSession.Event] = []
        for byte in whole { events += session.receive(Data([byte]), at: 0.1) }
        #expect(events == [.reply(command: "D", text: "max μs ✅")])
    }

    @Test func aReplyToSomethingElseIsIgnored() {
        var session = sent("E 20")
        let events = session.receive(reply("n", "RT: 5s"), at: 0.1)
        #expect(events.isEmpty)
        let events2 = session.receive(reply("E", "all of it"), at: 0.2)
        #expect(events2.isEmpty)
        let events3 = session.receive(reply("E 20", "twenty"), at: 0.3)
        #expect(events3 == [.reply(command: "E 20", text: "twenty")])
    }

    @Test func aStrayReplyAndTheAwaitedOneMayShareANotification() {
        var session = sent("V")
        let events = session.receive(reply("n", "RT: 5s") + reply("V", "0.1.0"), at: 0.1)
        #expect(events == [.reply(command: "V", text: "0.1.0")])
    }

    @Test func anUnaskedReplyIsIgnored() {
        var session = ConsoleSession()
        let events = session.receive(reply("D", "late"), at: 0)
        #expect(events.isEmpty)
    }

    @Test func busyIsRetriedOnceAfterTheSpacing() {
        var session = sent("D")
        let events = session.receive(reply("D", "busy"), at: 0.1)
        #expect(events.isEmpty)
        let data = session.dataToSend(at: 0.3)
        #expect(data == nil)
        #expect(session.nextDeadline == ConsoleSession.commandSpacing)
        let data2 = session.dataToSend(at: 0.6)
        #expect(data2 == Data("D".utf8))
        let events2 = session.receive(reply("D", "busy"), at: 0.7)
        #expect(events2 == [.failed(command: "D", .busy)])
        #expect(session.pendingCommand == nil)
    }

    @Test func aReplyAfterTheRetryIsTaken() {
        var session = sent("D")
        _ = session.receive(reply("D", "busy"), at: 0.1)
        _ = session.dataToSend(at: 0.6)
        let events = session.receive(reply("D", "ok"), at: 0.7)
        #expect(events == [.reply(command: "D", text: "ok")])
    }

    @Test func commandsAreSpacedApart() {
        var session = sent("V")
        _ = session.receive(reply("V", "x"), at: 0.1)
        _ = session.request("D")
        let data = session.dataToSend(at: 0.5)
        #expect(data == nil)
        let data2 = session.dataToSend(at: 0.6)
        #expect(data2 != nil)
    }

    @Test func silenceTimesACommandOut() {
        var session = sent("D")
        let expired = session.expire(at: 2.9)
        #expect(expired == nil)
        let expired2 = session.expire(at: 3)
        #expect(expired2 == .failed(command: "D", .timedOut))
        #expect(session.pendingCommand == nil)
    }

    @Test func arrivingBytesPutTheSilenceTimeoutOff() {
        var session = sent("D")
        _ = session.receive(Data("> D\npart".utf8), at: 2.5)
        let expired = session.expire(at: 5)
        #expect(expired == nil)
        let expired2 = session.expire(at: 5.5)
        #expect(expired2 == .failed(command: "D", .timedOut))
    }

    @Test func aCommandCannotRunForEver() {
        var session = sent("D")
        for second in 1...19 { _ = session.receive(reply("n", "line"), at: Double(second)) }
        let expired = session.expire(at: 20)
        #expect(expired == .failed(command: "D", .timedOut))
    }

    @Test func aHalfReplyDoesNotSpoilTheNextCommand() {
        var session = sent("D")
        _ = session.receive(Data("> D\nlost its end".utf8), at: 0.1)
        _ = session.expire(at: 3.1)
        _ = session.request("D")
        _ = session.dataToSend(at: 4)
        let events = session.receive(reply("D", "fresh"), at: 4.1)
        #expect(events == [.reply(command: "D", text: "fresh")])
    }

    @Test func resetForgetsTheCommandAndTheSpacing() {
        var session = sent("D")
        session.reset()
        #expect(session.pendingCommand == nil && session.nextDeadline == nil)
        _ = session.request("V")
        let data = session.dataToSend(at: 0)
        #expect(data != nil)
    }
}

/// A session whose run of `count` status lines has been acknowledged at 0.1 s.
private func live(_ count: String = "60") -> ConsoleSession {
    var session = sent(count)
    _ = session.receive(reply(count, "status line once a second"), at: 0.1)
    return session
}

struct ConsoleLiveStatusTests {

    @Test func aNumbersReplyStartsARun() {
        var session = sent("60")
        let events = session.receive(reply("60", "status line once a second"), at: 0.1)
        #expect(events == [.liveStarted])
        #expect(session.isLive && session.pendingCommand == nil)
    }

    @Test func statusLinesAreDeliveredUntilTheCountIsReached() {
        var session = live("2")
        let first = session.receive(reply("n", "RT: 1s"), at: 1)
        let second = session.receive(reply("n", "RT: 2s"), at: 2)
        let extra = session.receive(reply("n", "RT: 3s"), at: 3)
        #expect(first == [.statusLine("RT: 1s")])
        #expect(second == [.statusLine("RT: 2s"), .liveEnded(.finished)])
        #expect(extra.isEmpty && !session.isLive)
    }

    @Test func silenceEndsARun() {
        var session = live()
        _ = session.receive(reply("n", "RT: 1s"), at: 1)
        let early = session.expire(at: 4.9)
        let ended = session.expire(at: 5)
        #expect(early == nil)
        #expect(ended == .liveEnded(.finished))
    }

    @Test func aRunWithNoLinesReportsTheReply() {
        var session = sent("5000")
        _ = session.receive(reply("5000", "number out of range"), at: 0.1)
        let ended = session.expire(at: 0.1 + ConsoleSession.liveSilenceTimeout)
        #expect(ended == .liveEnded(.noLines(reply: "number out of range")))
    }

    @Test func zeroStopsARunAndStillTakesLinesUntilAnswered() {
        var session = live()
        let taken = session.request("0")
        let data = session.dataToSend(at: 1)
        let line = session.receive(reply("n", "RT: 1s"), at: 1.05)
        let stopped = session.receive(reply("0", "status line off"), at: 1.1)
        let late = session.receive(reply("n", "RT: 2s"), at: 1.2)
        #expect(taken && data == Data("0".utf8))
        #expect(line == [.statusLine("RT: 1s")])
        #expect(stopped == [.liveEnded(.stopped)])
        #expect(late.isEmpty && !session.isLive)
    }

    @Test func aStopSentMidLineKeepsThatLine() {
        var session = live()
        let whole = reply("n", "RT: 1s")
        _ = session.receive(whole.prefix(5), at: 0.9)
        _ = session.request("0")
        _ = session.dataToSend(at: 1)
        let events = session.receive(Data(whole.dropFirst(5)), at: 1.05)
        #expect(events == [.statusLine("RT: 1s")])
    }

    @Test func aBusyStopIsTriedSeveralTimes() {
        var session = live()
        _ = session.request("0")
        var now = 1.0
        for _ in 0..<ConsoleSession.stopRetries {
            _ = session.dataToSend(at: now)
            let events = session.receive(reply("0", "busy"), at: now + 0.1)
            #expect(events.isEmpty)
            now += 1
        }
        _ = session.dataToSend(at: now)
        let last = session.receive(reply("0", "busy"), at: now + 0.1)
        #expect(last == [.failed(command: "0", .busy)])
        #expect(!session.isLive)
    }
}
