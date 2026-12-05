import Foundation

enum AppGroup {
    /// 从 Info.plist 读取，由 project.yml 里的 BUNDLE_PREFIX 派生，app 和小组件共用。
    static let id: String =
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String) ?? "group.com.example.readiness"
}

enum DayKey {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func string(_ date: Date) -> String { formatter.string(from: date) }
}

enum ComponentKind: String, Codable, CaseIterable, Hashable {
    case hrv, restingHR, sleep, load

    var title: String {
        switch self {
        case .hrv: return "HRV"
        case .restingHR: return "静息心率"
        case .sleep: return "睡眠"
        case .load: return "训练负荷"
        }
    }
}

struct Component: Codable, Identifiable, Hashable {
    var kind: ComponentKind
    var id: ComponentKind { kind }
    /// 用于展示的原始值（ms / bpm / 小时 / ACWR）
    var value: Double?
    /// 标准化后的分量，正数 = 比平时好；nil = 数据缺失，不参与计算
    var z: Double?
    var weight: Double
    var note: String
}

/// 分档沿用 Apple Readiness 的 0–10 分档。
enum Band: String, Codable {
    case recover, paceYourself, ready, goForIt

    init(score: Int) {
        switch score {
        case ..<2: self = .recover
        case 2...4: self = .paceYourself
        case 5...7: self = .ready
        default: self = .goForIt
        }
    }

    var label: String {
        switch self {
        case .recover: return "Recover"
        case .paceYourself: return "Pace yourself"
        case .ready: return "Ready"
        case .goForIt: return "Go for it"
        }
    }

    var advice: String {
        switch self {
        case .recover: return "休息或散步"
        case .paceYourself: return "中低强度"
        case .ready: return "正常训练"
        case .goForIt: return "可以上强度"
        }
    }
}

struct ReadinessResult: Codable, Hashable {
    var date: Date
    /// nil = HRV 和静息心率都没有可用基线
    var score: Int?
    var components: [Component]
    var weakest: ComponentKind?

    var band: Band? { score.map(Band.init(score:)) }

    func component(_ kind: ComponentKind) -> Component? {
        components.first { $0.kind == kind }
    }
}

struct LogEntry: Codable, Identifiable, Hashable {
    var day: String
    var id: String { day }
    var feel: Int?
    var score: Int?
    var hrv: Double?
    var hrvZ: Double?
    var rhr: Double?
    var rhrZ: Double?
    var sleepHours: Double?
    var sleepZ: Double?
    var acwr: Double?
    var loadZ: Double?

    init(day: String) { self.day = day }

    mutating func apply(_ r: ReadinessResult) {
        score = r.score
        hrv = r.component(.hrv)?.value
        hrvZ = r.component(.hrv)?.z
        rhr = r.component(.restingHR)?.value
        rhrZ = r.component(.restingHR)?.z
        sleepHours = r.component(.sleep)?.value
        sleepZ = r.component(.sleep)?.z
        acwr = r.component(.load)?.value
        loadZ = r.component(.load)?.z
    }

    static let csvHeader = "date,score,feel,hrv_ms,hrv_z,rhr_bpm,rhr_z,sleep_h,sleep_z,acwr,load_z"

    var csvRow: String {
        func f(_ v: Double?) -> String { v.map { String(format: "%.3f", $0) } ?? "" }
        func i(_ v: Int?) -> String { v.map(String.init) ?? "" }
        return [day, i(score), i(feel), f(hrv), f(hrvZ), f(rhr), f(rhrZ),
                f(sleepHours), f(sleepZ), f(acwr), f(loadZ)].joined(separator: ",")
    }
}
