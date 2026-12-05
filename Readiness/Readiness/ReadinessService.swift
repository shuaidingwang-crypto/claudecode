import Foundation
import UserNotifications
import WidgetKit

/// 取数 → 计算 → 存储 → 刷新小组件。前台和后台共用，actor 保证不会并发重算。
actor ReadinessService {
    static let shared = ReadinessService()

    private let health = HealthStore()
    private let engine = ReadinessEngine()
    private let store = SharedStore.shared

    func connect() async throws {
        try await health.requestAuthorization()
        store.didRequestAuthorization = true
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
        startObserving()
    }

    func startObserving() {
        guard store.didRequestAuthorization else { return }
        health.observe {
            _ = try? await ReadinessService.shared.refresh(notify: true)
        }
    }

    @discardableResult
    func refresh(now: Date = Date(), notify: Bool = false) async throws -> ReadinessResult {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: today)! }
        let hours = { (h: Double) in now.addingTimeInterval(-h * 3600) }

        async let hrvDaily = health.dailyValues(HealthStore.hrv, unit: HealthStore.ms, options: .discreteAverage,
                                                from: day(-60), to: today)
        async let hrvToday = health.average(HealthStore.hrv, unit: HealthStore.ms, from: hours(24), to: now)
        async let rhrDaily = health.dailyValues(HealthStore.restingHR, unit: HealthStore.bpm, options: .discreteAverage,
                                                from: day(-61), to: now)
        async let rhrLatest = health.latest(HealthStore.restingHR, unit: HealthStore.bpm, since: hours(36))
        // 昨天 18:00 到现在
        async let sleep = health.asleepIntervals(from: today.addingTimeInterval(-6 * 3600), to: now)
        async let energy = health.dailyValues(HealthStore.activeEnergy, unit: .kilocalorie(), options: .cumulativeSum,
                                              from: day(-28), to: today)

        let hrvHistory = try await hrvDaily.map(\.value)
        let hrvNow = try await hrvToday
        let rhr = try await rhrLatest
        // 静息心率样本往往是昨天的，基线要排除它自己那天
        let rhrCutoff = rhr.map { cal.startOfDay(for: $0.date) } ?? today
        let rhrHistory = try await rhrDaily.filter { $0.day < rhrCutoff }.suffix(60).map(\.value)
        let sleepIntervals = try await sleep
        let sleepSeconds = Intervals.mergedDuration(sleepIntervals)
        let energyDays = try await energy

        let input = EngineInput(
            hrvToday: hrvNow,
            hrvHistory: hrvHistory,
            rhrToday: rhr?.value,
            rhrHistory: Array(rhrHistory),
            sleepHours: sleepSeconds > 0 ? sleepSeconds / 3600 : nil,
            loadAcute: energyDays.filter { $0.day >= day(-7) }.map(\.value),
            loadChronic: energyDays.map(\.value)
        )

        let result = engine.compute(input, at: now)
        store.latestResult = result
        store.record(result: result)
        WidgetCenter.shared.reloadAllTimelines()
        if notify { notifyIfNeeded(result, input: input, now: now) }
        return result
    }

    /// 每天最多一次：早上算出分数、还没打主观分时提醒。
    private func notifyIfNeeded(_ result: ReadinessResult, input: EngineInput, now: Date) {
        let day = DayKey.string(now)
        let hour = Calendar.current.component(.hour, from: now)
        guard result.score != nil, input.sleepHours != nil, (4..<14).contains(hour),
              store.feel(on: day) == nil, store.lastNotifiedDay != day else { return }
        store.lastNotifiedDay = day

        let content = UNMutableNotificationContent()
        content.title = "今天的准备度算好了"
        content.body = "先凭感觉给自己打个分，再看结果。"
        let request = UNNotificationRequest(identifier: "readiness-\(day)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
