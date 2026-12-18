import SwiftUI

@MainActor
private final class CalibrationDraft: ObservableObject {
    @Published var minimum = ""
    @Published var maximum = ""
    @Published var boundaries: [String] = []

    func load(_ profile: CalibrationProfile) {
        minimum = format(profile.minimum)
        maximum = format(profile.maximum)
        boundaries = profile.boundaries.map(format)
    }

    func range(for mode: ScaleMode) -> CalibrationProfile? {
        guard let minimum = parse(minimum), let maximum = parse(maximum) else { return nil }
        let profile = CalibrationProfile.evenlySpaced(for: mode, minimum: minimum, maximum: maximum)
        return profile.isValid(for: mode) ? profile : nil
    }

    func profile(for mode: ScaleMode) -> CalibrationProfile? {
        guard let minimum = parse(minimum), let maximum = parse(maximum) else { return nil }
        let values = boundaries.compactMap(parse)
        guard values.count == boundaries.count else { return nil }
        let profile = CalibrationProfile(minimum: minimum, maximum: maximum, boundaries: values)
        return profile.isValid(for: mode) ? profile : nil
    }

    func boundary(at index: Int) -> Binding<String> {
        Binding {
            self.boundaries.indices.contains(index) ? self.boundaries[index] : ""
        } set: { value in
            if self.boundaries.indices.contains(index) { self.boundaries[index] = value }
        }
    }

    private func parse(_ input: String) -> Double? {
        let clean = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        return Double(clean) ?? Double(clean.replacingOccurrences(of: ",", with: "."))
    }

    private func format(_ value: Double) -> String { String(value) }
}

private enum CalibrationTab: String, CaseIterable {
    case quick = "Quick"
    case precise = "Precise"
    case manual = "Manual"

    func contains(_ point: CalibrationPoint) -> Bool {
        switch point {
        case .far, .near: return self == .quick
        case .note: return self == .precise
        }
    }
}

@MainActor
struct CalibrationSections: View {
    @Environment(\.locale) private var locale
    @ObservedObject var monitor: MonitorModel
    let mode: ScaleMode
    @StateObject private var draft = CalibrationDraft()
    @AppStorage("calibration.tab") private var tab = CalibrationTab.quick

