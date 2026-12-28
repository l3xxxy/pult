import AVFoundation
import TinyASR

/// Распознавание речи в самом телефоне: модель TinyASR от Telegram. Запись никуда не уходит, сеть не нужна.
enum Speech {
    /// Слова, которые модель иначе пишет на слух; к ним добавляются названия проектов.
    private static let hint = "Claude Code, запушь, закоммить, закоммитить, задеплой, коммит, push, pull request, Хероку, Монго, бэкенд, API"
    /// Сила подсказки. Меньше 4 она почти не помогает; обычную речь на этом уровне не портит.
    private static let hintWeight: Float = 4

    /// WAV в текст. Модель живёт в памяти только во время распознавания.
    static func transcribe(_ wav: URL, names: [String]) async throws -> String {
        try await Task.detached(priority: .userInitiated) { try recognize(wav, names) }.value
    }

    private static func recognize(_ wav: URL, _ names: [String]) throws -> String {
        guard let model = Bundle.main.path(forResource: "en-ru-uk", ofType: "tzf"),
              let voice = Bundle.main.path(forResource: "silero_vad", ofType: "onnx") else { throw Problem.noModel }
        var reason = [CChar](repeating: 0, count: 512)
        guard let models = tinyasr_load_file(model, voice, &reason, reason.count) else { throw Problem.failed(String(cString: reason)) }
        defer { tinyasr_free(models) }
        tinyasr_set_threads(models, fastCores)
        guard let job = tinyasr_file_new(models, "ru", 0, &reason, reason.count) else { throw Problem.failed(String(cString: reason)) }
        defer { tinyasr_file_free(job) }
        tinyasr_file_set_context(job, nil, ([hint] + names).joined(separator: ", "), nil, hintWeight)

        let audio = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard audio.fileFormat.sampleRate == 16000, audio.fileFormat.channelCount == 1,
              let part = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 16000 * 10) else { throw Problem.failed("нужен звук 16 кГц, один канал") }
        var words: [String] = []
        func collect() throws {
            while let json = tinyasr_file_next(job) {
                words += try JSONDecoder().decode([Word].self, from: Data(bytes: json, count: strlen(json))).map(\.text)
            }
        }
        while audio.framePosition < audio.length {
            try audio.read(into: part)
            guard part.frameLength > 0, let samples = part.floatChannelData?[0] else { break }
            tinyasr_file_push(job, samples, Int(part.frameLength))
            try collect()
        }
        tinyasr_file_finish(job)
        try collect()
        return words.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Модель быстрее всего на одних производительных ядрах: медленные только задерживают.
    private static let fastCores: UInt32 = {
        var n: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0) == 0 && n > 0 ? UInt32(min(n, 4)) : 2
    }()

    private struct Word: Decodable { let text: String }

    enum Problem: LocalizedError {
        case noModel, failed(String)
        var errorDescription: String? {
            switch self {
            case .noModel: "В приложении нет модели речи. Выполните на Mac tools/speech.sh из папки pult и соберите приложение заново."
            case .failed(let why): "Не удалось распознать речь: \(why). Запись сохранена."
            }
        }
    }
}
