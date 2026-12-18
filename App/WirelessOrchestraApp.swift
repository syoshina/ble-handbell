import Charts
import SwiftUI

@main
struct WirelessOrchestraApp: App {
    var body: some Scene {
        WindowGroup {
            #if HELLO_WORLD
            Text("Hello, Wireless Orchestra!")
            #else
            MonitorView()
            #endif
        }
    }
}

enum InstrumentMode: String {
    case handbell, theremin
}

struct BellChartEvent: Identifiable {
    let id = UUID()
    let time: Date
    let rssi: Double
    let note: BellNote
}

@MainActor
final class MonitorModel: ObservableObject {
    @Published var mockRSSI = -55.0 {
        didSet { (provider as? MockSignalProvider)?.rssi = Int(mockRSSI) }
    }
    @Published private(set) var history: [SignalSample] = []
    @Published private(set) var bellEvents: [BellChartEvent] = []
    @Published private(set) var latest: SignalSample?
    @Published private(set) var status: SignalStatus = .waiting
    @Published private(set) var stale = false
    @Published private(set) var running = false
    @Published private(set) var activeIdentity: BeaconIdentity?
    @Published private(set) var currentNote: BellNote?
    @Published private(set) var playedNote: BellNote?
    @Published private(set) var recording = false
    @Published private(set) var recordedEventCount = 0
    @Published private(set) var lastRecordedShake: Date?
    @Published private(set) var lastRecordedPlayback: Date?
    private let logger = MeasurementLogger()
    @Published private(set) var motionUnavailable = false
    @Published private(set) var audioError = false
    private var instrument = InstrumentMode.handbell
    private var thereminTimbre = ThereminTimbre.standard
    @Published private(set) var calibration = CalibrationProfile.evenlySpaced(for: .easy)
    @Published private(set) var capturePoint: CalibrationPoint?
    @Published private(set) var lastCalibrationPoint: CalibrationPoint?
    @Published private(set) var captureCount = 0
    @Published private(set) var remainingSeconds = 0
    @Published private(set) var farReading: CalibrationReading?
    @Published private(set) var nearReading: CalibrationReading?
    @Published private(set) var noteReadings: [BellNote: CalibrationReading] = [:]
    @Published var alpha = 0.5 { didSet { updateSignalSettings() } }
    @Published var timeout = SignalProcessor.defaultTimeout { didSet { updateSignalSettings() } }
    @Published var hysteresis = ScaleMode.easy.hysteresis { didSet { updateHysteresis() } }
    @Published var shakeThreshold = 1.25 { didSet { updateShakeSettings() } }
    @Published var cooldown = ShakeGate.cooldown { didSet { updateShakeSettings() } }
    private var loadingSettings = false
    @Published private(set) var calibrationMessage: String?
    private var capture: CalibrationCapture?
    private var mapper = NoteMapper(mode: .easy)
    private let shakeDetector = ShakeDetector()
    private let bell = BellSoundEngine()
    private var lastRing: TimeInterval?
    private var processor = SignalProcessor()
    private var provider: (any SignalProvider)?
    private var session = UUID()
    private var startupSettingsLoaded = false
    private var autoStartPending = false

    func allowInitialAutoStart() {
        guard !startupSettingsLoaded else { return }
        startupSettingsLoaded = true
        autoStartPending = true
    }

    func startAutomatically(identity: BeaconIdentity?, mockRSSI: Int?) {
        guard autoStartPending else { return }
        autoStartPending = false
        guard !running, identity != nil || mockRSSI != nil else { return }
        start(identity: identity, mockRSSI: mockRSSI)
    }

    func start(identity: BeaconIdentity?, mockRSSI: Int?) {
        stop()
        cancelCalibration(clearReadings: true)
        history = []
        bellEvents = []
        processor = SignalProcessor(alpha: alpha, timeout: timeout)
        latest = nil
        playedNote = nil
        motionUnavailable = false
        stale = false
        status = .waiting
        activeIdentity = mockRSSI == nil ? identity : nil

        let source: any SignalProvider
        if let mockRSSI {
            source = MockSignalProvider(rssi: mockRSSI)
        } else if let identity {
            source = BLESignalProvider(identity: identity)
        } else {
            return
        }

        let currentSession = session
        source.onReading = { [weak self] raw in
            guard let self, self.session == currentSession else { return }
            self.receive(raw)
        }
        source.onStatus = { [weak self] status in
            guard let self, self.session == currentSession else { return }
            if status != .waiting || self.latest == nil { self.status = status }
            if status != .waiting {
                self.processor = SignalProcessor(alpha: self.alpha, timeout: self.timeout)
                self.cancelCalibration()
                self.clearNote()
            }
        }
        provider = source
        running = true
        source.start()
        do {
            try bell.prepare()
            audioError = false
        } catch {
            audioError = true
        }
        startShakeDetection()
    }

