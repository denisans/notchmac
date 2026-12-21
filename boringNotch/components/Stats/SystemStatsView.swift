//
//  SystemStatsView.swift
//  boringNotch
//
//  "Stats" tab of the open notch: battery details on the left,
//  CPU / GPU / Memory / Storage cards on the right.
//

import SwiftUI

// MARK: - Style

enum StatsStyle {
    /// Mint accent used for gauges, sparklines and the "charging" label.
    static let accent = Color(red: 0.49, green: 0.89, blue: 0.65)
    static let warning = Color(red: 1.0, green: 0.80, blue: 0.30)
    static let critical = Color(red: 1.0, green: 0.38, blue: 0.35)

    static let cardRadius: CGFloat = 14
    static let cardSpacing: CGFloat = 8
    static let cardFill = Color.white.opacity(0.07)
    static let cardStroke = Color.white.opacity(0.08)
    static let track = Color.white.opacity(0.12)
}

// MARK: - Network

struct NetworkStatCard: View {
    @ObservedObject var stats: SystemStatsManager
    @ObservedObject private var speedTest = SpeedTestRunner.shared

    private static let upColor = Color(red: 0.45, green: 0.65, blue: 1.0)

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(icon: "network", title: "NET")
                Spacer(minLength: 2)
                rateRow(icon: "arrow.down", rate: stats.downloadRate, color: StatsStyle.accent)
                rateRow(icon: "arrow.up", rate: stats.uploadRate, color: Self.upColor)
                    .padding(.top, 2)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 5)
                speedTestSection
            }
        }
    }

    /// Speed test: a button, then progress, then the result (tap again to re-run).
    @ViewBuilder
    private var speedTestSection: some View {
        switch speedTest.state {
        case .running(let since):
            TimelineView(.periodic(from: since, by: 1)) { context in
                let elapsed = Int(context.date.timeIntervalSince(since))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini)
                        Text("Testing…")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    GaugeBar(
                        fraction: min(1, Double(elapsed) / Double(SpeedTestRunner.maxSeconds)),
                        color: StatsStyle.accent, height: 3)
                }
            }
        case .failed(let message):
            Button { speedTest.run() } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(message).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(StatsStyle.warning)
                    Text("Tap to retry").font(.system(size: 9, weight: .medium)).foregroundStyle(.gray)
                }
            }
            .buttonStyle(.plain)
        case .idle:
            if let result = speedTest.last {
                Button { speedTest.run() } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        resultRow("arrow.down.circle.fill", result.downloadBitsPerSecond, StatsStyle.accent)
                        resultRow("arrow.up.circle.fill", result.uploadBitsPerSecond, Self.upColor)
                        Text(footnote(result))
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.gray)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Speed test (Apple's networkQuality). Click to test again.")
            } else {
                Button { speedTest.run() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "speedometer").font(.system(size: 9, weight: .bold))
                        Text("Speed test").font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(StatsStyle.accent))
                }
                .buttonStyle(.plain)
                .help("Measure your internet speed with Apple's servers (about 20 s)")
            }
        }
    }

    private func resultRow(_ icon: String, _ bits: Double, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9)).foregroundStyle(color)
            Text(SpeedTestRunner.format(bits))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func footnote(_ result: SpeedTestRunner.Result) -> String {
        let ago = Int(Date().timeIntervalSince(result.date))
        let when = ago < 60 ? "now" : ago < 3600 ? "\(ago / 60)m ago" : ago < 86_400 ? "\(ago / 3600)h ago" : "\(ago / 86_400)d ago"
        if let ms = result.latencyMs { return "\(Int(ms.rounded())) ms · \(when)" }
        return when
    }

    private func rateRow(icon: String, rate: Double, color: Color) -> some View {
        // Above 1 MB/s the arrow starts moving; faster traffic, faster arrow.
        let busy = rate >= 1_000_000
        return HStack(spacing: 4) {
            StatClock(mood: busy ? .charging : .normal) { t in
                let period = rate >= 10_000_000 ? 0.35 : 0.7
                let p = t.truncatingRemainder(dividingBy: period) / period
                let dir: CGFloat = icon == "arrow.down" ? 1 : -1
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(color)
                    .offset(y: busy ? dir * CGFloat(-2.5 + 5 * p) : 0)
                    .opacity(busy ? 1 - 0.6 * abs(p - 0.5) * 2 + 0.3 : 1)
                    .frame(height: 11)
                    .clipped()
            }
            Text(Self.format(rate))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    private func normalized(_ values: [Double]) -> [Double] {
        let peak = max(values.max() ?? 0, 50_000)  // ≥ 50 KB/s so idle noise stays flat
        return values.map { $0 / peak }
    }

    /// 1_234 -> "1.2 KB/s", 12_345_678 -> "12 MB/s"
    static func format(_ bytesPerSecond: Double) -> String {
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var value = bytesPerSecond
        var unit = 0
        while value >= 1000 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let number = value < 10 && unit > 0 ? String(format: "%.1f", value) : String(Int(value.rounded()))
        return "\(number) \(units[unit])"
    }
}

// MARK: - Main view

struct SystemStatsView: View {
    @ObservedObject private var stats = SystemStatsManager.shared
    @ObservedObject private var batteryModel = BatteryStatusViewModel.shared

    var body: some View {
        HStack(alignment: .top, spacing: StatsStyle.cardSpacing) {
            BatteryStatsCard(stats: stats, level: Double(batteryModel.levelBattery))
                .frame(width: 172)

            VStack(spacing: StatsStyle.cardSpacing) {
                HStack(spacing: StatsStyle.cardSpacing) {
                    SparklineStatCard(
                        icon: "cpu",
                        title: "CPU",
                        trailing: stats.chipName,
                        value: percentText(stats.cpuUsage),
                        history: stats.cpuHistory,
                        mood: Self.loadMood(stats.cpuUsage)
                    )
                    SparklineStatCard(
                        icon: "square.3.layers.3d",
                        title: "GPU",
                        trailing: stats.gpuCoreCount.map { "\($0)-core" } ?? "",
                        value: stats.gpuAvailable ? percentText(stats.gpuUsage) : "–",
                        history: stats.gpuHistory,
                        mood: stats.gpuAvailable ? Self.loadMood(stats.gpuUsage) : .normal
                    )
                }
                HStack(spacing: StatsStyle.cardSpacing) {
                    BarStatCard(
                        icon: "memorychip",
                        title: "RAM",
                        trailing: "of \(gibText(stats.memoryTotalBytes))",
                        value: gibText(stats.memoryUsedBytes),
                        fraction: fraction(stats.memoryUsedBytes, of: stats.memoryTotalBytes),
                        mood: Self.memoryMood(fraction(stats.memoryUsedBytes, of: stats.memoryTotalBytes))
                    )
                    BarStatCard(
                        icon: "internaldrive",
                        title: "DISK",
                        trailing: "of \(gbText(stats.storage.totalBytes))",
                        value: gbText(stats.storage.freeBytes),
                        valueSuffix: "free",
                        fraction: stats.storage.usedFraction,
                        mood: Self.diskMood(free: stats.storage.freeBytes, total: stats.storage.totalBytes)
                    )
                }
            }

            NetworkStatCard(stats: stats)
                .frame(width: 96)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { stats.start() }
        .onDisappear { stats.stop() }
    }

    // MARK: Moods

    /// CPU / GPU: busy from 70 %, maxed out from 90 %.
    static func loadMood(_ usage: Double) -> StatMood {
        usage >= 0.9 ? .critical : usage >= 0.7 ? .warning : .normal
    }

    /// macOS keeps memory full on purpose, so only warn near the top.
    static func memoryMood(_ used: Double) -> StatMood {
        used >= 0.95 ? .critical : used >= 0.88 ? .warning : .normal
    }

    /// Disk: low under 15 % (or 30 GB) free, critical under 5 % (or 10 GB).
    static func diskMood(free: UInt64, total: UInt64) -> StatMood {
        guard total > 0 else { return .normal }
        let f = Double(free) / Double(total)
        if f < 0.05 || free < 10_000_000_000 { return .critical }
        if f < 0.15 || free < 30_000_000_000 { return .warning }
        return .normal
    }

    // MARK: Formatting

    private func percentText(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    private func fraction(_ part: UInt64, of total: UInt64) -> Double {
        total > 0 ? min(1, Double(part) / Double(total)) : 0
    }

    /// Memory is reported in binary units so 16 GiB reads as "16 GB", like Activity Monitor.
    private func gibText(_ bytes: UInt64) -> String {
        "\(Int((Double(bytes) / 1_073_741_824).rounded())) GB"
    }

    /// Disk space is reported in decimal units, like Finder.
    private func gbText(_ bytes: UInt64) -> String {
        "\(Int((Double(bytes) / 1_000_000_000).rounded())) GB"
    }
}

// MARK: - Card chrome

struct StatsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous)
                    .fill(StatsStyle.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous)
                    .strokeBorder(StatsStyle.cardStroke, lineWidth: 1)
            )
    }
}

