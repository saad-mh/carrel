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
    @AppStorage(SettingsView.menuBarKey) private var menuBar = false

    var body: some Scene {
        Window("Carrel", id: "main") {
            MainView(model: delegate.model)
        }
        .commands { AppCommands(model: delegate.model) }
        Settings { SettingsView(model: delegate.model) }
        Window("About Carrel", id: "about") { AboutView() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .commandsRemoved()
        MenuBarExtra("Carrel", systemImage: "note.text", isInserted: $menuBar) {
            Button("Quick Note") { delegate.quickNote.toggle() }
            Button("Open Carrel") {
                NSApp.activate(ignoringOtherApps: true)
                delegate.model.showWindow()
            }
            Divider()
            Button("Quit Carrel") { NSApp.terminate(nil) }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    lazy var quickNote = QuickNote(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let quickNote = quickNote
        _ = Updates.updater // starts the schedule, if the user allowed one
        KeyboardShortcuts.onKeyDown(for: .quickNote) { quickNote.toggle() }
        // first launch only, and never over files already open
        let shown = "playgroundShown"
        if !UserDefaults.standard.bool(forKey: shown), model.layout.panes.allSatisfy(\.tabs.isEmpty) {
            model.openPlayground()
        }
        UserDefaults.standard.set(true, forKey: shown)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.vault.rescan()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        model.open(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard let window = model.window, !window.isVisible else { return true }
        model.showWindow()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.confirmDiscarding(Array(model.unsaved.values)) ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !model.keepsRunning
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.notes.values.forEach { $0.flush() }
        model.save()
    }
}
