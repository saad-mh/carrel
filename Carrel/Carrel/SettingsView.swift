// SPDX-License-Identifier: GPL-3.0-only
//
//  SettingsView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @AppStorage(NoteColor.defaultKey) private var noteColor = ""
    @AppStorage(ContentBlocker.key) private var blocking = true

    var body: some View {
        Form {
            Picker("Default note color:", selection: $noteColor) {
                Text("Last Used").tag("")
                Divider()
                ForEach(NoteColor.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }

            KeyboardShortcuts.Recorder("Quick Note shortcut:", name: .quickNote)
            LabeledContent("Notes folder:") {
                Text(model.notesFolder?.lastPathComponent ?? "Not chosen")
                    .help(model.notesFolder?.path ?? "")
                Button("Choose…") { model.chooseNotesFolder() }
            }
            Toggle("Block ads and trackers in new web tabs", isOn: $blocking)
        }
        .padding(20)
        .frame(width: 400)
    }
}