struct CardHeader: View {
    let icon: String
    let title: String
    var trailing: String = ""
    var trailingIcon: String?
    /// Animates the leading icon (bolt pulses while charging, blinks when critical).
    var iconMood: StatMood = .normal
    /// Animates the trailing icon + text (thermal warnings).
    var trailingMood: StatMood = .normal
    /// Overrides the trailing colour (the thermometer is blue when cool, amber, orange, red).
    var trailingColor: Color?
    /// Shakes the trailing icon; by default only when the mood isn't normal.
    var trailingWiggle: Bool?

    var body: some View {
        HStack(spacing: 5) {
            StatClock(mood: iconMood) { t in
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(iconMood == .normal ? Color.gray : iconMood.color)
                    .opacity(iconMood == .normal ? 1 : 0.45 + 0.55 * StatsAnimation.breath(t, period: iconMood == .critical ? 0.9 : 1.6))
                    .scaleEffect(iconMood == .charging ? 1 + 0.15 * StatsAnimation.breath(t, period: 1.6) : 1)
            }
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.9)
            Spacer(minLength: 4)
            StatClock(mood: trailingMood) { t in
                HStack(spacing: 5) {
                    if let trailingIcon {
                        Image(systemName: trailingIcon)
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees((trailingWiggle ?? (trailingMood != .normal)) ? 8 * sin(t * 2 * .pi / 0.6) : 0))
                    }
                    if !trailing.isEmpty {
                        Text(trailing)
                            .font(.system(size: 10, weight: trailingMood == .normal ? .medium : .bold))
                            .minimumScaleFactor(0.8)
                    }
                }
                .foregroundStyle(trailingColor ?? (trailingMood == .normal ? Color.gray : trailingMood.color))
                .opacity(trailingMood == .critical ? 0.5 + 0.5 * StatsAnimation.breath(t, period: 0.9) : 1)
            }
        }
        .foregroundStyle(.gray)
        .lineLimit(1)
    }
}

