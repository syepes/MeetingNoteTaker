import Foundation
import os

public struct SilenceStopSettings: Codable, Equatable, Sendable {
    public var enabled = true
    public var seconds: Double = 60
    public init() {}

    public var interval: TimeInterval { seconds.isFinite ? max(10, seconds) : 60 }
}

public enum RecordingSilenceState: Sendable { case listening, warning, expired }

/// The drain queue provides packet timestamps. Only transitions wake the UI.
/// Keep Recording and the final expiry check share the same clock and state.
final class RecordingSilenceMonitor: Sendable {
    private struct State {
        var lastSound: Double?
        var acceptSoundAfter: Double = 0
        var paused = false
        var phase = RecordingSilenceState.listening
        var claimed = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let interval: TimeInterval
    init(settings: SilenceStopSettings) { interval = settings.interval }
    var didClaimExpiry: Bool { state.withLock { $0.claimed } }
    var phase: RecordingSilenceState { state.withLock { $0.phase } }

    func update(now: Double, latestSound: Double?) -> Bool {
        state.withLock { state in
            guard !state.paused, !state.claimed else { return false }
            if let sound = latestSound, sound >= state.acceptSoundAfter {
                state.lastSound = max(state.lastSound ?? 0, min(sound, now))
            }
            guard let last = state.lastSound else { return false }
            let quiet = now - last
            let next: RecordingSilenceState
            if quiet >= interval { next = .expired }
            else if quiet >= interval - min(30, interval / 2) { next = .warning }
            else { next = .listening }
            defer { state.phase = next }
            return next != state.phase
        }
    }

    func setPaused(_ paused: Bool, at now: Double) {
        state.withLock { state in
            state.paused = paused
            state.phase = .listening
            state.acceptSoundAfter = now
            if !paused, state.lastSound != nil { state.lastSound = now }
        }
    }

    func keepRecording(at now: Double) {
        state.withLock { state in
            guard !state.paused, !state.claimed, state.lastSound != nil else { return }
            state.lastSound = now
            state.phase = .listening
        }
    }

    func claimExpiry(at now: Double) -> Bool {
        state.withLock { state in
            guard !state.claimed, !state.paused, state.phase == .expired,
                  let last = state.lastSound, now - last >= interval else { return false }
            state.claimed = true
            return true
        }
    }
}
