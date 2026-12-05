import SwiftUI
import WidgetKit

struct ReadinessEntry: TimelineEntry {
    enum State { case noData, needsFeel, ready }

    let date: Date
    let score: Int?
    let band: Band?
    let state: State

    var symbol: String {
        switch state {
        case .noData: return "—"
        case .needsFeel: return "?"
        case .ready: return score.map(String.init) ?? "—"
        }
    }

    var subtitle: String {
        switch state {
        case .noData: return "打开 app 计算"
        case .needsFeel: return "点开先打分"
        case .ready: return band.map { "\($0.label) · \($0.advice)" } ?? ""
        }
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ReadinessEntry {
        ReadinessEntry(date: Date(), score: 7, band: .ready, state: .ready)
    }

    func getSnapshot(in context: Context, completion: @escaping (ReadinessEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ReadinessEntry>) -> Void) {
        let now = Date()
        let tomorrow = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
        // 过了午夜自动变回 "—"；app 每次重算也会主动刷新
        let timeline = Timeline(entries: [entry(at: now), entry(at: tomorrow)],
                                policy: .after(now.addingTimeInterval(3600)))
        completion(timeline)
    }

    /// 当天没打主观分之前不显示分数，避免被分数带偏。
    private func entry(at date: Date) -> ReadinessEntry {
        let store = SharedStore.shared
        guard let result = store.latestResult,
              Calendar.current.isDate(result.date, inSameDayAs: date),
              let score = result.score else {
            return ReadinessEntry(date: date, score: nil, band: nil, state: .noData)
        }
        guard store.feel(on: DayKey.string(date)) != nil else {
            return ReadinessEntry(date: date, score: nil, band: nil, state: .needsFeel)
        }
        return ReadinessEntry(date: date, score: score, band: result.band, state: .ready)
    }
}

struct ReadinessWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ReadinessEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(entry.score ?? 0), in: 0...10) {
                Text("R")
            } currentValueLabel: {
                Text(entry.symbol)
            }
            .gaugeStyle(.accessoryCircular)
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text("准备度 \(entry.symbol)").font(.headline)
                Text(entry.subtitle).font(.caption)
            }
        case .accessoryInline:
            Text("准备度 \(entry.symbol)")
        default:
            VStack(spacing: 4) {
                Text("准备度").font(.caption).foregroundStyle(.secondary)
                Text(entry.symbol)
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .foregroundStyle(entry.band?.color ?? .primary)
                Text(entry.subtitle)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

@main
struct ReadinessWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ReadinessWidget", provider: Provider()) { entry in
            ReadinessWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("准备度")
        .description("今天的准备度。打过主观分后才显示分数。")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
