// SPDX-License-Identifier: GPL-3.0-only
//
//  SettingsView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import SwiftUI

struct SettingsView: View {
    @AppStorage(NoteColor.defaultKey) private var noteColor = ""

    var body: some View {
        Form {
            Picker("Default note color:", selection: $noteColor) {
                Text("Last Used").tag("")
                Divider()
                ForEach(NoteColor.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}
