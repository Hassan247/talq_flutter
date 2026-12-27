import SwiftUI

/// The pages of the app marked with `talqScreen` that are open now, to tell
/// which one the customer is looking at.
@MainActor
final class OpenPages {
    private struct Page { let id: UUID; let name: String; let parents: [UUID] }

    var send: ((String) -> Void)?

    private let settle: TimeInterval
    private var pages: [Page] = []
    private var telling: Task<Void, Never>?

    /// `settle` is how long the pages must stay as they are. While one takes
    /// the place of another, the page beneath both is briefly the only one.
    init(settle: TimeInterval = 0.5) { self.settle = settle }

    deinit { telling?.cancel() }

    /// `parents` are the marked pages this one is inside of.
    func opened(_ name: String, id: UUID, parents: [UUID] = []) {
        pages.removeAll { $0.id == id }
        pages.append(Page(id: id, name: name, parents: parents))
        tell()
    }

    /// Takes the page's new name, without bringing it to the front.
    func renamed(_ name: String, id: UUID) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        pages[index] = Page(id: id, name: name, parents: pages[index].parents)
        tell()
    }

    func closed(id: UUID) {
        pages.removeAll { $0.id == id }
        tell()
    }

    func tell() {
        telling?.cancel()
        telling = Task { [weak self, settle] in
            try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
            guard !Task.isCancelled, let self, let name = self.current else { return }
            self.send?(name)
        }
    }

    /// The newest page that has none open inside it. A tab marked around its
    /// navigation stays open under the pages in it, whichever came first.
    private var current: String? {
        let covered = Set(pages.flatMap(\.parents))
        return pages.last { !covered.contains($0.id) }?.name
    }
}

struct PageMark: ViewModifier {
    let name: String

    @State private var id = UUID()
    @Environment(\.talqPages) private var parents

    func body(content: Content) -> some View {
        content
            .environment(\.talqPages, parents + [id])
            .onAppear { Talq.shared.pages.opened(name, id: id, parents: parents) }
            .onDisappear { Talq.shared.pages.closed(id: id) }
            .onChange(of: name) { Talq.shared.pages.renamed($0, id: id) }
    }
}

private struct PagesKey: EnvironmentKey { static let defaultValue: [UUID] = [] }

private extension EnvironmentValues {
    var talqPages: [UUID] {
        get { self[PagesKey.self] }
        set { self[PagesKey.self] = newValue }
    }
}