    private func startShakeDetection() {
        guard instrument == .handbell || recording else { return }
        motionUnavailable = false
        shakeDetector.start(onShake: { [weak self] magnitude in
            self?.ring(acceleration: magnitude)
        }, onUnavailable: { [weak self] in
            self?.motionUnavailable = true
        })
    }

    func stop() {
        session = UUID()
        cancelCalibration()
        provider?.stop()
        provider = nil
        shakeDetector.stop()
        clearNote()
        lastRing = nil
        running = false
    }

    func suspend() {
        autoStartPending = running
        stopRecording()
        stop()
        bell.suspend()
    }

    func setInstrument(_ mode: InstrumentMode) {
        guard mode != instrument else { return }
        instrument = mode
        playedNote = nil
        audioError = false
        if mode == .theremin {
            if !recording { shakeDetector.stop() }
            bell.stopBells()
            updateSustainedTone()
        } else {
            bell.stopSustainedTone()
            if running { startShakeDetection() }
        }
    }

    private func updateSustainedTone() {
        guard instrument == .theremin else { return }
        guard running, let currentNote, processor.isFresh(at: ProcessInfo.processInfo.systemUptime) else {
            bell.stopSustainedTone()
            return
        }
        do {
            if try bell.sustain(currentNote, timbre: thereminTimbre) {
                record(.playback, signal: processor.latest, note: currentNote, played: currentNote)
            }
            audioError = false
        } catch {
            audioError = true
        }
    }

    private func calibrationKey(for mode: ScaleMode) -> String {
        "calibration.profile.\(mode.rawValue)"
    }

    func setMode(_ mode: ScaleMode) {
        if mode != mapper.mode { cancelCalibration(clearReadings: true) }
        loadTuning(for: mode)
        let saved = UserDefaults.standard.data(forKey: calibrationKey(for: mode))
            .flatMap { try? JSONDecoder().decode(CalibrationProfile.self, from: $0) }
        let profile = saved.flatMap { $0.isValid(for: mode) ? $0 : nil } ?? .evenlySpaced(for: mode)
        updateMapper(mode: mode, profile: profile)
    }

    func applyCalibration(_ profile: CalibrationProfile) {
        let mode = mapper.mode
        guard profile.isValid(for: mode), let data = try? JSONEncoder().encode(profile) else { return }
        UserDefaults.standard.set(data, forKey: calibrationKey(for: mode))
        updateMapper(mode: mode, profile: profile)
    }

    func resetCalibration() {
        cancelCalibration(clearReadings: true)
        UserDefaults.standard.removeObject(forKey: calibrationKey(for: mapper.mode))
        setMode(mapper.mode)
    }

    func beginCalibration(_ point: CalibrationPoint) {
        guard running, capture == nil else { return }
        switch point {
        case .far:
            farReading = nil
            nearReading = nil
        case .near:
            guard farReading != nil else { return }
            nearReading = nil
        case .note(let note):
            guard mapper.mode.notes.contains(note) else { return }
        }
        calibrationMessage = nil
        capture = CalibrationCapture(point: point, startedAt: ProcessInfo.processInfo.systemUptime)
        capturePoint = point
        lastCalibrationPoint = point
        captureCount = 0
        remainingSeconds = Int(CalibrationCapture.duration)
    }

    func cancelCalibration(clearReadings: Bool = false) {
        capture = nil
        capturePoint = nil
        lastCalibrationPoint = nil
        calibrationMessage = nil
        if clearReadings {
            farReading = nil
            nearReading = nil
            noteReadings = [:]
        }
    }

