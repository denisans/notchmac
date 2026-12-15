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
    @ObservedObject private var usage = ClaudeUsageManager.shared

    var body: some View {
        GeometryReader { geo in
            // Three cards fit; the rest (more sessions) scroll sideways.
            let cardWidth = max(150, (geo.size.width - 2 * StatsStyle.cardSpacing) / 3)
            let showApp = activity.appState.isRunning
            let sessions = Array(activity.sessions.prefix(8))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: StatsStyle.cardSpacing) {
                    ClaudeLimitsCard(usage: usage.usage, connected: usage.isConnected, error: usage.connectError,
                                     fetching: usage.isFetching, fetchError: usage.fetchError) {
                        usage.connect()
                    }
                    .modifier(OpensOnClick(help: "Click to get the latest numbers", icon: "arrow.clockwise") {
                        usage.fetchLive()
                    })
                    .frame(width: cardWidth)
                    ClaudeTokensCard(usage: usage.usage)
                        .frame(width: cardWidth)
                    if showApp {
                        ClaudeAppCard(state: activity.appState, chat: activity.currentChat)
                            .modifier(OpensOnClick(help: "Open the Claude app") { activity.openClaudeApp() })
                            .frame(width: cardWidth)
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
                            .frame(width: cardWidth)
                    }
                    if sessions.isEmpty && !showApp {
                        emptyState.frame(width: cardWidth)
                    }
                }
                // Cards keep the row's height (their content never pushes them taller),
                // with room for the hover zoom so their edges aren't cut.
                .frame(height: max(0, geo.size.height - 6), alignment: .top)
                .padding(.vertical, 3)
                .padding(.horizontal, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            activity.start()
            usage.start()
        }
        .onDisappear {
            activity.stop()
            usage.stop()
        }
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
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Plan limits card

/// 5-hour and weekly plan limits (what's left, and when each window resets).
struct ClaudeLimitsCard: View {
    let usage: ClaudeUsage
    let connected: Bool
    let error: String?
    var fetching = false
    var fetchError: String? = nil
    let onConnect: () -> Void

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(StatsStyle.accent)
                    Text("PLAN LIMITS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.9)
                        .foregroundStyle(StatsStyle.accent)
                    Spacer(minLength: 4)
                    if fetching {
                        HStack(spacing: 3) {
                            SpinningArrow()
                            Text("updating")
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(StatsStyle.accent)
                    } else if let fetchError {
                        Text(fetchError)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(StatsStyle.warning)
                            .lineLimit(1)
                    } else if let updated = usage.limitsUpdated, usage.fiveHour != nil || usage.week != nil {
                        let stale = Date().timeIntervalSince(updated) > 15 * 60
                        Text(ClaudeLimitsCard.ago(updated))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(stale ? StatsStyle.warning : .gray)
                            .help("When these numbers were measured. Click the card to update.")
                    }
                }

                if usage.fiveHour != nil || usage.week != nil {
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach([usage.fiveHour, usage.week].compactMap { $0 },
                                    id: \.label) { w in
                                LimitRow(window: w, now: ctx.date, fixedTime: fixedTime)
                            }
                        }
                    }
                    .padding(.top, 7)
                    .opacity(fetching ? 0.55 : 1)
                    .animation(.easeOut(duration: 0.2), value: fetching)
                    Spacer(minLength: 0)
                } else if connected {
                    Spacer(minLength: 4)
                    Text("Waiting for Claude Code to report your limits. They show up after its next reply.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.gray)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                } else {
                    Text("5-hour and weekly limits come from Claude Code's status line.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.gray)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                    Spacer(minLength: 4)
                    if let error {
                        Text(error)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(StatsStyle.warning)
                            .lineLimit(2)
                            .padding(.bottom, 4)
                    }
                    Button(action: onConnect) {
                        Text("Connect")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(StatsStyle.accent))
                    }
                    .buttonStyle(.plain)
                    .help("Adds a status line to ~/.claude/settings.json that saves Claude Code's limit numbers for notchmac")
                }
            }
        }
        .overlay {
            if isCritical {
                CriticalCardGlow(fixedTime: fixedTime)
            }
        }
    }

    /// Fixed animation time for previews / tests.
    var fixedTime: Double? = nil

    private var isCritical: Bool {
        ([usage.fiveHour, usage.week].compactMap { $0 } + usage.otherWindows)
            .contains { $0.remainingPercent() < 15 }
    }

    static func ago(_ date: Date) -> String {
        let m = max(0, Int(Date().timeIntervalSince(date)) / 60)
        if m < 1 { return "just now" }
        if m < 60 { return "\(m)m ago" }
        if m < 24 * 60 { return "\(m / 60)h ago" }
        return "\(m / 1440)d ago"
    }
}

