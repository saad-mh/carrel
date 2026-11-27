// SPDX-License-Identifier: GPL-3.0-only
//
//  Speaker.swift
//  Carrel
//
//  Created by Saad on 27/11/26.
//

import AVFoundation
import CarrelServices
import Observation
import SwiftUI

/// what a viewer has to read aloud.
struct Reading {
    let text: String
    /// marks a range of `text` where it is shown; nil clears the mark.
    var highlight: (NSRange?) -> Void = { _ in }
}

/// reads one thing at a time with the voices on this mac.
@Observable
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    /// speeds offered, with the engine rate that comes to about that pace.
    static let speeds: [(speed: Double, rate: Float)] = [(0.75, 0.44), (1, 0.5), (1.25, 0.54), (1.5, 0.59), (2, 0.68)]

    private(set) var isActive = false
    private(set) var isPaused = false
    /// the tab being read, so closing it stops the voice.
    private(set) var tab: UUID?

    var speed = UserDefaults.standard.object(forKey: "speechSpeed") as? Double ?? 1 {
        didSet {
            UserDefaults.standard.set(speed, forKey: "speechSpeed")
            // an utterance keeps its rate, so carry on from the current word in a new one
            if isActive { speak(from: position) }
        }
    }

    static let voiceKey = "speechVoice"

    @ObservationIgnored private var synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var reading: Reading?
    @ObservationIgnored private var spoken = SpeechText("")
    @ObservationIgnored private var utterance: AVSpeechUtterance?
    /// where the current utterance starts in the spoken text, and the word it has reached.
    @ObservationIgnored private var start = 0
    @ObservationIgnored private var position = 0

    /// false when there is nothing worth saying.
    @discardableResult
    func read(_ reading: Reading, tab: UUID?) -> Bool {
        stop()
        spoken = SpeechText(reading.text)
        guard spoken.text.contains(where: { $0.isLetter || $0.isNumber }) else { return false }
        self.reading = reading
        self.tab = tab
        isActive = true
        speak(from: 0)
        return true
    }

    func togglePause() {
        guard isActive else { return }
        isPaused.toggle()
        if isPaused {
            synthesizer.pauseSpeaking(at: .immediate)
        } else {
            synthesizer.continueSpeaking()
        }
    }

    func stop() {
        guard isActive else { return }
        silence()
        reading?.highlight(nil)
        reading = nil
        tab = nil
        isActive = false
        isPaused = false
    }

    private func silence() {
        utterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        // a paused synthesizer can stay paused after stopping, so start over
        synthesizer = AVSpeechSynthesizer()
    }

    private func speak(from offset: Int) {
        silence()
        isPaused = false
        start = offset
        position = offset
        let next = AVSpeechUtterance(string: (spoken.text as NSString).substring(from: offset))
        next.rate = Self.speeds.first { $0.speed == speed }?.rate ?? AVSpeechUtteranceDefaultSpeechRate
        // a voice since removed from the mac falls back to the system's
        next.voice = UserDefaults.standard.string(forKey: Self.voiceKey)
            .flatMap(AVSpeechSynthesisVoice.init(identifier:))
        utterance = next
        synthesizer.delegate = self
        synthesizer.speak(next)
    }

    // MARK: - delegate

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString range: NSRange,
                                       utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            // a stopped utterance can still report a word
            guard let current = self.utterance, ObjectIdentifier(current) == id else { return }
            position = start + range.location
            reading?.highlight(spoken.source(NSRange(location: position, length: range.length)))
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current = self.utterance, ObjectIdentifier(current) == id else { return }
            stop()
        }
    }
}

/// shown under the workspace while something is being read.
struct SpeechBar: View {
    @Bindable var speaker: Speaker

    var body: some View {
        if speaker.isActive {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    Button { speaker.togglePause() } label: {
                        Image(systemName: speaker.isPaused ? "play.fill" : "pause.fill").frame(width: 14)
                    }
                    .help(speaker.isPaused ? "Resume" : "Pause")
                    .accessibilityLabel(speaker.isPaused ? "Resume" : "Pause")
                    Button { speaker.stop() } label: { Image(systemName: "stop.fill") }
                        .help("Stop Reading")
                        .accessibilityLabel("Stop Reading")
                    SpeedPicker(speaker: speaker)
                        .fixedSize()
                    Spacer()
                }
                .controlSize(.small)
                .padding(6)
            }
            .background(.bar)
        }
    }
}

struct SpeedPicker: View {
    @Bindable var speaker: Speaker

    var body: some View {
        Picker("Speed", selection: $speaker.speed) {
            ForEach(Speaker.speeds, id: \.speed) { Text("\($0.speed.formatted())×").tag($0.speed) }
        }
    }
}