// MARK: - Battery card

private struct BatteryStatsCard: View {
    @ObservedObject var stats: SystemStatsManager
    let level: Double

    private var battery: BatteryDetails { stats.battery }

    /// Low below 40 %, very low below 20 % (on battery); a green glow from 80 % while charging.
    private var mood: StatMood {
        let plugged = battery.isCharging || battery.isPluggedIn
        if plugged {
            if level >= 99.5 { return .full }
            if level >= 80 { return battery.isCharging ? .almostFull : .full }
            return battery.isCharging ? .charging : .normal
        }
        if level <= 20 { return .critical }
        if level <= 40 { return .warning }
        return .normal
    }

    private var statusText: String {
        switch mood {
        case .full: return battery.isCharging ? "almost full" : "full"
        case .almostFull: return "almost full"
        case .critical: return "very low"
        case .warning: return "low"
        default: break
        }
        if battery.isCharging { return "charging" }
        if battery.isPluggedIn { return "plugged in" }
        return "on battery"
    }

    private var statusColor: Color {
        if mood == .critical || mood == .warning { return mood.color }
        return battery.isCharging || battery.isPluggedIn ? StatsStyle.accent : .gray
    }

    private var gaugeColor: Color {
        if battery.isCharging || battery.isPluggedIn { return StatsStyle.accent }
        if level <= 10 { return StatsStyle.critical }
        if level <= 20 { return StatsStyle.warning }
        return StatsStyle.accent
    }

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(
                    icon: battery.isCharging ? "bolt.fill" : mood == .critical || mood == .warning ? "battery.25percent" : "battery.100percent",
                    title: "BATTERY",
                    trailing: stats.chipTemperature.map { "\(Int($0.rounded()))° \(stats.thermal.rawValue)" }
                        ?? stats.thermal.rawValue,
                    trailingIcon: stats.thermal.icon,
                    iconMood: battery.isCharging ? .charging : mood,
                    trailingMood: stats.thermal.mood,
                    trailingColor: stats.thermal.color,
                    trailingWiggle: stats.thermal == .hot || stats.thermal == .critical
                )

                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text("\(Int(level.rounded()))%")
                        .font(.system(size: 30, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .moodValue(mood)
                    Text(statusText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(statusColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .overlay(alignment: .topTrailing) {
                            if mood == .almostFull || mood == .full {
                                Sparkles().offset(x: 12, y: -12).allowsHitTesting(false)
                            }
                        }
                }
                .foregroundStyle(.white)
                .padding(.top, 2)

                MoodGauge(fraction: level / 100, mood: mood, height: 6)
                    .padding(.top, 3)

                Spacer(minLength: 4)

                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                    GridRow {
                        if battery.chargerWatts == nil && battery.chargingWatts == nil
                            && (stats.chipTemperature != nil || stats.batteryTemperature != nil) {
                            // On battery there's no charger to show: show how warm the Mac is instead.
                            DetailItem(label: "Chip", value: tempText(stats.chipTemperature),
                                       color: tempColor(stats.chipTemperature, warm: 60, hot: 80, critical: 95),
                                       mood: tempMood(stats.chipTemperature, warm: 60, hot: 80, critical: 95))
                            DetailItem(label: "Battery temp", value: tempText(stats.batteryTemperature),
                                       color: tempColor(stats.batteryTemperature, warm: 35, hot: 40, critical: 48),
                                       mood: tempMood(stats.batteryTemperature, warm: 35, hot: 40, critical: 48))
                        } else {
                            DetailItem(label: "Charging at", value: wattsText(battery.chargingWatts))
                            DetailItem(label: "Charger", value: battery.chargerWatts.map { "\($0) W" } ?? "–")
                        }
                    }
                    GridRow {
                        DetailItem(label: "Max capacity", value: battery.maxCapacityPercent.map { "\($0)%" } ?? "–")
                        DetailItem(label: "Cycles", value: battery.cycleCount.map(String.init) ?? "–")
                    }
                }
            }
        }
        .moodEdge(mood)
        .overlay { HeatHaze(level: stats.thermal) }
    }

    private func tempMood(_ c: Double?, warm: Double, hot: Double, critical: Double) -> StatMood {
        guard let c else { return .normal }
        return c >= critical ? .critical : c >= warm ? .warning : .normal
    }

    private func tempText(_ c: Double?) -> String {
        c.map { "\(Int($0.rounded()))°C" } ?? "–"
    }

    /// Blue when cool, white when normal, then amber, orange and red (same as the thermometer).
    private func tempColor(_ c: Double?, warm: Double, hot: Double, critical: Double) -> Color {
        guard let c else { return .white }
        if c >= critical { return ThermalLabel.critical.color }
        if c >= hot { return ThermalLabel.hot.color }
        if c >= warm { return ThermalLabel.warm.color }
        if c < warm - 20 { return Color(red: 0.55, green: 0.78, blue: 1) }
        return .white
    }

    private func wattsText(_ watts: Double?) -> String {
        guard let watts else { return "–" }
        return "\(Int(watts.rounded())) W"
    }
}

