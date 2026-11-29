// SPDX-License-Identifier: GPL-3.0-only
//
//  AppModel+Windows.swift
//  Carrel
//
//  Created by Saad on 29/11/26.
//

import AppKit
import CarrelServices

struct WeakWindow {
    weak var window: NSWindow?
}

/// the windows themselves: opening, closing, bringing back.
extension AppModel {
    /// on unless turned off in settings.
    var keepsRunning: Bool { UserDefaults.standard.object(forKey: SettingsView.keepRunningKey) as? Bool ?? true }

    var window: NSWindow? { screen[windows.current]?.window }

    func showWindow() {
        if hidden == windows.current { hidden = nil }
        window?.makeKeyAndOrderFront(nil)
    }

    /// a window came on screen.
    func attach(_ window: NSWindow, as id: UUID) {
        screen[id] = WeakWindow(window: window)
        window.isRestorable = false
        window.tabbingMode = .disallowed
        guard let saved = windows.open.first(where: { $0.id == id })?.frame else { return }
        let frame = NSRectFromString(saved)
        // a screen that has since been unplugged would leave the window out of reach
        guard NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) else { return }
        // after swiftui has placed the window its own way
        DispatchQueue.main.async { [weak window] in window?.setFrame(frame, display: true) }
    }

    func activate(_ id: UUID) {
        if windows.current != id { windows.focus(id) }
        if hidden == id { hidden = nil }
    }

    /// called as each window appears: opens the rest of the last session, once.
    func restoreWindows() {
        if !restored {
            restored = true
            let others = windows.open.map(\.id).filter { screen[$0] == nil }
            if !others.isEmpty {
                frontAfterRestore = windows.current
                others.forEach(openScene)
            }
        }
        // each new window takes the keyboard, so give it back to the one that had it
        if let front = frontAfterRestore, windows.open.allSatisfy({ screen[$0.id] != nil }) {
            frontAfterRestore = nil
            activate(front)
            showWindow()
        }
    }

    func newWindow() {
        let old = hidden
        present(windows.add())
        retire(old)
    }

    /// the one closed last, unless told which.
    func reopenWindow(_ id: UUID? = nil) {
        let old = hidden
        guard let id = id ?? windows.closed.first?.id, windows.reopen(id) != nil else { return }
        present(id)
        retire(old)
    }

    private func present(_ id: UUID) {
        openScene(id)
        save()
    }

    /// a hidden window was closed as far as anyone can tell, so another one replaces it.
    private func retire(_ id: UUID?) {
        guard let id else { return }
        hidden = nil
        // unless it holds unsaved marks, which should be back in sight
        guard unsavedOnly(in: id).isEmpty else { screen[id]?.window?.orderFront(nil); return }
        discard(id)
    }

    /// the close button, and ⌘W on an empty window.
    func close(window id: UUID) {
        guard let window = screen[id]?.window else { return }
        notes.values.forEach { $0.flush() }
        guard windows.open.count > 1 else { return hideLast(window, id) }
        guard confirmDiscarding(unsavedOnly(in: id)) else { return }
        // naming notes first means the window is remembered with their final paths
        layout(of: id).panes.flatMap(\.tabs).forEach { openNote(at: $0.path)?.rename() }
        discard(id)
    }

    /// unsaved pdfs that no other window shows.
    private func unsavedOnly(in id: UUID) -> [PDFFile] {
        let elsewhere = Set(windows.open.filter { $0.id != id }
            .flatMap { $0.layout.panes.flatMap(\.tabs) }.map(\.path))
        var files: [ObjectIdentifier: PDFFile] = [:]
        for tab in layout(of: id).panes.flatMap(\.tabs) where !elsewhere.contains(tab.path) {
            if let file = unsavedFile(at: tab.path) { files[ObjectIdentifier(file)] = file }
        }
        return Array(files.values)
    }

    /// out of the session, and into the closed windows if there is anything to remember.
    private func discard(_ id: UUID) {
        capture()
        windows.close(id, keep: keepsLog, historyDays: UserDefaults.standard.integer(forKey: HistoryKeys.days))
        let window = screen.removeValue(forKey: id)?.window
        settle()
        window?.close()
    }

    /// the last window is hidden or the app quits, so it is what comes back.
    private func hideLast(_ window: NSWindow, _ id: UUID) {
        guard keepsRunning else { return NSApp.terminate(nil) }
        hidden = id
        save()
        // ordering out a full screen window leaves an empty space behind
        guard window.styleMask.contains(.fullScreen) else { return window.orderOut(nil) }
        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main
        ) { [weak window] _ in
            observer.map(NotificationCenter.default.removeObserver)
            MainActor.assumeIsolated { window?.orderOut(nil) }
        }
        window.toggleFullScreen(nil)
    }

    /// history's settings cover closed windows too.
    func pruneClosed() {
        var next = windows
        if keepsLog {
            next.prune(historyDays: UserDefaults.standard.integer(forKey: HistoryKeys.days))
        } else {
            next.forgetClosed()
        }
        if next != windows { windows = next }
    }
}