    var body: some View {
        Section("キャリブレーション") {
            Picker("調整方法", selection: $tab) {
                ForEach(CalibrationTab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .onAppear { draft.load(monitor.calibration) }
            .onChange(of: mode) { _ in draft.load(monitor.calibration) }
            .onChange(of: monitor.calibration) { draft.load($0) }

            if let point = monitor.capturePoint, !tab.contains(point) { captureStatus(point) }

            switch tab {
            case .quick: quickRows
            case .precise: preciseRows
            case .manual: manualRows.disabled(monitor.capturePoint != nil)
            }
        }
    }

    @ViewBuilder
    private var quickRows: some View {
        Text(monitor.running
             ? "遠点・近点でそれぞれ約10秒、iPhoneを同じ向きに保って測ります。"
             : "入力欄で測定を開始してください。")
            .font(.footnote)
            .foregroundStyle(.secondary)
        Button("遠点を測る") { monitor.beginCalibration(.far) }
            .disabled(!monitor.running || monitor.capturePoint != nil)
        if let far = monitor.farReading { result("遠点", far) }
        Button("近点を測る") { monitor.beginCalibration(.near) }
            .disabled(!monitor.running || monitor.capturePoint != nil || monitor.farReading == nil)
        if let near = monitor.nearReading { result("近点", near) }
        if let point = monitor.capturePoint, point == .far || point == .near { captureStatus(point) }
        if let point = monitor.lastCalibrationPoint, point == .far || point == .near,
           let message = monitor.calibrationMessage { Text(message).font(.footnote) }
    }

    @ViewBuilder
    private var preciseRows: some View {
        Text("音階ごとの演奏地点で約10秒測り、隣の音との間隔を確認します。")
            .font(.footnote)
            .foregroundStyle(.secondary)
        ForEach(mode.notes, id: \.self) { note in
            Button("\(localizedNote(note)) の地点を測る") { monitor.beginCalibration(.note(note)) }
                .disabled(!monitor.running || monitor.capturePoint != nil)
            if monitor.capturePoint == .note(note) { captureStatus(.note(note)) }
            if monitor.lastCalibrationPoint == .note(note), let message = monitor.calibrationMessage {
                Text(message).font(.footnote)
            }
            if let reading = monitor.noteReadings[note] {
                Text("中央値 \(reading.median.formatted()) dBm · σ \(reading.standardDeviation.formatted(.number.precision(.fractionLength(1)))) dB · \(reading.count)件")
                Text("分布 \(reading.minimum) 〜 \(reading.maximum) dBm")
            }
        }
        ForEach(Array(zip(mode.notes, mode.notes.dropFirst())), id: \.0) { lower, upper in
            if let low = monitor.noteReadings[lower], let high = monitor.noteReadings[upper] {
                let gap = high.median - low.median
                let overlaps = max(low.minimum, high.minimum) <= min(low.maximum, high.maximum)
                Text("\(lower.rawValue) → \(upper.rawValue)  \(gap.formatted()) dB\(gap <= 0 ? " · 音階順を再確認" : "")\(overlaps ? " · 分布が重複" : "")")
                    .foregroundStyle(gap <= 0 || overlaps ? Color.orange : Color.secondary)
            }
        }
        if let precise {
            if precise.profile == nil || precise.overlapping.contains(true) || precise.gaps.contains(where: { $0 < 2 * monitor.hysteresis }) {
                Text("安定して弾き分けるには、差の小さい地点や分布が重なる地点を選び直して再測定してください。")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            Button("地点別の境界を適用して保存") {
                if let profile = precise.profile { monitor.applyCalibration(profile) }
            }
            .disabled(precise.profile == nil || monitor.capturePoint != nil)
        }
    }

    @ViewBuilder
    private var manualRows: some View {
        LabeledContent("適用中の範囲",
                       value: "\(monitor.calibration.minimum.formatted()) 〜 \(monitor.calibration.maximum.formatted())")
        numberField("最小RSSI", value: $draft.minimum)
        numberField("最大RSSI", value: $draft.maximum)
        Button("入力範囲で境界を等分") {
            if let profile = draft.range(for: mode) { draft.load(profile) }
        }
        .disabled(draft.range(for: mode) == nil)
        ForEach(draft.boundaries.indices, id: \.self) { index in
            let notes = mode.notes
            if index + 1 < notes.count {
                numberField("\(notes[index].rawValue) → \(notes[index + 1].rawValue)", value: draft.boundary(at: index))
            }
        }
        if draft.profile(for: mode) == nil {
            Text("−127〜−1 dBmの範囲で、最小・各境界・最大の順に大きくしてください。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        Button("適用して保存") {
            if let profile = draft.profile(for: mode) { monitor.applyCalibration(profile) }
        }
        .disabled(draft.profile(for: mode) == nil)
        Button("この音階モードを初期値に戻す") {
            monitor.resetCalibration()
            draft.load(monitor.calibration)
        }
    }

    private var precise: PreciseCalibration? {
        let readings = mode.notes.compactMap { monitor.noteReadings[$0] }
        guard readings.count == mode.rawValue else { return nil }
        return PreciseCalibration(readings: readings, mode: mode)
    }

    private func localizedNote(_ note: BellNote) -> String {
        note.displayLabel(english: usesEnglishNoteNames(in: locale))
    }

    private func captureLabel(_ point: CalibrationPoint) -> String {
        switch point {
        case .far: return "遠点"
        case .near: return "近点"
        case .note(let note): return localizedNote(note)
        }
    }

    @ViewBuilder
    private func captureStatus(_ point: CalibrationPoint) -> some View {
        Text("\(captureLabel(point)) · 残り\(monitor.remainingSeconds)秒 · \(monitor.captureCount)件")
            .monospacedDigit()
        Button("キャリブレーションを中止", role: .cancel) { monitor.cancelCalibration() }
    }

    private func result(_ title: String, _ reading: CalibrationReading) -> some View {
        LabeledContent(title, value: "\(reading.median.formatted()) dBm · \(reading.count)件")
    }

    private func numberField(_ title: String, value: Binding<String>) -> some View {
        LabeledContent(title) {
            TextField(title, text: value)
                .multilineTextAlignment(.trailing)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
        }
    }
}

@MainActor
struct TuningSection: View {
    @ObservedObject var monitor: MonitorModel

    var body: some View {
        Section("安定化とシェイク設定") {
            setting("EMA α", value: $monitor.alpha, range: 0.05...1, step: 0.05, unit: "")
            setting("ヒステリシス", value: $monitor.hysteresis, range: 0...5, step: 0.1, unit: "dB")
            setting("シェイク検知しきい値", value: $monitor.shakeThreshold, range: 0.6...3, step: 0.05, unit: "g")
            setting("発音クールダウン", value: $monitor.cooldown, range: 0.1...1, step: 0.05, unit: "秒")
            setting("RSSI受信途絶", value: $monitor.timeout, range: 1...10, step: 0.5, unit: "秒")
            Button("調整パラメータを初期値に戻す") { monitor.resetTuning() }
        }
        .disabled(monitor.capturePoint != nil)
    }

    private func setting(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                         step: Double, unit: String) -> some View {
        VStack(alignment: .leading) {
            LabeledContent(title, value: "\(value.wrappedValue.formatted(.number.precision(.fractionLength(0...2)))) \(unit)")
            Slider(value: value, in: range, step: step).accessibilityLabel(title)
        }
    }
}
