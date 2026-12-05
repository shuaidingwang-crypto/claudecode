import Foundation

/// 计算所需的全部输入，HealthKit 无关，便于测试。
struct EngineInput {
    /// 过去 24 小时 HRV（SDNN）均值，ms
    var hrvToday: Double?
    /// 之前每天的 HRV 日均值，ms（不含今天）
    var hrvHistory: [Double] = []
    /// 最新一条静息心率，bpm
    var rhrToday: Double?
    /// 之前每天的静息心率，bpm（不含 rhrToday 那天）
    var rhrHistory: [Double] = []
    /// 昨晚睡着的小时数（合并重叠区间后）
    var sleepHours: Double?
    /// 最近 7 天每日活动能量，kcal（不含今天）
    var loadAcute: [Double] = []
    /// 最近 28 天每日活动能量，kcal（不含今天）
    var loadChronic: [Double] = []
}

/// 准备度算法 v1。
///
/// 每一项都换算成"相对你自己的基线偏离多少"（正数 = 比平时好），加权平均后映射到 0–10：
///   score = clamp(round(5 + 2 × Σ wᵢzᵢ / Σ wᵢ), 0, 10)
/// 缺数据的项不参与，剩余权重自动重新归一。权重是估计值，等有了主观打分记录再回归校准。
struct ReadinessEngine {
    struct Config {
        var weights: [ComponentKind: Double] = [.hrv: 0.45, .restingHR: 0.25, .sleep: 0.20, .load: 0.10]
        var minBaselineDays = 14
        var sleepTargetHours = 7.5
        /// Gabbett 的 ACWR "sweet spot"
        var acwrRange: ClosedRange<Double> = 0.8...1.3
        var zLimit = 3.0
    }

    var config = Config()

    func compute(_ input: EngineInput, at date: Date = Date()) -> ReadinessResult {
        let components = [hrv(input), restingHR(input), sleep(input), load(input)]
        let available = components.compactMap { c in c.z.map { (c, $0) } }
        let hasCore = available.contains { $0.0.kind == .hrv || $0.0.kind == .restingHR }

        var score: Int?
        var weakest: ComponentKind?
        let totalWeight = available.reduce(0) { $0 + $1.0.weight }
        if hasCore, totalWeight > 0 {
            let raw = available.reduce(0) { $0 + $1.0.weight * $1.1 } / totalWeight
            score = min(10, max(0, Int((5 + 2 * raw).rounded())))
            // 偏离不到 0.25 的不算"拖分"
            weakest = available
                .filter { $0.1 < -0.25 }
                .min { $0.0.weight * $0.1 < $1.0.weight * $1.1 }?
                .0.kind
        }
        return ReadinessResult(date: date, score: score, components: components, weakest: weakest)
    }

    // MARK: 各分项

    /// HRV 用 ln 变换（HRV 分布右偏），跟日均值基线做 z-score。
    func hrv(_ input: EngineInput) -> Component {
        var c = Component(kind: .hrv, value: input.hrvToday, z: nil, weight: weight(.hrv), note: "")
        let history = input.hrvHistory.filter { $0 > 0 }
        guard let today = input.hrvToday, today > 0 else {
            c.note = "过去 24 小时没有 HRV 数据"
            return c
        }
        guard history.count >= config.minBaselineDays else {
            c.note = "基线建立中（\(history.count)/\(config.minBaselineDays) 天）"
            return c
        }
        let logs = history.map { Foundation.log($0) }
        let mean = Stats.mean(logs)
        let sd = Stats.sd(logs)
        guard sd > 1e-9 else {
            c.note = "基线没有波动，无法比较"
            return c
        }
        c.z = clampZ((Foundation.log(today) - mean) / sd)
        c.note = "\(Int(today.rounded())) ms · 基线 \(Int(exp(mean).rounded())) ms"
        return c
    }

    /// 静息心率越低越好，所以 z 取负。
    func restingHR(_ input: EngineInput) -> Component {
        var c = Component(kind: .restingHR, value: input.rhrToday, z: nil, weight: weight(.restingHR), note: "")
        let history = input.rhrHistory.filter { $0 > 0 }
        guard let today = input.rhrToday, today > 0 else {
            c.note = "最近 36 小时没有静息心率"
            return c
        }
        guard history.count >= config.minBaselineDays else {
            c.note = "基线建立中（\(history.count)/\(config.minBaselineDays) 天）"
            return c
        }
        let mean = Stats.mean(history)
        let sd = Stats.sd(history)
        guard sd > 1e-9 else {
            c.note = "基线没有波动，无法比较"
            return c
        }
        c.z = clampZ(-(today - mean) / sd)
        c.note = "\(Int(today.rounded())) bpm · 基线 \(Int(mean.rounded())) bpm"
        return c
    }

    /// 睡眠按固定目标算：每差 1 小时扣 1，最多扣 2；多睡最多加 1。
    func sleep(_ input: EngineInput) -> Component {
        var c = Component(kind: .sleep, value: input.sleepHours, z: nil, weight: weight(.sleep), note: "")
        guard let hours = input.sleepHours, hours > 0 else {
            c.note = "没有昨晚的睡眠记录"
            return c
        }
        c.z = min(1, max(-2, hours - config.sleepTargetHours))
        c.note = String(format: "%.1f h · 目标 %.1f h", hours, config.sleepTargetHours)
        return c
    }

    /// ACWR = 7 天均值 / 28 天均值。区间内不扣分；练太多扣得重，练太少扣得轻。
    func load(_ input: EngineInput) -> Component {
        var c = Component(kind: .load, value: nil, z: nil, weight: weight(.load), note: "")
        guard input.loadAcute.count >= 4, input.loadChronic.count >= 21 else {
            c.note = "活动数据不足（需要 21 天）"
            return c
        }
        let chronic = Stats.mean(input.loadChronic)
        guard chronic > 0 else {
            c.note = "活动数据为 0"
            return c
        }
        let acwr = Stats.mean(input.loadAcute) / chronic
        let range = config.acwrRange
        let z: Double
        if acwr > range.upperBound {
            z = -min(2, (acwr - range.upperBound) * 4)
        } else if acwr < range.lowerBound {
            z = -min(1, (range.lowerBound - acwr) * 2)
        } else {
            z = 0
        }
        c.value = acwr
        c.z = z
        c.note = String(format: "ACWR %.2f · %.1f–%.1f 为正常", acwr, range.lowerBound, range.upperBound)
        return c
    }

    private func weight(_ kind: ComponentKind) -> Double { config.weights[kind] ?? 0 }

    private func clampZ(_ z: Double) -> Double { min(config.zLimit, max(-config.zLimit, z)) }
}

enum Stats {
    static func mean(_ xs: [Double]) -> Double {
        xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count)
    }

    /// 样本标准差（n − 1）
    static func sd(_ xs: [Double]) -> Double {
        guard xs.count > 1 else { return 0 }
        let m = mean(xs)
        return (xs.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(xs.count - 1)).squareRoot()
    }
}

enum Intervals {
    /// 合并重叠区间后的总时长，避免同一段睡眠被多个来源重复计算。
    static func mergedDuration(_ intervals: [DateInterval]) -> TimeInterval {
        var total: TimeInterval = 0
        var current: DateInterval?
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let c = current, interval.start <= c.end {
                current = DateInterval(start: c.start, end: max(c.end, interval.end))
            } else {
                if let c = current { total += c.duration }
                current = interval
            }
        }
        if let c = current { total += c.duration }
        return total
    }
}