    private func finishCalibration(_ capture: CalibrationCapture) {
        self.capture = nil
        capturePoint = nil
        do {
            let reading = try capture.result()
            switch capture.point {
            case .far:
                farReading = reading
            case .near:
                nearReading = reading
                if let farReading {
                    let profile = try CalibrationCapture.quickProfile(far: farReading, near: reading, mode: mapper.mode,
                                                                      hysteresis: hysteresis)
                    applyCalibration(profile)
                    calibrationMessage = "新しい音階範囲を適用して保存しました。"
                }
            case .note(let note):
                noteReadings[note] = reading
            }
        } catch {
            calibrationMessage = error.localizedDescription
        }
    }

    private func updateMapper(mode: ScaleMode, profile: CalibrationProfile) {
        calibration = profile
        mapper = NoteMapper(mode: mode, profile: profile, hysteresis: hysteresis)
        if running, let sample = processor.latest,
           processor.isFresh(at: ProcessInfo.processInfo.systemUptime) {
            currentNote = mapper.update(rssi: sample.filtered)
        } else {
            currentNote = nil
        }
        updateSustainedTone()
    }

    private func savedTuning(_ key: String, fallback: Double, range: ClosedRange<Double>) -> Double {
        guard let value = UserDefaults.standard.object(forKey: key) as? Double,
              range.contains(value) else { return fallback }
        return value
    }

    private func loadTuning(for mode: ScaleMode) {
        loadingSettings = true
        alpha = savedTuning("tuning.alpha", fallback: 0.5, range: 0.05...1)
        timeout = savedTuning("tuning.timeout", fallback: SignalProcessor.defaultTimeout, range: 1...10)
        hysteresis = savedTuning("tuning.hysteresis.\(mode.rawValue)", fallback: mode.hysteresis, range: 0...5)
        shakeThreshold = savedTuning("tuning.shake", fallback: 1.25, range: 0.6...3)
        cooldown = savedTuning("tuning.cooldown", fallback: ShakeGate.cooldown, range: 0.1...1)
        loadingSettings = false
        processor.configure(alpha: alpha, timeout: timeout)
        shakeDetector.threshold = shakeThreshold
        shakeDetector.cooldown = cooldown
    }

    private func updateSignalSettings() {
        guard !loadingSettings else { return }
        UserDefaults.standard.set(alpha, forKey: "tuning.alpha")
        UserDefaults.standard.set(timeout, forKey: "tuning.timeout")
        processor.configure(alpha: alpha, timeout: timeout)
        refresh()
    }

    private func updateHysteresis() {
        guard !loadingSettings else { return }
        let mode = mapper.mode
        UserDefaults.standard.set(hysteresis, forKey: "tuning.hysteresis.\(mode.rawValue)")
        updateMapper(mode: mode, profile: calibration)
    }

    private func updateShakeSettings() {
        guard !loadingSettings else { return }
        UserDefaults.standard.set(shakeThreshold, forKey: "tuning.shake")
        UserDefaults.standard.set(cooldown, forKey: "tuning.cooldown")
        shakeDetector.threshold = shakeThreshold
        shakeDetector.cooldown = cooldown
    }

    func resetTuning() {
        alpha = 0.5
        timeout = SignalProcessor.defaultTimeout
        hysteresis = mapper.mode.hysteresis
        shakeThreshold = 1.25
        cooldown = ShakeGate.cooldown
    }

    func setBellTimbre(_ timbre: BellTimbre) {
        bell.setBellTimbre(timbre)
    }

    func setThereminTimbre(_ timbre: ThereminTimbre) {
        thereminTimbre = timbre
    }

    func setVolume(_ volume: Double) {
        bell.setVolume(Float(volume))
    }

    func startRecording() {
        logger.start(at: ProcessInfo.processInfo.systemUptime)
        recording = logger.isRecording
        if recording && running && instrument == .theremin { startShakeDetection() }
    }

    func stopRecording() {
        logger.stop()
        recording = false
        if instrument == .theremin { shakeDetector.stop() }
    }

    func resetRecording() {
        logger.reset()
        recordedEventCount = 0
        lastRecordedShake = nil
        lastRecordedPlayback = nil
        recording = false
    }

    func exportCSV() -> String { logger.csv() }

    private func record(_ type: MeasurementEventType, signal: SignalSample?, note: BellNote?,
                        played: BellNote? = nil, acceleration: Double? = nil,
                        time: Date = Date(), tick: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard recording else { return }
        logger.record(MeasurementEvent(time: time, tick: tick, type: type,
                                       source: activeIdentity == nil ? .mock : .ble,
                                       instrument: instrument.rawValue, signal: signal,
                                       currentNote: note, playedNote: played, acceleration: acceleration))
        recordedEventCount = logger.count
        switch type {
        case .shake, .mockShake: lastRecordedShake = time
        case .playback: lastRecordedPlayback = time
        case .rssi: break
        }
        if !logger.isRecording { stopRecording() }
    }

