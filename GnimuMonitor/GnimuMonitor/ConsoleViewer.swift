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
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

#if os(macOS)
/// The Mac's Console window. There is only ever one, since the device answers
/// one command at a time.
enum ConsoleWindow {
    static let id = "gnimu-console"
}

/// Hands the console of the connection that asked for it to the window, which
/// is a scene of its own and can't be passed an object.
final class ConsoleWindowModel: ObservableObject {
    static let shared = ConsoleWindowModel()
    @Published var console: DeviceConsole?
}

struct ConsoleWindowContent: View {
    @ObservedObject private var model = ConsoleWindowModel.shared

    var body: some View {
        if let console = model.console {
            ConsoleViewer(console: console)
        } else {
            Text("Open the console from a connected device's Device panel.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
#else
/// Covers the screen with the console. Attached at the root, so it stays up
/// through a change of layout or a disconnect.
struct ConsoleCover: ViewModifier {
    @ObservedObject var console: DeviceConsole

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $console.isPresented) {
            ConsoleViewer(console: console)
        }
    }
}
#endif

/// The Device panel's way into the console.
struct OpenConsoleButton: View {
    @ObservedObject var console: DeviceConsole
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    var body: some View {
        Button {
            #if os(macOS)
            ConsoleWindowModel.shared.console = console
            openWindow(id: ConsoleWindow.id)
            #else
            console.isPresented = true
            #endif
        } label: {
            Label("Open Console", systemImage: "terminal")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!console.isReady)
    }
}

/// The console: a menu of the common commands, the latest reply to each as
/// the device wrote it, and a field for anything else.
struct ConsoleViewer: View {
    @ObservedObject var console: DeviceConsole
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                titleBar
                commandButtons
                statusLine
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            if console.selected == .live {
                liveText
            } else {
                replyText
            }

            Divider()

            commandField
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
        }
        // Nobody is watching: don't leave the device sending.
        .onDisappear { console.stopLive() }
    }

    // MARK: - Top

    private var titleBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Diagnostics")
                    .font(.headline)
                if let name = console.deviceName {
                    Text(console.isReady ? name : "\(name) · Disconnected")
                        .font(.caption)
                        .foregroundStyle(console.isReady ? Color.secondary : Color.orange)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 4)

            Button { copy(console.visibleText ?? "") } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .disabled(console.visibleText == nil)
            .help("Copy what's shown")
            .accessibilityLabel("Copy")

            shareMenu

