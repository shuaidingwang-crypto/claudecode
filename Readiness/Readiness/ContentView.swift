import SwiftUI

struct ContentView: View {
    @StateObject private var model = ReadinessModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Readiness")
                .toolbar {
                    if model.feelToday != nil, let url = model.csvURL {
                        ShareLink(item: url) { Label("导出 CSV", systemImage: "square.and.arrow.up") }
                    }
                }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { Task { await model.load() } }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .unavailable:
            ContentUnavailableView("这台设备读不到健康数据", systemImage: "heart.slash")
        case .needsConnect:
            ConnectView { Task { await model.connect() } }
        case .loading where model.result == nil:
            ProgressView("计算中…")
        case .failed(let message) where model.result == nil:
            ContentUnavailableView {
                Label("没算出来", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("重试") { Task { await model.refresh() } }
            }
        default:
            if model.feelToday == nil {
                FeelPicker { model.setFeel($0) }
            } else if let result = model.result {
                ResultView(result: result, feel: model.feelToday)
                    .refreshable { await model.refresh() }
            } else {
                ProgressView()
            }
        }
    }
}

private struct ConnectView: View {
    let onConnect: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "heart.text.square").font(.system(size: 56)).foregroundStyle(.pink)
            Text("读取 HRV、静息心率、睡眠和活动能量，跟你自己过去 60 天的基线比较，算出每天的准备度。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("连接健康", action: onConnect)
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }
}

struct FeelPicker: View {
    let onPick: (Int) -> Void

    var body: some View {
        VStack(spacing: 20) {
            Text("起床感觉几分？").font(.title2.bold())
            Text("先凭感觉打分，再看算出来的结果。这一列以后用来校准权重。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
                ForEach(1...10, id: \.self) { n in
                    Button { onPick(n) } label: {
                        Text("\(n)")
                            .font(.title3.monospacedDigit().bold())
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(24)
    }
}

struct ResultView: View {
    let result: ReadinessResult
    let feel: Int?

    var body: some View {
        List {
            Section {
                VStack(spacing: 6) {
                    if let score = result.score, let band = result.band {
                        Text("\(score)")
                            .font(.system(size: 96, weight: .bold, design: .rounded))
                            .foregroundStyle(band.color)
                        Text(band.label).font(.title3.weight(.semibold))
                        Text(band.advice).foregroundStyle(.secondary)
                    } else {
                        Text("—").font(.system(size: 96, weight: .bold, design: .rounded))
                        Text("数据还不够：至少要 14 天 HRV 或静息心率记录。")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section("构成") {
                ForEach(result.components) { component in
                    ComponentRow(component: component, isWeakest: component.kind == result.weakest)
                }
            }

            Section {
                LabeledContent("你的主观分", value: feel.map(String.init) ?? "—")
                LabeledContent("更新于", value: result.date.formatted(date: .abbreviated, time: .shortened))
            } footer: {
                Text("下拉重新计算。右上角导出的 CSV 记录了每天的分项和主观分，用来回归校准权重。")
            }
        }
    }
}

private struct ComponentRow: View {
    let component: Component
    let isWeakest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(component.kind.title).font(.headline)
                if isWeakest {
                    Text("最拖分").font(.caption.bold()).foregroundStyle(.orange)
                }
                Spacer()
                if let z = component.z {
                    Text(String(format: "%+.1f", z))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(z < 0 ? .orange : .green)
                } else {
                    Text("未计入").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let z = component.z { ZBar(z: z) }
            Text(component.note).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

/// −3 到 +3 的偏离条，中线 = 你的基线。
private struct ZBar: View {
    let z: Double

    var body: some View {
        GeometryReader { geo in
            let mid = geo.size.width / 2
            let length = min(abs(z), 3) / 3 * mid
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Rectangle().fill(Color.secondary.opacity(0.5)).frame(width: 1).offset(x: mid)
                Capsule()
                    .fill(z < 0 ? Color.orange : Color.green)
                    .frame(width: max(length, 2))
                    .offset(x: z < 0 ? mid - length : mid)
            }
        }
        .frame(height: 6)
    }
}
