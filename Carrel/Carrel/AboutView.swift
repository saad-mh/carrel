// SPDX-License-Identifier: GPL-3.0-only
//
//  AboutView.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import SwiftUI

struct AboutView: View {
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"

    var body: some View {
        VStack(spacing: 14) {
            // shortcut: stands in until there is an app icon
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 42))
                .foregroundStyle(.white)
                .frame(width: 92, height: 92)
                .background(LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text("Carrel")
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                Text("A quiet study workspace")
                    .foregroundStyle(.secondary)
            }

            Text("Version \(version)")
                .font(.callout.monospacedDigit())
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.08), in: Capsule())

            Divider().frame(width: 180)

            VStack(spacing: 4) {
                Link("Inspired by EleViewer", destination: URL(string: "https://github.com/karefined-eng/eleviewer")!)
                Text("Free and open source, GPL-3.0")
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
        }
        .padding(.horizontal, 40)
        .padding(.top, 12)
        .padding(.bottom, 28)
        .frame(width: 320)
    }
}

/// the app menu item, a view so it can reach `openWindow`.
struct AboutButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("About Carrel") { openWindow(id: "about") }
    }
}
