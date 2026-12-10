import AudioDSP
import AVFoundation
import XCTest
@testable import MeetingCore

final class RecordingSilenceTests: XCTestCase {
    func testDefaultsLegacySettingsAndSavedChoice() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SettingsStore(root: root)
        var settings = try store.loadSettings()
        XCTAssertTrue(settings.silenceStop.enabled)
        XCTAssertEqual(settings.silenceStop.interval, 60)
        settings.microphoneEnabled = false
        try store.save(settings) // No silence preference in this legacy-shaped JSON.
        XCTAssertNil(try (JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("settings.json"))) as? [String: Any])?["silenceStopPreference"])
        settings = try store.loadSettings()
        XCTAssertTrue(settings.silenceStop.enabled)
        XCTAssertFalse(settings.microphoneEnabled)
        settings.silenceStop.enabled = false
        settings.silenceStop.seconds = 125
        try store.save(settings)
        XCTAssertEqual(try SettingsStore(root: root).loadSettings().silenceStop, settings.silenceStop)
    }

    func testSoundArmsAndResetsTimerIncludingAtDeadline() {
        let monitor = RecordingSilenceMonitor(settings: .init())
        XCTAssertFalse(monitor.update(now: 900, latestSound: nil))
        XCTAssertFalse(monitor.update(now: 901, latestSound: 901))
        XCTAssertFalse(monitor.update(now: 930.99, latestSound: nil))
        XCTAssertTrue(monitor.update(now: 931, latestSound: nil))
        XCTAssertEqual(monitor.phase, .warning)
        XCTAssertTrue(monitor.update(now: 961, latestSound: 960.99))
        XCTAssertEqual(monitor.phase, .listening)
        XCTAssertFalse(monitor.claimExpiry(at: 961))
        XCTAssertTrue(monitor.update(now: 1021, latestSound: nil))
        XCTAssertEqual(monitor.phase, .expired)
        // Audio accepted while the UI was handling another event invalidates the queued stop.
        XCTAssertTrue(monitor.update(now: 1022, latestSound: 1022))
        XCTAssertFalse(monitor.claimExpiry(at: 1022))
        XCTAssertTrue(monitor.update(now: 1082, latestSound: nil))
        XCTAssertTrue(monitor.claimExpiry(at: 1082))
        XCTAssertFalse(monitor.claimExpiry(at: 1082))
    }

    func testKeepRecordingPauseAndShortTimeout() {
        var settings = SilenceStopSettings()
        settings.seconds = 3
        let monitor = RecordingSilenceMonitor(settings: settings)
        XCTAssertEqual(settings.interval, 10)
        monitor.setPaused(true, at: 0)
        XCTAssertFalse(monitor.update(now: 15, latestSound: 14))
        monitor.setPaused(false, at: 20)
        XCTAssertFalse(monitor.update(now: 100, latestSound: 15))
        XCTAssertFalse(monitor.update(now: 101, latestSound: 101))
        XCTAssertTrue(monitor.update(now: 106, latestSound: nil))
        monitor.keepRecording(at: 109)
        XCTAssertEqual(monitor.phase, .listening)
        XCTAssertFalse(monitor.update(now: 110, latestSound: nil))
        XCTAssertTrue(monitor.update(now: 114, latestSound: nil))
        monitor.setPaused(true, at: 118)
        XCTAssertFalse(monitor.update(now: 200, latestSound: nil))
        monitor.setPaused(false, at: 201)
        XCTAssertFalse(monitor.update(now: 205.9, latestSound: nil))
        XCTAssertTrue(monitor.update(now: 206, latestSound: nil))
        XCTAssertTrue(monitor.update(now: 211, latestSound: nil))
        monitor.keepRecording(at: 211)
        XCTAssertFalse(monitor.claimExpiry(at: 211))
    }
}

extension RecordingSilenceTests {
    func testBothRingsWithHiddenMetersAndMissingBuffersSavePairedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try SessionStore(root: root.appendingPathComponent("sessions"))
        var settings = AppSettings()
        settings.outputFolder = root.path
        settings.silenceStop.seconds = 10
        var session = try await store.reserve(settings: settings)
        let rings = CaptureRings()
        let writer = try CaptureWriter(rings: rings, folder: root,
                                       startHost: AVAudioTime.seconds(forHostTime: mach_absolute_time()), session: session)
        let monitor = RecordingSilenceMonitor(settings: settings.silenceStop)
        writer.silenceMonitor = monitor

        func feed(_ source: AudioSource, _ amplitude: Float, at time: Double) {
            let samples = (0..<480).map { amplitude * sin(2 * Float.pi * Float($0) / 48) }
            samples.withUnsafeBufferPointer { buffer in
                var pointer = buffer.baseAddress
                XCTAssertTrue(mnt_ring_push(source == .computer ? rings.computer : rings.mic,
                                            &pointer, 1, 1, 480, 48000, time, false))
            }
        }
        mnt_ring_set_muted(rings.mic, true)
        feed(.microphone, 0.1, at: 0)
        feed(.computer, 0.001, at: 0)
        writer.queue.sync { writer.drain(at: 11) }
        XCTAssertEqual(monitor.phase, .listening)
        feed(.computer, 0.01, at: 11)
        writer.queue.sync { writer.drain(at: 11.01); writer.drain(at: 16.02) }
        XCTAssertEqual(monitor.phase, .warning)
        mnt_ring_set_muted(rings.mic, false)
        feed(.microphone, 0.01, at: 20)
        writer.queue.sync { writer.drain(at: 20.01) }
        XCTAssertEqual(monitor.phase, .listening)
        // No incoming packets from either device during the rest of the recording.
        writer.queue.sync { writer.drain(at: 29.99) }
        XCTAssertEqual(monitor.phase, .warning)
        writer.queue.sync { writer.drain(at: 30.02) }
        XCTAssertTrue(monitor.claimExpiry(at: 30.02))
        session.events = try await writer.stop(at: 30.02)
        session.duration = 30.02
        let saved = try await MeetingPipeline().finalize(session, store: store)
        XCTAssertEqual(saved.status, .recorded)
        XCTAssertEqual(saved.events.last?.message, "Stopped automatically after silence.")
        XCTAssertEqual(try CaptureEventJournal.replay(saved.stagingURL).last?.message, saved.events.last?.message)
        XCTAssertTrue(try String(contentsOf: saved.markdownURL, encoding: .utf8).contains(saved.id.uuidString))
        XCTAssertEqual(try AVAudioFile(forReading: saved.audioURL).processingFormat.channelCount, 2)
        XCTAssertEqual(saved.duration, 30.02, accuracy: 0.001)
    }
}