private struct DetailItem: View {
    let label: String
    let value: String
    var color: Color = .white
    /// Breathes while warm, beats like a heart when critical (temperatures).
    var mood: StatMood = .normal

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.gray)
            StatClock(mood: mood) { t in
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
                    .opacity(mood == .warning ? 0.65 + 0.35 * StatsAnimation.breath(t, period: 1.2) : 1)
                    .scaleEffect(mood == .critical ? 1 + 0.1 * StatsAnimation.heartbeat(t) : 1, anchor: .leading)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - CPU / GPU card

private struct SparklineStatCard: View {
    let icon: String
    let title: String
    let trailing: String
    let value: String
    let history: [Double]
    var mood: StatMood = .normal

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(icon: icon, title: title, trailing: trailing, iconMood: mood)
                Spacer(minLength: 2)
                HStack(alignment: .bottom, spacing: 8) {
                    Text(value)
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .fixedSize()
                        .moodValue(mood)
                    Sparkline(values: history, color: mood.color)
                        .frame(height: 22)
                        .modifier(SparkGlow(mood: mood))
                }
            }
        }
        .moodEdge(mood)
    }
}

// MARK: - Memory / Storage card

private struct BarStatCard: View {
    let icon: String
    let title: String
    let trailing: String
    let value: String
    /// Small word after the value ("free"); replaces the percentage to save width.
    var valueSuffix: String? = nil
    let fraction: Double
    var mood: StatMood = .normal

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(icon: icon, title: title, trailing: trailing, iconMood: mood)
                Spacer(minLength: 2)
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 22, weight: .bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .moodValue(mood)
                        .padding(.trailing, mood == .critical ? 3 : 0)
                    if let valueSuffix {
                        Text(valueSuffix)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.gray)
                    }
                    Spacer(minLength: 0)
                    if valueSuffix == nil {
                        Text("\(Int((fraction * 100).rounded()))%")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.gray)
                            .monospacedDigit()
                    }
                }
                MoodGauge(fraction: fraction, mood: mood, height: 5)
                    .padding(.top, 3)
            }
        }
        .moodEdge(mood)
    }
}

