import Citadel
import Foundation
import NIOCore

struct RemoteFile: Identifiable, Hashable {
    /// Путь внутри проекта.
    let path: String
    let size: Int
    let changed: Date
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var ext: String { (path as NSString).pathExtension.lowercased() }
}

struct WebServer: Identifiable, Hashable {
    let port: Int
    let program: String
    var id: Int { port }
}

extension Mac {
    static let maxFileSize = 100 << 20

    /// Последние изменённые файлы проекта, без скрытых, зависимостей и сборок.
    func recentFiles(_ project: Project) async throws -> [RemoteFile] {
        let script = """
        cd ~/\(quoted(Self.folder))/\(quoted(project.name)) || exit 1
        find . \\( -name '.?*' -o -name node_modules -o -name build -o -name dist -o -name DerivedData \
        -o -name venv -o -name __pycache__ -o -name Pods \\) -prune -o -type f -print0 \
        | xargs -0 stat -f '%m%t%z%t%N' | sort -rn | head -200
        """
        return try await run("/bin/sh -c \(quoted(script))").split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard f.count == 3, f[2].hasPrefix("./") else { return nil }
            return RemoteFile(path: String(f[2].dropFirst(2)), size: Int(f[1]) ?? 0,
                              changed: Date(timeIntervalSince1970: Double(f[0]) ?? 0))
        }
    }

    /// Читает файл проекта по SFTP. Скрытое и всё вне проекта не отдаёт: этим путём ходят и HTML-страницы.
    func read(_ path: String, in project: Project) async throws -> Data {
        guard !path.isEmpty, !path.split(separator: "/", omittingEmptySubsequences: false)
            .contains(where: { $0.isEmpty || $0.hasPrefix(".") }) else { throw FileProblem.forbidden }
        let full = "\(Self.folder)/\(project.name)/\(path)"
        let limit = UInt64(Self.maxFileSize)
        return try await connection().withSFTP { sftp in
            let size = try await sftp.getAttributes(at: full).size ?? 0
            guard size <= limit else { throw FileProblem.tooBig }
            return try await sftp.withFile(filePath: full, flags: .read) { file in
                Data(try await file.readAll().readableBytesView)
            }
        }
    }

    /// Вложения кладёт в ~/.pult/uploads, старше недели удаляет. Возвращает полные пути.
    func upload(_ files: [Attachment]) async throws -> [String] {
        guard !files.isEmpty else { return [] }
        let id = UUID().uuidString
        let dir = try await run("/bin/sh -c \(quoted("""
        umask 077; mkdir -p ~/.pult/uploads/\(id) || exit 1
        find ~/.pult/uploads -mindepth 1 -maxdepth 1 -type d -mtime +7 -exec rm -rf {} + 2>/dev/null
        cd ~/.pult/uploads/\(id) && pwd
        """))").trimmingCharacters(in: .whitespacesAndNewlines)
        let named = files.enumerated().map { i, f in
            // имя без пробелов и спецсимволов: путь пойдёт в строку ввода
            (dir + "/\(i + 1)-" + String(f.name.map { $0.isLetter || $0.isNumber || ".-_".contains($0) ? $0 : "_" }), f.data)
        }
        try await connection().withSFTP { sftp in
            for (path, data) in named {
                try await sftp.withFile(filePath: path, flags: [.write, .create, .truncate]) { try await $0.write(ByteBuffer(bytes: data)) }
            }
        }
        return named.map(\.0)
    }

    /// Сайты, запущенные на компьютере: без программ macOS, приложений и баз данных.
    func webServers() async throws -> [WebServer] {
        let script = """
        /usr/sbin/lsof -nP -a -u "$(id -u)" -iTCP -sTCP:LISTEN -Fpn | while read -r l; do
          case $l in
            p*) c=$(ps -p "${l#p}" -o comm=);;
            n*) case $c in
              */Xcode.app/*ython*) printf '%s\\t%s\\n' "${l##*:}" python;;
              /Library/Developer/*|*claude|*/claude/*|/System/*|/usr/libexec/*|/Applications/*|*/Applications/*|*sshd*|*postgres*|*mongod*|*redis*|*mysqld*) ;;
              *) printf '%s\\t%s\\n' "${l##*:}" "${c##*/}";;
            esac;;
          esac
        done
        """
        var found: [Int: String] = [:]
        for line in try await run("/bin/sh -c \(quoted(script))").split(separator: "\n") {
            let f = line.split(separator: "\t").map(String.init)
            if f.count == 2, let port = Int(f[0]), port >= 1024 { found[port] = f[1] }
        }
        return found.map { WebServer(port: $0.key, program: $0.value) }.sorted { $0.port < $1.port }
    }
}

enum FileProblem: LocalizedError {
    case forbidden, tooBig
    var errorDescription: String? {
        switch self {
        case .forbidden: "Этот файл приложение не открывает."
        case .tooBig: "Файл больше 100 МБ, на телефон не загружаю."
        }
    }
}
