import SwiftUI
import UIKit

private struct CSVExport: Identifiable {
    let url: URL
    var id: URL { url }
}

@MainActor
private final class CSVExportModel: ObservableObject {
    @Published var export: CSVExport?
    @Published private(set) var errorMessage: String?
    private var temporaryURL: URL?

    func share(_ contents: String) {
        removeTemporaryFile()
        errorMessage = nil
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = folder.appendingPathComponent("wireless-orchestra-\(formatter.string(from: Date())).csv")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
            temporaryURL = url
            export = CSVExport(url: url)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            errorMessage = "CSVを作成できませんでした。もう一度お試しください。"
        }
    }

    func removeTemporaryFile() {
        if let temporaryURL { try? FileManager.default.removeItem(at: temporaryURL.deletingLastPathComponent()) }
        temporaryURL = nil
    }
}

private struct CSVActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor
struct MeasurementSection: View {
    @ObservedObject var monitor: MonitorModel
    @StateObject private var sharing = CSVExportModel()

    var body: some View {
        Section("測定記録とCSV") {
            Button(monitor.recording ? "記録停止" : "記録開始") {
                if monitor.recording { monitor.stopRecording() } else { monitor.startRecording() }
            }
            .disabled(monitor.recordedEventCount >= MeasurementLogger.eventLimit)
            LabeledContent(monitor.recording ? "記録中" : "記録停止中",
                           value: "\(monitor.recordedEventCount.formatted()) 件")
            if monitor.recordedEventCount >= MeasurementLogger.eventLimit {
                Text("記録の上限に達しました。CSVを共有してからリセットできます。")
                    .font(.footnote)
            }
            if let shake = monitor.lastRecordedShake {
                LabeledContent("最後に記録したシェイク") { Text(shake, format: .dateTime.hour().minute().second()) }
            }
            if let playback = monitor.lastRecordedPlayback {
                LabeledContent("最後に記録した発音") { Text(playback, format: .dateTime.hour().minute().second()) }
            }
            Button {
                sharing.share(monitor.exportCSV())
            } label: {
                Label("CSVを共有", systemImage: "square.and.arrow.up")
            }
            .disabled(monitor.recordedEventCount == 0)
            .sheet(item: $sharing.export, onDismiss: sharing.removeTemporaryFile) { export in
                CSVActivitySheet(url: export.url)
            }
            if let error = sharing.errorMessage { Text(error).font(.footnote) }
            Button("記録をリセット") { monitor.resetRecording() }
                .disabled(monitor.recording || monitor.recordedEventCount == 0)
        }
        if let statistics = RSSIStatistics(monitor.history.map(\.raw)) {
            Section("RSSI統計 · 直近\(monitor.history.count)サンプル") {
                LabeledContent("平均 / 中央値", value: "\(format(statistics.mean)) / \(format(statistics.median)) dBm")
                LabeledContent("標準偏差", value: "\(format(statistics.standardDeviation)) dB")
                LabeledContent("最小 / 最大", value: "\(statistics.minimum) / \(statistics.maximum) dBm")
                LabeledContent("ダイナミックレンジ", value: "\(statistics.range) dB")
            }
        }
    }

    private func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }
}