// MARK: - Alert animations (notchmac)

/// How a stat should move: still when normal, breathing amber when getting close to a limit,
/// a red heartbeat when it's at the limit, flowing light while charging, a green glow near full.
// MARK: - Heat (notchmac)

extension ThermalLabel {
    /// Thermometer colour: blue when cool, then amber, orange and red.
    var color: Color {
        switch self {
        case .cool: return Color(red: 0.55, green: 0.78, blue: 1)
        case .warm: return StatsStyle.warning
        case .hot: return Color(red: 1, green: 0.58, blue: 0.25)
        case .critical: return StatsStyle.critical
        }
    }

    var icon: String {
        switch self {
        case .cool: return "thermometer.snowflake"
        case .warm: return "thermometer.medium"
        case .hot, .critical: return "thermometer.high"
        }
    }

    /// Which animation clock the thermometer needs.
    var mood: StatMood {
        switch self {
        case .cool: return .normal
        case .warm, .hot: return .warning
        case .critical: return .critical
        }
    }
}

/// Heat rising off the battery card while the Mac runs warm: faint wavy wisps climb from the
/// bottom (slow and amber when warm, quicker and orange when hot, fast and red when critical),
/// and from hot up the card's edge glows in time.
struct HeatHaze: View {
    let level: ThermalLabel

    var body: some View {
        if level != .cool {
            StatClock(mood: level.mood) { t in
                ZStack {
                    // Heat coming up from underneath, breathing.
                    let base = level == .warm ? 0.07 : level == .hot ? 0.13 : 0.2
                    let swell = level == .critical ? StatsAnimation.heartbeat(t) : StatsAnimation.breath(t, period: 2.4)
                    LinearGradient(colors: [level.color.opacity(base * (0.7 + 0.6 * swell)), .clear],
                                   startPoint: .bottom, endPoint: UnitPoint(x: 0.5, y: 0.35))
                    Canvas { ctx, size in
                        let count = level == .warm ? 4 : level == .hot ? 6 : 8
                        let cycle = level == .warm ? 4.8 : level == .hot ? 2.4 : 1.2   // seconds per rise
                        let peak = level == .warm ? 0.14 : level == .hot ? 0.24 : 0.34
                        for i in 0..<count {
                            let phase = (t / cycle + Double(i) * 0.618).truncatingRemainder(dividingBy: 1)
                            let x0 = size.width * (Double(i) + 0.5) / Double(count)
                            let yBottom = size.height - phase * size.height * 0.75
                            var path = Path()
                            let length = 40.0
                            for s in 0...12 {
                                let y = yBottom - length * Double(s) / 12
                                let x = x0 + 3.5 * sin(y * 0.1 + t * 2.5 + Double(i))
                                if s == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                            }
                            // Strongest at the foot of each wisp, fading out as it rises.
                            let a = min(1, peak * 2.2 * sin(phase * .pi))
                            let fade = Gradient(colors: [level.color.opacity(0), level.color.opacity(a)])
                            ctx.stroke(path, with: .linearGradient(fade, startPoint: CGPoint(x: x0, y: yBottom - length),
                                                                   endPoint: CGPoint(x: x0, y: yBottom)),
                                       style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        }
                    }
                    if level == .hot || level == .critical {
                        let glow = level == .critical ? StatsAnimation.heartbeat(t) : StatsAnimation.breath(t, period: 2.4)
                        RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous)
                            .strokeBorder(level.color.opacity(0.18 + 0.5 * glow), lineWidth: 1.5)
                            .shadow(color: level.color.opacity(0.4 * glow), radius: 8)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous))
            }
            .allowsHitTesting(false)
        }
    }
}

