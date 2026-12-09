//
//  PomodoroView.swift
//  boringNotch
//
//  "Focus" tab of the open notch, and the small countdown ring shown in the closed notch.
//

import Defaults
import SwiftUI

struct PomodoroView: View {
    @ObservedObject private var pomodoro = PomodoroManager.shared
    @ObservedObject private var clock = PomodoroManager.shared.clock

    var body: some View {
        HStack(spacing: StatsStyle.cardSpacing) {
            StatsCard {
                HStack(spacing: 16) {
                    PomodoroRing(progress: clock.progress, color: pomodoro.phase.color, lineWidth: 7)
                        .frame(width: 92, height: 92)
                        .overlay {
                            VStack(spacing: 0) {
                                Text(PomodoroManager.format(clock.remaining))
                                    .font(.system(size: 21, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .monospacedDigit()
                                    .contentTransition(.numericText(countsDown: true))
                                Text(pomodoro.phase.label.uppercased())
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundStyle(pomodoro.phase.color)
                            }
                        }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(headline)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            ForEach(0..<PomodoroManager.roundsPerCycle, id: \.self) { i in
                                Circle()
                                    .fill(i < pomodoro.roundsDone ? pomodoro.phase.color : Color.white.opacity(0.15))
                                    .frame(width: 7, height: 7)
                            }
                            Text("\(pomodoro.roundsDone)/\(PomodoroManager.roundsPerCycle) before long break")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.gray)
                                .padding(.leading, 3)
                        }
                        HStack(spacing: 8) {
                            ControlButton(
                                icon: pomodoro.isRunning ? "pause.fill" : "play.fill",
                                label: pomodoro.isRunning ? "Pause" : (pomodoro.isActive ? "Resume" : "Start"),
                                prominent: true, tint: pomodoro.phase.color
                            ) { pomodoro.toggle() }
                            ControlButton(icon: "forward.end.fill", label: "Skip") { pomodoro.skip() }
                            ControlButton(icon: "arrow.counterclockwise", label: "Reset") { pomodoro.reset() }
                                .disabled(!pomodoro.isActive)
                                .opacity(pomodoro.isActive ? 1 : 0.4)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
            }

            StatsCard {
                VStack(alignment: .leading, spacing: 0) {
                    CardHeader(icon: "flame.fill", title: "TODAY")
                    Spacer(minLength: 4)
                    HStack(alignment: .lastTextBaseline, spacing: 4) {
                        Text("\(pomodoro.focusRoundsToday)")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(.white)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(pomodoro.focusRoundsToday == 1 ? "round" : "rounds")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.gray)
                    }
                    Text("\(pomodoro.focusRoundsToday * Defaults[.pomodoroFocusMinutes]) min focused")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                }
            }
            .frame(width: 130)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth, value: clock.remaining)
    }

    private var headline: String {
        switch (pomodoro.phase, pomodoro.isRunning, pomodoro.isActive) {
        case (.focus, true, _): return "Heads down, you got this"
        case (.focus, false, true): return "Paused"
        case (.focus, false, false): return "Ready to focus?"
        case (_, true, _): return "Stretch, drink some water"
        case (_, false, _): return "Break is paused"
        }
    }
}

private struct ControlButton: View {
    let icon: String
    let label: String
    var prominent = false
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(label).font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(prominent ? .black : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(prominent ? tint : Color.white.opacity(0.1))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Progress ring: a dim track and the elapsed part on top, starting at 12 o'clock.
struct PomodoroRing: View {
    let progress: Double
    let color: Color
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, 1 - progress))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
    }
}

/// Countdown in the closed notch's left ear: a ring with the minutes left inside.
struct ClosedNotchPomodoro: View {
    @ObservedObject private var pomodoro = PomodoroManager.shared
    @ObservedObject private var clock = PomodoroManager.shared.clock
    let size: CGFloat

    var body: some View {
        PomodoroRing(progress: clock.progress, color: pomodoro.phase.color, lineWidth: 2)
            .overlay {
                Text(label)
                    .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(pomodoro.isRunning ? 1 : 0.5))
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
            }
            .frame(width: size, height: size)
            .help("\(pomodoro.phase.label): \(PomodoroManager.format(clock.remaining)) left")
    }

    /// Minutes, rounded up ("25" ... "1"); seconds in the last minute.
    private var label: String {
        let s = Int(clock.remaining)
        return s > 60 ? "\((s + 59) / 60)" : "\(s)"
    }
}