    func ring(acceleration: Double? = nil) {
        guard running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let fresh = processor.isFresh(at: now)
        let snapshot = fresh ? processor.latest : nil
        let note = fresh ? currentNote : nil
        record(acceleration == nil ? .mockShake : .shake, signal: snapshot, note: note,
               acceleration: acceleration, tick: now)

        guard instrument == .handbell, let note, let snapshot, lastRing.map({ now - $0 >= cooldown }) ?? true else { return }
        do {
            try bell.play(note)
            playedNote = note
            lastRing = now
            audioError = false
            let playbackTime = Date()
            bellEvents.append(BellChartEvent(time: playbackTime, rssi: snapshot.filtered, note: note))
            if bellEvents.count > 512 { bellEvents.removeFirst() }
            record(.playback, signal: snapshot, note: note, played: note,
                   acceleration: acceleration, time: playbackTime)
        } catch {
            audioError = true
        }
    }

    private func clearNote() {
        mapper.reset()
        currentNote = nil
        bell.stopSustainedTone()
    }

    func refresh() {
        guard running else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let capture {
            remainingSeconds = max(0, Int(ceil(capture.deadline - now)))
            if now >= capture.deadline { finishCalibration(capture) }
        }
        stale = latest != nil && !processor.isFresh(at: now)
        if stale && currentNote != nil { clearNote() }
    }

    private func receive(_ raw: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        guard let sample = processor.receive(raw, at: Date(), tick: now) else { return }
        if capture != nil {
            capture?.record(raw, at: now)
            captureCount = capture?.count ?? 0
        }
        if let interval = sample.interval, interval >= timeout { clearNote() }
        currentNote = mapper.update(rssi: sample.filtered)
        latest = sample
        history.append(sample)
        if history.count > 120 {
            history.removeFirst(history.count - 120)
            if let oldest = history.first?.time {
                bellEvents.removeAll { $0.time < oldest }
            }
        }
        status = .available
        stale = false
        record(.rssi, signal: sample, note: currentNote, time: sample.time, tick: now)
        updateSustainedTone()
    }
}