struct LimitRow: View {
    let window: ClaudeRateWindow
    let now: Date
    /// Fixed animation time for previews / tests (`nil` = live).
    var fixedTime: Double?

    enum Level { case ok, low, critical }

    static func level(_ left: Double) -> Level {
        left < 15 ? .critical : left < 40 ? .low : .ok
    }

    var body: some View {
        let left = window.remainingPercent(at: now)
        let level = Self.level(left)
        if level == .ok || fixedTime != nil {
            content(left: left, level: level, t: fixedTime ?? 0)
        } else {
            // Only animate while the limit is running low.
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                content(left: left, level: level, t: ctx.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    @ViewBuilder
    private func content(left: Double, level: Level, t: Double) -> some View {
        // 0...1 waves: a quick heartbeat for critical, a slow breath for low.
        let beat = Self.heartbeat(t)
        let breath = 0.5 + 0.5 * sin(t * 2 * .pi / 2.4)
        let blink = 0.5 + 0.5 * sin(t * 2 * .pi / 1.0)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                if level == .critical {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(StatsStyle.critical)
                        .opacity(0.35 + 0.65 * blink)
                }
                Text(window.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Spacer(minLength: 2)
                Text("\(Int(left.rounded()))%")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(level == .critical ? StatsStyle.critical : level == .low ? StatsStyle.warning : .white)
                    .monospacedDigit()
                    .scaleEffect(level == .critical ? 1 + 0.14 * beat : 1, anchor: .trailing)
                    .shadow(color: level == .critical ? StatsStyle.critical.opacity(0.7 * beat) : .clear, radius: 6)
                Text(level == .critical ? "left!" : "left")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(level == .critical ? StatsStyle.critical.opacity(0.85) : .gray)
            }
            ZStack {
                GaugeBar(fraction: left / 100, color: color(left), height: 4)
                    .opacity(level == .critical ? 0.55 + 0.45 * blink : level == .low ? 0.75 + 0.25 * breath : 1)
                    .shadow(color: level == .ok ? .clear : color(left).opacity(level == .critical ? 0.9 * beat : 0.4 * breath),
                            radius: level == .critical ? 6 : 3)
                if level == .critical {
                    // A spark that runs along the empty track, toward what's left.
                    GeometryReader { geo in
                        let x = geo.size.width * (1 - (t.truncatingRemainder(dividingBy: 1.6) / 1.6))
                        Circle()
                            .fill(StatsStyle.critical)
                            .frame(width: 4, height: 4)
                            .shadow(color: StatsStyle.critical, radius: 4)
                            .position(x: max(x, geo.size.width * left / 100), y: 2)
                            .opacity(x > geo.size.width * left / 100 ? 0.9 : 0)
                    }
                    .frame(height: 4)
                }
            }
            if let resets = window.resetsAt, resets > now {
                Text("resets \(Self.resetText(resets, now: now))")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(level == .critical ? .white.opacity(0.75) : .gray)
                    .monospacedDigit()
            }
        }
    }

    /// Two quick pulses, then rest (like a heartbeat), period 1.2 s. Returns 0...1.
    static func heartbeat(_ t: Double) -> Double {
        let p = t.truncatingRemainder(dividingBy: 1.2) / 1.2
        func bump(_ c: Double, _ w: Double) -> Double { max(0, 1 - abs(p - c) / w) }
        return max(bump(0.08, 0.08), 0.7 * bump(0.28, 0.08))
    }

    private func color(_ left: Double) -> Color {
        left < 15 ? StatsStyle.critical : left < 40 ? StatsStyle.warning : StatsStyle.accent
    }

    static func resetText(_ date: Date, now: Date) -> String {
        let secs = Int(date.timeIntervalSince(now))
        let f = DateFormatter()
        if secs < 24 * 3600 {
            f.dateFormat = "HH:mm"
            let h = secs / 3600, m = (secs % 3600) / 60
            return "\(f.string(from: date)) · in \(h > 0 ? "\(h)h " : "")\(m)m"
        }
        f.dateFormat = "EEE HH:mm"
        return f.string(from: date)
    }
}

/// The card's edge breathing red while a limit is almost used up.
private struct CriticalCardGlow: View {
    var fixedTime: Double?

    var body: some View {
        if let fixedTime {
            glow(fixedTime)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                glow(ctx.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func glow(_ t: Double) -> some View {
        let beat = LimitRow.heartbeat(t)
        return RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous)
            .strokeBorder(StatsStyle.critical.opacity(0.25 + 0.6 * beat), lineWidth: 1.5)
            .shadow(color: StatsStyle.critical.opacity(0.5 * beat), radius: 8)
            .allowsHitTesting(false)
    }
}

// MARK: - Token usage card

/// Tokens used with the current model (and all models) in the last 5 hours and 7 days.
struct ClaudeTokensCard: View {
    let usage: ClaudeUsage

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "number")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(StatsStyle.accent)
                    Text("TOKENS")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.9)
                        .foregroundStyle(StatsStyle.accent)
                    Spacer(minLength: 4)
                    Text("Claude Code")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                    // Short explanation on a small icon, instead of a tooltip over the whole card
                    // (that one popped up on every hover and covered the next card).
                    Image(systemName: "info.circle")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.gray.opacity(0.7))
                        .help("Input + output tokens from Claude Code on this Mac. Cache reads not counted.")
                }

