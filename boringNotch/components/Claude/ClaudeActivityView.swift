//
//  ClaudeActivityView.swift
//  boringNotch
//
//  "Claude" tab of the open notch: the most recent Claude sessions, whether each one is
//  running, and how much of its context window is left.
//

import SwiftUI

struct ClaudeActivityView: View {
    @ObservedObject private var activity = ClaudeActivityManager.shared

    var body: some View {
        Group {
            if activity.sessions.isEmpty && !activity.appState.isRunning {
                emptyState
            } else {
                // Three slots: the Claude app card (while the app is open) plus the newest Code sessions.
                let showApp = activity.appState.isRunning
                let sessions = Array(activity.sessions.prefix(showApp ? 2 : 3))
                HStack(alignment: .top, spacing: StatsStyle.cardSpacing) {
                    if showApp {
                        ClaudeAppCard(state: activity.appState)
                            .modifier(OpensOnClick(help: "Open the Claude app") { activity.openClaudeApp() })
                    }
                    ForEach(sessions) { session in
                        ClaudeSessionCard(session: session)
                            .modifier(OpensOnClick(
                                enabled: session.canOpen,
                                help: session.desktopSessionID != nil ? "Open this session in the Claude app"
                                    : session.pid != nil ? "Show the terminal running this session"
                                    : "This session has ended") { activity.open(session) })
                            .overlay {
                                if session.needsYou {
                                    RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous)
                                        .stroke(ClaudeSessionCard.needsYouColor.opacity(0.8), lineWidth: 1.5)
                                }
                            }
                    }
                    // Keep card widths stable when fewer than three cards exist.
                    ForEach(0..<max(0, 3 - sessions.count - (showApp ? 1 : 0)), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { activity.start() }
        .onDisappear { activity.stop() }
    }

    private var emptyState: some View {
        StatsCard {
            VStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.gray)
                Text(activity.hasLoaded ? "No Claude Code sessions yet" : "Looking for Claude sessions…")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.gray)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Notch pulse

/// An orange edge that breathes around the closed notch while a Claude session needs the user.
struct NeedsYouPulse: View {
    let shape: NotchShape
    @ObservedObject private var activity = ClaudeActivityManager.shared
    @State private var bright = false

    var body: some View {
        ZStack {
            if activity.needsYouCount > 0 {
                shape
                    .stroke(ClaudeSessionCard.needsYouColor, lineWidth: 3)
                    .clipShape(shape)  // keep only the inner half: a 1.5 pt line inside the notch
                    .opacity(bright ? 1 : 0.2)
                    .onAppear {
                        bright = false
                        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { bright = true }
                    }
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .onAppear { activity.start() }
        .onDisappear { activity.stop() }
    }
}

// MARK: - Click to open

/// Makes a card a button: hover lights it up a little, click runs the action.
private struct OpensOnClick: ViewModifier {
    var enabled = true
    let help: String
    let action: () -> Void
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if enabled && hovering {
                    RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if enabled && hovering {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(7)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(enabled && hovering ? 1.015 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture { if enabled { action() } }
            .help(help)
    }
}

// MARK: - Claude app card

/// The Claude desktop app. Chats are stored on Anthropic's servers, so there is no local
/// token count: the card only says whether the app is open or in front.
private struct ClaudeAppCard: View {
    let state: ClaudeAppState

    private var inUse: Bool {
        if case .inUse = state { return true }
        return false
    }

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    StatusDot(running: inUse)
                    Text(inUse ? "IN USE" : "OPEN")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.9)
                        .foregroundStyle(inUse ? StatsStyle.accent : .gray)
                    Spacer(minLength: 4)
                    if case .inUse(let since) = state {
                        TimelineView(.periodic(from: since, by: 30)) { context in
                            Text(duration(from: since, to: context.date))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.gray)
                                .monospacedDigit()
                        }
                    }
                }

                Text("Claude app")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.top, 5)

                Text("Chat")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.gray)
                    .padding(.top, 1)

                Spacer(minLength: 4)

                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(inUse ? StatsStyle.accent : .gray)
                    Text("Chat tokens aren't stored on this Mac")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func duration(from start: Date, to now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(start)) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m" }
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}

// MARK: - Session card

struct ClaudeSessionCard: View {
    let session: ClaudeSession

    static let needsYouColor = Color(red: 1.0, green: 0.62, blue: 0.2)

    private var statusLabel: String {
        session.needsYou ? "NEEDS YOU" : session.isRunning ? "RUNNING" : "IDLE"
    }

    private var statusColor: Color {
        session.needsYou ? Self.needsYouColor : session.isRunning ? StatsStyle.accent : .gray
    }

    private var gaugeColor: Color {
        switch session.remainingFraction {
        case ..<0.15: return StatsStyle.critical
        case ..<0.40: return StatsStyle.warning
        default: return StatsStyle.accent
        }
    }

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    StatusDot(running: session.isRunning || session.needsYou,
                              color: session.needsYou ? Self.needsYouColor : StatsStyle.accent)
                    Text(statusLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.9)
                        .foregroundStyle(statusColor)
                    Spacer(minLength: 4)
                    Text(session.needsYou ? (session.waitingFor ?? "waiting")
                         : session.isRunning ? session.model : relativeTime(session.lastActivity))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Text(session.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)

                Text(session.project)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.gray)
                    .lineLimit(1)
                    .padding(.top, 1)

                Spacer(minLength: 4)

                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text("\(Int((session.remainingFraction * 100).rounded()))%")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("left")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.gray)
                    Spacer(minLength: 0)
                    Text("\(compact(session.contextTokens)) / \(compact(session.contextLimit))")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                GaugeBar(fraction: session.remainingFraction, color: gaugeColor, height: 5)
                    .padding(.top, 3)
            }
        }
    }

    /// 226_754 -> "227K", 1_000_000 -> "1M"
    private func compact(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            let m = Double(tokens) / 1_000_000
            return m == m.rounded() ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if tokens >= 1_000 { return "\(Int((Double(tokens) / 1_000).rounded()))K" }
        return "\(tokens)"
    }

    private func relativeTime(_ date: Date) -> String {
        let seconds = Int(Date().timeIntervalSince(date))
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86_400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86_400)d ago"
    }
}

private struct StatusDot: View {
    let running: Bool
    var color: Color = StatsStyle.accent
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(running ? color : Color.gray.opacity(0.6))
            .frame(width: 6, height: 6)
            .overlay {
                if running {
                    Circle()
                        .stroke(color.opacity(0.6), lineWidth: 1)
                        .scaleEffect(pulse ? 2.2 : 1)
                        .opacity(pulse ? 0 : 1)
                }
            }
            .onAppear { updatePulse() }
            .onChange(of: running) { updatePulse() }
    }

    private func updatePulse() {
        if running {
            pulse = false
            withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) {
                pulse = true
            }
        } else {
            withAnimation(nil) { pulse = false }
        }
    }
}

#Preview {
    ClaudeActivityView()
        .frame(width: 578, height: 135)
        .padding(12)
        .background(.black)
}
