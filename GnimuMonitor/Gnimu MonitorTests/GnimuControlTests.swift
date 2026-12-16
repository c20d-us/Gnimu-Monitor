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

private func reply(_ echo: String, _ text: String) -> Data {
    Data("> \(echo)\n\(text)\n".utf8) + Data([0x04])
}

struct BondStatusTests {

    @Test func readsEachPart() {
        let open = BondStatus.parse("not bonded - bonding window open for 87 s, 1 of 3 bonds kept")
        #expect(open == BondStatus(isBonded: false, windowSeconds: 87, bondsKept: 1, maxBonds: 3))
        #expect(open?.isWindowOpen == true)
        #expect(open?.hasRoom == true)

        let bonded = BondStatus.parse("bonded - bonding window closed, 2 of 3 bonds kept\n")
        #expect(bonded == BondStatus(isBonded: true, windowSeconds: nil, bondsKept: 2, maxBonds: 3))
    }

    @Test func aFullStoreHasNoRoom() {
        let full = BondStatus.parse("not bonded - bonding window closed, 3 of 3 bonds kept")
        #expect(full?.hasRoom == false)
        #expect(full?.isWindowOpen == false)
    }

    @Test func refusesTheUSBFormAndOtherText() {
        // Over USB there is no bond part.
        #expect(BondStatus.parse("bonding window closed, 0 of 3 bonds kept") == nil)
        #expect(BondStatus.parse("unrecognised command") == nil)
        #expect(BondStatus.parse("bonded - something else") == nil)
        #expect(BondStatus.parse("") == nil)
    }
}

struct ControlResultTests {

    @Test func readsTheResultWord() {
        #expect(ControlResult.parse("ok") == .ok)
        #expect(ControlResult.parse("confirm\n") == .confirm)
        #expect(ControlResult.parse("error no room for another bond") == .error("no room for another bond"))
        #expect(ControlResult.parse("something new") == .error("something new"))
    }

    @Test func namesListedCommands() {
        #expect(ControlCommand("R") == .restart)
        #expect(ControlCommand("u") == .forgetOtherPhones)
        #expect(ControlCommand("PROFILE bmw-f87") == .profile("bmw-f87"))
        #expect(ControlCommand("PROFILE") == .other("PROFILE"))
        #expect(ControlCommand("X") == .other("X"))
        #expect(ControlCommand.restart.mayEndConnection)
        #expect(!ControlCommand.clearCounters.mayEndConnection)
        #expect(ControlCommand("G") == .resetGNSS && ControlCommand.resetGNSS.mayEndConnection)
        #expect(ControlCommand("T") == .retrim && !ControlCommand.retrim.mayEndConnection)
        #expect(ControlCommand.retrim.disturbsRecording && !ControlCommand.clearCounters.disturbsRecording)
    }
}

struct ControlSessionTests {