@MainActor
struct MonitorView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var monitor = MonitorModel()
    @AppStorage("beaconUUID") private var uuid = ""
    @AppStorage("beaconMajor") private var major = ""
    @AppStorage("beaconMinor") private var minor = ""
    @AppStorage("mockMode") private var mockMode = true
    @AppStorage("scaleMode") private var scaleMode: ScaleMode = .easy
    @AppStorage("instrumentMode") private var instrument = InstrumentMode.handbell
    @AppStorage("timbre.handbell") private var bellTimbre = BellTimbre.standard
    @AppStorage("timbre.theremin") private var thereminTimbre = ThereminTimbre.standard
    @AppStorage("bellVolume") private var volume = 0.8

    private var englishNotes: Bool { usesEnglishNoteNames(in: locale) }

    private var identity: BeaconIdentity? { BeaconIdentity(uuid: uuid, major: major, minor: minor) }

    var body: some View {
        NavigationStack {
            Form {
                Section("演奏") {
                    Picker("楽器", selection: $instrument) {
                        Text(englishNotes ? "🔔 Handbell" : "🔔 ハンドベル").tag(InstrumentMode.handbell)
                        Text(englishNotes ? "〰️ Theremin" : "〰️ テルミン").tag(InstrumentMode.theremin)
                    }
                    .pickerStyle(.segmented)
                    Picker("音階", selection: $scaleMode) {
                        Text(englishNotes ? "🎹 C D E F G" : "🎹 ドレミファソ")
                            .accessibilityLabel(englishNotes ? "Five notes" : "ドレミファソ")
                            .tag(ScaleMode.easy)
                        Text(englishNotes ? "🎹🎹 Octave" : "🎹🎹 オクターブ")
                            .accessibilityLabel(englishNotes ? "Octave" : "オクターブ")
                            .tag(ScaleMode.full)
                    }
                    .pickerStyle(.segmented)
                    PianoKeyboard(notes: scaleMode.notes, selectedNote: monitor.currentNote, englishNotes: englishNotes)
                    performanceReadout
                    if !monitor.history.isEmpty { signalChart }
                    Text(playHint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let note = monitor.playedNote {
                        LabeledContent("最後に鳴らした音", value: note.displayLabel(english: englishNotes))
                    }
                    if mockMode && instrument == .handbell {
                        Button("ベルを鳴らす（疑似シェイク）") { monitor.ring() }
                            .disabled(monitor.currentNote == nil)
                    }
                    if (instrument == .handbell || monitor.recording) && monitor.running && monitor.motionUnavailable {
                        Text("この環境ではシェイクを検知できません。")
                    }
                    if monitor.running && monitor.audioError {
                        Text("音声を再生できませんでした。")
                    }
                    timbrePicker
                    LabeledContent("音量") {
                        Slider(value: $volume, in: 0...1)
                            .accessibilityLabel("音量")
                    }
                }

                Section("入力") {
                    measurementButton
                    Toggle("Mock Mode（模擬データ）", isOn: $mockMode)
                        .disabled(monitor.running)
                    if mockMode {
                        LabeledContent("模擬RSSI", value: "\(Int(monitor.mockRSSI)) dBm")
                        Slider(value: $monitor.mockRSSI, in: -100 ... -30, step: 1)
                            .accessibilityLabel("模擬RSSI")
                    } else {
                        Group {
                            TextField("UUID", text: $uuid)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            TextField("Major（0〜65535）", text: $major).keyboardType(.numberPad)
                            TextField("Minor（0〜65535）", text: $minor).keyboardType(.numberPad)
                        }
                        .disabled(monitor.running)
                        if identity == nil { Text("UUID・Major・Minorを入力してください。").foregroundStyle(.secondary) }
                    }
                }

                MeasurementSection(monitor: monitor)
                CalibrationSections(monitor: monitor, mode: scaleMode)
                TuningSection(monitor: monitor)

                Section("測定状況") {
                    Text(statusText)
                    if let id = monitor.activeIdentity {
                        LabeledContent("測定対象", value: "\(id.uuid.uuidString) / \(id.major) / \(id.minor)")
                    }
                    if let sample = monitor.latest {
                        LabeledContent("最終受信") { Text(sample.time, style: .time) }
                        LabeledContent(monitor.activeIdentity == nil ? "模擬更新間隔" : "実測更新間隔", value: sample.interval.map {
                            "\($0.formatted(.number.precision(.fractionLength(2)))) 秒"
                        } ?? "—")
                    }
                }

                MonitorHelpButton()
            }
            .scrollContentBackground(.hidden)
            .background(colorScheme == .dark ? Color(rgb: 0x101B17) : Color(rgb: 0xF6F4EE))
            .tint(colorScheme == .dark ? Color(rgb: 0x83D6AC) : Color(rgb: 0x176449))
            .navigationTitle("BLE RSSI Monitor")
            .onChange(of: phase) {
                if $0 == .background {
                    monitor.suspend()
                } else if $0 == .active {
                    startAutomatically()
                }
            }
            .onChange(of: scaleMode) { monitor.setMode($0) }
            .onChange(of: instrument) { monitor.setInstrument($0) }
            .onChange(of: bellTimbre) { monitor.setBellTimbre($0) }
            .onChange(of: thereminTimbre) { monitor.setThereminTimbre($0) }
            .onChange(of: volume) { monitor.setVolume($0) }
            .task {
                if UserDefaults.standard.string(forKey: "timbre.handbell") == "bright" {
                    bellTimbre = .standard
                }
                monitor.setInstrument(instrument)
                monitor.setMode(scaleMode)
                monitor.setVolume(volume)
                monitor.setBellTimbre(bellTimbre)
                monitor.setThereminTimbre(thereminTimbre)
                monitor.allowInitialAutoStart()
                if phase == .active { startAutomatically() }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    monitor.refresh()
                }
            }
        }
    }

    @ViewBuilder
    private var timbrePicker: some View {
        if instrument == .handbell {
            Picker(englishNotes ? "Tone" : "音色", selection: $bellTimbre) {
                ForEach(BellTimbre.allCases, id: \.self) { timbre in
                    Text(timbre.label(english: englishNotes)).tag(timbre)
                }
            }
        } else {
            Picker(englishNotes ? "Tone" : "音色", selection: $thereminTimbre) {
                ForEach(ThereminTimbre.allCases, id: \.self) { timbre in
                    Text(timbre.label(english: englishNotes)).tag(timbre)
                }
            }
        }
    }

    private var playHint: String {
        guard monitor.currentNote != nil else { return statusText }
        return instrument == .handbell ? "Shake to ring!" : "RSSIに合わせて音階が変わります"
    }

    private var performanceReadout: some View {
        HStack(alignment: .center, spacing: 12) {
            let note = monitor.currentNote
            Text(note.map { "\($0.name)(\($0.rawValue))" } ?? "—")
                .font(.largeTitle.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .accessibilityLabel("現在の音階")
                .accessibilityValue(note?.label ?? "未選択")
            Spacer(minLength: 0)
            if let sample = monitor.latest {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(monitor.activeIdentity == nil ? "模擬RSSI" : "実測RSSI")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(sample.raw) dBm").font(.headline)
                    Text("平滑 \(sample.filtered.formatted(.number.precision(.fractionLength(1)))) dBm")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
            }
        }
    }

    private func startAutomatically() {
        monitor.startAutomatically(identity: mockMode ? nil : identity,
                                   mockRSSI: mockMode ? Int(monitor.mockRSSI) : nil)
    }

    private var measurementButton: some View {
        Button(monitor.running ? "測定停止" : "測定開始") {
            if monitor.running {
                monitor.stop()
            } else {
                monitor.start(identity: identity, mockRSSI: mockMode ? Int(monitor.mockRSSI) : nil)
            }
        }
        .disabled(!monitor.running && !mockMode && identity == nil)
    }

    private var rawChartColor: Color {
        colorScheme == .dark ? Color(rgb: 0x67D89D) : Color(rgb: 0x157A50)
    }

    private var filteredChartColor: Color {
        colorScheme == .dark ? Color(rgb: 0xFFDB7A) : Color(rgb: 0xA8780F)
    }

    private var signalChart: some View {
        let profile = monitor.calibration
        let mapper = NoteMapper(mode: scaleMode, profile: profile.isValid(for: scaleMode)
                                ? profile : .evenlySpaced(for: scaleMode))
        let noteNames = Dictionary(uniqueKeysWithValues: zip(mapper.centers, scaleMode.notes))
        let chartValues = monitor.history.flatMap { [Double($0.raw), $0.filtered] }
            + monitor.bellEvents.map(\.rssi)
        let lower = min(profile.minimum - 2, (chartValues.min() ?? profile.minimum) - 2)
        let upper = max(profile.maximum + 2, (chartValues.max() ?? profile.maximum) + 2)

        return Chart {
            ForEach(mapper.boundaries, id: \.self) { boundary in
                RuleMark(y: .value("音階境界", boundary))
                    .foregroundStyle(Color.secondary.opacity(0.3))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            ForEach(Array(monitor.history.enumerated()), id: \.offset) { entry in
                let sample = entry.element
                LineMark(x: .value("時刻", sample.time), y: .value("RSSI", Double(sample.raw)))
                    .interpolationMethod(.linear)
                    .foregroundStyle(by: .value("系列", "生値"))
                LineMark(x: .value("時刻", sample.time), y: .value("RSSI", sample.filtered))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(by: .value("系列", "平滑値"))
            }
            ForEach(monitor.bellEvents) { event in
                PointMark(x: .value("時刻", event.time), y: .value("発音時の平滑RSSI", event.rssi))
                    .symbol {
                        Text("🔔").font(.caption)
                    }
                    .accessibilityLabel("ベル発音")
                    .accessibilityValue(event.note.label)
            }
        }
        .chartXScale(range: .plotDimension(padding: 10))
        .chartYScale(domain: lower...upper)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisValueLabel()
            }
            AxisMarks(position: .trailing, values: mapper.centers) { value in
                AxisValueLabel(collisionResolution: .disabled) {
                    if let rssi = value.as(Double.self), let note = noteNames[rssi] {
                        Text(note.keyName(english: englishNotes))
                            .font(.caption2)
                            .fontWeight(note == monitor.currentNote ? .bold : .regular)
                    }
                }
            }
        }
        .chartForegroundStyleScale(["生値": rawChartColor, "平滑値": filteredChartColor])
        .frame(height: 220)
        .accessibilityLabel("RSSIと音階のグラフ")
    }

    private var statusText: String {
        guard monitor.running else { return "測定停止中" }
        if monitor.stale && monitor.status == .available { return "RSSI受信途絶（直近値を表示）" }
        if monitor.status == .available && monitor.activeIdentity == nil { return "Mock Modeで測定中" }
        return monitor.status.label
    }
}