enum StatMood: Equatable {
    case normal, warning, critical, charging, almostFull, full

    var color: Color {
        switch self {
        case .normal, .charging, .almostFull, .full: return StatsStyle.accent
        case .warning: return StatsStyle.warning
        case .critical: return StatsStyle.critical
        }
    }
}

enum StatsAnimation {
    /// Fixed time for previews / tests (`nil` = live clock).
    nonisolated(unsafe) static var fixedTime: Double?

    /// Two quick pulses then rest, period 1.2 s. 0...1.
    static func heartbeat(_ t: Double) -> Double {
        let p = t.truncatingRemainder(dividingBy: 1.2) / 1.2
        func bump(_ c: Double, _ w: Double) -> Double { max(0, 1 - abs(p - c) / w) }
        return max(bump(0.08, 0.08), 0.7 * bump(0.28, 0.08))
    }

    /// Slow sine, 0...1.
    static func breath(_ t: Double, period: Double = 2.4) -> Double { 0.5 + 0.5 * sin(t * 2 * .pi / period) }
}

/// Runs `content` with an animation clock only while the mood needs one.
struct StatClock<Content: View>: View {
    let mood: StatMood
    @ViewBuilder let content: (Double) -> Content

    var body: some View {
        if let fixed = StatsAnimation.fixedTime {
            content(fixed)
        } else if mood == .normal {
            content(0)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
                content(ctx.date.timeIntervalSinceReferenceDate)
            }
        }
    }
}

/// A gauge bar that moves with its mood.
struct MoodGauge: View {
    let fraction: Double
    let mood: StatMood
    var height: CGFloat = 5

    var body: some View {
        StatClock(mood: mood) { t in
            let beat = StatsAnimation.heartbeat(t)
            let breath = StatsAnimation.breath(t)
            let f = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                GaugeBar(fraction: f, color: mood.color, height: height)
                    .opacity(mood == .critical ? 0.55 + 0.45 * StatsAnimation.breath(t, period: 1.0)
                             : mood == .warning ? 0.72 + 0.28 * breath : 1)
                    .shadow(color: glowColor(beat: beat, breath: breath), radius: mood == .critical ? 6 : 4)

                GeometryReader { geo in
                    let filled = max(height, geo.size.width * f)
                    switch mood {
                    case .charging, .almostFull:
                        // A band of light flowing into the bar.
                        let period = mood == .almostFull ? 1.4 : 2.0
                        let p = t.truncatingRemainder(dividingBy: period) / period
                        LinearGradient(colors: [.clear, .white.opacity(0.75), .clear],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(width: max(14, filled * 0.35))
                            .offset(x: -filled * 0.35 + (filled * 1.35) * p)
                            .frame(width: filled, alignment: .leading)
                            .clipShape(Capsule())
                    case .critical:
                        // A spark running down the empty track toward what's left.
                        let x = geo.size.width * (1 - t.truncatingRemainder(dividingBy: 1.6) / 1.6)
                        Circle()
                            .fill(StatsStyle.critical)
                            .frame(width: height, height: height)
                            .shadow(color: StatsStyle.critical, radius: 4)
                            .position(x: max(x, filled), y: height / 2)
                            .opacity(x > filled ? 0.9 : 0)
                    default:
                        EmptyView()
                    }
                }
                .frame(height: height)
                .allowsHitTesting(false)
            }
        }
    }

    private func glowColor(beat: Double, breath: Double) -> Color {
        switch mood {
        case .critical: return StatsStyle.critical.opacity(0.9 * beat)
        case .warning: return StatsStyle.warning.opacity(0.35 * breath)
        case .almostFull, .full: return StatsStyle.accent.opacity(0.25 + 0.45 * breath)
        default: return .clear
        }
    }
}

/// Big number that beats (critical), breathes (warning) or stays still.
struct MoodValue: ViewModifier {
    let mood: StatMood

