// SPDX-License-Identifier: GPL-3.0-only
//
//  CarrelApp.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import CarrelServices
import KeyboardShortcuts
import SwiftUI

@main
struct CarrelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Carrel", id: "main") {
            WorkspaceView(model: delegate.model)
                .frame(minWidth: 640, minHeight: 420)
        }
        .commands { AppCommands(model: delegate.model) }
        Settings { SettingsView(model: delegate.model) }
        Window("About Carrel", id: "about") { AboutView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .commandsRemoved()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private lazy var quickNote = QuickNote(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let quickNote = quickNote
        KeyboardShortcuts.onKeyDown(for: .quickNote) { quickNote.toggle() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        model.open(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.confirmDiscarding(Array(model.unsaved.values)) ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        model.notes.values.forEach { $0.flush() }
        model.save()
    }
}
