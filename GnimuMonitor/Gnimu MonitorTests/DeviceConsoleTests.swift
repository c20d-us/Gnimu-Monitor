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

/// A console on a connected device, with a clock the test moves and a record of
/// what was written.
@MainActor
private final class Bench {
    var now: TimeInterval = 0
    var written: [String] = []
    private(set) lazy var console = DeviceConsole(clock: { [unowned self] in now },
                                                  schedulesWakes: false)

    init() {
        console.beginConnection(deviceName: "Gnimu-CAN 1234567890")
        console.attach { [unowned self] in written.append(String(decoding: $0, as: UTF8.self)) }
    }

    func answer(_ text: String) {
        console.receive(Data("> \(written.last ?? "")\n\(text)\n".utf8) + Data([0x04]))
    }

    /// Lets time pass, then does what is due.
    func wait(_ seconds: TimeInterval) {
        now += seconds
        console.advance()
    }
}

@MainActor
struct DeviceConsoleTests {

    @Test func choosingAnEmptySlotFetchesIt() {
        let bench = Bench()
        bench.console.choose(.version)
        #expect(bench.written == ["V"])
        bench.answer("0.1.0")
        #expect(bench.console.visibleReply?.text == "0.1.0")
        #expect(bench.console.canSend)
    }

    @Test func aFilledSlotIsShownAndOnlyRefetchedWhenChosenAgain() {
        let bench = Bench()
        bench.console.choose(.version)
        bench.answer("v")
        bench.wait(1)
        bench.console.choose(.report)
        bench.answer("d")
        bench.wait(1)
        bench.console.choose(.version)
        #expect(bench.written == ["V", "D"])
        #expect(bench.console.visibleReply?.text == "v")
        bench.console.choose(.version)
        #expect(bench.written == ["V", "D", "V"])
    }

    @Test func aTypedCommandGoesToItsSlotOrCustom() {
        let bench = Bench()
        #expect(bench.console.send(typed: "d"))
        #expect(bench.console.selected == .report)
        bench.answer("report")
        bench.wait(1)
        #expect(bench.console.send(typed: "e 5"))
        #expect(bench.console.selected == .custom)
        bench.answer("five")
        #expect(bench.console.visibleReply?.command == "E 5")
        #expect(bench.console.replies[.events] == nil)
    }

    @Test func nothingElseIsSentWhileWaiting() {
        let bench = Bench()
        bench.console.choose(.report)
        bench.console.choose(.version)
        #expect(!bench.console.send(typed: "P"))
        #expect(bench.written == ["D"])
    }

    @Test func aMissingReplyIsReported() {
        let bench = Bench()
        bench.console.choose(.report)
        bench.wait(ConsoleSession.silenceTimeout)
        #expect(bench.console.errorMessage == "No reply to D. Try again.")
        #expect(bench.console.canSend)
    }

    @Test func busyIsRetriedWithoutBotheringTheUser() {
        let bench = Bench()
        bench.console.choose(.report)
        bench.answer("busy")
        bench.wait(ConsoleSession.commandSpacing)
        #expect(bench.written == ["D", "D"])
        bench.answer("ok")
        #expect(bench.console.errorMessage == nil)
        #expect(bench.console.visibleReply?.text == "ok")
    }

    @Test func disconnectingKeepsWhatWasFetched() {
        let bench = Bench()
        bench.console.choose(.report)
        bench.answer("kept")
        bench.console.detach()
        #expect(!bench.console.canSend)
        #expect(bench.console.visibleReply?.text == "kept")
        #expect(bench.console.errorMessage == nil)
    }

    @Test func disconnectingMidReplySaysSo() {
        let bench = Bench()
        bench.console.fetchBundle()
        bench.console.detach()
        #expect(bench.console.bundleProgress == nil && bench.console.pendingCommand == nil)
        #expect(bench.console.errorMessage == "Disconnected before the reply arrived.")
    }

    @Test func aNewConnectionStartsEmpty() {
        let bench = Bench()
        bench.console.choose(.report)
        bench.answer("old")
        bench.console.beginConnection(deviceName: "Another")
        #expect(bench.console.replies.isEmpty && bench.console.listedCommands == nil)
    }

