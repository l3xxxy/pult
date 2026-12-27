import SwiftUI

/// Вложение к сообщению, пока оно на телефоне.
struct Attachment: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
    let picture: UIImage?
    var isImage: Bool { picture != nil }

    /// Снимок для Claude: JPEG не больше 2000 точек, чтобы не гонять по сети десятки мегабайт.
    static func photo(_ image: UIImage, _ number: Int) -> Attachment? {
        let longest = max(image.size.width, image.size.height) * image.scale
        let k = min(1, 2000 / longest)
        let size = CGSize(width: image.size.width * image.scale * k, height: image.size.height * image.scale * k)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = small.jpegData(compressionQuality: 0.85) else { return nil }
        return Attachment(name: "photo-\(number).jpg", data: data, picture: small)
    }
}

/// Неотправленное сообщение у каждого проекта своё. Текст переживает перезапуск, вложения нет.
@MainActor
final class Drafts: ObservableObject {
    @Published private(set) var texts = UserDefaults.standard.dictionary(forKey: "drafts") as? [String: String] ?? [:]
    @Published private(set) var files: [String: [Attachment]] = [:]

    func text(_ p: Project) -> Binding<String> {
        Binding(get: { self.texts[p.name] ?? "" }, set: { self.set($0, p) })
    }
    func set(_ text: String, _ p: Project) {
        texts[p.name] = text.isEmpty ? nil : text
        UserDefaults.standard.set(texts, forKey: "drafts")
    }
    func add(_ a: Attachment, _ p: Project) { files[p.name, default: []].append(a) }
    func remove(_ a: Attachment, _ p: Project) { files[p.name]?.removeAll { $0.id == a.id } }
    func clear(_ p: Project) { set("", p); files[p.name] = nil }
    func has(_ p: Project) -> Bool { texts[p.name] != nil || files[p.name]?.isEmpty == false }
}
