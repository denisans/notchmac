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
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(color)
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
                        history: stats.cpuHistory
                    )
                    SparklineStatCard(
                        icon: "square.3.layers.3d",
                        title: "GPU",
                        trailing: stats.gpuCoreCount.map { "\($0)-core" } ?? "",
                        value: stats.gpuAvailable ? percentText(stats.gpuUsage) : "–",
                        history: stats.gpuHistory
                    )
                }
                HStack(spacing: StatsStyle.cardSpacing) {
                    BarStatCard(
                        icon: "memorychip",
                        title: "RAM",
                        trailing: "of \(gibText(stats.memoryTotalBytes))",
                        value: gibText(stats.memoryUsedBytes),
                        fraction: fraction(stats.memoryUsedBytes, of: stats.memoryTotalBytes)
                    )
                    BarStatCard(
                        icon: "internaldrive",
                        title: "DISK",
                        trailing: "of \(gbText(stats.storage.totalBytes))",
                        value: gbText(stats.storage.freeBytes),
                        valueSuffix: "free",
                        fraction: stats.storage.usedFraction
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

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.9)
            Spacer(minLength: 4)
            if let trailingIcon {
                Image(systemName: trailingIcon)
                    .font(.system(size: 9, weight: .semibold))
            }
            if !trailing.isEmpty {
                Text(trailing)
                    .font(.system(size: 10, weight: .medium))
                    .minimumScaleFactor(0.8)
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

    private var statusText: String {
        if battery.isCharging { return "charging" }
        if battery.isPluggedIn { return "plugged in" }
        return "on battery"
    }

    private var statusColor: Color {
        battery.isCharging || battery.isPluggedIn ? StatsStyle.accent : .gray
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
                    icon: battery.isCharging ? "bolt.fill" : "battery.100percent",
                    title: "BATTERY",
                    trailing: stats.thermal.rawValue,
                    trailingIcon: "thermometer.medium"
                )

                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text("\(Int(level.rounded()))%")
                        .font(.system(size: 30, weight: .bold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(statusText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(statusColor)
                }
                .foregroundStyle(.white)
                .padding(.top, 2)

                GaugeBar(fraction: level / 100, color: gaugeColor, height: 6)
                    .padding(.top, 3)

                Spacer(minLength: 4)

                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 3) {
                    GridRow {
                        DetailItem(label: "Charging at", value: wattsText(battery.chargingWatts))
                        DetailItem(label: "Charger", value: battery.chargerWatts.map { "\($0) W" } ?? "–")
                    }
                    GridRow {
                        DetailItem(label: "Max capacity", value: battery.maxCapacityPercent.map { "\($0)%" } ?? "–")
                        DetailItem(label: "Cycles", value: battery.cycleCount.map(String.init) ?? "–")
                    }
                }
            }
        }
    }

    private func wattsText(_ watts: Double?) -> String {
        guard let watts else { return "–" }
        return "\(Int(watts.rounded())) W"
    }
}

private struct DetailItem: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.gray)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .monospacedDigit()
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

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(icon: icon, title: title, trailing: trailing)
                Spacer(minLength: 2)
                HStack(alignment: .bottom, spacing: 8) {
                    Text(value)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .fixedSize()
                    Sparkline(values: history)
                        .frame(height: 22)
                }
            }
        }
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

    var body: some View {
        StatsCard {
            VStack(alignment: .leading, spacing: 0) {
                CardHeader(icon: icon, title: title, trailing: trailing)
                Spacer(minLength: 2)
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(value)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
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
                GaugeBar(fraction: fraction, color: StatsStyle.accent, height: 5)
                    .padding(.top, 3)
            }
        }
    }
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

private struct Sparkline: View {
    let values: [Double]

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
                            colors: [StatsStyle.accent.opacity(0.22), StatsStyle.accent.opacity(0)],
                            startPoint: .top, endPoint: .bottom)
                    )

                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(
                        StatsStyle.accent,
                        style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                } else {
                    Capsule()
                        .fill(StatsStyle.accent.opacity(0.5))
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