    @Test func theDevicesListDecidesTheButtons() {
        #expect(ConsoleSlot.buttons(for: nil) == [.report, .events, .version, .appSetup, .live])
        #expect(ConsoleSlot.buttons(for: ["V", "D", "20", "Z"]) == [.report, .version, .live])
        #expect(ConsoleSlot.buttons(for: ["D", "E 10"]) == [.report])     // "E 10" isn't "E"
        #expect(ConsoleSlot.buttons(for: ["D", "n"]) == [.report])        // the old draft's listing
        #expect(ConsoleSlot.buttons(for: ["D"]) == [.report])
    }

    @Test func allReportsAreGatheredIntoOneFile() throws {
        let bench = Bench()
        bench.console.firmware = "0.1.0"
        bench.console.fetchBundle()
        for text in ["the version", "the setup", "the report", "the events"] {
            bench.answer(text)
            bench.wait(1)
        }
        #expect(bench.written == ["V", "P", "D", "E"])
        #expect(bench.console.bundleProgress == nil)
        let url = try #require(bench.console.bundleURL)
        let file = try String(contentsOf: url, encoding: .utf8)
        #expect(file.contains("Device: Gnimu-CAN 1234567890"))
        #expect(file.contains("Firmware: 0.1.0"))
        #expect(file.contains("=== Version (> V) ===\nthe version"))
        #expect(file.contains("=== App Setup (> P) ===\nthe setup"))
        #expect(file.contains("=== Events (> E) ===\nthe events"))
        #expect(url.lastPathComponent.hasPrefix("Gnimu-CAN-1234567890-console-"))
    }

    @Test func allReportsSkipsCommandsTheDeviceDoesNotList() {
        let bench = Bench()
        bench.console.listedCommands = ["D"]
        bench.console.fetchBundle()
        bench.answer("only")
        #expect(bench.written == ["D"])
        #expect(bench.console.bundleURL != nil)
    }

    @Test func allReportsStopAtTheFirstFailure() {
        let bench = Bench()
        bench.console.fetchBundle()
        bench.answer("the version")
        bench.wait(1)
        bench.wait(ConsoleSession.silenceTimeout)
        #expect(bench.console.bundleProgress == nil && bench.console.bundleURL == nil)
        #expect(bench.console.errorMessage != nil)
        #expect(bench.console.replies[.version]?.text == "the version")
    }
}

/// A bench with a live run going and one line received.
@MainActor
private func liveBench() -> Bench {
    let bench = Bench()
    bench.console.choose(.live)
    bench.answer("status line once a second")
    bench.wait(1)
    bench.statusLine("RT: 1s")
    return bench
}

private extension Bench {
    func statusLine(_ text: String) {
        console.receive(Data("> n\n\(text)\n".utf8) + Data([0x04]))
    }
}

@MainActor
struct DeviceConsoleLiveTests {

    @Test func theLiveButtonStartsABoundedRun() {
        let bench = liveBench()
        #expect(bench.written == ["60"])
        #expect(bench.console.isLive)
        #expect(bench.console.visibleText == "RT: 1s")
        #expect(bench.console.errorMessage == nil)
    }

    @Test func choosingLiveAgainStopsIt() {
        let bench = liveBench()
        bench.console.choose(.live)
        #expect(bench.written == ["60", "0"])
        #expect(!bench.console.isLive)
        bench.answer("status line off")
        #expect(bench.console.canSend)
        #expect(bench.console.visibleText == "RT: 1s")
    }

    @Test func anotherCommandStopsTheRunFirst() {
        let bench = liveBench()
        bench.console.choose(.version)
        #expect(bench.written == ["60", "0"])
        bench.answer("status line off")
        bench.wait(ConsoleSession.commandSpacing)
        #expect(bench.written == ["60", "0", "V"])
        bench.answer("0.1.0")
        #expect(bench.console.visibleReply?.text == "0.1.0")
        #expect(!bench.console.isLive)
    }

    @Test func showingAnAlreadyFetchedSlotStopsTheRun() {
        let bench = Bench()
        bench.console.choose(.version)
        bench.answer("v")
        bench.wait(1)
        bench.console.choose(.live)
        bench.answer("status line once a second")
        bench.wait(1)
        bench.console.choose(.version)
        #expect(bench.written == ["V", "60", "0"])
    }

    @Test func allReportsStopTheRunThenFetch() {
        let bench = liveBench()
        bench.console.fetchBundle()
        for text in ["status line off", "v", "p", "d", "e"] {
            bench.answer(text)
            bench.wait(1)
        }
        #expect(bench.written == ["60", "0", "V", "P", "D", "E"])
        #expect(bench.console.bundleURL != nil)
    }

