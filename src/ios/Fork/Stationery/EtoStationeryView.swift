import SwiftUI
import Charts

/// Shared by assistant text blocks and the finished result in a worker's detail sheet.
struct EtoStationeryView: View {
    let card: EtoStationery
    @ScaledMetric(relativeTo: .subheadline) private var columnWidth = 164.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 12) {
                heading
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(verbatim: card.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                details
            }
            .font(.body)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
            .textSelection(.enabled)

            if !card.trailingMarkdown.isEmpty {
                SelectableMarkdownView(markdown: card.trailingMarkdown)
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(MinisOpenURLHandler())
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var heading: some View {
        switch card.content {
        case .recipe: Label(AppLocalized("Recipe"), systemImage: "fork.knife")
        case .reminder: Label(AppLocalized("Reminder"), systemImage: "bell")
        case .table: Label(AppLocalized("Table"), systemImage: "tablecells")
        case .calendar: Label(AppLocalized("Calendar"), systemImage: "calendar")
        case .abstract: Label(AppLocalized("Research abstract"), systemImage: "doc.text.magnifyingglass")
        case .chart(let style, _, _):
            if style == .bar {
                Label(AppLocalized("Bar chart"), systemImage: "chart.bar")
            } else {
                Label(AppLocalized("Line chart"), systemImage: "chart.xyaxis.line")
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        switch card.content {
        case .recipe(let summary, let ingredients, let steps):
            if let summary { Text(verbatim: summary).foregroundStyle(.secondary) }
            Divider()
            Text(AppLocalized("Ingredients")).font(.headline)
            recipeList(ingredients, numbered: false)
            Divider()
            Text(AppLocalized("Directions")).font(.headline)
            recipeList(steps, numbered: true)
        case .reminder(let due, let notes):
            if let due { Label(due, systemImage: "clock").font(.subheadline.weight(.medium)) }
            if let notes { Text(verbatim: notes) }
        case .table(let columns, let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 8) {
                    tableRow(columns, headers: nil).font(.subheadline.bold())
                    ForEach(rows.indices, id: \.self) { index in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        tableRow(rows[index], headers: columns)
                    }
                }
                .font(.subheadline.monospacedDigit())
                .padding(.bottom, 6)
            }
        case .calendar(let events):
            ForEach(events.indices, id: \.self) { index in
                let event = events[index]
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: event.when).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Text(verbatim: event.name).font(.headline)
                    if let location = event.location {
                        Label(location, systemImage: "mappin").font(.subheadline)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        case .abstract(let objective, let methods, let findings, let limitations):
            Divider()
            section(AppLocalized("Objective"), objective)
            section(AppLocalized("Methods"), methods)
            section(AppLocalized("Findings"), findings)
            section(AppLocalized("Limitations"), limitations)
        case .chart(let style, let unit, let points):
            EtoReplyChart(style: style, unit: unit, points: points)
        }
    }

    private func recipeList(_ entries: [String], numbered: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(entries.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: numbered ? "\(index + 1)." : "•")
                        .foregroundStyle(.secondary).monospacedDigit()
                    Text(verbatim: entries[index])
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func tableRow(_ values: [String], headers: [String]?) -> some View {
        GridRow {
            ForEach(values.indices, id: \.self) { index in
                Text(verbatim: values[index])
                    .frame(maxWidth: columnWidth, alignment: .leading)
                    .accessibilityLabel(Text(verbatim: headers.map { "\($0[index]), \(values[index])" } ?? values[index]))
            }
        }
    }

    private func section(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.headline).accessibilityAddTraits(.isHeader)
            Text(verbatim: text)
        }
    }
}

private struct EtoReplyChart: View {
    let style: EtoStationery.ChartStyle
    let unit: String?
    let points: [EtoStationery.Point]

    @State private var selection: String?
    @ScaledMetric private var plotHeight = 192.0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let point = points.first(where: { $0.label == selection }) ?? points.last {
                Text(verbatim: "\(point.label)  ·  \(value(point))")
                    .font(.subheadline.weight(.medium).monospacedDigit())
            }
            Chart(points, id: \.label) { point in
                let x = PlottableValue.value(AppLocalized("Category"), point.label)
                let y = PlottableValue.value(unit ?? AppLocalized("Value"), point.value)
                if style == .line {
                    LineMark(x: x, y: y)
                        .symbol(.circle)
                        .accessibilityLabel(point.label)
                        .accessibilityValue(value(point))
                } else {
                    BarMark(x: x, y: y)
                        .cornerRadius(3)
                        .accessibilityLabel(point.label)
                        .accessibilityValue(value(point))
                }
                if point.label == selection {
                    RuleMark(x: x)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .chartXSelection(value: $selection)
            .frame(height: plotHeight)
        }
    }

    private func value(_ point: EtoStationery.Point) -> String {
        let number = point.value.formatted(.number.precision(.significantDigits(1...15)))
        return unit.map { "\(number) \($0)" } ?? number
    }
}
