import SwiftUI

/// Every article, with a search.
struct HelpScreen: View {
    @ObservedObject var store: ChatStore
    let guide: Guide

    @Environment(\.look) private var look
    @State private var search = ""
    @State private var found: [Faq] = []
    @State private var next: String?
    @State private var isLoading = true
    @State private var problem: TalqError?
    @State private var tries = 0

    var body: some View {
        Page(title: store.workspace?.faqTitle ?? "Help", guide: guide) {
            VStack(spacing: 16) {
                HStack(spacing: 10) {
                    IconView(.search, 20).foregroundColor(.secondary)
                    TextField("Search", text: $search).font(.text(17)).submitLabel(.search).disableAutocorrection(true)
                    if !search.isEmpty {
                        Button { search = "" } label: { IconView(.close, 16).foregroundColor(.secondary).frame(width: 30, height: 30) }.accessibilityLabel("Clear")
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(look.fill, in: Capsule())
                if let problem {
                    Notice(icon: .unlink, title: "Can't load this", text: problem.message, action: "Try again") { tries += 1 }
                } else if found.isEmpty, !isLoading {
                    Notice(icon: .search, title: "Nothing found", text: "Try other words, or ask us in a chat.", action: store.workspace?.startLabel) { guide.newChat() }
                } else if found.isEmpty {
                    VStack(spacing: 26) { ForEach(0..<6, id: \.self) { _ in Ghost(height: 16) } }.padding(20).card(look)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(found.enumerated()), id: \.element.id) { i, faq in
                            if i > 0 { look.hair.frame(height: 0.5).padding(.leading, 18) }
                            HelpLine(faq: faq) { guide.open(faq) }
                        }
                    }
                    .card(look)
                    if next != nil { Spinner().foregroundColor(.secondary).padding(8).task(id: next) { await more() } }
                }
            }
        }
        .task(id: "\(search)|\(tries)") { await load() }
    }

    private func load() async {
        if found.isEmpty, search.isEmpty { found = store.faqs }
        problem = nil
        isLoading = true
        if !search.isEmpty { try? await Task.sleep(nanoseconds: 300_000_000) }
        guard !Task.isCancelled else { return }
        do {
            let page = try await store.faqPage(search.trimmingCharacters(in: .whitespaces), after: nil)
            guard !Task.isCancelled else { return }
            found = page.faqs
            next = page.next
        } catch {
            guard !Task.isCancelled else { return }
            if found.isEmpty || !search.isEmpty { problem = TalqError(error) }
        }
        isLoading = false
    }

    private func more() async {
        guard let after = next, let page = try? await store.faqPage(search.trimmingCharacters(in: .whitespaces), after: after), !Task.isCancelled else { return }
        let known = Set(found.map(\.id))
        found += page.faqs.filter { !known.contains($0.id) }
        next = page.next
    }
}

/// One article, and whether it helped.
struct ArticleScreen: View {
    let store: ChatStore
    let faq: Faq
    let guide: Guide

    @Environment(\.look) private var look
    @State private var vote: Bool?

    var body: some View {
        Page(title: store.workspace?.faqTitle ?? "Help", guide: guide) {
            VStack(alignment: .leading, spacing: 18) {
                Text(faq.question).font(.title(27)).fixedSize(horizontal: false, vertical: true)
                Prose(markdown: faq.answer)
                VStack(spacing: 14) {
                    Text(vote == nil ? store.workspace?.faqHelpfulPrompt ?? "Was this helpful?" : vote == true ? "Glad it helped" : "Sorry about that").font(.text(17, .bold))
                    if vote == nil {
                        HStack(spacing: 10) { answer("Yes", "👍", true); answer("No", "👎", false) }
                    } else if vote == false {
                        Button("Ask us instead") { guide.newChat() }.buttonStyle(BrandButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .card(look)
                .padding(.top, 12)
            }
            .padding(.horizontal, 4)
        }
    }

    private func answer(_ title: String, _ emoji: String, _ isGood: Bool) -> some View {
        Button {
            Haptics.tap()
            store.vote(faq, helpful: isGood)
            withAnimation(.soft) { vote = isGood }
        } label: {
            HStack(spacing: 8) { Text(emoji); Text(title).font(.text(16, .bold)) }.frame(maxWidth: .infinity, minHeight: 48).background(look.fill, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

/// Markdown in paragraphs, headings and lists.
struct Prose: View {
    let markdown: String
    @Environment(\.look) private var look

    enum Block: Equatable {
        case heading(String), text(String), item(mark: String, String)
    }

    static func blocks(_ markdown: String) -> [Block] {
        var blocks: [Block] = []
        var isOpen = false
        for raw in markdown.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { isOpen = false; continue }
            if line.hasPrefix("#") {
                blocks.append(.heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                isOpen = false
            } else if let start = ["- ", "* ", "• "].first(where: line.hasPrefix) {
                blocks.append(.item(mark: "•", String(line.dropFirst(start.count))))
                isOpen = true
            } else if let dot = line.firstIndex(of: "."), dot != line.startIndex, line[..<dot].allSatisfy(\.isNumber), line[dot...].hasPrefix(". ") {
                blocks.append(.item(mark: "\(line[..<dot]).", String(line[line.index(dot, offsetBy: 2)...])))
                isOpen = true
            } else if isOpen, let last = blocks.popLast() {
                switch last {
                case .text(let text): blocks.append(.text("\(text)\n\(line)"))
                case .item(let mark, let text): blocks.append(.item(mark: mark, "\(text)\n\(line)"))
                case .heading: blocks += [last, .text(line)]
                }
            } else {
                blocks.append(.text(line))
                isOpen = true
            }
        }
        return blocks
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return Text((try? AttributedString(markdown: text, options: options)) ?? AttributedString(text))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Self.blocks(markdown).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let text): inline(text).font(.text(19, .bold)).padding(.top, 6)
                case .text(let text): inline(text)
                case .item(let mark, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(mark).font(.text(17, .bold)).foregroundColor(look.accent).frame(minWidth: 18, alignment: .trailing)
                        inline(text)
                    }
                }
            }
        }
        .font(.text(17))
        .lineSpacing(4)
        .tint(look.accent)
        .fixedSize(horizontal: false, vertical: true)
    }
}