    @Test func changingViewWhileStoppingDoesNotStrandAllReports() {
        let bench = liveBench()
        bench.console.fetchBundle()
        bench.console.choose(.report)
        bench.console.stopLive()
        for text in ["status line off", "v", "p", "d", "e"] {
            bench.answer(text)
            bench.wait(1)
        }
        #expect(bench.console.bundleProgress == nil && bench.console.bundleURL != nil)
        #expect(bench.console.canSend)
    }

    @Test func stoppingBeforeTheRunStartsStopsItOnceItHas() {
        let bench = Bench()
        bench.console.choose(.live)
        bench.console.stopLive()
        #expect(!bench.console.isLive)
        bench.wait(0.7)
        bench.answer("status line once a second")
        bench.console.advance()
        #expect(bench.written == ["60", "0"])
    }

    @Test func aTypedNumberRunsInTheLiveView() {
        let bench = Bench()
        #expect(bench.console.send(typed: "5"))
        #expect(bench.console.selected == .live && bench.console.isLive)
        #expect(bench.written == ["5"])
    }

    @Test func aNewRunStartsWithNoLines() {
        let bench = liveBench()
        bench.console.choose(.live)
        bench.answer("status line off")
        bench.wait(1)
        bench.console.choose(.live)
        #expect(bench.console.liveLines.isEmpty)
        #expect(bench.written.last == "60")
    }

    @Test func onlyTheNewestLinesAreKept() {
        let bench = Bench()
        bench.console.send(typed: "1000")
        bench.answer("status line once a second")
        for i in 1...(DeviceConsole.maxLiveLines + 5) { bench.statusLine("line \(i)") }
        #expect(bench.console.liveLines.count == DeviceConsole.maxLiveLines)
        #expect(bench.console.liveLines.first?.text == "line 6")
    }

    @Test func disconnectingKeepsTheLinesWithoutComplaint() {
        let bench = liveBench()
        bench.console.detach()
        #expect(!bench.console.isLive)
        #expect(bench.console.visibleText == "RT: 1s")
        #expect(bench.console.errorMessage == nil)
    }
}

@MainActor
struct DeviceConsoleQuietTests {

    /// A console that records the replies it hands on.
    private func quietBench() -> (Bench, () -> [String]) {
        let bench = Bench()
        var heard: [String] = []
        bench.console.onReply = { command, text in heard.append("\(command): \(text)") }
        return (bench, { heard })
    }

    @Test func aQuietReplyIsHandedOnAndNotShown() {
        let (bench, heard) = quietBench()
        bench.console.requestQuietly("S")
        #expect(bench.written == ["S"])
        bench.answer("bonded - bonding window closed, 1 of 3 bonds kept")
        #expect(heard() == ["S: bonded - bonding window closed, 1 of 3 bonds kept"])
        #expect(bench.console.replies.isEmpty)
        #expect(bench.console.selected == .report)
        #expect(bench.console.canSend)
    }

    @Test func aQuietCommandWaitsForTheOneInProgress() {
        let (bench, heard) = quietBench()
        bench.console.choose(.version)
        bench.console.requestQuietly("S")
        #expect(bench.written == ["V"])
        bench.answer("v")
        bench.wait(1)
        #expect(bench.written == ["V", "S"])
        bench.answer("not bonded - bonding window closed, 0 of 3 bonds kept")
        #expect(heard().count == 2)
        #expect(bench.console.replies[.version]?.text == "v")
    }

    @Test func aQuietCommandWaitsUntilAttached() {
        let console = DeviceConsole(clock: { 0 }, schedulesWakes: false)
        console.beginConnection(deviceName: nil)
        var written: [String] = []
        console.requestQuietly("S")
        console.attach { written.append(String(decoding: $0, as: UTF8.self)) }
        #expect(written == ["S"])
    }

    @Test func aQuietCommandThatTimesOutIsReported() {
        let bench = Bench()
        var failed: [String] = []
        bench.console.onQuietFailure = { failed.append($0) }
        bench.console.requestQuietly("S")
        bench.wait(ConsoleSession.silenceTimeout + 0.1)
        #expect(failed == ["S"])
        #expect(bench.console.errorMessage == nil)
    }

    @Test func aTypedSIsShownAndHandedOn() {
        let (bench, heard) = quietBench()
        bench.console.send(typed: "s")
        bench.answer("bonded - bonding window closed, 1 of 3 bonds kept")
        #expect(heard().count == 1)
        #expect(bench.console.replies[.custom] != nil)
    }
}