    @Test func sendsAndReadsAReply() {
        var session = ControlSession()
        let accepted = session.request("C")
        #expect(accepted)
        do { let got = session.dataToSend(at: 0); #expect(got == Data("C".utf8)) }
        do { let got = session.receive(reply("C", "ok"), at: 0.1); #expect(got == [.result(command: "C", .ok)]) }
        #expect(session.pendingCommand == nil)
    }

    @Test func matchesAnUpperCasedEchoOfAProfile() {
        var session = ControlSession()
        _ = session.request("PROFILE obd2")
        _ = session.dataToSend(at: 0)
        let got = session.receive(reply("PROFILE OBD2", "confirm"), at: 0.1)
        #expect(got == [.result(command: "PROFILE obd2", .confirm)])
    }

    @Test func aReplyMaySpanNotifications() {
        var session = ControlSession()
        _ = session.request("U")
        _ = session.dataToSend(at: 0)
        let whole = reply("U", "confirm")
        do { let got = session.receive(whole.prefix(3), at: 0.1); #expect(got.isEmpty) }
        do { let got = session.receive(whole.dropFirst(3), at: 0.2); #expect(got == [.result(command: "U", .confirm)]) }
    }

    @Test func busyIsSentAgainAfterTheSpacingThenGivenUp() {
        var session = ControlSession()
        _ = session.request("B")
        _ = session.dataToSend(at: 0)
        do { let got = session.receive(reply("B", "busy"), at: 0.1); #expect(got.isEmpty) }
        do { let got = session.dataToSend(at: 0.2); #expect(got == nil) }
        do { let got = session.dataToSend(at: 0.7); #expect(got == Data("B".utf8)) }
        do { let got = session.receive(reply("B", "busy"), at: 0.8); #expect(got.isEmpty) }
        _ = session.dataToSend(at: 1.4)
        do { let got = session.receive(reply("B", "busy"), at: 1.5); #expect(got == [.failed(command: "B", .busy)]) }
    }

    @Test func givesUpWithoutAReply() {
        var session = ControlSession()
        _ = session.request("R")
        _ = session.dataToSend(at: 0)
        do { let got = session.expire(at: 4); #expect(got == nil) }
        do { let got = session.expire(at: 5); #expect(got == .failed(command: "R", .timedOut)) }
    }

    @Test func ignoresAReplyToSomethingElse() {
        var session = ControlSession()
        _ = session.request("C")
        _ = session.dataToSend(at: 0)
        do { let got = session.receive(reply("R", "ok"), at: 0.1); #expect(got.isEmpty) }
        #expect(session.pendingCommand == "C")
    }
}

/// A Control on a connected device that lists `S` and Control commands, with a
/// clock the test moves.
@MainActor
private final class ControlBench {
    var now: TimeInterval = 100
    var written: [String] = []
    var statusAsks = 0
    var notificationRequests = 0
    private(set) lazy var control = GnimuControl(clock: { [unowned self] in now }, schedulesWakes: false)

    init(listed: [String] = ["R", "C", "B", "U", "PROFILE obd2"]) {
        control.beginConnection()
        control.askStatus = { [unowned self] in statusAsks += 1 }
        control.found { [unowned self] in notificationRequests += 1 }
        control.offersStatus = true
        control.listedCommands = listed
    }

    func attach() {
        control.attached { [unowned self] in written.append(String(decoding: $0, as: UTF8.self)) }
    }

    func answer(_ text: String) {
        control.receive(reply(written.last ?? "", text))
    }

    func wait(_ seconds: TimeInterval) {
        now += seconds
        control.advance()
    }
}

private struct FakeError: LocalizedError {
    var errorDescription: String? { "Authentication is insufficient." }
}

@MainActor
struct GnimuControlTests {

    @Test func asksStatusOnceOnConnectWithoutTouchingControl() {
        let bench = ControlBench()
        #expect(bench.statusAsks == 1)
        #expect(bench.notificationRequests == 0)
        #expect(bench.control.isCheckingStatus)
        bench.control.listedCommands = ["R"]
        #expect(bench.statusAsks == 1)
    }

    @Test func noStatusAskWithoutControl() {
        let bench = ControlBench(listed: [])
        #expect(bench.statusAsks == 0)
        #expect(!bench.control.isAvailable)
    }

    @Test func pairingTurnsOnNotificationsThenChecksStatus() {
        let bench = ControlBench()
        bench.control.takeStatus("not bonded - bonding window open for 87 s, 0 of 3 bonds kept")
        #expect(bench.control.canPair)
        bench.control.pair()
        #expect(bench.notificationRequests == 1)
        #expect(bench.control.isPairing)
        bench.attach()
        #expect(bench.statusAsks == 2)
        bench.control.takeStatus("bonded - bonding window closed, 1 of 3 bonds kept")
        #expect(bench.control.isPaired)
        #expect(!bench.control.isPairing)
        #expect(bench.control.message?.isError == false)
    }

    @Test func pairingThatDidNotKeepABondSaysSo() {
        let bench = ControlBench()
        bench.control.takeStatus("not bonded - bonding window open for 2 s, 0 of 3 bonds kept")
        bench.control.pair()
        bench.attach()
        bench.control.takeStatus("not bonded - bonding window closed, 0 of 3 bonds kept")
        #expect(!bench.control.isPaired)
        #expect(bench.control.message?.isError == true)
    }

    @Test func aCancelledPromptEndsPairing() {
        let bench = ControlBench()
        bench.control.takeStatus("not bonded - bonding window open for 60 s, 0 of 3 bonds kept")
        bench.control.pair()
        bench.control.attachFailed(FakeError())
        #expect(!bench.control.isPairing)
        #expect(bench.control.message?.isError == true)
        #expect(bench.statusAsks == 2)
    }

    @Test func pairIsOfferedOnlyWhileTheWindowIsOpen() {
        let bench = ControlBench()
        bench.control.takeStatus("not bonded - bonding window closed, 1 of 3 bonds kept")
        #expect(!bench.control.canPair)
        bench.control.takeStatus("bonded - bonding window closed, 1 of 3 bonds kept")
        #expect(!bench.control.canPair)
    }

    @Test func aCommandWaitsForNotificationsWhenNotYetAttached() {
        let bench = ControlBench()
        bench.control.takeStatus("bonded - bonding window closed, 1 of 3 bonds kept")
        bench.control.send("C")
        #expect(bench.notificationRequests == 1)
        #expect(bench.written.isEmpty)
        #expect(bench.control.pendingCommand == "C")
        bench.attach()
        #expect(bench.written == ["C"])
        bench.answer("ok")
        #expect(bench.control.pendingCommand == nil)
        #expect(bench.control.message?.isError == false)
    }

    @Test func confirmSendsTheSameCommandAgain() {
        let bench = ControlBench()
        bench.attach()
        bench.control.send("U")
        bench.answer("confirm")
        #expect(bench.control.awaitingConfirmation == "U")
        bench.wait(2)
        bench.control.confirm()
        #expect(bench.written == ["U", "U"])
        bench.answer("ok")
        #expect(bench.control.awaitingConfirmation == nil)
        // Forgetting others changes the bond count.
        #expect(bench.statusAsks == 2)
    }

    @Test func aConfirmationLapses() {
        let bench = ControlBench()
        bench.attach()
        bench.control.send("PROFILE obd2")
        bench.answer("confirm")
        bench.wait(GnimuControl.confirmWindow + 0.5)
        #expect(bench.control.awaitingConfirmation == nil)
        bench.control.confirm()
        #expect(bench.written == ["PROFILE obd2"])
    }

    @Test func notBondedMarksTheBondGoneAndChecksAgain() {
        let bench = ControlBench()
        bench.control.takeStatus("bonded - bonding window closed, 1 of 3 bonds kept")
        bench.attach()
        bench.control.send("C")
        bench.answer("error not bonded")
        #expect(!bench.control.isPaired)
        #expect(bench.statusAsks == 2)
    }

    @Test func aRestartExpectsTheDisconnect() {
        let bench = ControlBench()
        bench.attach()
        bench.control.send("R")
        bench.answer("ok")
        bench.now += 0.3
        #expect(bench.control.expectedDisconnect() == .restart)
        #expect(bench.control.expectedDisconnect() == nil)
    }

    @Test func aDisconnectLongAfterIsNotExpected() {
        let bench = ControlBench()
        bench.attach()
        bench.control.send("PROFILE obd2")
        bench.answer("confirm")
        bench.control.confirm()
        bench.wait(1)
        bench.answer("ok")
        bench.now += GnimuControl.disconnectGrace + 1
        #expect(bench.control.expectedDisconnect() == nil)
    }

    @Test func refusalsAreExplained() {
        let bench = ControlBench()
        bench.attach()
        bench.control.send("B")
        bench.answer("error no room for another bond")
        #expect(bench.control.message?.text.contains("Forget Other Devices") == true)
    }

    @Test func aNewConnectionForgetsTheLastOne() {
        let bench = ControlBench()
        bench.control.takeStatus("bonded - bonding window closed, 1 of 3 bonds kept")
        bench.control.beginConnection()
        #expect(bench.control.bondStatus == nil)
        #expect(!bench.control.isAvailable)
    }
}

struct PairingSummaryTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func summary(_ line: String?, isChecking: Bool = false, closesIn: TimeInterval? = nil)
        -> PairingSummary {
        PairingSummary.make(status: line.flatMap(BondStatus.parse), isChecking: isChecking,
                            offersStatus: true, isPaired: false,
                            windowClosesAt: closesIn.map { now.addingTimeInterval($0) }, now: now,
                            me: "this iPhone")
    }

    @Test func eachState() {
        #expect(summary(nil, isChecking: true).text.hasPrefix("Checking"))
        #expect(summary("bonded - bonding window closed, 1 of 3 bonds kept").tone == .good)
        #expect(summary("not bonded - bonding window open for 87 s, 0 of 3 bonds kept", closesIn: 87).text
                .contains("open for 1:27"))
        #expect(summary("not bonded - bonding window open for 87 s, 0 of 3 bonds kept", closesIn: -1).text
                .contains("just closed"))
        #expect(summary("not bonded - bonding window closed, 3 of 3 bonds kept").text
                .contains("Forget Other Devices"))
        #expect(summary("not bonded - bonding window closed, 0 of 3 bonds kept").text
                .contains("Restart the device"))
        #expect(summary("not bonded - bonding window closed, 1 of 3 bonds kept").text
                .contains("Pair Another Device"))
        // The window opens at every power-up, not only with no bonds kept.
        #expect(summary("not bonded - bonding window closed, 1 of 3 bonds kept").text
                .contains("Restart the device"))
    }
}

struct ControlNoticeTests {

    @Test func onlyCommandsThatEndTheConnectionHaveANotice() {
        #expect(DeviceNotice(control: .restart, deviceName: "X")?.reason == .restart)
        #expect(DeviceNotice(control: .profile("bmw-f87"), deviceName: "X")?.reason == .profile("bmw-f87"))
        #expect(DeviceNotice(control: .clearCounters, deviceName: "X") == nil)
        #expect(DeviceNotice(control: .resetGNSS, deviceName: "X")?.reason == .restart)
        #expect(DeviceNotice(control: .retrim, deviceName: "X") == nil)
    }

    @Test func aLostPairingStaysUp() {
        #expect(!DeviceNotice(reason: .pairingRemoved, deviceName: nil).expires)
        #expect(DeviceNotice(reason: .restart, deviceName: nil).expires)
    }
}

@MainActor
struct GnimuControlPairingErrorTests {

    @Test func aKeptPairingWithRefusedNotificationsSaysSo() {
        var now: TimeInterval = 0
        let control = GnimuControl(clock: { now }, schedulesWakes: false)
        control.beginConnection()
        control.askStatus = {}
        control.found {}
        control.offersStatus = true
        control.listedCommands = ["R"]
        control.takeStatus("not bonded - bonding window open for 60 s, 2 of 3 bonds kept")
        control.pair()
        control.attachFailed(FakeError())
        #expect(control.message?.text.hasPrefix("Pairing didn't complete") == true)
        control.takeStatus("bonded - bonding window closed, 3 of 3 bonds kept")
        #expect(control.isPaired)
        #expect(control.message?.text.hasPrefix("Paired, but") == true)
        now += 1
    }
}
