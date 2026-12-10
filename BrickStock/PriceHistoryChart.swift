import Charts
import PriceHistoryKit
import SwiftUI

/// Monthly average sale prices as a step line to today, with the forecast dotted past it (today sits in the
/// middle). Ported from Deals' chart; prices are already in `currencyCode`.
struct PriceHistoryChart: View {
    let series: [PriceHistoryPoint]
    var forecast: PriceForecast?
    let currencyCode: String
    var digits = 2

    @State private var selectedDate: Date?

    private struct Reading {
        enum Kind { case recorded, predicted, retired }
        let date: Date
        let price: Double
        let kind: Kind
    }

    /// Step lines read the last point at or before the scrubbed date; the secondhand climb after retirement is
    /// read off its slope.
    private var selectedReading: Reading? {
        guard let selectedDate else { return nil }
        if let forecast, let today = forecast.points.first?.date, today < selectedDate {
            if let retirementDate = forecast.retirementDate, today < retirementDate, retirementDate <= selectedDate {
                return interpolated(forecast.retiredPoints, at: selectedDate).map { Reading(date: selectedDate, price: $0, kind: .retired) }
            }
            return forecast.points.last { $0.date <= selectedDate }.map { Reading(date: $0.date, price: $0.price, kind: .predicted) }
        }
        return series.last { $0.date <= selectedDate }.map { Reading(date: $0.date, price: $0.price, kind: .recorded) }
    }

    private func interpolated(_ points: [PriceHistoryPoint], at date: Date) -> Double? {
        guard let after = points.firstIndex(where: { date <= $0.date }) else { return points.last?.price }
        guard 0 < after else { return points[after].price }
        let start = points[after - 1], end = points[after]
        let progress = date.timeIntervalSince(start.date) / end.date.timeIntervalSince(start.date)
        return start.price + (end.price - start.price) * progress
    }

    private var xDomain: ClosedRange<Date> {
        if let forecast { return forecast.domain }
        let first = series.first?.date ?? .now
        return first ... max(series.last?.date ?? first, first.addingTimeInterval(1))
    }

