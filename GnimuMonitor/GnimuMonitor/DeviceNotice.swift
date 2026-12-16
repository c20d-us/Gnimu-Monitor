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

/// A message about a connection that ended for a reason the app knows, shown
/// on the picker: one the app ended on purpose, so a restart or shutdown doesn't
/// look like a crash, or one the device refused for want of a pairing.
nonisolated struct DeviceNotice: Equatable {
    enum Reason: Equatable {
        case restart
        case shutdown
        /// A vehicle profile was bound, which restarts the device.
        case profile(String)
        /// The device has forgotten this phone's bond, but the phone hasn't.
        case pairingRemoved
    }

    let reason: Reason
    let deviceName: String?

    init(reason: Reason, deviceName: String?) {
        self.reason = reason
        self.deviceName = deviceName
    }

    /// The notice for a Control command that ended the connection, if it's one
    /// that does.
    init?(control command: ControlCommand, deviceName: String?) {
        switch command {
        case .restart, .resetGNSS: self.init(reason: .restart, deviceName: deviceName)
        case .systemOff:         self.init(reason: .shutdown, deviceName: deviceName)
        case .profile(let name): self.init(reason: .profile(name), deviceName: deviceName)
        default:                 return nil
        }
    }

    var message: String {
        let subject = deviceName ?? "The device"
        switch reason {
        case .restart:
            return "\(subject) is restarting. It will reappear in the list once it is advertising again."
        case .shutdown:
            return "\(subject) has shut down. Power-cycle it or wake it to bring it back."
        case .profile(let name):
            return "\(subject) is restarting with profile \(name). It will reappear in the list once it is advertising again."
        case .pairingRemoved:
            #if os(macOS)
            let fix = "In System Settings → Bluetooth, remove the device"
            #else
            let fix = "In Settings → Bluetooth, tap ⓘ beside the device and choose Forget This Device"
            #endif
            return "\(subject) no longer has this pairing, so it refused the connection. \(fix), then connect again."
        }
    }

    var systemImage: String {
        switch reason {
        case .shutdown: return "power"
        case .pairingRemoved: return "lock.slash"
        default: return "arrow.clockwise"
        }
    }

    /// Whether the notice goes by itself: a restarted device is back within
    /// seconds, but a lost pairing needs the user to act.
    var expires: Bool { reason != .pairingRemoved }
}