    func body(content: Content) -> some View {
        StatClock(mood: mood == .critical || mood == .warning ? mood : .normal) { t in
            let beat = StatsAnimation.heartbeat(t)
            content
                .foregroundStyle(mood == .critical ? StatsStyle.critical : mood == .warning ? StatsStyle.warning : .white)
                .scaleEffect(mood == .critical ? 1 + 0.08 * beat : 1, anchor: .bottomLeading)
                .shadow(color: mood == .critical ? StatsStyle.critical.opacity(0.7 * beat) : .clear, radius: 6)
        }
    }
}

/// Card edge: red heartbeat when critical, soft green when nearly full.
struct MoodCardEdge: View {
    let mood: StatMood

    var body: some View {
        if mood == .critical || mood == .almostFull || mood == .full {
            StatClock(mood: mood) { t in
                let strength = mood == .critical ? StatsAnimation.heartbeat(t) : StatsAnimation.breath(t, period: 3)
                let color = mood == .critical ? StatsStyle.critical : StatsStyle.accent
                RoundedRectangle(cornerRadius: StatsStyle.cardRadius, style: .continuous)
                    .strokeBorder(color.opacity((mood == .critical ? 0.25 : 0.15) + 0.55 * strength), lineWidth: 1.5)
                    .shadow(color: color.opacity(0.45 * strength), radius: 8)
            }
            .allowsHitTesting(false)
        }
    }
}

extension View {
    func moodValue(_ mood: StatMood) -> some View { modifier(MoodValue(mood: mood)) }
    func moodEdge(_ mood: StatMood) -> some View { overlay { MoodCardEdge(mood: mood) } }
}

// MARK: - Primitives

struct GaugeBar: View {
    let fraction: Double
    let color: Color
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(StatsStyle.track)
                Capsule()
                    .fill(color)
                    .frame(width: max(height, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
        .animation(.smooth(duration: 0.4), value: fraction)
    }
}

/// The sparkline glows with the card's warning / critical heartbeat.
private struct SparkGlow: ViewModifier {
    let mood: StatMood
    func body(content: Content) -> some View {
        StatClock(mood: mood == .warning || mood == .critical ? mood : .normal) { t in
            content.shadow(color: mood == .critical ? StatsStyle.critical.opacity(0.8 * StatsAnimation.heartbeat(t))
                           : mood == .warning ? StatsStyle.warning.opacity(0.5 * StatsAnimation.breath(t)) : .clear,
                           radius: 4)
        }
    }
}

/// Little twinkles next to an almost-full battery.
private struct Sparkles: View {
    var body: some View {
        StatClock(mood: .almostFull) { t in
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    let phase = (t / 1.5 + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    Image(systemName: "sparkle")
                        .font(.system(size: [9, 6, 7][i], weight: .bold))
                        .foregroundStyle(StatsStyle.accent)
                        .opacity(sin(phase * .pi))
                        .scaleEffect(0.6 + 0.6 * sin(phase * .pi))
                        .offset(x: [0, 9, 4][i], y: [-4, -10, 3][i])
                }
            }
            .frame(width: 16, height: 14)
        }
    }
}

private struct Sparkline: View {
    let values: [Double]
    var color: Color = StatsStyle.accent

    var body: some View {
        GeometryReader { geo in
            let points = plotPoints(in: geo.size)
            ZStack {
                if points.count > 1 {
                    // Soft fade under the line
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geo.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.22), color.opacity(0)],
                            startPoint: .top, endPoint: .bottom)
                    )

                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(
                        color,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                } else {
                    Capsule()
                        .fill(color.opacity(0.5))
                        .frame(height: 1.5)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
    }

    /// Spreads the collected samples (up to 60 s) across the full width.
    private func plotPoints(in size: CGSize) -> [CGPoint] {
        guard values.count > 1 else { return [] }
        let step = size.width / CGFloat(values.count - 1)
        let inset: CGFloat = 1.5
        let usableHeight = size.height - inset * 2
        return values.enumerated().map { index, value in
            CGPoint(
                x: CGFloat(index) * step,
                y: inset + usableHeight * (1 - CGFloat(min(max(value, 0), 1))))
        }
    }
}

#Preview {
    SystemStatsView()
        .frame(width: 578, height: 135)
        .padding(12)
        .background(.black)
}
