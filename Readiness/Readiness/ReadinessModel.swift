import HealthKit
import SwiftUI
import WidgetKit

@MainActor
final class ReadinessModel: ObservableObject {
    enum Phase: Equatable {
        case unavailable, needsConnect, loading, ready
        case failed(String)
    }

    @Published var phase: Phase = .loading
    @Published var result: ReadinessResult?
    @Published var feelToday: Int?
    @Published var csvURL: URL?

    private let store = SharedStore.shared
    private var today: String { DayKey.string(Date()) }

    func load() async {
        guard HKHealthStore.isHealthDataAvailable() else {
            phase = .unavailable
            return
        }
        result = store.latestResult
        feelToday = store.feel(on: today)
        guard store.didRequestAuthorization else {
            phase = .needsConnect
            return
        }
        await refresh()
    }

    func connect() async {
        do {
            try await ReadinessService.shared.connect()
            await refresh()
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func refresh() async {
        if result == nil { phase = .loading }
        do {
            result = try await ReadinessService.shared.refresh()
            feelToday = store.feel(on: today)
            csvURL = try? store.exportCSV()
            phase = .ready
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    func setFeel(_ value: Int) {
        store.recordFeel(value, day: today, result: result)
        feelToday = value
        csvURL = try? store.exportCSV()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
