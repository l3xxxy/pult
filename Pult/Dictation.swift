import AVFoundation

/// Голос в текст: запись на телефоне, распознавание здесь же, без сети.
/// Текст попадает в поле того проекта, где говорили; отправляет его человек.
@MainActor
final class Dictation: ObservableObject {
    enum Stage { case idle, recording, recognizing }

    @Published private(set) var stage: Stage = .idle
    @Published private(set) var levels = [CGFloat](repeating: 0, count: 28)
    @Published private(set) var seconds = 0
    @Published var problem: String?
    /// Запись, которую не удалось распознать: её можно отправить ещё раз, а не наговаривать заново.
    @Published private(set) var kept = false

    private var recorder: AVAudioRecorder?
    private var meter: Task<Void, Never>?
    private static let longest: TimeInterval = 600
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).wav")

    func start() async {
        guard stage == .idle else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            problem = "Разрешите микрофон в настройках телефона."
            return
        }
        kept = false
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .default)
            try audio.setActive(true)
            // модель слушает именно так: 16 кГц, один канал
            let r = try AVAudioRecorder(url: file, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            ])
            r.isMeteringEnabled = true
            guard r.record(forDuration: Self.longest) else { throw CocoaError(.featureUnsupported) }
            recorder = r
        } catch {
            problem = "Не удалось включить микрофон: \(error.localizedDescription)"
            release()
            return
        }
        stage = .recording
        seconds = 0
        meter = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(70))
                guard let self, let r = self.recorder, !Task.isCancelled else { return }
                r.updateMeters()
                self.levels.removeFirst()
                self.levels.append(CGFloat(max(0, (r.averagePower(forChannel: 0) + 50) / 50)))
                if r.isRecording { self.seconds = Int(r.currentTime) }
            }
        }
    }

    func cancel() {
        guard stage == .recording else { return }
        stopRecording()
        try? FileManager.default.removeItem(at: file)
        stage = .idle
    }

    /// Заканчивает запись и отдаёт распознанное. Работает и если экран проекта уже закрыли.
    func finish(_ names: [String], _ done: @escaping (String) -> Void) {
        guard stage == .recording else { return }
        stopRecording()
        recognize(names, done)
    }

    func recognize(_ names: [String], _ done: @escaping (String) -> Void) {
        stage = .recognizing
        Task {
            defer { stage = .idle }
            do {
                let text = try await Speech.transcribe(file, names: names)
                try? FileManager.default.removeItem(at: file)
                kept = false
                if text.isEmpty { problem = "Речи не слышно." } else { done(text) }
            } catch {
                kept = true
                problem = Mac.explain(error)
            }
        }
    }

    private func stopRecording() {
        meter?.cancel()
        recorder?.stop()
        release()
    }

    private func release() {
        recorder = nil
        levels = levels.map { _ in 0 }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
