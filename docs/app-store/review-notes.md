# App Review Notes (draft)

Paste into App Store Connect > App Review Information > Notes.

---

Gnimu Monitor is a companion app for open-source telemetry devices that connect over Bluetooth Low Energy:

- Gnimu, a GNSS+IMU board (https://github.com/c20d-us/Gnimu): live position, speed, IMU, battery and fix-quality data.
- Gnimu-CAN, a board that reads data from a car (https://github.com/c20d-us/Gnimu-CAN): live engine and vehicle data and supply voltage.

The app shows the data live and can record the stream to a file for analysis. For each device it shows only the panels that apply.

**Hardware requirement.** The app's features depend on one of these devices, which are small hobbyist boards. Without one, the app opens to a device picker with no devices listed; the only other screen is the list of saved captures. I understand this makes the app hard to review in the usual way, so I have provided: [CHOOSE ONE OR MORE]

- A screen recording of the app connected to a Gnimu, showing each panel (Map, Data, Fix Rate, G-Force, Level, Device, Capture): [VIDEO LINK]
- A screen recording of the app connected to a Gnimu-CAN, showing each panel (Vehicle, Stream, Device, Capture) and the diagnostics console: [VIDEO LINK]
- [If you can ship a device to Apple: shipping details.]

**Device control.** On a Gnimu that supports it, the Device panel can re-zero the IMU, restart the device and shut it down. The diagnostics console on a Gnimu-CAN only requests reports from the device; the device refuses commands that would change it. Commands that change a Gnimu-CAN (restart, clear counters, manage pairings, choose a vehicle profile) need the phone to be paired with the device first. The system's Bluetooth pairing prompt appears only when the user taps Pair in the Device panel, never just from connecting. The app sends nothing to the car itself.

**No account or login.** The app has no accounts, purchases, ads, tracking or network features of its own.

**Permissions.**
- Bluetooth: used only to find, connect to and communicate with the device. The app does not request location access; any position shown is the device's.
- iCloud Documents: used only to save the user's own capture files to their iCloud Drive. If iCloud is unavailable, captures are saved locally.

**File sharing.** Captures and reports are visible in the Files app (file sharing is enabled deliberately) so users can export them for analysis elsewhere. Diagnostics console reports can be copied or shared by the user.

**Third-party names.** Gnimu transmits using the publicly documented RaceBox data protocol, so the app can also read other devices that stream it. Gnimu-CAN uses the project's own protocol (https://github.com/c20d-us/Gnimu-protocol). The app is independent and not affiliated with or endorsed by RaceBox. The name appears in the app only to describe protocol compatibility.

**Open source.** The app's source is available under GPL-3.0-or-later at [REPO URL].

Contact: [NAME / EMAIL / PHONE]
