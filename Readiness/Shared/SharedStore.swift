import Foundation

/// App Group 里的共享存储：最新结果放 UserDefaults，每日记录放 JSON 文件。
final class SharedStore: @unchecked Sendable {
    static let shared = SharedStore()

    private let defaults: UserDefaults
    private let logURL: URL
    private let queue = DispatchQueue(label: "SharedStore.log")
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(groupID: String = AppGroup.id) {
        defaults = UserDefaults(suiteName: groupID) ?? .standard
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        logURL = container.appendingPathComponent("readiness-log.json")
    }

    // MARK: 最新结果

    var latestResult: ReadinessResult? {
        get { defaults.data(forKey: "latestResult").flatMap { try? decoder.decode(ReadinessResult.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? encoder.encode($0) }, forKey: "latestResult") }
    }

    var didRequestAuthorization: Bool {
        get { defaults.bool(forKey: "didRequestAuthorization") }
        set { defaults.set(newValue, forKey: "didRequestAuthorization") }
    }

    var lastNotifiedDay: String? {
        get { defaults.string(forKey: "lastNotifiedDay") }
        set { defaults.set(newValue, forKey: "lastNotifiedDay") }
    }

    // MARK: 每日记录

    func log() -> [LogEntry] { queue.sync { readLog() } }

    func feel(on day: String) -> Int? { log().first { $0.day == day }?.feel }

    /// 记录计算结果。当天一旦打过主观分就冻结，保证记下的是你打分时看到的那个分数。
    func record(result: ReadinessResult) {
        queue.sync {
            var entries = readLog()
            let day = DayKey.string(result.date)
            if let i = entries.firstIndex(where: { $0.day == day }) {
                guard entries[i].feel == nil else { return }
                entries[i].apply(result)
            } else {
                var entry = LogEntry(day: day)
                entry.apply(result)
                entries.append(entry)
            }
            writeLog(entries)
        }
    }

    func recordFeel(_ feel: Int, day: String, result: ReadinessResult?) {
        queue.sync {
            var entries = readLog()
            let i = entries.firstIndex(where: { $0.day == day }) ?? {
                entries.append(LogEntry(day: day))
                return entries.count - 1
            }()
            if let result, DayKey.string(result.date) == day {
                entries[i].apply(result)
            }
            entries[i].feel = feel
            writeLog(entries)
        }
    }

    func exportCSV() throws -> URL {
        let rows = log().sorted { $0.day < $1.day }.map(\.csvRow)
        let text = ([LogEntry.csvHeader] + rows).joined(separator: "\n") + "\n"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("readiness.csv")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func readLog() -> [LogEntry] {
        guard let data = try? Data(contentsOf: logURL) else { return [] }
        return (try? decoder.decode([LogEntry].self, from: data)) ?? []
    }

    private func writeLog(_ entries: [LogEntry]) {
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: logURL, options: .atomic)
    }
}
