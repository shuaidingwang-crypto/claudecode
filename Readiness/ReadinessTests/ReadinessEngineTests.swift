import XCTest
@testable import Readiness

final class ReadinessEngineTests: XCTestCase {
    private let engine = ReadinessEngine()
    private let hrvHistory: [Double] = (0..<30).map { 40 + Double($0 % 5) * 4 }   // 40…56 ms
    private let rhrHistory: [Double] = (0..<30).map { 55 + Double($0 % 3) }       // 55…57，均值 56

    /// 每一项都正好等于基线
    private func baseline() -> EngineInput {
        let geoMean = exp(hrvHistory.map { log($0) }.reduce(0, +) / Double(hrvHistory.count))
        return EngineInput(
            hrvToday: geoMean, hrvHistory: hrvHistory,
            rhrToday: 56, rhrHistory: rhrHistory,
            sleepHours: 7.5,
            loadAcute: Array(repeating: 500, count: 7),
            loadChronic: Array(repeating: 500, count: 28))
    }

    func testBaselineScoresFive() {
        let r = engine.compute(baseline())
        XCTAssertEqual(r.score, 5)
        XCTAssertNil(r.weakest)
    }

    func testLowHRVLowersScoreAndIsWeakest() {
        var input = baseline()
        input.hrvToday = 30
        let r = engine.compute(input)
        XCTAssertLessThan(r.score!, 5)
        XCTAssertEqual(r.weakest, .hrv)
    }

    func testHighRestingHRLowersScore() {
        var input = baseline()
        input.rhrToday = 62
        XCTAssertLessThan(engine.compute(input).score!, 5)
    }

    func testInsufficientBaselineGivesNoScore() {
        var input = baseline()
        input.hrvHistory = Array(hrvHistory.prefix(5))
        input.rhrHistory = Array(rhrHistory.prefix(5))
        let r = engine.compute(input)
        XCTAssertNil(r.score)
        XCTAssertTrue(r.component(.hrv)!.note.contains("基线"))
    }

    func testMissingOptionalComponentsRenormalize() {
        var input = baseline()
        input.sleepHours = nil
        input.loadAcute = []
        input.loadChronic = []
        let r = engine.compute(input)
        XCTAssertEqual(r.score, 5)
        XCTAssertNil(r.component(.sleep)!.z)
        XCTAssertNil(r.component(.load)!.z)
    }

    func testScoreIsClamped() {
        var high = baseline()
        high.hrvToday = 500
        high.rhrToday = 30
        high.sleepHours = 12
        XCTAssertEqual(engine.compute(high).score, 10)

        var low = baseline()
        low.hrvToday = 5
        low.rhrToday = 90
        low.sleepHours = 2
        XCTAssertEqual(engine.compute(low).score, 0)
    }

    func testSleepComponentIsCapped() {
        var input = baseline()
        input.sleepHours = 12
        XCTAssertEqual(engine.sleep(input).z, 1)
        input.sleepHours = 3
        XCTAssertEqual(engine.sleep(input).z, -2)
    }

    func testLoadSpikePenalized() {
        var input = baseline()
        input.loadAcute = Array(repeating: 900, count: 7)
        input.loadChronic = Array(repeating: 500, count: 21) + Array(repeating: 900, count: 7)
        let c = engine.load(input)
        XCTAssertEqual(c.value!, 1.5, accuracy: 1e-9)      // 900 / 600
        XCTAssertEqual(c.z!, -0.8, accuracy: 1e-9)         // (1.5 − 1.3) × 4
    }

    func testLoadDropPenalizedLightly() {
        var input = baseline()
        input.loadAcute = Array(repeating: 100, count: 7)
        input.loadChronic = Array(repeating: 500, count: 21) + Array(repeating: 100, count: 7)
        let c = engine.load(input)
        XCTAssertEqual(c.value!, 0.25, accuracy: 1e-9)     // 100 / 400
        XCTAssertEqual(c.z!, -1, accuracy: 1e-9)           // 封顶 −1
    }

    func testMergedDurationRemovesOverlap() {
        let t0 = Date(timeIntervalSince1970: 0)
        func iv(_ a: Double, _ b: Double) -> DateInterval {
            DateInterval(start: t0.addingTimeInterval(a * 60), end: t0.addingTimeInterval(b * 60))
        }
        let total = Intervals.mergedDuration([iv(30, 90), iv(0, 60), iv(120, 150)])
        XCTAssertEqual(total, 120 * 60, accuracy: 1e-6)
    }

    func testBands() {
        XCTAssertEqual(Band(score: 0), .recover)
        XCTAssertEqual(Band(score: 1), .recover)
        XCTAssertEqual(Band(score: 2), .paceYourself)
        XCTAssertEqual(Band(score: 4), .paceYourself)
        XCTAssertEqual(Band(score: 5), .ready)
        XCTAssertEqual(Band(score: 7), .ready)
        XCTAssertEqual(Band(score: 8), .goForIt)
        XCTAssertEqual(Band(score: 10), .goForIt)
    }
}
