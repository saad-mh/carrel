// SPDX-License-Identifier: GPL-3.0-only
//
//  DocumentChrome.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import SwiftUI

/// "3 items not shown: chart (2), image (1)".
func leftOut(_ missing: [String: Int]) -> String? {
    let total = missing.values.reduce(0, +)
    guard total > 0 else { return nil }
    let kinds = missing.sorted { $0.key < $1.key }.map { "\($0.key.lowercased()) (\($0.value))" }
    return "\(total) \(total == 1 ? "item" : "items") not shown: \(kinds.joined(separator: ", "))"
}

/// says what a viewer could not draw, and offers an app that can.
struct LeftOutBanner: View {
    let text: String
    let url: URL

    var body: some View {
        HStack {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer()
            OpenExternallyButton(url: url)
        }
        .font(.callout)
        .padding(8)
        .background(Color.yellow.opacity(0.2))
        Divider()
    }
}

/// shown instead of a document that would not parse.
struct LoadProblem: View {
    let message: String
    let url: URL

    var body: some View {
        VStack(spacing: 12) {
            Text(message)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            OpenExternallyButton(url: url)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FindBar: View {
    @Binding var query: String
    let notFound: Bool
    let search: (_ backwards: Bool) -> Void
    let close: () -> Void
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("Find", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($typing)
                .onSubmit {
                    search(false)
                    typing = true
                }
                .onExitCommand(perform: close)
            if notFound {
                Text("Not found").foregroundStyle(.secondary)
            }
            Button { search(true) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Find Previous")
            Button { search(false) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Find Next")
            Button("Done", action: close)
        }
        .padding(6)
        .onAppear { typing = true }
        Divider()
    }
}
