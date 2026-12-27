import SwiftUI

/// What the rows ask of the chat. They stay the same, so rows are not redrawn.
struct ChatActions {
    var retry: (Message) -> Void = { _ in }
    var react: (Message, String) -> Void = { _, _ in }
    var open: (Message) -> Void = { _ in }
    var openQuote: (String) -> Void = { _ in }
}

/// What a message looks like. The long-press view shows the same thing.
struct BubbleContent: View {
    let row: ChatRow
    var actions: ChatActions?
    @Environment(\.look) private var look

    static let maxWidth: CGFloat = 292

    private var message: Message { row.message }
    private var isMine: Bool { row.side == .mine }
    private var ink: Color { isMine ? look.onBrand : .primary }
    private var link: Color { isMine ? look.linkOnBrand : look.accent }
    private var tail: BubbleShape.Tail { !row.endsRun ? .none : isMine ? .right : .left }
    private var fill: AnyShapeStyle { isMine ? AnyShapeStyle(look.gradient) : AnyShapeStyle(look.incoming) }

    var body: some View {
        if message.isDeleted {
            Text("Message deleted")
                .font(.text(15.5).italic())
                .foregroundColor(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(look.hair) }
        } else if message.isBigEmoji {
            Text(message.content).font(.system(size: 46))
        } else if message.kind == .image {
            PhotoBubble(row: row, ink: ink, link: link, fill: fill, tail: tail, onOpen: actions.map { actions in { actions.open(message) } }) {
                if let quote = message.quote { quoted(quote) }
            }
        } else {
            bubble
        }
    }

    private var bubble: some View {
        let shape = BubbleShape(tail: tail)
        return stacked
            .foregroundColor(ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(minWidth: 40)
            .background { shape.fill(fill) }
            .contentShape(shape)
    }

    @ViewBuilder
    private var stacked: some View {
        if let quote = message.quote {
            if #available(iOS 16, *) {
                QuoteStack { quoted(quote); inside }
            } else {
                VStack(alignment: .leading, spacing: 7) { quoted(quote); inside }
            }
        } else {
            inside
        }
    }

    @ViewBuilder
    private var inside: some View {
        switch message.kind {
        case .audio: VoicePlayer(message: message, ink: ink)
        case .pdf:
            VStack(alignment: .leading, spacing: 8) {
                DocumentTile(message: message, ink: ink) { actions?.open(message) }
                if !message.caption.isEmpty { words(message.caption).frame(maxWidth: DocumentTile.width, alignment: .leading) }
            }
        default: words(message.caption)
        }
    }

    private func words(_ text: String) -> some View { Text(Linked.text(text, link: link)).font(.text(16.5)).tint(link) }

    private func quoted(_ quote: Quote) -> some View {
        Button { actions?.openQuote(quote.id) } label: {
            QuoteCard(
                name: quote.sender == .visitor ? "You" : quote.senderName ?? "Support", text: quote.preview,
                tint: isMine ? look.onBrand : look.accent, back: isMine ? Color.black.opacity(0.17) : Color.primary.opacity(0.07)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -8)
        .padding(.top, -3)
    }
}

enum Linked {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)

    /// Text with its web addresses and phone numbers ready to tap.
    static func text(_ plain: String, link: Color) -> AttributedString {
        var text = AttributedString(plain)
        detector?.enumerateMatches(in: plain, range: NSRange(plain.startIndex..., in: plain)) { match, _, _ in
            guard let match, let range = Range(match.range, in: plain),
                  let low = AttributedString.Index(range.lowerBound, within: text), let high = AttributedString.Index(range.upperBound, within: text) else { return }
            text[low..<high].link = match.url ?? match.phoneNumber.flatMap { URL(string: "tel:\($0.filter { $0.isNumber || $0 == "+" })") }
            text[low..<high].underlineStyle = .single
            text[low..<high].foregroundColor = link
        }
        return text
    }
}

/// A message being answered: a card whose coloured edge follows its corners.
struct QuoteCard: View {
    let name: String
    let text: String
    let tint: Color
    let back: Color
    var onClose: (() -> Void)?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.text(15, .bold)).foregroundColor(tint).lineLimit(1)
                Text(text).font(.text(14.5)).lineLimit(2).multilineTextAlignment(.leading).opacity(0.75)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, onClose == nil ? 7 : 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let onClose {
                Button(action: onClose) { IconView(.close, 17).foregroundColor(.primary).frame(width: 36, height: 34).contentShape(Rectangle()) }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Cancel")
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, onClose == nil ? 10 : 0)
        .background(back)
        .overlay(alignment: .leading) { tint.frame(width: 4) }
        .clipShape(shape)
        .contentShape(shape)
    }
}

/// A quote above a message, both as wide as the wider of the two.
@available(iOS 16, *)
struct QuoteStack: Layout {
    var spacing: CGFloat = 7