    private static let dotted = StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [0.5, 5])

    private func fade(_ color: Color, opacity: Double) -> LinearGradient {
        .linearGradient(colors: [color.opacity(opacity), .clear], startPoint: .top, endPoint: .bottom)
    }

    private func price(_ value: Double) -> String {
        value.formatted(.currency(code: currencyCode).precision(.fractionLength(value < 1 ? max(digits, 3) : digits)))
    }

    var body: some View {
        Chart {
            ForEach(series) { point in
                AreaMark(x: .value("Date", point.date), y: .value("Price", point.price),
                         series: .value("Line", "History"), stacking: .unstacked)
                    .foregroundStyle(fade(.accentColor, opacity: 0.3))
                LineMark(x: .value("Date", point.date), y: .value("Price", point.price), series: .value("Line", "History"))
                    .foregroundStyle(Color.accentColor)
            }
            // A month's average holds until the next month's: step, don't slope.
            .interpolationMethod(.stepEnd)

            if let forecast {
                forecastMarks(forecast)
            }

            if let selectedReading {
                RuleMark(x: .value("Date", selectedReading.date))
                    .foregroundStyle(.secondary)
                    .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        annotation(for: selectedReading)
                    }
                PointMark(x: .value("Date", selectedReading.date), y: .value("Price", selectedReading.price))
                    .symbolSize(70)
                    .foregroundStyle(selectedReading.kind == .retired ? Color.red : Color.accentColor)
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartXScale(domain: xDomain)
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .stride(by: .month, count: 3)) {
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated))
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let value = value.as(Double.self) {
                        Text(value, format: .currency(code: currencyCode).precision(.significantDigits(1 ... 3)))
                    }
                }
            }
        }
        .accessibilityLabel("Price history")
        .accessibilityValue(accessibilityValue)
    }

    @ChartContentBuilder
    private func forecastMarks(_ forecast: PriceForecast) -> some ChartContent {
        ForEach(forecast.points) { point in
            AreaMark(x: .value("Date", point.date), y: .value("Price", point.price),
                     series: .value("Line", "Forecast"), stacking: .unstacked)
                .foregroundStyle(fade(.accentColor, opacity: 0.12))
            LineMark(x: .value("Date", point.date), y: .value("Price", point.price), series: .value("Line", "Forecast"))
                .foregroundStyle(Color.accentColor)
                .lineStyle(Self.dotted)
        }
        .interpolationMethod(.stepEnd)

        // Out of production, sets appreciate: red, and a smooth climb.
        ForEach(forecast.retiredPoints) { point in
            AreaMark(x: .value("Date", point.date), y: .value("Price", point.price),
                     series: .value("Line", "Retired"), stacking: .unstacked)
                .foregroundStyle(fade(.red, opacity: 0.15))
            LineMark(x: .value("Date", point.date), y: .value("Price", point.price), series: .value("Line", "Retired"))
                .foregroundStyle(.red)
                .lineStyle(Self.dotted)
        }
        .interpolationMethod(.linear)

        if let today = forecast.points.first?.date {
            RuleMark(x: .value("Date", today))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(.secondary.opacity(0.5))
                .annotation(position: .topLeading, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                    if selectedReading == nil {
                        Text("Today").font(.caption2).foregroundStyle(.secondary)
                    }
                }
        }

        if let retirementDate = forecast.retirementDate, forecast.domain.contains(retirementDate) {
            let isPast = retirementDate <= (forecast.points.first?.date ?? .now)
            RuleMark(x: .value("Date", retirementDate))
                .lineStyle(StrokeStyle(lineWidth: 1))
                .foregroundStyle(.red.opacity(0.5))
                .annotation(position: .topTrailing, spacing: 2, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                    if selectedReading == nil {
                        Text(isPast ? "Retired" : "Retires").font(.caption2).foregroundStyle(.red)
                    }
                }
        }
    }

    private func annotation(for reading: Reading) -> some View {
        VStack(alignment: .leading) {
            Text(price(reading.price)).font(.headline)
            Text(reading.date, format: reading.kind == .recorded ? .dateTime.month(.wide).year() : .dateTime.day().month().year())
                .font(.caption)
                .foregroundStyle(.secondary)
            switch reading.kind {
            case .recorded: EmptyView()
            case .predicted: Text("Predicted").font(.caption).foregroundStyle(.secondary)
            case .retired: Text("Retired · Est. Resale").font(.caption).foregroundStyle(.red)
            }
        }
        .padding(6)
        .background(.regularMaterial, in: .rect(cornerRadius: 8))
    }

    private var accessibilityValue: String {
        guard let first = series.first, let last = series.last else { return String(localized: "No sales") }
        var value = String(localized: "From \(price(first.price)) to \(price(last.price))")
        if let forecast {
            if let next = forecast.retiredPoints.last?.price ?? forecast.points.last?.price, next != last.price {
                value += String(localized: ", predicted \(price(next))")
            }
            if let retirementDate = forecast.retirementDate, last.date < retirementDate {
                value += String(localized: ", likely to retire \(retirementDate.formatted(.dateTime.month(.wide).year()))")
            }
        }
        return value
    }
}

#Preview {
    let start = Date.now.addingTimeInterval(-180 * 86400)
    let series = (0 ..< 7).map { PriceHistoryPoint(date: start.addingTimeInterval(Double($0) * 30 * 86400), price: [12, 14, 11, 15, 16, 14, 17][$0]) }
    let forecast = PriceForecast.forecast(kind: .lego, history: series, currentPrice: 17, regularPrice: nil,
                                          releaseDate: Calendar.current.date(byAdding: .year, value: -2, to: .now),
                                          now: .now, end: .now.addingTimeInterval(180 * 86400))
    PriceHistoryChart(series: series, forecast: forecast, currencyCode: "USD")
        .frame(height: 180)
        .padding()
}
