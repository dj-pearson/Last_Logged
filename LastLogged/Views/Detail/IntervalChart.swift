import Accessibility
import Charts
import SwiftUI

/// The time between logs, against the interval the user aims for.
struct IntervalChart: View {
    /// Older ones would be bars too thin to tell apart.
    static let maxBars = 12

    let gaps: [TrackerStats.Gap]
    let targetDays: Int?

    init(gaps: [TrackerStats.Gap], targetDays: Int?) {
        self.gaps = Array(gaps.suffix(Self.maxBars))
        self.targetDays = targetDays
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Days between logs")
                .font(.subheadline.weight(.medium))
            Chart {
                // By position, not by date: two logs on one day would share a bar, and
                // bars on a date axis would be as uneven as the habit itself.
                ForEach(Array(gaps.enumerated()), id: \.offset) { index, gap in
                    BarMark(x: .value("Log", String(index)), y: .value("Days", gap.days), width: .ratio(0.62))
                        .foregroundStyle(isLate(gap) ? UrgencyLevel.overdue.color : Color.accentColor)
                        .cornerRadius(3)
                        // Colour alone doesn't tell everyone which ones were late.
                        .annotation(position: .top, spacing: 2) {
                            if isLate(gap) { Self.lateMark }
                        }
                }
                if let targetDays {
                    RuleMark(y: .value("Reminder", targetDays))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        .foregroundStyle(Color.primary.opacity(0.7))
                }
            }
            // At least a few places, so that two bars aren't as wide as the screen.
            .chartXScale(domain: (0..<max(gaps.count, 5)).map(String.init))
            .chartXAxis {
                AxisMarks(values: labelled) { value in
                    AxisValueLabel(
                        // Under narrow bars, a centered date would stick out of the card.
                        anchor: gaps.count > 8 ? (value.index == 0 ? .topLeading : .topTrailing) : nil,
                        collisionResolution: .disabled
                    ) {
                        if let index = value.as(String.self).flatMap(Int.init), gaps.indices.contains(index) {
                            Text(gaps[index].endedAt, format: .dateTime.month(.abbreviated).year())
                                .fixedSize()
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) }
            .frame(height: 140)
            .accessibilityLabel("Days between logs")
            .accessibilityChartDescriptor(IntervalChartDescriptor(gaps: gaps, targetDays: targetDays))
            if let targetDays {
                key(targetDays: targetDays)
            }
        }
        .padding(.vertical, 6)
    }

    private static var lateMark: some View {
        Image(systemName: "exclamationmark.circle.fill")
            .font(.caption2)
            .foregroundStyle(UrgencyLevel.overdue.color)
            .accessibilityHidden(true)
    }

    private var labelled: [String] { gaps.count > 2 ? ["0", String(gaps.count - 1)] : ["0"] }

    private func isLate(_ gap: TrackerStats.Gap) -> Bool {
        targetDays.map { gap.days.rounded() > Double($0) } ?? false
    }

    private func key(targetDays: Int) -> some View {
        let late = gaps.filter(isLate).count
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("- - -").accessibilityHidden(true)
                Text("Your reminder: \(targetDays) days. \(late) of \(gaps.count) came later.")
            }
            if late > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Self.lateMark
                    Text("Later than the reminder")
                }
                .accessibilityHidden(true) // the line above says how many
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// What VoiceOver reads and plays as an audio graph.
struct IntervalChartDescriptor: AXChartDescriptorRepresentable {
    let gaps: [TrackerStats.Gap]
    let targetDays: Int?

    var summary: String {
        guard let shortest = gaps.map(\.days).min(), let longest = gaps.map(\.days).max() else { return "" }
        var text = String(localized: "From \(Int(shortest.rounded())) to \(Int(longest.rounded())) days between logs.")
        if let targetDays { text += " " + String(localized: "Your reminder is set to \(targetDays) days.") }
        return text
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let names = gaps.enumerated().map { index, gap in
            // The number keeps two logs of one day apart.
            "\(index + 1). \(gap.endedAt.formatted(date: .abbreviated, time: .omitted))"
        }
        func isLate(_ gap: TrackerStats.Gap) -> Bool {
            targetDays.map { gap.days.rounded() > Double($0) } ?? false
        }
        let top = max(gaps.map(\.days).max() ?? 1, Double(targetDays ?? 1))
        return AXChartDescriptor(
            title: String(localized: "Days between logs"),
            summary: summary,
            xAxis: AXCategoricalDataAxisDescriptor(title: String(localized: "Log"), categoryOrder: names),
            yAxis: AXNumericDataAxisDescriptor(
                title: String(localized: "Days"), range: 0...top, gridlinePositions: targetDays.map { [Double($0)] } ?? []
            ) { String(localized: "\(Int($0.rounded())) days") },
            series: [AXDataSeriesDescriptor(
                name: String(localized: "Days between logs"), isContinuous: false,
                dataPoints: zip(names, gaps).map { name, gap in
                    AXDataPoint(x: name, y: gap.days, label: isLate(gap) ? String(localized: "Later than the reminder") : nil)
                }
            )]
        )
    }
}
