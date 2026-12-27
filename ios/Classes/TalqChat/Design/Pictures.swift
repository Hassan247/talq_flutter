import CryptoKit
import PDFKit
import SwiftUI

/// Loads pictures once and keeps them, so lists don't flicker.
@MainActor
final class ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSString, UIImage>()
    private var loading: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 4 << 20, diskCapacity: 100 << 20, directory: Files.opened.appendingPathComponent("Pictures"))
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()

    private init() { memory.totalCostLimit = 60 << 20 }

    private func key(_ url: String, _ side: CGFloat) -> NSString { "\(url)|\(Int(side))" as NSString }

    func cached(_ url: String, _ side: CGFloat) -> UIImage? { memory.object(forKey: key(url, side)) }

    /// A photo just sent shows from its new address without loading again.
    func copy(from old: String, to new: String) async {
        if let image = await image(old, side: PhotoSize.side) { memory.setObject(image, forKey: key(new, PhotoSize.side)) }
    }

    func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    /// `side` is the longest side in pixels that will be shown.
    func image(_ url: String, side: CGFloat) async -> UIImage? {
        let key = key(url, side)
        if let image = memory.object(forKey: key) { return image }
        if let task = loading[key as String] { return await task.value }
        guard let address = URL(string: url) else { return nil }
        let session = session
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let (data, _) = try? await session.data(from: address), let image = UIImage(data: data) else { return nil }
            return await image.fitted(side)
        }
        loading[key as String] = task
        let image = await task.value
        loading[key as String] = nil
        if let image { memory.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4)) }
        return image
    }
}

extension UIImage {
    /// No larger than this many pixels on its longest side.
    func fitted(_ side: CGFloat) async -> UIImage {
        let wide = size.width * scale, tall = size.height * scale
        let part = min(1, side / max(wide, tall, 1))
        return await byPreparingThumbnail(ofSize: CGSize(width: wide * part, height: tall * part)) ?? self
    }
}

/// Fetches each document once, for its preview and for opening it.
@MainActor
final class DocumentStore {
    static let shared = DocumentStore()

    struct Preview {
        /// The first page, or nil when it cannot be read, as with a password.
        var page: UIImage?
        var pages = 0
        var bytes = 0
    }

    private var previews: [String: Preview] = [:]
    private var reading: [String: Task<Preview?, Never>] = [:]

    func cached(_ url: String) -> Preview? { previews[url] }

    func copy(from old: String, to new: String) { previews[new] = previews[old] }

    func clear() { previews = [:] }

    /// The document on this phone.
    func file(_ url: String) async throws -> URL {
        guard let address = URL(string: url) else { throw URLError(.badURL) }
        if address.isFileURL { return address }
        let id = SHA256.hash(data: Data(url.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let folder = Files.opened.appendingPathComponent(id)
        let file = folder.appendingPathComponent("Document.\(address.pathExtension.isEmpty ? "pdf" : address.pathExtension)")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        return try await Task.detached(priority: .userInitiated) {
            let (data, response) = try await URLSession.shared.data(from: address)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            return file
        }.value
    }

    /// Nil when it could not be fetched, so it is tried again next time.
    func preview(_ url: String) async -> Preview? {
        if let known = previews[url] { return known }
        if let task = reading[url] { return await task.value }
        let task = Task { () -> Preview? in
            guard let file = try? await self.file(url) else { return nil }
            return await Task.detached(priority: .userInitiated) { Self.read(file) }.value
        }
        reading[url] = task
        let preview = await task.value
        reading[url] = nil
        if let preview { previews[url] = preview }
        return preview
    }

    nonisolated private static func read(_ file: URL) -> Preview {
        var preview = Preview()
        preview.bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard let document = PDFDocument(url: file), !document.isLocked, let first = document.page(at: 0) else { return preview }
        preview.pages = document.pageCount
        let page = first.thumbnail(of: CGSize(width: 780, height: 1100), for: .cropBox)
        guard page.size.width > 0, page.size.height > 0 else { return preview }
        // a page has no colour of its own; paper is white
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = page.scale
        preview.page = UIGraphicsImageRenderer(size: page.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: page.size))
            page.draw(at: .zero)
        }
        return preview
    }
}
