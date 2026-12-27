import SwiftUI

private extension View {
    func flipped() -> some View { scaleEffect(x: 1, y: -1) }
}

/// The messages, newest at the bottom. The list is drawn upside down with
/// every row turned back, so it opens at the newest message and keeps its
/// place when older ones load.
struct ChatList: View {
    let days: [ChatDay]
    let myId: String?
    let isTyping: Bool
    let hasOlder: Bool
    let raised: String?
    let topInset: CGFloat
    let bottomInset: CGFloat
    @ObservedObject var scroll: ScrollWatch
    let touches: Touches
    let actions: ChatActions
    let onOlder: () -> Void
    @Binding var quoteRequest: String?

    @Environment(\.look) private var look
    @State private var flashing: String?
    @State private var unseen = 0

    private var newest: ChatRow? { days.first?.rows.first }

    var body: some View {
        list
            .overlay(alignment: .top) {
                if scroll.isMoving, !scroll.isAtLatest, let day = scroll.day {
                    Text(Times.day(day))
                        .font(.text(13.5, .bold))
                        .padding(.horizontal, 13)
                        .frame(height: 30)
                        .glass(in: Capsule())
                        .padding(.top, topInset + 4)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) { if scroll.isAway { jumpButton.transition(.scale.combined(with: .opacity)) } }
            .animation(.quick, value: scroll.isAway)
    }

    private var list: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    if isTyping { TypingBubble().flipped().transition(.opacity) }
                    ForEach(days) { day in
                        ForEach(day.rows) { row in
                            MessageRow(row: row, myId: myId, isFlashing: flashing == row.id, isRaised: raised == row.id, look: look, touches: touches, actions: actions)
                                .equatable()
                                .flipped()
                                .id(row.id)
                        }
                        Text(Times.day(day.id))
                            .font(.text(13.5, .bold))
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .accessibilityAddTraits(.isHeader)
                            .flipped()
                    }
                    if hasOlder {
                        Spinner().foregroundColor(.secondary).padding(.vertical, 18).flipped()
                            // again for every page, and after one that did not come
                            .id("older-\(days.reduce(0) { $0 + $1.rows.count })")
                            .task {
                                while !Task.isCancelled {
                                    onOlder()
                                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                                }
                            }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, bottomInset + 8)
                .padding(.bottom, topInset)
                .animation(.soft, value: isTyping)
                .background { ScrollProbe { scroll.attach($0); touches.attach($0) } }
            }
            // that softening does not follow an upside-down list
            .plainEdges()
            .flipped()
            .onChange(of: newest?.id) { id in
                guard id != nil else { return }
                if scroll.isAtLatest || newest?.side == .mine {
                    DispatchQueue.main.async { scroll.toLatest() }
                } else {
                    unseen += 1
                }
            }
            .onChange(of: scroll.isAtLatest) { if $0 { unseen = 0 } }
            .onChange(of: quoteRequest) { id in
                guard let id else { return }
                quoteRequest = nil
                guard let row = days.lazy.flatMap(\.rows).first(where: { $0.message.id == id }) else { return }
                withAnimation(.soft) { reader.scrollTo(row.id, anchor: .center) }
                withAnimation(.easeOut(duration: 0.3).delay(0.25)) { flashing = row.id }
                Task {
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                    withAnimation(.easeOut(duration: 0.6)) { flashing = nil }
                }
            }
        }
    }

    private var jumpButton: some View {
        Button { scroll.toLatest() } label: {
            IconView(.chevronDown, 20)
                .foregroundColor(.primary)
                .frame(width: 44, height: 44)
                .glass(in: Circle(), interactive: true)
                .overlay(alignment: .top) {
                    if unseen > 0 {
                        Text("\(unseen)").font(.text(13.5, .bold)).foregroundColor(look.onBrand).padding(.horizontal, 6).frame(minWidth: 22, minHeight: 22)
                            .background(look.brand, in: Capsule()).offset(y: -9)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(unseen > 0 ? "\(unseen) new messages" : "Go to the latest message")
        .padding(14)
        .padding(.bottom, bottomInset)
    }
}

private struct TypingBubble: View {
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 60 : nil)) { context in
            let t = context.date.timeIntervalSinceReferenceDate * 4.2
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { i in
                    let lift = max(0, sin(t - Double(i) * 0.9))
                    Circle().fill(look.accent).frame(width: 8, height: 8).opacity(0.35 + 0.5 * lift).offset(y: -4 * lift)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background { BubbleShape(tail: .left).fill(look.incoming) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .accessibilityElement()
        .accessibilityLabel("Support is typing")
    }
}