                Text(usage.currentModel.isEmpty ? "Current model" : usage.currentModel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.top, 5)

                if !usage.tokensScanned {
                    Spacer(minLength: 4)
                    Text("Counting…").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.gray)
                    Spacer(minLength: 0)
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        stat(usage.modelTokens5h, "last 5h")
                        stat(usage.modelTokensWeek, "7 days")
                    }
                    .padding(.top, 6)
                    Spacer(minLength: 4)
                    Text("All models: \(Self.compact(usage.allTokens5h)) · \(Self.compact(usage.allTokensWeek))")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
        }
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(Self.compact(value))
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.gray)
        }
    }

    static func compact(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: n >= 10_000_000 ? "%.0fM" : "%.1fM", Double(n) / 1_000_000) }
        if n >= 1_000 { return "\(Int((Double(n) / 1_000).rounded()))K" }
        return "\(n)"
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
/// A small arrow that keeps turning (the limits card while it fetches).
private struct SpinningArrow: View {
    @State private var on = false
    var body: some View {
        Image(systemName: "arrow.clockwise")
            .font(.system(size: 9, weight: .bold))
            .rotationEffect(.degrees(on ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: on)
            .onAppear { on = true }
    }
}

private struct OpensOnClick: ViewModifier {
    var enabled = true
    let help: String
    var icon = "arrow.up.right"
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
                    Image(systemName: icon)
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
    /// The chat open in the app, when its cache shows one.
    var chat: ClaudeChat?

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

                if let chat {
                    Text(chat.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 5)

                    Text(chatSubtitle(chat))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                        .padding(.top, 1)

                    Spacer(minLength: 4)

                    if let last = chat.lastMessage {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "person.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(inUse ? StatsStyle.accent : .gray)
                                .padding(.top, 1)
                            Text(last)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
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
                        Text("Open a chat to see it here")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.gray)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func chatSubtitle(_ chat: ClaudeChat) -> String {
        var parts = ["Chat"]
        if let n = chat.messageCount, n > 0 { parts.append("\(n) messages") }
        let ago = Int(Date().timeIntervalSince(chat.updated ?? chat.lastOpened))
        parts.append(ago < 60 ? "active now" : ago < 3600 ? "\(ago / 60)m ago" : ago < 86_400 ? "\(ago / 3600)h ago" : "\(ago / 86_400)d ago")
        return parts.joined(separator: " · ")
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
