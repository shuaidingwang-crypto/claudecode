import HealthKit

/// HealthKit 读取。HKHealthStore 本身线程安全。
final class HealthStore: @unchecked Sendable {
    let store = HKHealthStore()

    static let hrv = HKQuantityType(.heartRateVariabilitySDNN)
    static let restingHR = HKQuantityType(.restingHeartRate)
    static let activeEnergy = HKQuantityType(.activeEnergyBurned)
    static let sleep = HKCategoryType(.sleepAnalysis)

    static let ms = HKUnit.secondUnit(with: .milli)
    static let bpm = HKUnit.count().unitDivided(by: .minute())

    private var observing = false

    func requestAuthorization() async throws {
        try await store.requestAuthorization(
            toShare: [],
            read: [Self.hrv, Self.restingHR, Self.activeEnergy, Self.sleep]
        )
    }

    /// 按天聚合（日均或日总和），只返回有数据的天。
    func dailyValues(_ type: HKQuantityType, unit: HKUnit, options: HKStatisticsOptions,
                     from start: Date, to end: Date) async throws -> [(day: Date, value: Double)] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let anchor = Calendar.current.startOfDay(for: start)
        return try await withCheckedThrowingContinuation { cont in
            let query = HKStatisticsCollectionQuery(
                quantityType: type, quantitySamplePredicate: predicate, options: options,
                anchorDate: anchor, intervalComponents: DateComponents(day: 1))
            query.initialResultsHandler = { _, collection, error in
                if let error, !Self.isNoData(error) {
                    cont.resume(throwing: error)
                    return
                }
                var out: [(day: Date, value: Double)] = []
                collection?.enumerateStatistics(from: start, to: end) { stats, _ in
                    guard stats.startDate < end else { return }
                    let quantity = options.contains(.cumulativeSum) ? stats.sumQuantity() : stats.averageQuantity()
                    if let quantity { out.append((stats.startDate, quantity.doubleValue(for: unit))) }
                }
                cont.resume(returning: out)
            }
            store.execute(query)
        }
    }

    func average(_ type: HKQuantityType, unit: HKUnit, from start: Date, to end: Date) async throws -> Double? {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return try await withCheckedThrowingContinuation { cont in
            let query = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate,
                                          options: .discreteAverage) { _, stats, error in
                if let error, !Self.isNoData(error) {
                    cont.resume(throwing: error)
                    return
                }
                cont.resume(returning: stats?.averageQuantity()?.doubleValue(for: unit))
            }
            store.execute(query)
        }
    }

    func latest(_ type: HKQuantityType, unit: HKUnit, since start: Date) async throws -> (date: Date, value: Double)? {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        return try await withCheckedThrowingContinuation { cont in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: 1,
                                      sortDescriptors: [sort]) { _, samples, error in
                if let error, !Self.isNoData(error) {
                    cont.resume(throwing: error)
                    return
                }
                guard let sample = samples?.first as? HKQuantitySample else {
                    cont.resume(returning: nil)
                    return
                }
                cont.resume(returning: (sample.startDate, sample.quantity.doubleValue(for: unit)))
            }
            store.execute(query)
        }
    }

    /// 睡着的时间段。优先只用 Apple Watch 的记录，避免和 iPhone 的记录重复。
    func asleepIntervals(from start: Date, to end: Date) async throws -> [DateInterval] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return try await withCheckedThrowingContinuation { cont in
            let query = HKSampleQuery(sampleType: Self.sleep, predicate: predicate,
                                      limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error, !Self.isNoData(error) {
                    cont.resume(throwing: error)
                    return
                }
                let asleep = (samples as? [HKCategorySample] ?? []).filter {
                    guard let value = HKCategoryValueSleepAnalysis(rawValue: $0.value) else { return false }
                    return HKCategoryValueSleepAnalysis.allAsleepValues.contains(value)
                }
                let fromWatch = asleep.filter { $0.sourceRevision.productType?.hasPrefix("Watch") == true }
                let chosen = fromWatch.isEmpty ? asleep : fromWatch
                cont.resume(returning: chosen.map { DateInterval(start: $0.startDate, end: $0.endDate) })
            }
            store.execute(query)
        }
    }

    /// 新数据写入健康 app 时（通常是早上解锁手机后同步）唤醒 app 重新计算。
    func observe(_ handler: @escaping @Sendable () async -> Void) {
        guard !observing else { return }
        observing = true
        let types: [HKSampleType] = [Self.hrv, Self.sleep, Self.restingHR]
        for type in types {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { _, completion, error in
                guard error == nil else {
                    completion()
                    return
                }
                Task {
                    await handler()
                    completion()
                }
            }
            store.execute(query)
            store.enableBackgroundDelivery(for: type, frequency: .immediate) { _, _ in }
        }
    }

    private static func isNoData(_ error: Error) -> Bool {
        (error as? HKError)?.code == .errorNoData
    }
}
