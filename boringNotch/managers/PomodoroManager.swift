//
//  PomodoroManager.swift
//  boringNotch
//
//  Pomodoro focus timer: 4 focus rounds with short breaks, then a long break.
//  A focus round ends -> its break starts by itself; a break ends -> waits for the user.
//
//  The 1-second tick runs only while the timer is running.
//  State is saved to UserDefaults, so quitting / relaunching the app keeps the timer going:
//  a running timer keeps counting against its end date while the app is closed.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class PomodoroManager: ObservableObject {
    static let shared = PomodoroManager()

    enum Phase: String, Codable, Equatable {
        case focus, shortBreak, longBreak

        var label: String {
            switch self {
            case .focus: return "Focus"
            case .shortBreak: return "Short break"
            case .longBreak: return "Long break"
            }
        }

        var color: Color {
            switch self {
            case .focus: return Color(red: 1.0, green: 0.42, blue: 0.38)
            case .shortBreak, .longBreak: return StatsStyle.accent
            }
        }
    }

    static let roundsPerCycle = 4

    // These change rarely, so views that only need them (the notch layout) don't redraw every second.
    @Published private(set) var phase: Phase = .focus
    @Published private(set) var isRunning = false
    /// Started and not reset: the closed notch shows the countdown ring.
    @Published private(set) var isActive = false
    /// Focus rounds finished in the current cycle (0...3).
    @Published private(set) var roundsDone = 0
    @Published private(set) var focusRoundsToday = 0

    /// Per-second state lives in its own object.
    let clock = Clock()

    final class Clock: ObservableObject {
        @Published fileprivate(set) var remaining: TimeInterval = 25 * 60
        @Published fileprivate(set) var duration: TimeInterval = 25 * 60
        var progress: Double { duration > 0 ? 1 - remaining / duration : 0 }
    }

    private var endDate: Date?
    private var timer: Timer?
    private var todayKey = PomodoroManager.dayKey(Date())

    private init() {
        if !restore() { resetClock() }
    }

    // MARK: Controls

    func toggle() { isRunning ? pause() : start() }

    func start() {
        guard !isRunning else { return }
        if clock.remaining <= 0 { resetClock() }
        endDate = Date().addingTimeInterval(clock.remaining)
        isRunning = true
        isActive = true
        startTicking()
        save()
    }

    func pause() {
        guard isRunning else { return }
        tick()
        isRunning = false
        endDate = nil
        stopTicking()
        save()
    }

    /// Back to a fresh focus round; the cycle's progress is kept.
    func reset() {
        pause()
        phase = .focus
        isActive = false
        resetClock()
        save()
    }

    /// Jump to the next phase without counting the current one.
    func skip() {
        let wasRunning = isRunning
        pause()
        advance(countFocus: false)
        if wasRunning || phase != .focus { start() } else { save() }
    }

    // MARK: Timing

    private func startTicking() {
        stopTicking()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        t.tolerance = 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTicking() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let endDate else { return }
        let left = max(0, endDate.timeIntervalSinceNow.rounded())
        if left != clock.remaining { clock.remaining = left }
        if left <= 0 { finishPhase() }
    }

    private func finishPhase() {
        isRunning = false
        endDate = nil
        stopTicking()
        let finished = phase
        NSSound(named: finished == .focus ? "Glass" : "Hero")?.play()
        advance(countFocus: true)
        // Focus done -> the break starts by itself. Break done -> wait for the user.
        if finished == .focus {
            MascotProgress.shared.award(5)  // a full focus round
            start()
        } else {
            save()
        }
    }

    private func advance(countFocus: Bool) {
        switch phase {
        case .focus:
            if countFocus {
                rollDay()
                focusRoundsToday += 1
            }
            roundsDone += 1
            if roundsDone >= Self.roundsPerCycle {
                roundsDone = 0
                phase = .longBreak
            } else {
                phase = .shortBreak
            }
        case .shortBreak, .longBreak:
            phase = .focus
        }
        resetClock()
    }

    private func resetClock() {
        let minutes: Int
        switch phase {
        case .focus: minutes = Defaults[.pomodoroFocusMinutes]
        case .shortBreak: minutes = Defaults[.pomodoroBreakMinutes]
        case .longBreak: minutes = Defaults[.pomodoroLongBreakMinutes]
        }
        let duration = TimeInterval(max(1, minutes) * 60)
        clock.duration = duration
        clock.remaining = duration
    }

    private func rollDay() {
        let key = Self.dayKey(Date())
        if key != todayKey {
            todayKey = key
            focusRoundsToday = 0
        }
    }

    // MARK: Persistence

    private struct Saved: Codable {
        var phase: Phase
        var isRunning: Bool
        var isActive: Bool
        var roundsDone: Int
        var focusRoundsToday: Int
        var todayKey: Int
        var endDate: Date?
        var remaining: TimeInterval
        var duration: TimeInterval
    }

    private static let storageKey = "pomodoroState"

    private func save() {
        let saved = Saved(
            phase: phase, isRunning: isRunning, isActive: isActive, roundsDone: roundsDone,
            focusRoundsToday: focusRoundsToday, todayKey: todayKey, endDate: endDate,
            remaining: clock.remaining, duration: clock.duration)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    /// Restores the last saved state. A timer that ran out while the app was closed is
    /// caught up the same way it would have played out (focus -> break starts by itself).
    private func restore() -> Bool {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
            let saved = try? JSONDecoder().decode(Saved.self, from: data)
        else { return false }

        phase = saved.phase
        isActive = saved.isActive
        roundsDone = saved.roundsDone
        focusRoundsToday = saved.focusRoundsToday
        todayKey = saved.todayKey
        rollDay()
        clock.duration = saved.duration
        clock.remaining = saved.remaining

        guard saved.isRunning, var end = saved.endDate else { return true }

        let now = Date()
        if end <= now && phase == .focus {
            // Focus ended while closed: count it, then its break ran from that moment.
            advance(countFocus: true)
            end = end.addingTimeInterval(clock.duration)
        }
        if end <= now {
            // The break is over too: wait for the user on a fresh focus round.
            if phase != .focus { advance(countFocus: false) }
            save()
            return true
        }
        clock.remaining = max(0, end.timeIntervalSince(now).rounded())
        endDate = end
        isRunning = true
        isActive = true
        startTicking()
        return true
    }

    private static func dayKey(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10_000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    static func format(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