            #if os(iOS)
            Button("Done") { dismiss() }
                .buttonStyle(.borderedProminent)
            #endif
        }
    }

    /// What can be shared: the reply on screen, or every report at once. The
    /// latter takes a moment to fetch, so its file is offered afterwards.
    private var shareMenu: some View {
        Menu {
            ShareLink(item: console.visibleText ?? "") {
                Label("This Reply", systemImage: "doc.plaintext")
            }
            .disabled(console.visibleText == nil)
            Button { console.fetchBundle() } label: {
                Label("All Reports", systemImage: "doc.on.doc")
            }
            .disabled(!console.canSend)
        } label: {
            Image(systemName: "square.and.arrow.up")
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .fixedSize()
        .help("Share this reply or all reports")
        .accessibilityLabel("Share")
    }

    /// The replies to choose from, in a menu, with Live beside it: one control
    /// for what to look at, one for live status.
    private var commandButtons: some View {
        HStack(spacing: 8) {
            replyMenu
            Button { console.choose(console.selected == .live ? .report : console.selected) } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(!console.canSend || console.selected == .live)
            .help("Fetch again")
            .accessibilityLabel("Fetch again")
            Spacer(minLength: 0)
            if console.buttons.contains(.live) { liveButton }
        }
    }

    /// The reply slots the device offers, plus Custom once something was typed.
    private var menuSlots: [ConsoleSlot] {
        var slots = console.buttons.filter { $0 != .live }
        if console.replies[.custom] != nil || console.selected == .custom { slots.append(.custom) }
        return slots
    }

    private var replyMenu: some View {
        Menu {
            ForEach(menuSlots) { slot in
                Button { console.choose(slot) } label: {
                    if slot == console.selected {
                        Label(slot.label, systemImage: "checkmark")
                    } else {
                        Text(slot.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(console.selected == .live ? "Reports" : console.selected.label)
                    .frame(minWidth: 90, alignment: .leading)
                #if os(iOS)
                // The Mac draws its own arrow on a menu button; iOS draws none,
                // leaving it looking like a plain button.
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .imageScale(.small)
                #endif
            }
        }
        .menuStyle(.button)
        .buttonStyle(.bordered)
        .fixedSize()
        .help("Choose a report")
        .accessibilityLabel("Report")
        .accessibilityValue(console.selected == .live ? "None" : console.selected.label)
    }

    /// Starts live status, or stops it while it runs. Shown prominent while the
    /// live view is up.
    @ViewBuilder
    private var liveButton: some View {
        let stops = console.selected == .live && console.isLive
        if console.selected == .live {
            Button { console.choose(.live) } label: {
                Label(stops ? "Stop" : "Live", systemImage: stops ? "stop.fill" : "waveform.path.ecg")
            }
            .buttonStyle(.borderedProminent)
            .tint(stops ? .red : nil)
            .help(stops ? "Stop live status" : "Start again")
        } else {
            Button { console.choose(.live) } label: {
                Label("Live", systemImage: "waveform.path.ecg")
            }
            .buttonStyle(.bordered)
            .help("Show live status")
        }
    }

    private var statusLine: some View {
        HStack(spacing: 6) {
            if let progress = console.bundleProgress {
                ProgressView().controlSize(.small)
                Text("Fetching \(progress.step) of \(progress.of)…")
            } else if let command = console.pendingCommand {
                ProgressView().controlSize(.small)
                Text(command == "0" ? "Stopping live status…" : "Waiting for \(command)…")
            } else if let error = console.errorMessage {
                Image(systemName: "exclamationmark.triangle.fill")
                Text(error)
            } else if console.selected == .live {
                if !console.liveLines.isEmpty {
                    Text("\(console.isLive ? "Live" : "Stopped") · \(console.liveLines.count) lines")
                        .monospacedDigit()
                }
            } else if let reply = console.visibleReply {
                Text("> \(reply.command) · \(reply.date.formatted(date: .omitted, time: .standard))")
                    .monospacedDigit()
            }
            Spacer(minLength: 0)
            if let url = console.bundleURL {
                ShareLink(item: url) {
                    Label("Share File", systemImage: "doc.text")
                        // Not the status line's own colour.
                        .foregroundStyle(.white)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(.green)
            }
        }
        .font(.caption)
        .foregroundStyle(console.errorMessage != nil && console.pendingCommand == nil
                         ? Color.orange : Color.secondary)
        // Held open so the text below doesn't jump as messages come and go.
        .frame(height: 28)
    }

    // MARK: - Reply

    /// The reply as the device wrote it. It scrolls both ways rather than
    /// wrapping, which would break the report's tables.
    private var replyText: some View {
        GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                Text(console.visibleReply?.text ?? placeholder)
                    .font(.system(size: Self.textSize, design: .monospaced))
                    .foregroundStyle(console.visibleReply == nil ? Color.secondary : Color.primary)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(12)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height,
                           alignment: .topLeading)
            }
            // A different reply starts from its top left corner.
            .id(console.selected)
        }
    }

    /// Status lines, newest at the bottom. These wrap: each is one long line,
    /// and following it sideways while more arrive would be hopeless.
    private var liveText: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                if console.liveLines.isEmpty {
                    Text(console.isReady ? "Choose Live to start." : "Nothing was received.")
                        .foregroundStyle(.secondary)
                }
                ForEach(console.liveLines) { line in
                    Text(line.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.system(size: Self.textSize, design: .monospaced))
            .padding(12)
        }
        .defaultScrollAnchor(.top, for: .alignment)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholder: String {
        console.isReady ? "Choose a command." : "Nothing was fetched."
    }

    #if os(macOS)
    private static let textSize: CGFloat = 12
    #else
    private static let textSize: CGFloat = 11
    #endif

    // MARK: - Command field

    private var commandField: some View {
        HStack(spacing: 8) {
            TextField("Command, such as E 20", text: $typed)
                .textFieldStyle(.roundedBorder)
                .fontDesign(.monospaced)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.characters)
                .submitLabel(.send)
                #endif
                .onSubmit(submit)
            Button("Send", action: submit)
                .buttonStyle(.borderedProminent)
                .disabled(!console.canSend || typed.isEmpty)
        }
        .disabled(!console.isReady)
    }

    private func submit() {
        if console.send(typed: typed) { typed = "" }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
