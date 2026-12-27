import Foundation
import NIOCore

extension Mac {
    /// Распознаёт запись (WAV, 16 кГц) на компьютере и сразу удаляет её оттуда.
    func transcribe(_ wav: Data) async throws -> String {
        let home = try await run("/bin/sh -c \(quoted("""
        \(Self.path)
        command -v whisper-cli >/dev/null && [ -f ~/.pult/models/turbo.bin ] && [ -f ~/.pult/models/vad.bin ] || { echo none; exit 0; }
        umask 077; mkdir -p ~/.pult/voice && cd ~/.pult/voice && find . -name '*.wav' -mmin +60 -delete; pwd
        """))").trimmingCharacters(in: .whitespacesAndNewlines)
        guard home != "none" else { throw NoWhisper() }
        let path = "\(home)/\(UUID().uuidString).wav"
        try await connection().withSFTP { sftp in
            try await sftp.withFile(filePath: path, flags: [.write, .create, .truncate]) { try await $0.write(ByteBuffer(bytes: wav)) }
        }
        // подсказка со словами, которые иначе пишутся на слух; названия проектов тоже сюда
        let names = projects.map(\.name).filter { $0 != Project.everything }.prefix(12).joined(separator: ", ")
        let hint = "Запрос программиста для Claude Code. Запушь в main, закоммить, задеплой, commit, push, pull request, deploy на Heroku, API, backend. Проекты: \(names)."
        let text = try await run("/bin/sh -c \(quoted("""
        \(Self.path)
        trap 'rm -f \(quoted(path))' EXIT
        whisper-cli -m ~/.pult/models/turbo.bin --vad -vm ~/.pult/models/vad.bin -l ru -nt -np -sns \
        --prompt \(quoted(hint)) -f \(quoted(path)) 2>/dev/null
        """))")
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    struct NoWhisper: LocalizedError {
        var errorDescription: String? {
            "На компьютере нет распознавания речи. Выполните там tools/whisper.sh из папки pult и повторите: запись сохранена."
        }
    }
}
