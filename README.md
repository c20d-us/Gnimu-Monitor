<p>
  <img src="https://raw.githubusercontent.com/c20d-us/Gnimu-branding/main/svg/gnimu-icon-default-rounded.svg" alt="Gnimu icon" height="72">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/c20d-us/Gnimu-branding/main/wordmark/gnimu-labs-wordmark-transparent-white.svg">
    <img src="https://raw.githubusercontent.com/c20d-us/Gnimu-branding/main/wordmark/gnimu-labs-wordmark-transparent-navy.svg" alt="gnimu labs" height="72">
  </picture>
</p>

# Gnimu Monitor

![Platform: macOS | iOS](https://img.shields.io/badge/platform-macOS%20%7C%20iOS-blue)
![Swift](https://img.shields.io/badge/swift-5.0-orange)
![License: GPL v3+](https://img.shields.io/badge/license-GPLv3%2B-blue)
![Xcode 26.5+](https://img.shields.io/badge/Xcode-26.5%2B-lightgrey)

A macOS/iOS app for monitoring real-time output from Gnimu Labs open-source telemetry devices over BLE (Bluetooth Low Energy). I built it to validate how they work. It reads two protocols:

| Device | What it reports | Protocol |
|---|---|---|
| [Gnimu](https://github.com/c20d-us/Gnimu) (nigh-mew) | GNSS position and motion, IMU, battery | The publicly documented RaceBox data protocol or the [Gnimu protocol](https://github.com/c20d-us/Gnimu-protocol)|
| [Gnimu-CAN](https://github.com/c20d-us/Gnimu-CAN) | Vehicle data read from the car, and supply voltage | The [Gnimu protocol](https://github.com/c20d-us/Gnimu-protocol) |

Other devices that stream the RaceBox data protocol may work too, but I've only tested it with my own.

> [!IMPORTANT]
> **Unofficial project.** This is an independent, educational, and non-commercial implementation. It is **not affiliated with, endorsed by, or supported by RaceBox.** "RaceBox" and related marks belong to their respective owner, and are used here only to describe the protocol this app is compatible with. Use this code for learning and personal purposes only, and at your own risk. Do not use this code for any commercial or fraudulent purpose.

## What it does

Gnimu Monitor opens on a device picker. It lists nearby devices that speak either protocol, each labelled **RaceBox** or **Gnimu** and with a signal-strength indicator. Pick one and connect. A **Devices / Captures** switch at the top of the picker also gives access to the saved captures and their analysis reports (see [Capture and analysis](#capture-and-analysis)).

Once connected, the screen shows what the device provides. A device with GNSS gets the map and the position panels. A device that reads a vehicle and has no position, such as Gnimu-CAN, gets the vehicle panel in the map's place. The screen is also laid out for the space it has, and re-arranges as a window is resized or an iPad is rotated. Which panel you're on, and the map's zoom and style, carry across the change.

| Layout | Arrangement | Panels for Gnimu | Panels for Gnimu-CAN |
|---|---|---|---|
| **Wide** (Mac, iPad landscape) | Main area on the left. On the right, a glance box above a switchable panel, with buttons below. | Map as the main area. **Data**, **Fix Rate**, **Level**, **Device**, **Capture** | Vehicle as the main area. **Stream**, **Device**, **Capture** |
| **Stacked** (iPad portrait, or a window too narrow for two columns) | Main area across the top, then the glance box, the switchable panel and the same buttons. | As above | As above |
| **Deck** (iPhone, and small iPad windows) | The glance box stays at the top, above a row of swipeable pages. | **Map**, **Data**, **Fix Rate**, **G-Force**, **Level**, **Device**, **Capture** | **Vehicle**, **Stream**, **Device**, **Capture** |

A Gnimu running RaceBox-protocol firmware shows **Device** only if the firmware supports it (see [below](#device-configuration-and-commands)). The G-Force meter exists only in the deck.

Disconnecting returns to the picker. On iPhone and iPad the screen stays awake while connected, and the connection is dropped when the app goes to the background.

### Glance box

- **With GNSS:** ground speed in the middle, with battery level (and charging state), satellite count, GNSS fix status and [pDOP](https://en.wikipedia.org/wiki/Dilution_of_precision) around it, and the live fix rate along the bottom edge.
- **Vehicle only:** engine speed in the middle, with throttle, vehicle speed, gear and supply voltage around it, and the live frame rate along the bottom edge. A value the device says it never sends is left out. While the device is starting, waiting for the car or reporting a fault, that takes the place of the engine speed.

Tap or click the speed to switch between MPH and KPH.

### Panels

- **Map:** the device's position and heading on a standard or satellite map. Follow mode keeps it centred, and you can zoom in and out or pan away from the device.
- **Vehicle:** the channels the device provides, grouped as Engine, Drivetrain, Chassis, Environment and Other Channels, followed by power. A channel without a current value shows a dash, and a notice appears while the device is starting, waiting for the car or reporting a fault. Tap or click a speed, temperature or pressure to change its unit. Which channels there are depends on the device and on what the car answers.
- **Data:** the position and motion fields, grouped as Position (latitude, longitude, altitude, horizontal and vertical accuracy), Motion (ground speed, speed accuracy, heading, heading accuracy), IMU (lateral, longitudinal and vertical acceleration, roll, pitch and yaw rates) and Time (UTC date and time, GNSS time of week where the device reports it, time accuracy).
- **Fix Rate:** the rate the device is actually producing fixes, worked out from the GNSS time stamp on each packet so Bluetooth delivery jitter doesn't hide a device problem. It shows the current rate against the device's nominal rate and whether it is holding it, missed and late fixes, running totals for the session, and two one-minute charts: fix rate (with dropouts marked) and satellite count.
- **Stream** (Gnimu protocol): the frame rate by the device's own clock against its nominal rate; frames received, lost and repeated, device restarts and rejected notifications; delivery jitter; the device's state; and how often each vehicle channel's value changes.
- **Level:** a bubble level for mounting the device, driven by the IMU, with pitch and roll readouts. The bubble turns green when the device is within half a degree of level.
- **G-Force (iPhone):** a lateral and longitudinal g meter with the current magnitude.
- **Capture:** record the stream, and see the result. See below.
- **Device:** what the device reports about itself. A Gnimu also takes [three commands](#device-configuration-and-commands); a Gnimu-protocol device may offer a [diagnostics console](#diagnostics-console) and [Control](#pairing-and-control).

## Device configuration and commands

This is the **Device** panel for a Gnimu running RaceBox-protocol firmware. Newer firmware lets a connected client read the device's configuration and send it commands (see the Gnimu [device commands documentation](https://github.com/c20d-us/Gnimu/blob/main/docs/device-commands.md)). When the connected device offers both, the panel appears. Without them there is none.

- **Firmware:** the device ID, firmware version and revision, build time and target board.
- **Configuration:** the settings the firmware was built with: GNSS constellations, dynamic mode, fix rate and minimum satellite elevation; IMU axis orientation and accelerometer and gyro smoothing; BLE protocol and transmit power; and, on battery boards, the cutoff, critical, warning and full voltages. These are fixed when the firmware is built, and the Monitor only reads them.
- **Commands:** **Re-trim** (re-zero the IMU) runs as soon as you tap it. **Restart** and **Shut Down** each ask for confirmation first, because the connection drops while the device restarts and a shut down device has to be power-cycled or woken to come back. The device sends no reply, so Re-trim shows a brief "Sent" and the other two simply end the connection.

All three commands are disabled while a capture is recording, since each would disturb it. The Device panel says so while they are disabled. The device requires no pairing, so any client in range can send these commands.

## Gnimu-protocol devices

A device that speaks the Gnimu protocol, such as Gnimu-CAN, always has a **Device** panel. At the top are the [console](#diagnostics-console) and, on a device with Control, [pairing and Control](#pairing-and-control). Below them it shows what the device reports about itself:

- **Device:** product, manufacturer, model, serial number and hardware.
- **Firmware:** version, build revision, build time and target board.
- **Output:** the frame rate and which kinds of data the device provides, with any extra channels it defines.
- **Configuration:** the device's settings, as it lists them.

## Diagnostics console

A Gnimu-protocol device with a [Console](https://github.com/c20d-us/Gnimu-protocol/blob/main/docs/frame.md#console) can report on itself over Bluetooth. Choose **Open Console** at the top of the **Device** panel. It covers the screen on iPhone and iPad, and opens in its own window on the Mac. The console only reads: a device refuses any command that would change it.

Pick a report from the menu at the top left; the menu lists the ones the device says it accepts. **Live** sits at the right, when the device offers it:

| Choice | Command | What comes back |
|---|---|---|
| **Report** | `D` | The diagnostics report |
| **Events** | `E` | The device's event log |
| **Version** | `V` | Firmware version and settings |
| **App Setup** | `P` | How to set up another app to read the device |
| **Live** | a number | A status line about once a second |

- **Replies** are shown as the device wrote them, and scroll both ways so tables stay aligned. Each report keeps its latest reply; it is fetched the first time you pick it. The ↻ button beside the menu fetches a fresh one.
- **Live** asks for 60 lines, which wrap, and turns into **Stop** while they arrive. The latest 300 lines are kept. Picking a report, sending a command or closing the console stops it.
- **Command field:** anything else can be typed, such as `E 20` for the last 20 events, or `300` for a longer live run (`0` stops it). Replies to other commands appear under **Custom**. What a command does is up to the device.
- **Copy** acts on what's on screen.
- **Share** offers **This Reply**, what's on screen, or **All Reports**. All Reports fetches the version, app setup, report and event log, then shows **Share File**: one text file holding all four, with the time, device name, firmware version and app version.
- **After a disconnect**, what was fetched stays readable and shareable. Connecting again starts afresh.

Console replies, including shared files, can contain the device's ID. Check them before posting them publicly. They aren't saved in captures.

## Pairing and Control

A Gnimu-protocol device may also have [Control](https://github.com/c20d-us/Gnimu-protocol/blob/main/docs/frame.md#control): commands that change it, such as restarting it. Control works only with a phone (or Mac) that is paired with the device, so a stranger in range can't use it. Reading the data needs no pairing, and the app never brings up a pairing prompt unless you ask it to.

**Pairing.** On connecting, the Monitor asks the device's console whether this phone is paired (the console's `S`, which never prompts). The top card of the **Device** panel says what it found:

- **Paired:** the **Control** card appears below.
- **Not paired, pairing open:** tap **Pair** beside **Open Console**, then **Pair** in the system's prompt. The card counts down the time left. A device with no pairings is open for 2 minutes after it starts.
- **Not paired, pairing closed:** on a phone, iPad or Mac already paired with the device, use **Pair Another Device**, then pair this one within 2 minutes. If nothing is paired yet, restart the device instead.
- **No room:** a device keeps a few pairings (three on Gnimu-CAN). On a paired device, use **Forget Other Devices** first.

The card checks again by itself after pairing, after Pair Another Device or Forget Other Devices, and when pairing closes. Pairing uses one tap and no PIN.

**Control.** The Control card shows the commands the device lists:

| Button | Command | What it does |
|---|---|---|
| **Restart** | `R` | Restarts the device, after you confirm. The connection drops; the device list says why. |
| **Turn Off** | `O` | Turns off a device that has a switch, after you confirm |
| **Clear Counters** | `C` | Resets the statistics, so the next diagnostics report covers only what happens from now on |
| **Pair Another Device** | `B` | Opens pairing for 2 minutes, for one more phone, iPad or Mac. Disconnect this one, then pair the other. |
| **Forget Other Devices** | `U` | Forgets every paired phone, iPad or Mac except this one, after you confirm |
| **Vehicle Profile** menu | `PROFILE <name>` | Binds a vehicle profile to the car the device is plugged into, after you confirm. The device restarts if the binding changes; `obd2` clears it. |

Restart, Turn Off and Vehicle Profile are disabled while a capture is recording. The device refuses a command it can't carry out, such as a profile when no car is found, and the card says why.

**A forgotten phone.** When a device forgets a phone (Forget Other Devices, or clearing pairings on the device), that phone still has its half of the pairing, and the device refuses its connection. The device list then says to remove the device in the phone's Bluetooth settings (Forget This Device; on a Mac, remove it in System Settings → Bluetooth), and pair again. The other way round, if you forget the device on the phone, the device still lists the pairing until the next Control command: the system offers to pair again, and the Monitor asks you to pair while pairing is open.

## Capture and analysis

The **Capture** panel records the packet or frame stream from the connected device. Start and stop with the red button; while recording it shows the elapsed time, the packet count and the file size. The recording keeps each frame exactly as it arrived, with the time it arrived, plus a header describing the session, so a capture can be analyzed later or on another machine. The file format is documented in [docs/capture-format.md](docs/capture-format.md); captures made by earlier versions of the app can't be read and need recording again.

Captures are saved to iCloud Drive in a *Gnimu Monitor* folder when iCloud is available, and on the device (visible in the Files app on iPhone and iPad) when it isn't. The panel says where a capture went and why, if iCloud was unavailable. **Share Capture** sends the file anywhere else.

When a capture is saved, the app analyzes it automatically and writes an HTML report next to it. The **Captures** list in the picker shows every capture with its size and whether it has a report. From there you can view, share or delete a capture, run or re-run its analysis, or stop one in progress.

A report opens in the app and can be printed or saved as a PDF. It opens with a verdict (clean, mostly healthy, or problems found) and covers the items below. For a Gnimu-protocol capture it counts frames and times them by the device's clock where a RaceBox report counts fixes and uses the GNSS time of week. A capture from a device without GNSS, such as Gnimu-CAN, leaves out the GNSS and track sections, and checks that need position or IMU data don't apply. The report checks the stream's health; it doesn't analyze the vehicle channels, though the capture holds them.

- **Summary:** packets received against expected, error rate and missed fixes, the longest run with no missed or late fixes, nominal and mean rate, duration and interruptions.
- **Fix or frame cadence:** how steady the device's own timing was.
- **Transport vs. device:** every packet carries the device's clock and the time it arrived, so each gap is attributed to the device not producing the fix or to a fix that was produced but delivered late. Arrival spacing and clock drift are charted.
- **GNSS quality:** satellite count, pDOP and accuracy over the capture.
- **Consistency checks:** pass, warn or fail results for the clock sequence (and the frame counter on the Gnimu protocol), frame integrity, agreement between the clock fields, reported speed against movement between positions, IMU readings at rest, field ranges, battery reporting and whether the capture is complete.
- **Gaps:** each gap, listed.
- **Track:** the shape of the recorded path, coloured by speed.
- **Session:** the device, app and host the capture was recorded on, power and thermal state, and the capture file's details.

## License

This project is licensed under the GNU General Public License, version 3 or (at your option) any later version. See [LICENSE](LICENSE) for details.

The Gnimu and Gnimu Labs names and logos are not covered by this license. See the [Gnimu Labs branding usage policy](https://github.com/c20d-us/Gnimu-branding/blob/main/LICENSE.md).

## Requirements

- Xcode 26.5+
- macOS 26.5+ or iOS 26.5+
- A compatible BLE device: one that advertises the RaceBox data service or the Gnimu protocol service

## Building

Open `GnimuMonitor/GnimuMonitor.xcodeproj` in Xcode and build for your target device. BLE functionality requires a physical device — the simulator does not support Bluetooth.

The build number shown in the About box is the build date and time (for example `20261015.1930`), stamped into the app at build time.

### Installing from the command line

Two scripts in `scripts/` build a Release version and install it:

- `scripts/install-mac.sh` builds for macOS and copies the app to `/Applications`, quitting the running copy first. Set `DEST` to install somewhere else.
- `scripts/install-ios.sh` builds for iOS and installs on every paired iPhone and iPad. Pass part of a device name, or a device identifier, to pick one: `scripts/install-ios.sh iPad`. Devices must be unlocked and reachable by USB or Wi-Fi.

Builds go to `build/`, which is not tracked.

## iPhone Screenshots

| Device Picker | Capture List | Live Map |
| :---: | :---: | :---: |
| <img src="screenshots/iPhone-device-picker.png" width="185"> | <img src="screenshots/iPhone-capture-list.png" width="185"> | <img src="screenshots/iPhone-map-panel.png" width="185"> |

| Data Panel | Fix Rate Tracker | G-Force Meter |
| :---: | :---: | :---: |
| <img src="screenshots/iPhone-data-panel.png" width="185"> | <img src="screenshots/iPhone-fix-rate-tracker-panel.png" width="185"> | <img src="screenshots/iPhone-gmeter-panel.png" width="185"> |

| Level | Capture | Device |
| :---: | :---: | :---: |
| <img src="screenshots/iPhone-level-panel.png" width="185"> | <img src="screenshots/iPhone-capture-panel.png" width="185"> | <img src="screenshots/iPhone-device-panel.png" width="185"> |

## iPad Screenshots

| Device Picker | Capture List |
| :---: | :---: |
| <img src="screenshots/iPad-device-picker.png" width="391"> | <img src="screenshots/iPad-capture-list.png" width="391"> |

| Live Map & Data Panel | Fix Rate Tracker |
| :---: | :---: |
| <img src="screenshots/iPad-data-panel.png" width="391"> | <img src="screenshots/iPad-fix-rate-tracker-panel.png" width="391"> |

| Level | Capture |
| :---: | :---: |
| <img src="screenshots/iPad-level-panel.png" width="391"> | <img src="screenshots/iPad-capture-panel.png" width="391"> |

| Capture in Progress | Capture Complete |
| :---: | :---: |
| <img src="screenshots/iPad-capture-progress-panel.png" width="391"> | <img src="screenshots/iPad-capture-complete-panel.png" width="391"> |

| Device |
| :---: |
| <img src="screenshots/iPad-device-panel.png" width="391"> |

## Mac Screenshots

| Device Picker | Capture List |
| :---: | :---: |
| <img src="screenshots/macOS-device-picker.png" width="250"> | <img src="screenshots/macOS-capture-list.png" width="250"> |

| Live Map & Data Panel | Fix Rate Tracker |
| :---: | :---: |
| <img src="screenshots/macOS-data-panel.png" width="391"> | <img src="screenshots/macOS-fix-rate-tracker-panel.png" width="391"> |

| Level | Capture |
| :---: | :---: |
| <img src="screenshots/macOS-level-panel.png" width="391"> | <img src="screenshots/macOS-capture-panel.png" width="391"> |

| Capture in Progress | Capture Complete |
| :---: | :---: |
| <img src="screenshots/macOS-capture-progress-panel.png" width="391"> | <img src="screenshots/macOS-capture-complete-panel.png" width="391"> |

| Device |
| :---: |
| <img src="screenshots/macOS-device-panel.png" width="391"> |