private struct PianoKeyboard: View {
    let notes: [BellNote]
    let selectedNote: BellNote?
    let englishNotes: Bool

    var body: some View {
        GeometryReader { geometry in
            let keyWidth = geometry.size.width / CGFloat(notes.count)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(notes, id: \.self) { note in
                        whiteKey(note)
                    }
                }
                ForEach([1, 2, 4, 5, 6].filter { $0 < notes.count }, id: \.self) { position in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(white: 0.10).gradient)
                        .frame(width: keyWidth * 0.56, height: 46)
                        .offset(x: keyWidth * (CGFloat(position) - 0.28))
                }
            }
        }
        .frame(height: 86)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("ピアノ鍵盤")
        .accessibilityValue(selectedNote?.displayLabel(english: englishNotes) ?? "選択中の音なし")
    }

    private func whiteKey(_ note: BellNote) -> some View {
        let active = note == selectedNote
        let shape = RoundedRectangle(cornerRadius: 5)
        return Text(note.keyName(english: englishNotes))
            .font(.caption.weight(active ? .heavy : .medium))
            .minimumScaleFactor(0.75)
            .lineLimit(1)
            .foregroundStyle(active ? Color(red: 0.20, green: 0.025, blue: 0.055) : Color(white: 0.18))
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background {
                shape.fill(Color(white: 0.97))
                    .overlay {
                        if active {
                            shape.fill(.linearGradient(
                                colors: [
                                    Color(rgb: 0xE8707D),
                                    Color(rgb: 0xCF4A5C)
                                ],
                                startPoint: .top, endPoint: .bottom
                            ))
                        }
                    }
            }
            .overlay {
                shape.strokeBorder(active ? Color(red: 1, green: 0.74, blue: 0.76).opacity(0.92) : Color(white: 0.77),
                                   lineWidth: active ? 2 : 1)
            }
            .shadow(color: active ? .red.opacity(0.32) : .clear, radius: 5)
            .padding(.horizontal, 1)
    }
}

