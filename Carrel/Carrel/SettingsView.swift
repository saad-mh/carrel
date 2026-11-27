// SPDX-License-Identifier: GPL-3.0-only
//
//  SettingsView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AVFoundation
import KeyboardShortcuts
import Sparkle
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @AppStorage(NoteColor.defaultKey) private var noteColor = ""
    @AppStorage(ContentBlocker.key) private var blocking = true
    @AppStorage(Speaker.voiceKey) private var voice = ""
    @AppStorage(SettingsView.menuBarKey) private var menuBar = false

    static let menuBarKey = "menuBarItem"

    var body: some View {
        Form {
            Section("Notes") {
                LabeledContent("Notes folder:") {
                    Text(model.notesFolder?.lastPathComponent ?? "Not chosen")
                        .help(model.notesFolder?.path ?? "")
                    Button("Choose…") { model.chooseNotesFolder() }
                }
                Picker("Default note color:", selection: $noteColor) {
                    Text("Last Used").tag("")
                    Divider()
                    ForEach(NoteColor.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                }
                KeyboardShortcuts.Recorder("Quick Note shortcut:", name: .quickNote)
                Toggle("Show Quick Note in the menu bar", isOn: $menuBar)
            }
            Section("Read Aloud") {
                Picker("Voice:", selection: $voice) {
                    Text("System Default").tag("")
                    Divider()
                    ForEach(Self.voices, id: \.identifier) { Text("\($0.name) (\($0.language))").tag($0.identifier) }
                }
                SpeedPicker(speaker: model.speaker)
            }
            Section("Web") {
                Toggle("Block ads and trackers in new web tabs", isOn: $blocking)
            }
            if let updater = Updates.updater?.updater {
                Section("Updates") {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updater.automaticallyChecksForUpdates },
                        set: { updater.automaticallyChecksForUpdates = $0 }))
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// voices for the languages this mac is set to, so the list stays short.
    private static var voices: [AVSpeechSynthesisVoice] {
        let languages = Set(Locale.preferredLanguages.map { $0.prefix(2) })
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { languages.contains($0.language.prefix(2)) }
            .sorted { ($0.language, $0.name) < ($1.language, $1.name) }
    }
}