    private func width(_ proposal: ProposedViewSize, _ views: Subviews) -> CGFloat {
        let room = proposal.width ?? .infinity
        // the first is the quote, which would take all the room it is offered
        return views.indices.map { min(room, views[$0].sizeThatFits($0 == 0 ? .unspecified : proposal).width) }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(proposal, subviews)
        let heights = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        return CGSize(width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, subviews.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for view in subviews {
            let offer = ProposedViewSize(width: bounds.width, height: nil)
            view.place(at: CGPoint(x: bounds.minX, y: y), proposal: offer)
            y += view.sizeThatFits(offer).height + spacing
        }
    }
}

/// One line of the chat, with its time, receipts and reactions.
struct MessageRow: View, Equatable {
    let row: ChatRow
    let myId: String?
    let isFlashing: Bool
    /// Lifted out of the chat, so its place is empty.
    let isRaised: Bool
    let look: Look
    let touches: Touches
    let actions: ChatActions
    @StateObject private var handle = RowHandle()

    static func == (a: Self, b: Self) -> Bool {
        a.row == b.row && a.myId == b.myId && a.isFlashing == b.isFlashing && a.isRaised == b.isRaised && a.look == b.look
    }

    private var message: Message { row.message }
    private var isMine: Bool { row.side == .mine }
    private var hasReactions: Bool { !message.reactions.isEmpty && !message.isDeleted }

    var body: some View {
        if row.side == .system {
            HStack(spacing: 6) {
                IconView(.info, 15)
                Text(Timeline.systemText(message.content)).font(.text(14, .semibold))
            }
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else {
            content
        }
    }

    private var content: some View {
        let side: HorizontalAlignment = isMine ? .trailing : .leading
        handle.row = row
        return VStack(alignment: side, spacing: 3) {
            if let name = row.name { Text(name).font(.text(13.5, .semibold)).foregroundColor(.secondary).padding(.horizontal, 14) }
            Pullable(handle: handle) {
                BubbleContent(row: row, actions: actions)
                    .background { RowMark(handle: handle) }
                    .opacity(isRaised ? 0 : 1)
                    .frame(maxWidth: BubbleContent.maxWidth, alignment: isMine ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(alignment: isMine ? .bottomTrailing : .bottomLeading) {
                        if hasReactions {
                            reactions.opacity(isRaised ? 0 : 1).offset(x: isMine ? -10 : 10, y: 17).transition(.scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                    .animation(.bounce, value: message.reactions)
            }
            .padding(.bottom, hasReactions ? 17 : 0)
            footer
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .padding(.top, row.startsRun ? 10 : 0)
        .padding(.bottom, 3)
        .background { if isFlashing { look.soft.padding(.horizontal, -16).transition(.opacity) } }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Reply") { touches.onReply(message) }
        .onAppear { touches.add(handle) }
    }

    private var reactions: some View {
        HStack(spacing: 5) {
            ForEach(message.reactions.sorted { $0.key < $1.key }, id: \.key) { emoji, people in
                HStack(spacing: 2) {
                    Text(emoji).font(.system(size: 15))
                    if people.count > 1 { Text("\(people.count)").font(.text(12.5, .bold)).foregroundColor(.secondary) }
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 27)
        .background(look.card, in: Capsule())
        .overlay { Capsule().strokeBorder(look.hair) }
        .background { Capsule().stroke(look.page, lineWidth: 4) }
        .onTapGesture {
            if let mine = message.reactions.first(where: { $0.value.contains(myId ?? "") }) { actions.react(message, mine.key) }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if message.delivery == .failed {
            Button { actions.retry(message) } label: {
                HStack(spacing: 5) {
                    IconView(.alert, 15)
                    Text("Not sent. Tap to try again").font(.text(13.5, .bold))
                }
                .foregroundColor(look.late)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if message.kind == .image, !message.isDeleted {
            // a photo carries its own time
            EmptyView()
        } else if row.endsRun {
            HStack(spacing: 4) {
                if message.isEdited, !message.isDeleted { Text("Edited ·") }
                Text(Times.clock(message.createdAt))
                if isMine, !message.isDeleted { Receipt(delivery: message.delivery, seen: look.accent) }
            }
            .font(.text(12.5))
            .foregroundColor(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 1)
            .animation(.soft, value: message.delivery)
        } else if message.isEdited, !message.isDeleted {
            Text("Edited").font(.text(12.5)).foregroundColor(.secondary).padding(.horizontal, 10)
        }
    }
}

/// Whether the team has it yet, or has seen it.
struct Receipt: View {
    let delivery: Delivery
    let seen: Color

    var body: some View {
        switch delivery {
        case .sending: IconView(.clock, 13).accessibilityLabel("Sending")
        case .seen: IconView(.checkCheck, 15).foregroundColor(seen).accessibilityLabel("Seen")
        case .delivered: IconView(.checkCheck, 15).accessibilityLabel("Delivered")
        case .sent: IconView(.check, 14).accessibilityLabel("Sent")
        case .failed: EmptyView()
        }
    }
}