extension BellNote {
    func keyName(english: Bool) -> String {
        let pitch = english ? String(rawValue.dropLast()) : name
        return self == .c5 ? pitch + "↑" : pitch
    }

    func displayLabel(english: Bool) -> String { english ? rawValue : label }
}

func usesEnglishNoteNames(in locale: Locale) -> Bool {
    let language = Locale.preferredLanguages.first.map { Locale(identifier: $0).language } ?? locale.language
    return language.languageCode?.identifier == "en"
}

private extension Color {
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255,
                  green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255)
    }
}

@MainActor
private final class MonitorHelpPresentation: ObservableObject {
    @Published var isPresented = false
}

@MainActor
private struct MonitorHelpButton: View {
    @StateObject private var presentation = MonitorHelpPresentation()

    var body: some View {
        Button {
            presentation.isPresented = true
        } label: {
            Label("Help", systemImage: "questionmark.circle")
                .font(.footnote)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .listRowBackground(Color.clear)
        .sheet(isPresented: $presentation.isPresented) {
            MonitorHelpView()
        }
    }
}

private struct MonitorHelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("演奏") {
                    Text("Mock Modeでは、入力欄のスライダーでRSSIを試せます。実測するには「測定停止」→ Mock Modeをオフ → UUID・Major・Minorを入力 →「測定開始」と進みます。")
                    Text("ハンドベルは、光っている鍵盤の音が振ると鳴ります。テルミンは、RSSIに合わせて音が鳴り続けます。")
                }
                Section("音階を調整") {
                    Text("「Quick」で遠い地点と近い地点を約10秒ずつ測ると、音階の範囲が自動で決まります。境界を直接変えるには「Manual」、音ごとの地点を調べるには「Precise」を選びます。")
                }
                Section("CSVで共有") {
                    Text("「測定記録とCSV」で「記録開始」を押します。演奏後に「記録停止」→「CSVを共有」で、ファイルやAirDropに出力できます。")
                }
            }
            .navigationTitle("使い方")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}
